defmodule PgAshDashboard.Page.QueryDetail do
  @moduledoc """
  Everything the Query tab shows for one `query_id`. Wait shares come from
  `ash.top` (whatever tier covers the window). The per-bucket, per-database and
  sample lists are counted from a bounded sweep of raw samples for this query,
  so they are flagged when the sweep hits its cap.
  """

  import PgAshDashboard.Page.Fetch, only: [fetch: 1]

  alias PgAshDashboard.Page.Window
  alias PgAshDashboard.Reports

  @samples_limit 10_000
  @sample_rows 200
  @top_limit 20

  def load(repo, {from, to} = window, query_id) do
    scoped =
      fetch(fn -> Reports.samples(repo, from, to, @samples_limit, query_id: query_id) end)

    waits = fetch(fn -> Reports.top_waits(repo, from, to, query_id: query_id, limit: 50) end)
    stats = Map.get(Reports.query_stats(repo, [query_id]), query_id)
    bucket = Window.bucket(window)
    backend_seconds = waits |> Enum.map(&number(&1["backend_seconds"])) |> Enum.sum()
    {first_seen, last_seen} = first_last_seen(scoped)

    %{
      query_id: query_id,
      query_text: stats && stats["query"],
      waits: waits,
      sample_rows: sample_rows(scoped),
      per_database: per_database_breakdown(scoped),
      timeline: per_bucket_breakdown(scoped, bucket),
      bucket_label: bucket,
      samples_truncated?: length(scoped) >= @samples_limit,
      backend_seconds: backend_seconds,
      pct: Float.round(pct(repo, window, query_id, backend_seconds) / 1, 2),
      calls: stats && stats["calls"],
      mean_exec_time_ms: stats && stats["mean_exec_time_ms"],
      total_exec_time_ms: stats && stats["total_exec_time_ms"],
      first_seen: first_seen,
      last_seen: last_seen
    }
  end

  # Each sample row is one backend running this query at one tick. Collapse
  # to one row per (tick × wait × db) and count the backends collapsed:
  # `active_backends` on the row itself is the tick-wide total across all
  # queries, not this query's.
  defp sample_rows(rows) do
    rows
    |> Enum.group_by(fn r -> {r["sample_time"], r["wait_event"], r["database_name"]} end)
    |> Enum.map(fn {{ts, event, db}, group} ->
      %{
        "sample_time" => ts,
        "wait_event" => event,
        "database_name" => db,
        "active_backends" => length(group)
      }
    end)
    |> Enum.sort_by(& &1["sample_time"], {:desc, DateTime})
    |> Enum.take(@sample_rows)
  end

  # The share `ash.top` gave this query when it is among the top queries;
  # otherwise its backend-seconds over the window's.
  defp pct(repo, {from, to}, query_id, backend_seconds) do
    top_queries = fetch(fn -> Reports.top_queries(repo, from, to, limit: @top_limit) end)

    case Enum.find(top_queries, &(&1["query_id"] == query_id)) do
      %{"pct" => pct} ->
        number(pct)

      nil ->
        waits = fetch(fn -> Reports.top_waits(repo, from, to, limit: @top_limit) end)
        window_total = waits |> Enum.map(&number(&1["backend_seconds"])) |> Enum.sum()
        if window_total == 0, do: 0.0, else: backend_seconds * 100 / window_total
    end
  end

  defp number(n) when is_number(n), do: n
  defp number(_), do: 0

  defp first_last_seen([]), do: {nil, nil}

  defp first_last_seen(rows) do
    times = Enum.map(rows, & &1["sample_time"]) |> Enum.filter(&match?(%DateTime{}, &1))

    case times do
      [] -> {nil, nil}
      _ -> {Enum.min(times, DateTime), Enum.max(times, DateTime)}
    end
  end

  # Raw samples of this query per database: one row is one backend at one
  # tick.
  defp per_database_breakdown(rows) do
    by_db =
      rows
      |> Enum.group_by(& &1["database_name"])
      |> Enum.map(fn {db, group} -> %{database: db, samples: length(group)} end)
      |> Enum.sort_by(& &1.samples, :desc)

    total = by_db |> Enum.map(& &1.samples) |> Enum.sum()

    Enum.map(by_db, fn d ->
      pct = if total > 0, do: Float.round(d.samples * 100 / total, 2), else: 0.0
      Map.put(d, :pct, pct)
    end)
  end

  defp per_bucket_breakdown(rows, bucket) do
    seconds = Window.bucket_seconds(bucket)

    rows
    |> Enum.group_by(fn r -> bucket_floor(r["sample_time"], seconds) end)
    |> Enum.reject(fn {bucket_start, _group} -> is_nil(bucket_start) end)
    |> Enum.map(&summarise_bucket/1)
    |> Enum.sort_by(& &1.bucket_start, {:desc, DateTime})
  end

  defp summarise_bucket({bucket_start, group}) do
    by_event = Enum.frequencies_by(group, fn r -> r["wait_event"] || "CPU*" end)
    total = by_event |> Map.values() |> Enum.sum()

    segments =
      by_event
      |> Enum.map(fn {event, count} ->
        %{
          event: event,
          samples: count,
          pct: if(total > 0, do: count * 100 / total, else: 0.0)
        }
      end)
      |> Enum.sort_by(& &1.samples, :desc)

    %{bucket_start: bucket_start, samples: total, segments: segments}
  end

  defp bucket_floor(%DateTime{} = ts, seconds) do
    unix = DateTime.to_unix(ts)
    floored = unix - rem(unix, seconds)
    DateTime.from_unix!(floored)
  end

  defp bucket_floor(_, _), do: nil
end
