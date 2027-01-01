defmodule PgAshDashboard.DashboardScenarioTest do
  @moduledoc """
  pg_ash end to end: a real backend is sampled and a developer reads the
  result on the LiveDashboard page. The workers that sample on their own are in
  `PgAshDashboard.WorkersScenarioTest`.

  Sync because pg_ash is one shared thing per database: a sample takes an
  advisory lock and writes the `ash.config` singleton.
  """
  use PgAshDashboard.Test.FeatureCase, async: false

  import PgAshDashboard.Test.Samples

  alias PgAshDashboard.Test.Repo

  @dashboard "/dashboard/pg_ash"

  # Runs `fun` while `count` backends outside the sandbox each wait on an
  # advisory lock that a further one holds inside an open transaction. They
  # ask for it shared, so that all of them get it once it is released. `fun`
  # is given the holder's pid and the waiters' pids.
  defp while_lock_waiters(count, fun) do
    key = :erlang.unique_integer([:positive])
    test_pid = self()
    holder = connect()
    %{rows: [[holder_pid]]} = Postgrex.query!(holder, "select pg_backend_pid()", [])

    holding =
      Task.async(fn ->
        Postgrex.transaction(holder, fn conn ->
          Postgrex.query!(conn, "select pg_advisory_xact_lock($1)", [key])
          send(test_pid, :locked)
          receive(do: (:release -> :ok))
        end)
      end)

    assert_receive :locked, 5_000

    waiters =
      for _ <- 1..count do
        conn = connect()
        %{rows: [[pid]]} = Postgrex.query!(conn, "select pg_backend_pid()", [])

        task =
          Task.async(fn -> Postgrex.query!(conn, "select pg_advisory_lock_shared($1)", [key]) end)

        {conn, pid, task}
      end

    wait_until(fn ->
      # A transaction keeps the first list of backends it reads.
      Repo.query!("select pg_stat_clear_snapshot()")

      %{rows: [[waiting]]} =
        Repo.query!("""
        select count(*) from pg_stat_activity
        where wait_event_type = 'Lock' and datname = current_database()
        """)

      waiting == count
    end)

    result = fun.(holder_pid, for({_conn, pid, _task} <- waiters, do: pid))

    send(holding.pid, :release)
    Task.await(holding)
    for {conn, _pid, task} <- waiters, do: Task.await(task) && GenServer.stop(conn)
    GenServer.stop(holder)
    result
  end

  # A lock wait is load in pg_ash's report, which a sleep is not.
  defp sample_lock_waiters(count) do
    while_lock_waiters(count, fn _holder, _waiters -> Repo.query!("select ash.take_sample()") end)
  end

  # Samples carry the second they were taken; the only way to have history
  # without waiting for it is to move what was just sampled into the past.
  defp age_samples(seconds) do
    Repo.query!("update ash.sample set sample_ts = sample_ts - $1", [seconds])
  end

  # Where the test router looks it up.
  defp put_vcpus(count) do
    Application.put_env(:pg_ash_dashboard, :test_vcpus, count)
    on_exit(fn -> Application.delete_env(:pg_ash_dashboard, :test_vcpus) end)
  end

  defp wait_until(fun, attempts \\ 50) do
    cond do
      fun.() -> :ok
      attempts == 0 -> flunk("condition never became true")
      true -> Process.sleep(50) && wait_until(fun, attempts - 1)
    end
  end

  test "a developer reads sampled activity on every tab", %{conn: conn} do
    sample_a_sleeping_backend()

    session =
      conn
      |> visit(@dashboard)
      |> refute_has("*", text: "pg_ash schema unreachable")
      # Overview: the wait type the backend sat on and the statement it ran.
      |> assert_has("code", text: "Timeout", exact: true)
      |> assert_has("*", text: "select pg_sleep($1)")
      |> assert_has("th", text: "Backend-seconds")

    session
    |> click_link("Timeline")
    |> assert_has("h6", text: "Timeline")
    |> assert_has("*", text: "Timeout:PgSleep")

    session
    |> click_link("Report")
    |> assert_has("th", text: "Backend-seconds")
    |> assert_has("*", text: "Timeout:PgSleep")

    session
    |> click_link("Internals")
    |> assert_has("h6", text: "Recent periods")
    |> assert_has("code", text: "1mo")
  end

  test "activity without a query id is listed, but there is nothing to open", %{conn: conn} do
    backend = connect()
    Postgrex.query!(backend, "set compute_query_id = off", [])
    sleeper = Task.async(fn -> Postgrex.query!(backend, "select pg_sleep(2)", []) end)

    wait_until(fn ->
      Repo.query!("select pg_stat_clear_snapshot()")

      Repo.query!("""
      select 1 from pg_stat_activity where wait_event = 'PgSleep'
        and query_id is null and datname = current_database()
      """).num_rows > 0
    end)

    Repo.query!("select ash.take_sample()")
    Task.await(sleeper)

    conn
    |> visit(@dashboard)
    |> assert_has("tr", text: "activity without a query id")
    |> refute_has("tr[phx-click]", text: "activity without a query id")
    |> refute_has("tr.table-active")
  end

  test "each tab reads only what it draws", %{conn: conn} do
    session = conn

    assert pg_ash_queries(session, "glossary") == ["ash.status"]
    assert pg_ash_queries(session, "now") == ["ash.status"]

    assert pg_ash_queries(session, "internals") ==
             ["ash.periods", "ash.status", "ash.top"]

    assert pg_ash_queries(session, "query") == ["ash.status"]
    assert "ash.chart" in pg_ash_queries(session, "timeline")
    refute "ash.chart" in pg_ash_queries(session, "overview")
  end

  test "raw samples opened on the timeline are not read on the other tabs", %{conn: conn} do
    timeline = visit(conn, "#{@dashboard}?nav=timeline")

    assert "ash.samples" in readers_during(fn -> click_button(timeline, "Show") end)
    assert readers_during(fn -> click_link(timeline, "Now") end) == ["ash.status"]
  end

  # The pg_ash readers one visit to a tab calls.
  defp pg_ash_queries(session, nav),
    do: readers_during(fn -> visit(session, "#{@dashboard}?nav=#{nav}") end)

  defp readers_during(fun) do
    test_pid = self()
    handler = "pg-ash-readers-#{inspect(test_pid)}"

    :telemetry.attach(
      handler,
      Repo.config()[:telemetry_prefix] ++ [:query],
      fn _event, _measurements, %{query: query}, _config ->
        for [reader] <- Regex.scan(~r/\bash\.\w+/, query), do: send(test_pid, {:reader, reader})
      end,
      nil
    )

    fun.()
    :telemetry.detach(handler)
    received_readers() |> Enum.uniq() |> Enum.sort()
  end

  defp received_readers do
    receive do
      {:reader, reader} -> [reader | received_readers()]
    after
      0 -> []
    end
  end

  test "every class the page uses exists in LiveDashboard's stylesheet or the page's own", %{
    conn: conn
  } do
    # Fills the tables, so that their rows are checked too.
    sample_a_sleeping_backend()

    css =
      Mix.Project.deps_paths()[:phoenix_live_dashboard]
      |> Path.join("dist/css/app.css")
      |> File.read!()

    session = conn

    for nav <- ~w(overview now timeline internals report query glossary) do
      session
      |> visit("#{@dashboard}?nav=#{nav}&range=custom&from=#{unix(-600)}&to=#{unix(60)}")
      |> PhoenixTest.unwrap(fn view ->
        html = Phoenix.LiveViewTest.render(view)
        page = html |> Floki.parse_document!() |> Floki.find("div:has(> .pgash-header)")
        defined = css <> (page |> Floki.find("style") |> Floki.text(style: true))

        missing =
          page
          |> Floki.find("[class]")
          |> Enum.flat_map(&(&1 |> Floki.attribute("class") |> hd() |> String.split()))
          |> Enum.uniq()
          |> Enum.reject(&(defined =~ ~r/\.#{Regex.escape(&1)}(?![\w-])/))

        assert missing == [], "#{nav} uses undefined classes: #{inspect(missing)}"
        assert Floki.find(page, "[style]") == [], "#{nav} has inline styles, which a CSP blocks"
        html
      end)
    end
  end

  defp unix(offset), do: DateTime.utc_now() |> DateTime.add(offset) |> DateTime.to_unix()

  test "comparing with an earlier window shows what grew, and says when there is no baseline", %{
    conn: conn
  } do
    # One lock waiter five minutes ago, three now. Samples cover the whole
    # server, so only this wait event's row is ours to judge.
    sample_lock_waiters(1)
    age_samples(300)
    sample_lock_waiters(3)

    session =
      conn
      |> visit("#{@dashboard}?range=5+minutes")
      |> refute_has("#pgash-compare")
      |> select("Compare with", option: "Previous period")
      |> assert_has("#pgash-compare h6", text: "vs previous period")
      |> assert_has("#pgash-compare tr[data-key='Lock:advisory'] td.pgash-delta-up",
        text: "+0.01"
      )
      |> refute_has("#pgash-compare tr[data-key='Lock:advisory'] td.pgash-delta-down")

    # The Report tab keeps the comparison; it is in the URL.
    session
    |> click_link("Report")
    |> assert_has("#pgash-compare tr[data-key='Lock:advisory'] td.pgash-delta-up")

    session
    |> select("Compare with", option: "Same time last week")
    |> assert_has("#pgash-compare", text: "pg_ash holds no data for the baseline window")
    |> refute_has("#pgash-compare td.pgash-delta-up")

    session
    |> select("Compare with", option: "Nothing")
    |> refute_has("#pgash-compare")
  end

  test "load is drawn against the database's cores once they are configured", %{conn: conn} do
    # One sample stands for a whole minute, so two waiters are two active
    # sessions for that minute.
    Repo.query!("update ash.config set sample_interval = '60 seconds'")
    sample_lock_waiters(2)
    age_samples(120)
    Repo.query!("select ash.rollup_minute()")

    conn
    |> visit(@dashboard)
    |> assert_has("#pgash-load-chart svg rect.pgash-load-total")
    |> refute_has("#pgash-load-chart .pgash-capacity-line")
    |> assert_has("#pgash-load-chart", text: "to draw the capacity line")
    |> assert_has("th", text: "load vs capacity")
    |> assert_has("code", text: "vCPUs not configured")

    put_vcpus(1)

    session =
      conn
      |> visit(@dashboard)
      |> assert_has("#pgash-load-chart svg line.pgash-capacity-line")
      |> assert_has("#pgash-load-chart", text: "capacity: 1 vCPU")
      |> assert_has("#pgash-load-chart svg rect.pgash-load-over", count: 1)
      |> assert_has("#pgash-load-chart", text: "1 of 60 buckets above capacity")

    session
    |> click_link("Timeline")
    |> assert_has("#pgash-load-chart svg line.pgash-capacity-line")

    session
    |> click_link("Report")
    |> assert_has("#pgash-load-by-class tr[data-class='lock'] td", text: "2.00")
    |> assert_has("#pgash-load-by-class tr[data-class='lock'] td", text: "200.0%")

    # A sample counts every database on the server, so only a server far
    # larger than this one is certain to be under capacity.
    put_vcpus(512)

    conn
    |> visit(@dashboard)
    |> assert_has("#pgash-load-chart", text: "capacity: 512 vCPUs")
    |> refute_has("#pgash-load-chart svg rect.pgash-load-over")
    |> assert_has("#pgash-load-chart", text: "0 of 60 buckets above capacity")
  end

  test "the Now tab shows who is blocking whom at this moment", %{conn: conn} do
    while_lock_waiters(2, fn holder, [first, second] ->
      session =
        conn
        |> visit(@dashboard)
        |> click_link("Now")
        |> assert_has("#pgash-blocking", text: "2 blocked")
        # The holder is the root: it waits on nobody and blocks both.
        |> assert_has("#pgash-blocking tr[data-pid='#{holder}'][data-role='blocker']",
          text: "blocks 2"
        )
        |> assert_has("#pgash-blocking tr[data-pid='#{holder}']", text: "idle in transaction")
        |> assert_has("#pgash-blocking tr[data-pid='#{holder}']", text: "pg_advisory_xact_lock")

      for waiter <- [first, second] do
        session
        |> assert_has("#pgash-blocking tr[data-pid='#{waiter}'][data-role='blocked']",
          text: "Lock:advisory"
        )
        |> assert_has("#pgash-blocking tr[data-pid='#{waiter}']", text: "ShareLock")
        |> assert_has("#pgash-longest-running tr[data-pid='#{waiter}']",
          text: "pg_advisory_lock_shared"
        )
      end

      session
      |> refute_has("#pgash-blocking tr[data-pid='#{first}'][data-role='blocker']")
      |> assert_has("#pgash-idle-in-transaction tr[data-pid='#{holder}'] td.pgash-delta-up",
        text: "2"
      )
      |> refute_has("#pgash-longest-running tr[data-pid='#{holder}']")
    end)

    # Released.
    conn
    |> visit("#{@dashboard}?nav=now")
    |> assert_has("#pgash-blocking", text: "Nothing is blocked.")
    |> assert_has("#pgash-blocking", text: "0 blocked")
  end

  test "the query tab breaks one statement down by wait event", %{conn: conn} do
    query_id = sample_a_sleeping_backend()

    conn
    |> visit("#{@dashboard}?nav=query&query_id=#{query_id}")
    |> assert_has("*", text: "select pg_sleep($1)")
    |> assert_has("*", text: "Backend-seconds in window")
    |> assert_has("*", text: "Timeout:PgSleep")
  end

  test "a developer pauses and resumes sampling for every node, from the dashboard", %{conn: conn} do
    enabled? = fn -> Repo.query!("select sampling_enabled from ash.config").rows == [[true]] end

    session =
      conn
      |> visit(@dashboard)
      |> refute_has(".pgash-header", text: "paused")
      |> click_button("Pause")
      |> assert_has(".pgash-header", text: "paused")
      |> assert_has("*", text: "Sampling is paused")

    refute enabled?.()

    session
    |> click_button("Resume")
    |> refute_has(".pgash-header", text: "paused")
    |> assert_has("button", text: "Pause")

    assert enabled?.()
  end

  test "query texts are found when pg_stat_statements is in a schema off the search path", %{
    conn: conn
  } do
    query_id = sample_a_sleeping_backend()
    # Rolled back with the test's transaction.
    Repo.query!(~s(create schema "Monitoring tools"))
    Repo.query!(~s(alter extension pg_stat_statements set schema "Monitoring tools"))

    conn
    |> visit("#{@dashboard}?nav=query&query_id=#{query_id}")
    |> refute_has("*", text: "pg_stat_statements is not installed")
    |> assert_has("*", text: "select pg_sleep($1)")
  end

  test "without pg_ash in the database the page says so instead of failing", %{conn: conn} do
    # Rolled back with the test's transaction.
    Repo.query!("select ash.uninstall('yes')")

    conn
    |> visit(@dashboard)
    |> assert_has("*", text: "pg_ash schema unreachable")
  end
end
