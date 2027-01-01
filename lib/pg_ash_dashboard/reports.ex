defmodule PgAshDashboard.Reports do
  @moduledoc """
  The dashboard's queries, on pg_ash's 2.0 readers.

  Every window is a `from`/`to` pair of `DateTime`s. pg_ash works in whole
  minutes, so a window ending now leaves the minute in progress out. The
  readers pick raw samples or a rollup by themselves and name the one they
  used in `"source"`.

  Rows come back as maps keyed by column name, numerics as floats. Activity
  is measured in `"backend_seconds"` (samples times the sampling interval)
  and `"avg_aas"` (average active sessions).
  """

  @top_columns "key, query_text, source, avg_aas, peak_aas, p99_aas, backend_seconds, pct"

  @doc "`ash.status()` as `metric`/`value` rows: sampler, retention and rollup state."
  def status(repo), do: query(repo, "select * from ash.status()", [])

  @doc "Whole-window activity from `ash.aas`, or `nil` when the reader returns nothing."
  def aas(repo, from, to, filters \\ []) do
    sql = """
    select * from ash.aas($1, $2,
      wait_event => $3, query_id => $4)
    """

    repo
    |> query(sql, [from, to, filters[:wait_event], filters[:query_id]])
    |> List.first()
  end

  @doc "`ash.periods()`: activity over the last minute, hour, day, week and month."
  def periods(repo), do: query(repo, "select * from ash.periods()", [])

  @doc """
  Wait events by share of activity. `:query_id` narrows to one query,
  `:limit` defaults to 20.
  """
  def top_waits(repo, from, to, opts \\ []) do
    repo
    |> top("wait_event", from, to, opts)
    |> Enum.map(&rename_key(&1, "wait_event"))
  end

  @doc "Wait event types (`IO`, `Lock`, `CPU*`, …) by share of activity."
  def top_wait_types(repo, from, to, opts \\ []) do
    repo
    |> top("wait_event_type", from, to, opts)
    |> Enum.map(&rename_key(&1, "wait_event_type"))
  end

  @doc "Databases by share of activity. `:query_id` narrows to one query."
  def top_databases(repo, from, to, opts \\ []) do
    repo
    |> top("database", from, to, opts)
    |> Enum.map(&rename_key(&1, "database_name"))
  end

  @doc """
  Queries by share of activity, with what pg_stat_statements holds for each:
  the full text and the cumulative `calls`, `total_exec_time_ms` and
  `mean_exec_time_ms` (since its last reset, not for this window).
  `:wait_event` narrows to one wait event, `:limit` defaults to 20.

  Activity pg_ash could not attribute to a query comes as a row whose
  `"query_id"` is `nil`.
  """
  def top_queries(repo, from, to, opts \\ []) do
    rows =
      repo
      |> top("query_id", from, to, opts)
      |> Enum.map(fn row ->
        row |> Map.delete("key") |> Map.put("query_id", parse_query_id(row["key"]))
      end)

    stats = query_stats(repo, Enum.map(rows, & &1["query_id"]))
    Enum.map(rows, &with_stats(&1, Map.get(stats, &1["query_id"])))
  end

  @doc "`ash.chart`: one row per bucket with a bar of its top wait events, after a legend row."
  def chart(repo, from, to, bucket) do
    query(
      repo,
      "select bucket_start, aas, detail, chart from ash.chart($1, $2, $3::text::interval)",
      [from, to, bucket]
    )
  end

  @doc """
  `ash.timeline`: activity per bucket. `:wait_event_type`, `:wait_event` and
  `:query_id` narrow it. A bucket with nothing recorded has `nil` measures.
  """
  def timeline(repo, from, to, bucket, filters \\ []) do
    sql = """
    select bucket_start, source, avg_aas, peak_aas
    from ash.timeline($1, $2, $3::text::interval,
      wait_event_type => $4, wait_event => $5, query_id => $6)
    """

    query(repo, sql, [
      from,
      to,
      bucket,
      filters[:wait_event_type],
      filters[:wait_event],
      filters[:query_id]
    ])
  end

  @doc """
  `ash.compare`: the `current` window against a `baseline` one, each a
  `{from, to}` pair. Without a dimension it is one overall row; with
  `"wait_event"` or `"query_id"` it is the `:limit` (default 8) keys whose
  average activity moved most. `"avg_delta"` is current minus baseline.

  A window pg_ash holds nothing for has `nil` measures and a `nil` delta,
  never zeros.
  """
  def compare(repo, {base_from, base_to}, {from, to}, dimension \\ nil, opts \\ []) do
    sql = """
    select key, query_text, avg_aas_1, avg_aas_2, avg_delta,
           peak_aas_1, peak_aas_2, pct_1, pct_2
    from ash.compare($1, $2, $3, $4, $5, $6)
    """

    query(repo, sql, [base_from, base_to, from, to, dimension, Keyword.get(opts, :limit, 8)])
  end

  @doc """
  `ash.report`: load per wait class (`"cpu"`, `"io"`, `"ipc"`, `"lock"`,
  `"lwlock"`, `"buffer"` and their `"total"`) as `"aas_avg"`, `"aas_p99"` and
  `"aas_worst1m"` maps, with a `"coverage"` map. It reads the minute rollup
  only, and is `nil` when that holds nothing for the window.
  """
  def load_report(repo, from, to) do
    case query(repo, "select ash.report($1, $2) as report", [from, to]) do
      [%{"report" => %{} = report}] -> report
      _ -> nil
    end
  end

  @doc """
  `ash.samples`: raw samples, newest first, one row per active backend. Raw
  samples only reach back as far as pg_ash's rotation keeps them.
  `:query_id` narrows to one query.
  """
  def samples(repo, from, to, limit, filters \\ []) do
    query(repo, "select * from ash.samples($1, $2, $3, query_id => $4)", [
      from,
      to,
      limit,
      filters[:query_id]
    ])
  end

  @doc """
  Every other session on the server as it is right now, from
  `pg_stat_activity`. `"blocked_by"` lists the pids a session waiting on a
  lock is waiting for (`pg_blocking_pids`), with `"lock_mode"` and
  `"wait_seconds"` for that wait; durations are seconds as floats.

  A role without `pg_read_all_stats` sees other roles' sessions without
  their state or query.
  """
  def sessions(repo) do
    # A caller inside a transaction would keep reading its first snapshot.
    query(repo, "select pg_stat_clear_snapshot()", [])

    query(
      repo,
      """
      select a.pid,
             a.datname::text as database_name,
             a.usename::text as user_name,
             a.application_name,
             a.state,
             a.wait_event_type,
             a.wait_event,
             left(a.query, 2000) as query,
             a.query_id,
             extract(epoch from clock_timestamp() - a.xact_start)::float8 as xact_seconds,
             extract(epoch from clock_timestamp() - a.query_start)::float8 as query_seconds,
             extract(epoch from clock_timestamp() - a.state_change)::float8 as state_seconds,
             case when a.wait_event_type = 'Lock' then pg_blocking_pids(a.pid) else '{}' end
               as blocked_by,
             waiting.mode as lock_mode,
             extract(epoch from clock_timestamp() - waiting.waitstart)::float8 as wait_seconds
      from pg_stat_activity as a
      left join lateral (
        select l.mode, l.waitstart from pg_locks as l
        where l.pid = a.pid and not l.granted
        limit 1
      ) as waiting on a.wait_event_type = 'Lock'
      where a.backend_type = 'client backend' and a.pid <> pg_backend_pid()
      """,
      []
    )
  end

  @doc """
  Whether `pg_stat_statements` can be read from `repo`. Probes the view,
  which also catches an extension that is created but not preloaded.
  """
  def pg_stat_statements_available?(repo) do
    with view when is_binary(view) <- pg_stat_statements(repo),
         {:ok, _} <-
           Ecto.Adapters.SQL.query(repo, "select 1 from #{view} limit 1", [], log: false) do
      true
    else
      _ -> false
    end
  end

  # The view's name with the schema the extension was created in, quoted by
  # Postgres: it need not be on the search path.
  defp pg_stat_statements(repo) do
    sql = """
    select format('%I.pg_stat_statements', n.nspname) as view
    from pg_extension as e join pg_namespace as n on n.oid = e.extnamespace
    where e.extname = 'pg_stat_statements'
    """

    case Ecto.Adapters.SQL.query(repo, sql, [], log: false) do
      {:ok, %{rows: [[view]]}} -> view
      _ -> nil
    end
  end

  @doc """
  What pg_stat_statements holds for each of `query_ids`, as
  `%{query_id => %{"query" => text, "calls" => …, "total_exec_time_ms" => …,
  "mean_exec_time_ms" => …}}`. Counters are summed over the rows a query has
  there (one per role, database and plan) and are cumulative since its last
  reset. Empty when pg_stat_statements cannot be read.
  """
  def query_stats(repo, query_ids) do
    with [_ | _] = ids <- query_ids |> Enum.filter(&is_integer/1) |> Enum.uniq(),
         view when is_binary(view) <- pg_stat_statements(repo),
         {:ok, %Postgrex.Result{columns: columns, rows: rows}} <-
           Ecto.Adapters.SQL.query(repo, query_stats_sql(view), [ids], log: false) do
      Map.new(rows, fn [id | _] = row -> {id, columns |> Enum.zip(row) |> Map.new()} end)
    else
      _ -> %{}
    end
  end

  defp query_stats_sql(view) do
    """
    select queryid,
           max(query) as query,
           sum(calls)::bigint as calls,
           sum(total_exec_time)::float8 as total_exec_time_ms,
           case when sum(calls) > 0 then sum(total_exec_time) / sum(calls) else 0 end::float8
             as mean_exec_time_ms
    from #{view}
    where queryid = any($1)
    group by queryid
    """
  end

  defp top(repo, dimension, from, to, opts) do
    sql = """
    select #{@top_columns}
    from ash.top($1, $2, $3,
      wait_event => $4, query_id => $5, n => $6)
    """

    query(repo, sql, [
      dimension,
      from,
      to,
      opts[:wait_event],
      opts[:query_id],
      Keyword.get(opts, :limit, 20)
    ])
  end

  defp rename_key(row, name), do: row |> Map.delete("key") |> Map.put(name, row["key"])

  @doc "The `query_id` in a reader's text key, or `nil`."
  def parse_query_id(key) when is_binary(key) do
    case Integer.parse(key) do
      {id, ""} -> id
      _ -> nil
    end
  end

  def parse_query_id(_key), do: nil

  defp with_stats(row, nil) do
    Map.merge(row, %{"calls" => nil, "total_exec_time_ms" => nil, "mean_exec_time_ms" => nil})
  end

  defp with_stats(row, stats) do
    row
    |> Map.merge(Map.take(stats, ["calls", "total_exec_time_ms", "mean_exec_time_ms"]))
    |> Map.put("query_text", stats["query"] || row["query_text"])
  end

  defp query(repo, sql, params) do
    %Postgrex.Result{columns: columns, rows: rows} =
      Ecto.Adapters.SQL.query!(repo, sql, params, log: false)

    Enum.map(rows, fn row ->
      columns |> Enum.zip(Enum.map(row, &plain/1)) |> Map.new()
    end)
  end

  defp plain(%Decimal{} = decimal), do: Decimal.to_float(decimal)
  defp plain(value), do: value
end
