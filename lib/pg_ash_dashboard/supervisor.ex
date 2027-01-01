defmodule PgAshDashboard.Supervisor do
  @moduledoc """
  The processes `PgAshDashboard` runs for one repo: the activity sampler plus four
  maintenance drivers (minute rollup, hour rollup, rollup cleanup, partition
  rotation).

  Start it on every node. `PgAshDashboard.Leader` lets one of them at a time run the
  workers, chosen by a lock in the database, so the nodes need not be
  clustered. A node costs one connection of its own beside the repo's pool, and
  the leading node a second one for maintenance, so that a slow rollup does not
  hold up a sample.

  Rotation is what bounds raw-sample storage: `ash.rotate()` moves writing to
  the next partition and truncates the oldest, once per rotation period.
  """
  use Supervisor

  alias PgAshDashboard.Connection

  @doc "Takes every option of `PgAshDashboard`, which checks them and fills in the defaults."
  def start_link(opts) do
    Supervisor.start_link(__MODULE__, opts,
      name: PgAshDashboard.process_name(__MODULE__, Keyword.fetch!(opts, :repo))
    )
  end

  @impl true
  def init(opts) do
    repo = Keyword.fetch!(opts, :repo)
    connection = Keyword.fetch!(opts, :connection)

    children = [
      {PgAshDashboard.Workers, repo},
      {PgAshDashboard.Leader,
       repo: repo, connection: connection, children: &workers(&1, repo, opts)}
    ]

    # The workers register with PgAshDashboard.Workers once, so they restart with it.
    Supervisor.init(children, strategy: :rest_for_one)
  end

  defp workers(conn, repo, opts) do
    [
      maintenance_connection(repo, opts),
      {PgAshDashboard.Sampler,
       repo: repo,
       conn: conn,
       interval: Keyword.fetch!(opts, :sampler_interval),
       rotation_period_days: Keyword.fetch!(opts, :rotation_period_days)},
      roller(repo, PgAshDashboard.MinuteRoller, "minute", "select ash.rollup_minute()", opts),
      roller(repo, PgAshDashboard.HourRoller, "hour", "select ash.rollup_hour()", opts),
      roller(repo, PgAshDashboard.CleanupRoller, "cleanup", "select ash.rollup_cleanup()", opts),
      roller(repo, PgAshDashboard.RotateRoller, "rotate", "select ash.rotate()", opts)
    ]
  end

  # The rollers share it and may wait for each other, so none is turned away
  # for waiting too long.
  defp maintenance_connection(repo, opts) do
    connection_opts = [
      connection: Keyword.fetch!(opts, :connection),
      name: maintenance(repo),
      parameters: [application_name: "pg_ash maintenance"],
      queue_target: PgAshDashboard.Roller.timeout(),
      queue_interval: PgAshDashboard.Roller.timeout()
    ]

    %{
      id: :maintenance,
      start: {Connection, :start_link, [repo, connection_opts]},
      type: :supervisor
    }
  end

  defp maintenance(repo),
    do: PgAshDashboard.process_name(PgAshDashboard.MaintenanceConnection, repo)

  # First runs are spread out: a maintenance function that finds another
  # holding its lock skips, and the daily ones would then wait a day.
  @rollers %{
    PgAshDashboard.MinuteRoller => {:rollup_minute_interval, :timer.seconds(30)},
    PgAshDashboard.HourRoller => {:rollup_hour_interval, :timer.seconds(40)},
    PgAshDashboard.CleanupRoller => {:rollup_cleanup_interval, :timer.seconds(50)},
    PgAshDashboard.RotateRoller => {:rotate_interval, :timer.seconds(60)}
  }

  defp roller(repo, name, label, sql, opts) do
    {interval_key, initial_delay} = Map.fetch!(@rollers, name)

    {PgAshDashboard.Roller,
     repo: repo,
     name: name,
     label: label,
     conn: maintenance(repo),
     sql: sql,
     interval: Keyword.fetch!(opts, interval_key),
     initial_delay: initial_delay}
  end
end
