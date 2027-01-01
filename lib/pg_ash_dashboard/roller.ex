defmodule PgAshDashboard.Roller do
  @moduledoc """
  Drives one pg_ash maintenance function (`ash.rollup_minute/1`,
  `ash.rollup_hour/0`, `ash.rollup_cleanup/0`, `ash.rotate/0`) on a fixed
  cadence from the BEAM, removing the need for pg_cron. `PgAshDashboard.Leader` starts
  one roller of each kind, on the one node that samples.

  Errors back off the next run rather than crashing — a flaky DB
  shouldn't restart-loop the supervisor. The first run fires soon after
  start (`:initial_delay`) so freshly-booted nodes don't wait a full
  interval before producing rolled-up data.

  Options:

    * `:repo` (required) — the instance it belongs to.
    * `:name` (atom, required) — what `status/2` finds it by. One per kind.
    * `:conn` (required) — the connection to run on, a pid or a name.
    * `:sql`  (string, required) — the SQL to execute on each tick.
    * `:interval` (integer, required) — milliseconds between runs.
    * `:label` (string, optional) — friendly label for log messages.
    * `:initial_delay` (integer, optional) — milliseconds before the first
      run, 30 seconds by default. pg_ash's maintenance functions skip
      themselves while another holds their lock, so rollers started together
      want different delays.
  """
  use GenServer
  require Logger

  alias PgAshDashboard.{Connection, Workers}

  @initial_delay :timer.seconds(30)
  @backoff_interval :timer.seconds(60)
  # A rollup catching up on hours of samples is slow and must be let finish.
  @timeout :timer.minutes(5)

  defstruct [
    :repo,
    :conn,
    :sql,
    :interval,
    :label,
    :name,
    :timer,
    last_run: nil,
    last_result: nil
  ]

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  def child_spec(opts) do
    %{id: Keyword.fetch!(opts, :name), start: {__MODULE__, :start_link, [opts]}}
  end

  @doc false
  def timeout, do: @timeout

  @doc "The roller's state, or `{:error, reason}` as `PgAshDashboard.Workers.call/3` gives it."
  def status(repo, name), do: Workers.call(repo, name, :status)

  @impl true
  def init(opts) do
    repo = Keyword.fetch!(opts, :repo)
    Workers.register(repo, Keyword.fetch!(opts, :name))

    state = %__MODULE__{
      repo: repo,
      conn: Keyword.fetch!(opts, :conn),
      sql: Keyword.fetch!(opts, :sql),
      interval: Keyword.fetch!(opts, :interval),
      label: Keyword.get(opts, :label, "roller"),
      name: Keyword.fetch!(opts, :name)
    }

    {:ok, schedule(state, Keyword.get(opts, :initial_delay, @initial_delay))}
  end

  @impl true
  def handle_call(:status, _from, state) do
    {:reply,
     %{
       name: state.name,
       label: state.label,
       interval_ms: state.interval,
       last_run: state.last_run,
       last_result: state.last_result
     }, state}
  end

  @impl true
  def handle_info(:tick, state) do
    {next_delay, state} =
      case run(state) do
        {:ok, result} ->
          {state.interval, %{state | last_run: DateTime.utc_now(), last_result: result}}

        {:error, reason} ->
          Logger.warning(
            "PgAshDashboard.Roller[#{state.label}] failed for #{inspect(state.repo)}: #{reason} — backing off"
          )

          {@backoff_interval, state}
      end

    {:noreply, schedule(state, next_delay)}
  end

  defp run(%{conn: conn, sql: sql}) do
    case Connection.query(conn, sql, [], timeout: @timeout) do
      {:ok, %Postgrex.Result{rows: [[result]]}} -> {:ok, result}
      {:ok, _result} -> {:ok, nil}
      {:error, message} -> {:error, message}
    end
  end

  defp schedule(state, delay) do
    if state.timer, do: Process.cancel_timer(state.timer)
    %{state | timer: Process.send_after(self(), :tick, delay)}
  end
end
