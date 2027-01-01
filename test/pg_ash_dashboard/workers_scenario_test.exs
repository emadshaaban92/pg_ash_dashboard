defmodule PgAshDashboard.WorkersScenarioTest do
  @moduledoc """
  pg_ash's workers against a real database: which node samples, who takes over,
  and what keeps going when the database or the app's pool is in trouble.

  Each test has a database of its own, because the workers use real connections
  that the sandbox does not cover. Sync because the workers are found by name.
  """
  use PgAshDashboard.Test.FeatureCase, async: false

  import ExUnit.CaptureLog

  alias PgAshDashboard.{Leader, Roller, Sampler, Workers}
  alias PgAshDashboard.Test.Scratch
  alias PgAshDashboard.Test.Scratch.Repo

  @dashboard "/dashboard/pg_ash"

  setup_all do
    template = Scratch.create_template()
    on_exit(fn -> Scratch.drop(template) end)
    %{template: template}
  end

  setup %{template: template} do
    db = Scratch.create(template)
    on_exit(fn -> Scratch.drop(db[:database]) end)
    start_supervised!({Repo, pool_size: 2})
    %{db: db}
  end

  defp start_workers(opts \\ []),
    do: start_supervised!({PgAshDashboard, Keyword.merge([repo: Repo], opts)})

  # The dashboard's page is for the app's repo, so these workers go by that
  # name, on the scratch database.
  defp start_dashboard_workers(db),
    do: start_workers(repo: PgAshDashboard.Test.Repo, connection: db)

  defp connect(db), do: start_supervised!({Postgrex, db}, id: make_ref())

  # pg_ash writes nothing for a second in which no backend is active.
  defp keep_a_backend_active(db) do
    conn = connect(db)

    start_supervised!(
      {Task, fn -> Postgrex.query(conn, "select pg_sleep(60)", [], timeout: 70_000) end},
      id: make_ref()
    )
  end

  defp scalar(conn, sql) do
    %{rows: [[value]]} = Postgrex.query!(conn, sql, [])
    value
  end

  # Rows, and the seconds they cover, for the scratch database alone.
  defp samples(conn) do
    %{rows: [[rows, seconds]]} =
      Postgrex.query!(
        conn,
        """
        select count(*), count(distinct sample_ts) from ash.sample
        where datid = (select oid from pg_database where datname = current_database())
        """,
        []
      )

    {rows, seconds}
  end

  defp wait_until(fun, attempts \\ 150) do
    cond do
      fun.() -> :ok
      attempts == 0 -> flunk("condition never became true")
      true -> Process.sleep(100) && wait_until(fun, attempts - 1)
    end
  end

  defp await_new_samples(conn, count) do
    {before, _} = samples(conn)
    wait_until(fn -> elem(samples(conn), 0) >= before + count end)
  end

  test "of two nodes that are not clustered one samples, and the other takes over when it goes",
       %{conn: conn, db: db} do
    probe = connect(db)
    keep_a_backend_active(db)

    first = Scratch.start_node(db)
    on_exit(fn -> catch_exit(:peer.stop(first)) end)
    wait_until(fn -> :peer.call(first, PgAshDashboard, :role, [Repo]) == :leading end)

    start_dashboard_workers(db)
    wait_until(fn -> PgAshDashboard.role(PgAshDashboard.Test.Repo) == :standby end)
    assert Node.list() == []

    await_new_samples(probe, 3)
    {rows, seconds} = samples(probe)
    assert rows == seconds
    assert Sampler.status(PgAshDashboard.Test.Repo) == {:error, :not_found}

    conn
    |> visit("#{@dashboard}?nav=internals")
    |> assert_has(".pgash-header", text: "running on another node")
    |> assert_has("td", text: "running on another node", count: 4)

    :peer.stop(first)
    wait_until(fn -> PgAshDashboard.role(PgAshDashboard.Test.Repo) == :leading end)
    await_new_samples(probe, 2)
    {rows, seconds} = samples(probe)
    assert rows == seconds
  end

  test "sampling goes on while the app has used up its own pool", %{db: db} do
    probe = connect(db)
    start_workers()
    wait_until(fn -> PgAshDashboard.role(Repo) == :leading end)

    for n <- 1..2 do
      start_supervised!({Task, fn -> Repo.query("select pg_sleep(30)", [], timeout: 40_000) end},
        id: n
      )
    end

    wait_until(fn ->
      scalar(probe, """
      select count(*) from pg_stat_activity
      where wait_event = 'PgSleep' and datname = current_database()
      """) == 2
    end)

    assert {:error, %DBConnection.ConnectionError{}} = Repo.query("select 1")
    await_new_samples(probe, 3)
  end

  test "a node whose connection is cut leads again on a new one", %{db: db} do
    probe = connect(db)
    keep_a_backend_active(db)
    start_workers()
    wait_until(fn -> PgAshDashboard.role(Repo) == :leading end)
    await_new_samples(probe, 1)
    sampler = Workers.whereis(Repo, Sampler)

    log =
      capture_log(fn ->
        scalar(probe, """
        select pg_terminate_backend(pid) from pg_stat_activity
        where application_name = 'pg_ash sampler' and datname = current_database()
        """)

        wait_until(fn -> Workers.whereis(Repo, Sampler) not in [nil, sampler] end)
      end)

    assert log =~
             "PgAshDashboard.Leader lost its connection and stopped sampling PgAshDashboard.Test.Scratch.Repo"

    await_new_samples(probe, 2)
    {rows, seconds} = samples(probe)
    assert rows == seconds
  end

  test "workers that keep crashing give the lock up, and are tried again", %{db: db} do
    probe = connect(db)
    start_workers()
    wait_until(fn -> PgAshDashboard.role(Repo) == :leading end)

    # A connection that drops and returns before the leader looks makes it take
    # the lock twice in one session.
    send(Leader.name(Repo), {:connected, self()})
    wait_until(fn -> PgAshDashboard.role(Repo) == :leading end)

    capture_log(fn ->
      # More crashes in a row than their supervisor puts up with.
      for _ <- 1..4 do
        wait_until(fn -> Workers.whereis(Repo, Sampler) end)
        pid = Workers.whereis(Repo, Sampler)
        Process.exit(pid, :kill)
        wait_until(fn -> Workers.whereis(Repo, Sampler) != pid end)
      end

      wait_until(fn -> PgAshDashboard.role(Repo) == :standby end)
      assert scalar(probe, "select count(*) from pg_locks
        where locktype = 'advisory' and database =
          (select oid from pg_database where datname = current_database())") == 0

      wait_until(fn -> PgAshDashboard.role(Repo) == :leading end)
    end)
  end

  test "the workers can still be found after the process that lists them crashes" do
    start_workers()
    wait_until(fn -> match?(%{}, Sampler.status(Repo)) end)

    capture_log(fn ->
      lister = Process.whereis(Workers.scope(Repo))
      Process.exit(lister, :kill)
      wait_until(fn -> Process.whereis(Workers.scope(Repo)) not in [nil, lister] end)
      wait_until(fn -> match?(%{}, Sampler.status(Repo)) end)
    end)
  end

  test "the dashboard opens while a sample is stuck in the database",
       %{conn: conn, db: db} do
    blocker = connect(db)
    start_dashboard_workers(db)
    wait_until(fn -> match?(%{}, Sampler.status(PgAshDashboard.Test.Repo)) end)

    Postgrex.transaction(blocker, fn tx ->
      Postgrex.query!(tx, "lock table ash.config in access exclusive mode", [])
      wait_until(fn -> Sampler.status(PgAshDashboard.Test.Repo) == {:error, :unresponsive} end)

      conn
      |> visit(@dashboard)
      |> assert_has(".pgash-header", text: "busy in the database, not answering")
    end)
  end

  test "a pause outlives the workers", %{db: db} do
    probe = connect(db)
    keep_a_backend_active(db)
    start_workers()
    await_new_samples(probe, 1)

    assert PgAshDashboard.pause(Repo) == :ok
    # Answers once the sample in progress is done.
    Sampler.status(Repo)
    before = samples(probe)

    stop_supervised!({PgAshDashboard, Repo})
    start_workers()
    wait_until(fn -> PgAshDashboard.role(Repo) == :leading end)
    # Two of its samples are due in this time.
    Process.sleep(2_500)
    assert samples(probe) == before
    # They would turn the page's health yellow for good.
    assert scalar(probe, "select skipped_samples from ash.config") == 0

    assert PgAshDashboard.resume(Repo) == :ok
    await_new_samples(probe, 1)
  end

  test "the rotate worker rotates a due partition and the Internals tab shows it",
       %{conn: conn, db: db} do
    probe = connect(db)
    start_dashboard_workers(db)
    wait_until(fn -> PgAshDashboard.role(PgAshDashboard.Test.Repo) == :leading end)

    roller = Workers.whereis(PgAshDashboard.Test.Repo, PgAshDashboard.RotateRoller)
    slot = scalar(probe, "select current_slot from ash.config")

    # Not due yet: pg_ash was installed moments ago.
    send(roller, :tick)

    assert Roller.status(PgAshDashboard.Test.Repo, PgAshDashboard.RotateRoller).last_result =~
             "skipped: rotated too recently"

    assert scalar(probe, "select current_slot from ash.config") == slot

    # The only way to make a rotation due without waiting a day.
    Postgrex.query!(probe, "update ash.config set rotated_at = now() - interval '2 days'", [])

    send(roller, :tick)

    assert Roller.status(PgAshDashboard.Test.Repo, PgAshDashboard.RotateRoller).last_result =~
             "rotated: slot"

    refute scalar(probe, "select current_slot from ash.config") == slot

    conn
    |> visit("#{@dashboard}?nav=internals")
    |> assert_has("td", text: "rotated: slot")
  end

  test "every worker runs at its configured cadence and records it in pg_ash", %{db: db} do
    probe = connect(db)

    start_workers(
      sampler_interval: :timer.seconds(5),
      rotate_interval: :timer.minutes(7),
      rotation_period_days: 2
    )

    wait_until(fn -> PgAshDashboard.role(Repo) == :leading end)

    assert Roller.status(Repo, PgAshDashboard.RotateRoller).interval_ms == :timer.minutes(7)
    assert Roller.status(Repo, PgAshDashboard.MinuteRoller).interval_ms == :timer.minutes(1)
    assert Roller.status(Repo, PgAshDashboard.HourRoller).interval_ms == :timer.hours(1)
    assert Roller.status(Repo, PgAshDashboard.CleanupRoller).interval_ms == :timer.hours(24)

    # The first sample is preceded by telling pg_ash the cadence and period.
    send(Workers.whereis(Repo, Sampler), :sample)
    assert Sampler.status(Repo).interval_ms == 5_000
    assert scalar(probe, "select sample_interval::text from ash.config") == "00:00:05"
    assert scalar(probe, "select rotation_period::text from ash.config") == "2 days"
  end

  test "sampling stays off the repo's query telemetry", %{db: db} do
    test_pid = self()
    probe = connect(db)
    keep_a_backend_active(db)

    :telemetry.attach(
      "pg-ash-scenario",
      Repo.config()[:telemetry_prefix] ++ [:query],
      fn _event, _measurements, %{query: query}, _config -> send(test_pid, {:query, query}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach("pg-ash-scenario") end)

    start_workers()
    await_new_samples(probe, 1)
    Repo.query!("select 1")

    assert_received {:query, "select 1"}
    refute_received {:query, _sampling}
  end

  test "one app samples two databases, each with workers of its own",
       %{conn: conn, template: template, db: db} do
    other_db = Scratch.create(template)
    on_exit(fn -> Scratch.drop(other_db[:database]) end)
    # `Repo` stays on the first.
    Scratch.use_connection(db)
    probes = [connect(db), connect(other_db)]
    for database <- [db, other_db], do: keep_a_backend_active(database)

    start_workers()

    start_workers(
      repo: PgAshDashboard.Test.Repo,
      connection: other_db,
      sampler_interval: :timer.seconds(2)
    )

    for repo <- [Repo, PgAshDashboard.Test.Repo],
        do: wait_until(fn -> PgAshDashboard.role(repo) == :leading end)

    for probe <- probes, do: await_new_samples(probe, 2)

    # The page shows the workers of its own repo.
    conn
    |> visit(@dashboard)
    |> assert_has(".pgash-header", text: "every 2000 ms")
  end

  test "an option pg_ash cannot use is refused at start" do
    for {opts, message} <- [
          {[repo: Repo, sampler_interval: 500], ":sampler_interval to be 1 to 60 whole seconds"},
          {[repo: Repo, rotate_interval: 0], ":rotate_interval to be milliseconds"},
          {[repo: Repo, rotation_period_days: 0.5], ":rotation_period_days to be nil or"},
          {[], ":repo to be an Ecto.Repo"},
          {[repo: Repo, sample_interval: 1_000], "unknown keys [:sample_interval]"}
        ] do
      assert_raise ArgumentError, ~r/#{Regex.escape(message)}/, fn ->
        PgAshDashboard.start_link(opts)
      end
    end
  end
end
