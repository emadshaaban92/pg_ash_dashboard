defmodule PgAshDashboard.Page.Reductions do
  @moduledoc """
  Pure data-shape transformations used by the pg_ash LiveDashboard.
  Takes pg_ash reader output (or sampler status) and returns the maps
  the components consume. No DB calls live here — the page loads, this
  module reshapes.
  """

  import PgAshDashboard.Page.Format,
    only: [
      colored_bar: 2,
      format_active: 1,
      format_age: 1,
      format_time: 2,
      fmt_dec: 1,
      fmt_pct_value: 1,
      fmt_secs: 1,
      parse_int: 1,
      parse_interval_seconds: 1,
      trim_text: 2,
      ts_iso: 1
    ]

  alias PgAshDashboard.Page.Components.WaitEvents

  @sparkline_glyphs [" ", "·", "░", "▓", "█"]
  @wait_series_top 6

  @health_keys ~w(sampling_enabled time_since_last_sample sample_interval
                  samples_total skipped_samples missed_samples insert_errors
                  current_slot num_partitions last_sample_ts rotation_period
                  time_since_rotation)

  # ── Bucket parsing ──────────────────────────────────────────────────

  def parse_timeline([%{"bucket_start" => nil, "chart" => header} | rest], tz) do
    legend = parse_legend(header)
    glyph_classes = legend_to_classes(legend)
    {legend, Enum.map(rest, &bucket_row(&1, tz, glyph_classes))}
  end

  def parse_timeline(_, _tz), do: {[], []}

  # Header looks like "█ Lock:tuple  ▓ Client:ClientRead  ░ CPU*  · Other"
  defp parse_legend(header) do
    header
    |> String.split(~r/\s{2,}/, trim: true)
    |> Enum.map(fn pair ->
      [sym, name] = String.split(pair, " ", parts: 2)
      {sym, name}
    end)
  end

  # Map every legend glyph to its wait-event-type class, so the colours
  # in the timeline bar match the rest of the dashboard (Lock=red,
  # IO=blue, Client=yellow, …) instead of being rank-based.
  defp legend_to_classes(legend) do
    Map.new(legend, fn {sym, name} -> {sym, WaitEvents.bar_class(name)} end)
  end

  defp bucket_row(
         %{
           "bucket_start" => ts,
           "aas" => active,
           "detail" => detail,
           "chart" => chart
         },
         tz,
         glyph_classes
       ) do
    %{
      ts: ts,
      ts_iso: ts_iso(ts),
      time: format_time(ts, tz),
      active: format_active(active),
      detail: detail || "",
      bar_html: colored_bar(chart, glyph_classes)
    }
  end

  # ── Load chart ─────────────────────────────────────────────────────

  # Bars for the load chart, from `ash.timeline` rows for all activity and
  # for the `CPU*` wait type. Heights are in a 0..100 box whose top is the
  # busiest bucket or `vcpus`, whichever is higher, plus headroom, so the
  # capacity line is always in view.
  def load_chart(total_rows, cpu_rows, vcpus, tz) do
    cpu = Map.new(cpu_rows, &{&1["bucket_start"], &1["avg_aas"] || 0})
    busiest = total_rows |> Enum.map(&(&1["avg_aas"] || 0)) |> Enum.max(fn -> 0 end)

    case max(busiest, vcpus || 0) * 1.1 do
      scale_max when scale_max > 0 ->
        bars =
          total_rows
          |> Enum.with_index()
          |> Enum.map(&load_bar(&1, cpu, vcpus, scale_max, tz))

        %{
          bars: bars,
          count: length(bars),
          scale_max: scale_max,
          vcpus: vcpus,
          line_y: vcpus && Float.round(100 - vcpus * 100 / scale_max, 2),
          over_count: Enum.count(bars, & &1.over?)
        }

      _ ->
        %{bars: [], count: 0, scale_max: 0, vcpus: vcpus, line_y: nil, over_count: 0}
    end
  end

  defp load_bar({row, index}, cpu, vcpus, scale_max, tz) do
    aas = row["avg_aas"] || 0
    on_cpu = min(Map.get(cpu, row["bucket_start"], 0), aas)

    %{
      x: index,
      height: Float.round(aas * 100 / scale_max, 2),
      cpu_height: Float.round(on_cpu * 100 / scale_max, 2),
      over?: is_number(vcpus) and aas > vcpus,
      title:
        "#{format_time(row["bucket_start"], tz)} · #{fmt_dec(aas)} AAS (#{fmt_dec(on_cpu)} on CPU)"
    }
  end

  # ── Per-event sparklines ───────────────────────────────────────────

  # Pivots `ash.timeline` rows tagged with their `"wait_event"` into
  # per-event sparklines of average active sessions per bucket. Returns up
  # to `@wait_series_top` events, ranked by their sum over the window. Each event gets a sparkline string the length of the bucket
  # count, with magnitude encoded by `@sparkline_glyphs` (5 levels), keyed
  # by rank so colours match the existing top-by-type panel.
  def build_wait_series(rows) when is_list(rows) do
    buckets =
      rows
      |> Enum.map(& &1["bucket_start"])
      |> Enum.uniq()
      |> Enum.sort_by(&datetime_to_unix/1)

    if buckets == [] do
      %{events: [], buckets: []}
    else
      grouped = Enum.group_by(rows, & &1["wait_event"])

      events =
        grouped
        |> Enum.map(&summarise_event/1)
        |> Enum.sort_by(& &1.total, :desc)
        |> Enum.take(@wait_series_top)
        |> Enum.with_index(1)
        |> Enum.map(&render_sparkline(&1, buckets))

      %{events: events, buckets: buckets}
    end
  end

  def build_wait_series(_), do: %{events: [], buckets: []}

  defp summarise_event({event, event_rows}) do
    per_bucket = for r <- event_rows, into: %{}, do: {r["bucket_start"], r["avg_aas"] || 0}
    total = per_bucket |> Map.values() |> Enum.sum()
    %{event: event || "(on cpu)", total: total, per_bucket: per_bucket}
  end

  defp render_sparkline({entry, rank}, buckets) do
    peak = entry.per_bucket |> Map.values() |> Enum.max(fn -> 0 end)

    sparkline =
      buckets
      |> Enum.map(&Map.get(entry.per_bucket, &1, 0))
      |> Enum.map(&sparkline_glyph(&1, peak))
      |> IO.iodata_to_binary()

    Map.merge(entry, %{rank: rank, sparkline: sparkline, peak: peak})
  end

  defp datetime_to_unix(%DateTime{} = dt), do: DateTime.to_unix(dt, :microsecond)
  defp datetime_to_unix(%NaiveDateTime{} = ndt), do: NaiveDateTime.to_erl(ndt)
  defp datetime_to_unix(other), do: other

  # Maps `samples` to one of `@sparkline_glyphs` based on its share of `peak`.
  # 0 → blank space; non-zero values fall into 4 buckets of the remaining
  # glyphs so even a tiny non-zero value is visually distinct from zero.
  defp sparkline_glyph(value, _peak) when value <= 0, do: " "
  defp sparkline_glyph(_value, peak) when peak <= 0, do: " "

  defp sparkline_glyph(samples, peak) do
    levels = length(@sparkline_glyphs) - 1
    idx = max(1, min(levels, ceil(samples / peak * levels)))
    Enum.at(@sparkline_glyphs, idx)
  end

  # ── Bucket-window resolution (for sample drill-down) ──────────────

  # Returns {start, end} for the bucket whose start equals `ts`. Bucket size
  # comes from the gap between consecutive timeline rows. For the last
  # bucket we approximate end = start + (typical bucket gap), which is fine
  # because pg_ash queries handle "no rows in window" gracefully.
  def bucket_window(%DateTime{} = ts, [_ | _] = buckets) do
    starts = buckets |> Enum.map(& &1.ts) |> Enum.filter(&match?(%DateTime{}, &1))

    case starts do
      [] ->
        nil

      [single] ->
        {single, DateTime.add(single, 60, :second)}

      list ->
        idx = Enum.find_index(list, &(DateTime.diff(&1, ts, :second) == 0))
        bucket_window_at(list, idx)
    end
  end

  def bucket_window(_, _), do: nil

  defp bucket_window_at(_list, nil), do: nil

  defp bucket_window_at(list, idx) do
    start_ts = Enum.at(list, idx)

    end_ts =
      case Enum.at(list, idx + 1) do
        %DateTime{} = next -> next
        _ -> DateTime.add(start_ts, infer_bucket_seconds(list), :second)
      end

    {start_ts, end_ts}
  end

  defp infer_bucket_seconds([first, second | _]),
    do: max(DateTime.diff(second, first, :second), 1)

  defp infer_bucket_seconds(_), do: 60

  # ── Activity summary ────────────────────────────────────────────────

  # The Activity card's numbers: `ash.aas` for the window as a whole, plus
  # the leading wait event, query and the count of databases seen, from the
  # top lists the page loads anyway.
  def build_summary(activity, top_waits, top_queries, by_database) do
    activity = activity || %{}

    %{
      "avg_aas" => activity["avg_aas"],
      "peak_aas" => activity["peak_aas"],
      "p99_aas" => activity["p99_aas"],
      "backend_seconds" => activity["backend_seconds"],
      "source" => activity["source"],
      "top_wait_1" => top_waits |> List.first() |> get_in(["wait_event"]),
      "top_query_1" => top_queries |> List.first() |> get_in(["query_text"]),
      "databases_active" => length(by_database)
    }
  end

  # Splits `top_waits` into the CPU and Wait portions. pg_ash labels on-CPU
  # samples with the synthetic wait_event "CPU*"; everything else is treated
  # as a wait. Returns percentages so callers can render directly without
  # repeating the math.
  def cpu_wait_split(top_waits) when is_list(top_waits) do
    {cpu_rows, wait_rows} =
      Enum.split_with(top_waits, fn r ->
        case r["wait_event"] do
          "CPU*" -> true
          _ -> false
        end
      end)

    cpu = Enum.reduce(cpu_rows, 0, &((&1["backend_seconds"] || 0) + &2))
    wait = Enum.reduce(wait_rows, 0, &((&1["backend_seconds"] || 0) + &2))
    total = cpu + wait

    if total == 0 do
      %{cpu: 0, wait: 0, total: 0, cpu_pct: nil, wait_pct: nil, top_wait: nil}
    else
      top_wait =
        wait_rows
        |> Enum.max_by(&(&1["backend_seconds"] || 0), fn -> nil end)

      %{
        cpu: cpu,
        wait: wait,
        total: total,
        cpu_pct: Float.round(cpu * 100 / total, 1),
        wait_pct: Float.round(wait * 100 / total, 1),
        top_wait: top_wait && top_wait["wait_event"]
      }
    end
  end

  def cpu_wait_split(_),
    do: %{cpu: 0, wait: 0, total: 0, cpu_pct: nil, wait_pct: nil, top_wait: nil}

  # Given the full window's `samples_at` rows and a target query_id, returns
  # the queries that were active at the same sample ticks where the target
  # was waiting. Ranked by overlap (number of co-occurring ticks).
  #
  # `wait_event_filter` (optional) narrows the target's qualifying ticks to
  # those where the target was waiting on a specific event — used by the
  # dashboard to show candidates per wait event instead of pooling all of
  # them. CPU*-only ticks are always excluded (target was running, not
  # blocked).
  #
  # This is correlation, not causation. pg_ash doesn't capture blocker_pid,
  # which lock object, or pg_locks state — only sample_time, database, wait
  # event, and query_id. The output is a coarse "these SQL shapes tend to
  # be active when this one is stuck" measure, not a per-execution holder
  # graph. Useful for narrowing the suspect list; not a definitive answer.
  def candidate_blockers(rows, target_query_id, wait_event_filter \\ nil, top \\ 10)

  def candidate_blockers(rows, target_query_id, wait_event_filter, top)
      when is_list(rows) and is_integer(target_query_id) do
    waiting_ticks =
      rows
      |> Enum.filter(fn r ->
        r["query_id"] == target_query_id and waiting?(r["wait_event"]) and
          matches_wait?(r["wait_event"], wait_event_filter)
      end)
      |> MapSet.new(fn r -> {r["sample_time"], r["database_name"]} end)

    total_waiting_ticks = MapSet.size(waiting_ticks)

    if total_waiting_ticks == 0 do
      %{total_waiting_ticks: 0, candidates: []}
    else
      # Don't drop self: when target_query_id appears as a candidate, its
      # wait distribution describes what *other* concurrent executions of
      # the same SQL shape were doing during the target's waiting ticks
      # — exactly the smoking gun for same-shape blockers (e.g. two
      # concurrent INSERTs racing on a unique key).
      candidates =
        rows
        |> Enum.filter(fn r ->
          MapSet.member?(waiting_ticks, {r["sample_time"], r["database_name"]})
        end)
        |> Enum.group_by(& &1["query_id"])
        |> Enum.map(&summarise_candidate(&1, total_waiting_ticks, target_query_id))
        |> Enum.sort_by(&{!&1.is_self?, -&1.overlap})
        |> Enum.take(top)

      %{total_waiting_ticks: total_waiting_ticks, candidates: candidates}
    end
  end

  def candidate_blockers(_, _, _, _),
    do: %{total_waiting_ticks: 0, candidates: []}

  defp matches_wait?(_event, nil), do: true
  defp matches_wait?(event, filter), do: event == filter

  defp waiting?(nil), do: false
  defp waiting?("CPU*"), do: false
  defp waiting?(_), do: true

  defp summarise_candidate({qid, group}, total_waiting_ticks, target_query_id) do
    %{rows: row_count, ticks: tick_count} = candidate_counts(group)

    %{
      query_id: qid,
      query_text: hd(group)["query_text"],
      overlap: tick_count,
      overlap_pct: Float.round(tick_count * 100 / total_waiting_ticks, 1),
      rows: row_count,
      wait_distribution: wait_distribution(group),
      is_self?: qid == target_query_id
    }
  end

  defp candidate_counts(group) do
    ticks =
      group
      |> Enum.map(fn r -> {r["sample_time"], r["database_name"]} end)
      |> MapSet.new()
      |> MapSet.size()

    %{rows: length(group), ticks: ticks}
  end

  # Per-row frequency of wait events for this candidate during its overlap
  # ticks. Each `samples_at` row already aggregates one (time, db, event)
  # tuple, so the frequency reflects how often this candidate showed up on
  # each event across the overlap. Returned as `[{event, pct}]` sorted
  # descending, top 3 — enough to show the dominant pattern (idle-in-tx,
  # on CPU, also stuck) without flooding the cell.
  defp wait_distribution(group) do
    total = length(group)

    group
    |> Enum.frequencies_by(& &1["wait_event"])
    |> Enum.map(fn {event, count} ->
      {event || "(unknown)", Float.round(count * 100 / total, 0)}
    end)
    |> Enum.sort_by(fn {_event, pct} -> -pct end)
    |> Enum.take(3)
  end

  # Filters top_waits to events under a given type. Handles atomic types like
  # "CPU*" or "IdleTx" that have no `:` separator (the event equals the type).
  def events_for_type(top_waits, type) do
    Enum.filter(top_waits, fn row ->
      event = row["wait_event"] || ""
      event == type or String.starts_with?(event, type <> ":")
    end)
  end

  def summary_rows(summary, cpu_wait) do
    [
      {"AAS (avg active sessions)", fmt_dec(summary["avg_aas"])},
      {"peak / p99 AAS", "#{fmt_dec(summary["peak_aas"])} / #{fmt_dec(summary["p99_aas"])}"},
      {"CPU / Wait split", cpu_wait_label(cpu_wait)},
      {"load vs capacity", capacity_label(summary)},
      {"backend-seconds", fmt_secs(summary["backend_seconds"])},
      {"databases active", summary["databases_active"] || "—"},
      {"top wait", summary["top_wait_1"] || "—"},
      {"top query", trim_text(summary["top_query_1"], 80)},
      {"read from", summary["source"] || "—"}
    ]
  end

  @doc "Average and peak active sessions as a share of the configured CPU cores."
  def capacity_label(%{"vcpus" => vcpus, "avg_aas" => avg, "peak_aas" => peak})
      when is_number(vcpus) and is_number(avg) and is_number(peak) do
    "avg #{fmt_pct_value(Float.round(avg * 100 / vcpus, 1))} · " <>
      "peak #{fmt_pct_value(Float.round(peak * 100 / vcpus, 1))} of #{vcpus} vCPUs"
  end

  def capacity_label(%{"vcpus" => vcpus}) when is_number(vcpus), do: "— of #{vcpus} vCPUs"
  def capacity_label(_summary), do: "vCPUs not configured"

  defp cpu_wait_label(%{cpu_pct: nil}), do: "—"

  defp cpu_wait_label(%{cpu_pct: cpu, wait_pct: wait, top_wait: top_wait}) do
    suffix = if top_wait, do: " (#{top_wait})", else: ""
    "#{fmt_pct_value(cpu)} CPU · #{fmt_pct_value(wait)} Wait#{suffix}"
  end

  defp cpu_wait_label(_), do: "—"

  def section_caption(%{"avg_aas" => aas}) when is_number(aas),
    do: " · #{fmt_dec(aas)} avg active"

  def section_caption(_summary), do: ""

  # ── Health & status ────────────────────────────────────────────────

  def kv_map(rows) when is_list(rows),
    do: Map.new(rows, fn r -> {r["metric"], r["value"]} end)

  def kv_map(_), do: %{}

  # Note: "last sample" age is NOT a health signal. pg_ash only inserts a row
  # when pg_stat_activity has at least one active backend, so an idle DB
  # produces a stale-looking last_sample_ts even when the sampler is healthy.
  def build_health(status_kv) do
    last_age = parse_interval_seconds(status_kv["time_since_last_sample"])
    skipped = parse_int(status_kv["skipped_samples"])
    missed = parse_int(status_kv["missed_samples"])
    errors = parse_int(status_kv["insert_errors"])

    {level, note} =
      health_level(%{
        sampling?: status_kv["sampling_enabled"] == "true",
        cadence?: status_kv["sample_interval_supported"] != "false",
        rotate_failures: parse_int(status_kv["consecutive_rotate_failures"]),
        skipped: skipped,
        missed: missed,
        errors: errors
      })

    %{
      level: level,
      note: note,
      rows: health_rows(status_kv, last_age, skipped, missed, errors)
    }
  end

  defp health_level(%{sampling?: false}),
    do: {:red, "Sampling is paused — sampling_enabled in ash.config is false."}

  defp health_level(%{cadence?: false}),
    do: {:red, "pg_ash does not support the recorded sample interval — it is not sampling."}

  defp health_level(%{rotate_failures: failures}) when failures > 0,
    do: {:red, "Rotation is failing — raw samples are not being trimmed."}

  defp health_level(%{errors: errors}) when errors > 0,
    do: {:red, "Insert errors recorded — check the Postgres log."}

  defp health_level(%{skipped: skipped, missed: missed}) when skipped > 0 or missed > 0,
    do:
      {:yellow,
       "Some samples skipped or interrupted — usually a long-running query or rollup contention."}

  defp health_level(_), do: {:green, nil}

  defp health_rows(status_kv, last_age, skipped, missed, errors) do
    [
      {"sampling_enabled", status_kv["sampling_enabled"] || "—"},
      {"sample_interval (config)", status_kv["sample_interval"] || "—"},
      {"last active sample", format_age(last_age)},
      {"samples total", status_kv["samples_total"] || "—"},
      {"skipped / missed / errors", "#{skipped} / #{missed} / #{errors}"},
      {"current slot",
       "#{status_kv["current_slot"] || "—"} / #{status_kv["num_partitions"] || "—"}"},
      {"rotation period", status_kv["rotation_period"] || "—"},
      {"last rotation", format_age(parse_interval_seconds(status_kv["time_since_rotation"]))}
    ]
  end

  def status_details_rows(status_kv) do
    status_kv
    |> Enum.reject(fn {k, _} -> k in @health_keys end)
    |> Enum.sort_by(&elem(&1, 0))
  end
end
