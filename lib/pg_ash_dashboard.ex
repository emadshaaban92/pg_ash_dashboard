defmodule PgAshDashboard do
  @moduledoc """
  Runs [pg_ash](https://github.com/NikolayS/pg_ash) (Active Session History for
  Postgres, unrelated to the Ash framework) from the BEAM, without pg_cron, and
  shows it on a LiveDashboard page. Nothing is read from application config:
  each of the three parts below takes its options where it is used.

  ## Install it in the database

      defmodule MyApp.Repo.Migrations.InstallPgAsh do
        use Ecto.Migration

        @disable_ddl_transaction true

        def up, do: PgAshDashboard.Migrations.up(repo(), version: "2.0")
        def down, do: PgAshDashboard.Migrations.down(repo(), version: "2.0")
      end

  ## Sample

  Add it to the supervision tree of every node, after the repo. One node at a
  time does the work (`PgAshDashboard.Leader`):

      children = [
        MyApp.Repo,
        {PgAshDashboard, repo: MyApp.Repo}
      ]

  Leave it out where pg_cron or another scheduler drives pg_ash; the dashboard
  only needs to read the `ash` schema.

  ## Look at it

      live_dashboard "/dashboard",
        additional_pages: [pg_ash: {PgAshDashboard.Page, repo: MyApp.Repo}]

  ## Several databases

  The repo is what names an instance, so start one per repo, and give each its
  own page:

      {PgAshDashboard, repo: MyApp.Repo},
      {PgAshDashboard, repo: MyApp.ReportingRepo}

      additional_pages: [
        pg_ash: {PgAshDashboard.Page, repo: MyApp.Repo},
        pg_ash_reporting:
          {PgAshDashboard.Page, repo: MyApp.ReportingRepo, title: "pg_ash reporting"}
      ]

  pg_ash samples every database of the server it is installed on, so this is
  for several servers. Two databases of one server need one instance.

  ## Options

    * `:repo` - required. The `Ecto.Repo` of the database pg_ash is installed
      in. Its connection options are used, not its pool (`PgAshDashboard.Connection`).
    * `:connection` - Postgrex options for the workers' own connections, on top
      of the repo's. Only needed where the repo goes through PgBouncer in
      transaction mode: give the database's own `:hostname` and `:port` here,
      because `PgAshDashboard.Leader` holds a session lock.
    * `:sampler_interval` - milliseconds, 1 to 60 whole seconds, 1 second by
      default. pg_ash weighs every sample by the cadence it has on record, so
      the sampler records this one before its first sample; pg_ash refuses a
      change while it holds history.
    * `:rollup_minute_interval`, `:rollup_hour_interval` and
      `:rollup_cleanup_interval` - milliseconds between runs: a minute, an
      hour and a day by default.
    * `:rotate_interval` - how often `ash.rotate()` is called, an hour by
      default. A call is a no-op until 90% of pg_ash's rotation period has
      passed, so this is how late a rotation can be, not how often one happens.
    * `:rotation_period_days` - how long one raw-sample partition is written
      before the oldest is truncated. `nil`, the default, leaves what pg_ash
      has (1 day). With pg_ash's default of three partitions, raw samples are
      kept for one to two times this long.
  """

  @defaults [
    connection: [],
    sampler_interval: :timer.seconds(1),
    rollup_minute_interval: :timer.minutes(1),
    rollup_hour_interval: :timer.hours(1),
    rollup_cleanup_interval: :timer.hours(24),
    rotate_interval: :timer.hours(1),
    rotation_period_days: nil
  ]

  @intervals [
    :rollup_minute_interval,
    :rollup_hour_interval,
    :rollup_cleanup_interval,
    :rotate_interval
  ]

  def child_spec(opts) do
    %{id: {__MODULE__, opts[:repo]}, start: {__MODULE__, :start_link, [opts]}, type: :supervisor}
  end

  @doc "Starts the workers. See the module documentation for the options; a wrong one raises."
  def start_link(opts), do: opts |> validate!() |> PgAshDashboard.Supervisor.start_link()

  @doc """
  Stops sampling until `resume/1`. The pause is kept in the database
  (`sampling_enabled` in `ash.config`), so it holds for every node, and through
  restarts. The repo's role has to be allowed to write that table.
  """
  def pause(repo), do: set_sampling(repo, false)

  @doc "Ends a `pause/1`."
  def resume(repo), do: set_sampling(repo, true)

  defp set_sampling(repo, enabled?) do
    sql = "update ash.config set sampling_enabled = $1 where singleton"

    case Ecto.Adapters.SQL.query(repo, sql, [enabled?], log: false) do
      {:ok, %{num_rows: 1}} -> :ok
      {:ok, _result} -> {:error, "ash.config has no row to update"}
      {:error, error} -> {:error, Exception.message(error)}
    end
  end

  @doc """
  What this node does for `repo`: `:leading`, `:standby` (another node leads),
  `:disconnected` (no database), `:not_running` when no `PgAshDashboard` was started for
  it here, or `:unknown` when it does not answer in time.
  """
  defdelegate role(repo), to: PgAshDashboard.Leader

  # Each of an instance's processes is named after its module and the repo. Repos
  # are modules of the app's, never input, so the atoms are few.
  @doc false
  def process_name(module, repo), do: Module.concat(module, repo)

  defp validate!(opts) do
    opts = Keyword.validate!(opts, [:repo | @defaults])

    check!(opts, :repo, "an Ecto.Repo module", &(is_atom(&1) and &1 != nil))
    check!(opts, :connection, "a keyword list of Postgrex options", &Keyword.keyword?/1)

    check!(
      opts,
      :sampler_interval,
      "1 to 60 whole seconds, in milliseconds",
      &(&1 in 1_000..60_000//1_000)
    )

    check!(opts, :rotation_period_days, "nil or a number of whole days", fn days ->
      is_nil(days) or positive_integer?(days)
    end)

    for key <- @intervals, do: check!(opts, key, "milliseconds", &positive_integer?/1)

    opts
  end

  defp check!(opts, key, expected, valid?) do
    if not valid?.(opts[key]) do
      raise ArgumentError,
            "PgAshDashboard expects #{inspect(key)} to be #{expected}, got: #{inspect(opts[key])}"
    end
  end

  defp positive_integer?(value), do: is_integer(value) and value > 0
end
