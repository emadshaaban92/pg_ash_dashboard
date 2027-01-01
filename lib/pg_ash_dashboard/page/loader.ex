defmodule PgAshDashboard.Page.Loader do
  @moduledoc """
  Reads what one tab draws, and nothing else: refreshing a tab costs only its
  own queries. Each `tab/2` clause is the whole list of what its tab needs.
  """

  import PgAshDashboard.Page.Fetch

  alias PgAshDashboard.Page.{
    Blocking,
    Diagnosis,
    QueryDetail,
    Reductions,
    Window,
    WorkerStatus
  }

  alias PgAshDashboard.Reports

  @top_limit 20
  @samples_limit 100
  # Number of top queries / events to expand inline in the ASH report.
  @report_breakdown_limit 5
  # One `ash.timeline` call each.
  @wait_series_events 6
  # Correlating blockers reads every raw sample in the window: fine for an
  # hour, heavy for a day. Longer windows get a hint instead.
  @candidate_blockers_max_seconds 3_600
  @candidate_blockers_sample_limit 10_000

  @doc """
  The assigns every tab has, and the tab's own under `:data`. Takes the page's
  assigns: its options, the window and what is selected.
  """
  def load(%{repo: repo} = assigns) do
    {status, error} = safe(fn -> repo |> Reports.status() |> Reductions.kv_map() end, %{})
    window = Window.bounds(assigns)

    %{
      status_error: error,
      pgss_available?: Reports.pg_stat_statements_available?(repo),
      sampler: WorkerStatus.sampler(repo),
      paused?: status["sampling_enabled"] == "false",
      window: window,
      range_label: Window.label(assigns, window),
      bucket_label: Window.bucket(window),
      data:
        if(error,
          do: %{},
          else: tab(assigns.nav, Map.merge(assigns, %{window: window, status: status}))
        )
    }
  end

  defp tab("overview", %{repo: repo, window: {from, to}} = assigns) do
    top_waits = top_waits(assigns)
    top_queries = top_queries(assigns)
    by_database = by_database(assigns)
    summary = summary(assigns, top_waits, top_queries, by_database)
    cpu_wait = Reductions.cpu_wait_split(top_waits)

    %{
      diagnosis: Diagnosis.interpret(summary["top_wait_1"], cpu_wait),
      comparison: comparison(assigns),
      load_chart: load_chart(assigns),
      health: Reductions.build_health(assigns.status),
      summary: summary,
      cpu_wait: cpu_wait,
      top_by_type: fetch(fn -> Reports.top_wait_types(repo, from, to) end),
      top_waits: top_waits,
      top_queries: top_queries,
      event_drill: event_drill(assigns),
      query_drill: query_waits(assigns, assigns.selected_query_id),
      blocker_candidates:
        candidate_blockers(assigns, assigns.selected_query_id, assigns.selected_query_wait)
    }
  end

  # The server's sessions as they are, not the window.
  defp tab("now", %{repo: repo}) do
    {sessions, error} = safe(fn -> Reports.sessions(repo) end, [])

    %{
      now: %{
        error: error,
        tree: Blocking.tree(sessions),
        blocked_count: Enum.count(sessions, &(&1["blocked_by"] != [])),
        idle_in_transaction: Blocking.idle_in_transaction(sessions),
        longest_running: Blocking.longest_running(sessions)
      }
    }
  end

  defp tab("timeline", %{repo: repo, window: {from, to} = window, tz: tz} = assigns) do
    top_waits = top_waits(assigns)
    chart = fetch(fn -> Reports.chart(repo, from, to, Window.bucket(window)) end)
    {legend, buckets} = Reductions.parse_timeline(chart, tz)

    %{
      load_chart: load_chart(assigns),
      summary: summary(assigns, top_waits, [], []),
      timeline_legend: legend,
      timeline_buckets: buckets,
      sample_drill: sample_drill(repo, assigns.selected_sample_ts, buckets),
      wait_series: wait_series(assigns, top_waits),
      samples_limit: @samples_limit,
      samples: if(assigns.show_samples, do: samples(repo, window, @samples_limit), else: [])
    }
  end

  defp tab("internals", %{repo: repo} = assigns) do
    %{
      by_database: by_database(assigns),
      # Always the standard look-back periods, whatever the window is: it answers
      # a different question ("how busy has the DB been recently?").
      periods: fetch(fn -> Reports.periods(repo) end),
      status_details_rows: Reductions.status_details_rows(assigns.status),
      rollers: WorkerStatus.rollers(repo)
    }
  end

  defp tab("report", %{repo: repo, window: {from, to}} = assigns) do
    top_waits = top_waits(assigns)
    top_queries = top_queries(assigns)
    {load_report, _error} = safe(fn -> Reports.load_report(repo, from, to) end, nil)

    %{
      comparison: comparison(assigns),
      load_report: load_report,
      summary: summary(assigns, top_waits, top_queries, []),
      cpu_wait: Reductions.cpu_wait_split(top_waits),
      top_waits: top_waits,
      top_queries: top_queries,
      top_query_waits: top_queries_waits(assigns, top_queries),
      top_event_queries: top_events_queries(assigns, top_waits),
      wait_series: wait_series(assigns, top_waits)
    }
  end

  # Without a query the tab only asks to pick one.
  defp tab("query", %{detail_query_id: nil}), do: %{query_detail: nil, blocker_candidates: nil}

  defp tab("query", %{repo: repo, window: window, detail_query_id: query_id} = assigns) do
    %{
      query_detail: QueryDetail.load(repo, window, query_id),
      blocker_candidates: candidate_blockers(assigns, query_id, assigns.detail_selected_wait)
    }
  end

  defp tab("glossary", _assigns), do: %{}

  # ── Shared by several tabs ─────────────────────────────────────────

  defp top_waits(%{repo: repo, window: {from, to}}),
    do: fetch(fn -> Reports.top_waits(repo, from, to, limit: @top_limit) end)

  defp top_queries(%{repo: repo, window: {from, to}}),
    do: fetch(fn -> Reports.top_queries(repo, from, to, limit: @top_limit) end)

  defp by_database(%{repo: repo, window: {from, to}}),
    do: fetch(fn -> Reports.top_databases(repo, from, to) end)

  defp summary(%{repo: repo, window: {from, to}} = assigns, top_waits, top_queries, by_database) do
    fn -> List.wrap(Reports.aas(repo, from, to)) end
    |> fetch()
    |> List.first()
    |> Reductions.build_summary(top_waits, top_queries, by_database)
    |> Map.put("vcpus", assigns.vcpus)
  end

  defp load_chart(%{repo: repo, window: {from, to} = window} = assigns) do
    bucket = Window.bucket(window)
    total = fetch(fn -> Reports.timeline(repo, from, to, bucket) end)
    cpu = fetch(fn -> Reports.timeline(repo, from, to, bucket, wait_event_type: "CPU*") end)
    Reductions.load_chart(total, cpu, assigns.vcpus, assigns.tz)
  end

  defp wait_series(%{repo: repo, window: {from, to} = window}, top_waits) do
    top_waits
    |> Enum.take(@wait_series_events)
    |> Enum.flat_map(fn %{"wait_event" => event} ->
      fn -> Reports.timeline(repo, from, to, Window.bucket(window), wait_event: event) end
      |> fetch()
      |> Enum.map(&Map.put(&1, "wait_event", event))
    end)
    |> Reductions.build_wait_series()
  end

  defp comparison(%{compare: nil}), do: nil

  defp comparison(%{repo: repo, window: window, compare: compare}) do
    {base_from, base_to} = baseline = Window.baseline(compare, window)
    overall = fn -> Reports.compare(repo, baseline, window) end |> fetch() |> List.first()

    queries =
      fn -> Reports.compare(repo, baseline, window, "query_id") end
      |> fetch()
      |> Enum.map(&Map.put(&1, "query_id", Reports.parse_query_id(&1["key"])))
      |> enrich_query_texts(repo)

    %{
      label: Window.compare_label(compare),
      from: base_from,
      to: base_to,
      covered?: is_map(overall) and is_number(overall["avg_delta"]),
      overall: overall || %{},
      waits: fetch(fn -> Reports.compare(repo, baseline, window, "wait_event") end),
      queries: queries
    }
  end

  # ── Drill-downs ────────────────────────────────────────────────────

  defp event_drill(%{selected_event: nil}), do: []
  defp event_drill(%{selected_event: event} = assigns), do: event_queries(assigns, event, 10)

  defp event_queries(%{repo: repo, window: {from, to}}, event, limit),
    do: fetch(fn -> Reports.top_queries(repo, from, to, wait_event: event, limit: limit) end)

  defp query_waits(_assigns, nil), do: []

  defp query_waits(%{repo: repo, window: {from, to}}, query_id),
    do: fetch(fn -> Reports.top_waits(repo, from, to, query_id: query_id) end)

  # "Top SQL with their top events" and "Top events with their top SQL": one
  # more reader call per listed query and event.
  defp top_queries_waits(assigns, top_queries) do
    for row <- Enum.take(top_queries, @report_breakdown_limit) do
      %{
        query_id: row["query_id"],
        query_text: row["query_text"],
        backend_seconds: row["backend_seconds"],
        pct: row["pct"],
        waits: query_waits(assigns, row["query_id"])
      }
    end
  end

  defp top_events_queries(assigns, top_waits) do
    for %{"wait_event" => event} = row <- Enum.take(top_waits, @report_breakdown_limit) do
      %{
        event: event,
        backend_seconds: row["backend_seconds"],
        pct: row["pct"],
        queries: event_queries(assigns, event, 5)
      }
    end
  end

  # A click on a timeline bucket lists the raw samples inside it.
  defp sample_drill(_repo, nil, _buckets), do: []

  defp sample_drill(repo, ts, buckets) do
    case Reductions.bucket_window(ts, buckets) do
      {_start, _end} = window -> samples(repo, window, 200)
      _ -> []
    end
  end

  defp samples(repo, {from, to}, limit) do
    fn -> Reports.samples(repo, from, to, limit) end
    |> fetch()
    |> dedupe_samples()
    |> enrich_query_texts(repo)
  end

  defp candidate_blockers(_assigns, nil, _wait_event), do: nil
  defp candidate_blockers(_assigns, _query_id, nil), do: nil

  defp candidate_blockers(%{repo: repo, window: {from, to}}, query_id, wait_event) do
    if DateTime.diff(to, from, :second) > @candidate_blockers_max_seconds do
      :window_too_large
    else
      fn -> Reports.samples(repo, from, to, @candidate_blockers_sample_limit) end
      |> fetch()
      |> dedupe_samples()
      |> Reductions.candidate_blockers(query_id, wait_event)
      |> enrich_blocker_query_texts(repo)
    end
  end

  # `ash.samples` has one row per active backend. The raw-activity tables
  # and the blocker correlation want one row per (tick, database, wait
  # event, query).
  defp dedupe_samples(rows) do
    Enum.uniq_by(rows, fn r ->
      {r["sample_time"], r["database_name"], r["wait_event"], r["query_id"]}
    end)
  end

  # `ash.samples` carries a shortened `query_text`; the expanded panels want
  # the statement pg_stat_statements has.
  defp enrich_blocker_query_texts(%{candidates: []} = result, _repo), do: result

  defp enrich_blocker_query_texts(%{candidates: candidates} = result, repo) do
    stats = Reports.query_stats(repo, Enum.map(candidates, & &1.query_id))

    candidates =
      Enum.map(candidates, fn c ->
        %{c | query_text: get_in(stats, [c.query_id, "query"]) || c.query_text}
      end)

    %{result | candidates: candidates}
  end

  defp enrich_query_texts([], _repo), do: []

  defp enrich_query_texts(rows, repo) when is_list(rows) do
    stats = Reports.query_stats(repo, Enum.map(rows, & &1["query_id"]))

    Enum.map(rows, fn row ->
      case get_in(stats, [row["query_id"], "query"]) do
        text when is_binary(text) -> Map.put(row, "query_text", text)
        _ -> row
      end
    end)
  end
end
