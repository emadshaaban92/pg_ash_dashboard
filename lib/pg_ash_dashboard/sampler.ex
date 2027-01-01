defmodule PgAshDashboard.Sampler do
  @moduledoc """
  Drives pg_ash's `ash.take_sample()` on a fixed interval from the BEAM,
  removing the need for pg_cron. `PgAshDashboard.Leader` starts it on the one node that
  samples, on the connection that holds the leader's lock.

  pg_ash weighs every sample by the cadence it has on record, so before the
  first sample the sampler records its interval in `ash.config` (and the
  rotation period, when one is configured). pg_ash refuses a cadence change
  while it holds history; the sampler then logs the refusal and takes no
  samples, because samples at an unrecorded cadence would be weighed wrongly.

  A failed sample is logged and the next one is taken on time: a gap in the
  history is worst exactly when the database is struggling. Only the first of a
  run of failures is logged.

  While sampling is paused (`PgAshDashboard.pause/1`) `ash.take_sample()` is not called:
  it would do nothing but count the sample as skipped, which reads as a fault.
  """

  use GenServer
  require Logger

  alias PgAshDashboard.{Connection, Workers}

  @sync_retry_interval :timer.seconds(10)
  @timeout :timer.seconds(10)
  @take_sample "select case when sampling_enabled then ash.take_sample() end from ash.config"

  defstruct [
    :repo,
    :conn,
    :interval,
    :rotation_period_days,
    :timer,
    synced?: false,
    failing?: false
  ]

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @doc "The sampler's state, or `{:error, reason}` as `PgAshDashboard.Workers.call/3` gives it."
  def status(repo), do: Workers.call(repo, __MODULE__, :status)

  @impl true
  def init(opts) do
    repo = Keyword.fetch!(opts, :repo)
    interval = Keyword.fetch!(opts, :interval)
    Workers.register(repo, __MODULE__)

    state = %__MODULE__{
      repo: repo,
      conn: Keyword.fetch!(opts, :conn),
      interval: interval,
      rotation_period_days: Keyword.get(opts, :rotation_period_days),
      timer: schedule(interval)
    }

    {:ok, state}
  end

  @impl true
  def handle_info(:sample, %{synced?: false} = state) do
    case sync_config(state) do
      :ok ->
        handle_info(:sample, %{state | synced?: true})

      {:error, message} ->
        Logger.error("PgAshDashboard.Sampler is not sampling #{inspect(state.repo)}: #{message}")
        {:noreply, %{state | timer: schedule(@sync_retry_interval)}}
    end
  end

  def handle_info(:sample, state) do
    failing? =
      case query(state.conn, @take_sample, []) do
        {:ok, _result} ->
          if state.failing?,
            do: Logger.info("PgAshDashboard.Sampler is sampling #{inspect(state.repo)} again")

          false

        {:error, message} ->
          if not state.failing?,
            do:
              Logger.warning(
                "PgAshDashboard.Sampler failed to sample #{inspect(state.repo)}: #{message}"
              )

          true
      end

    {:noreply, %{state | failing?: failing?, timer: schedule(state.interval)}}
  end

  @impl true
  def handle_call(:status, _from, state) do
    info = %{
      interval_ms: state.interval,
      node: node()
    }

    {:reply, info, state}
  end

  defp sync_config(state) do
    with :ok <- sync_rotation_period(state) do
      sync_sample_interval(state)
    end
  end

  defp sync_sample_interval(%{conn: conn, interval: interval}) do
    sql = """
    update ash.config
    set sample_interval = make_interval(secs => $1::int)
    where singleton and sample_interval <> make_interval(secs => $1::int)
    """

    with {:ok, _result} <- query(conn, sql, [div(interval, 1_000)]), do: :ok
  end

  defp sync_rotation_period(%{rotation_period_days: nil}), do: :ok

  defp sync_rotation_period(%{conn: conn, rotation_period_days: days})
       when is_integer(days) and days >= 1 do
    sql = """
    update ash.config
    set rotation_period = make_interval(days => $1::int)
    where singleton and rotation_period <> make_interval(days => $1::int)
    """

    with {:ok, _result} <- query(conn, sql, [days]), do: :ok
  end

  defp query(conn, sql, params), do: Connection.query(conn, sql, params, timeout: @timeout)

  defp schedule(interval), do: Process.send_after(self(), :sample, interval)
end
