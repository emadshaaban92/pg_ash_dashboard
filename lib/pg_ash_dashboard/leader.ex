defmodule PgAshDashboard.Leader do
  @moduledoc """
  Decides which node runs the workers. Every node keeps one connection and asks
  Postgres for the same session advisory lock on it; the node that holds the
  lock runs the sampler and the rollers, and the others ask again every few
  seconds.

  The lock lives and dies with the connection, so leadership needs no Erlang
  cluster: a leader that stops, crashes or loses the database gives the lock
  up, and another node takes over. The sampler works on this same connection,
  so a node that can no longer sample is a node that no longer leads.

  Advisory locks belong to one database, so nodes sampling through different
  databases do not see each other. A session lock also needs a direct
  connection: through PgBouncer in transaction mode it is not kept. Point
  `PgAshDashboard`'s `:connection` past the bouncer.
  """

  use GenServer
  require Logger

  alias PgAshDashboard.Connection

  # An arbitrary number ("pg_ash" in ASCII). pg_ash's own locks use the
  # two-integer form, which never collides with this one.
  @lock_key 0x70675F617368
  @retry_interval :timer.seconds(3)
  @query_timeout :timer.seconds(5)
  # pg_ash counts a sample that Postgres cancels as missed. This has to fire
  # before the sampler's own timeout, which drops the connection.
  @statement_timeout "5000"

  defstruct [:repo, :conn, :children, :workers, :retry, connected?: false]

  @doc """
  Options: `:repo`, `:connection` (see `PgAshDashboard`) and `:children`, a
  function that is given the leader's connection and returns the child specs to
  run while leading.
  """
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: opts |> Keyword.fetch!(:repo) |> name())
  end

  @doc "The name of the leader process for `repo` on this node."
  def name(repo), do: PgAshDashboard.process_name(__MODULE__, repo)

  @doc "See `PgAshDashboard.role/1`."
  def role(repo) do
    GenServer.call(name(repo), :role, 1_000)
  catch
    :exit, {:noproc, _} -> :not_running
    :exit, _ -> :unknown
  end

  @doc false
  def child_spec(opts) do
    # Stopping has to outlast the workers it stops.
    %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}, shutdown: :timer.seconds(15)}
  end

  @impl true
  def init(opts) do
    Process.flag(:trap_exit, true)
    repo = Keyword.fetch!(opts, :repo)

    {:ok, conn} =
      Connection.start_link(repo,
        connection: Keyword.get(opts, :connection, []),
        connection_listeners: [self()],
        parameters: [application_name: "pg_ash sampler", statement_timeout: @statement_timeout]
      )

    {:ok, %__MODULE__{repo: repo, conn: conn, children: Keyword.fetch!(opts, :children)}}
  end

  @impl true
  def handle_call(:role, _from, state), do: {:reply, current_role(state), state}

  defp current_role(%{workers: pid}) when is_pid(pid), do: :leading
  defp current_role(%{connected?: true}), do: :standby
  defp current_role(_state), do: :disconnected

  # A new session never holds the lock, whatever the previous one held.
  @impl true
  def handle_info({:connected, _pid}, state) do
    {:noreply, campaign(%{stop_workers(state) | connected?: true})}
  end

  def handle_info({:disconnected, _pid}, state) do
    if state.workers do
      Logger.warning(
        "PgAshDashboard.Leader lost its connection and stopped sampling #{inspect(state.repo)}"
      )
    end

    {:noreply, %{stop_workers(state) | connected?: false}}
  end

  def handle_info(:campaign, %{connected?: true, workers: nil} = state),
    do: {:noreply, campaign(state)}

  def handle_info(:campaign, state), do: {:noreply, state}

  # The workers gave up. Let another node try before this one does.
  def handle_info({:EXIT, pid, reason}, %{workers: pid} = state) do
    Logger.error(
      "PgAshDashboard.Leader's workers for #{inspect(state.repo)} stopped: #{inspect(reason)}"
    )

    {:noreply, state |> Map.put(:workers, nil) |> release() |> retry()}
  end

  def handle_info({:EXIT, pid, reason}, %{conn: pid} = state), do: {:stop, reason, state}
  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, state), do: stop_workers(state)

  defp campaign(state) do
    case Connection.query(state.conn, "select pg_try_advisory_lock($1)", [@lock_key],
           timeout: @query_timeout
         ) do
      {:ok, %{rows: [[true]]}} -> lead(state)
      {:ok, _held_elsewhere} -> retry(state)
      {:error, _message} -> retry(state)
    end
  end

  defp lead(state) do
    case Supervisor.start_link(state.children.(state.conn), strategy: :one_for_one) do
      {:ok, workers} ->
        Logger.info("PgAshDashboard.Leader is sampling #{inspect(state.repo)} from #{node()}")
        %{state | workers: workers}

      {:error, reason} ->
        Logger.error(
          "PgAshDashboard.Leader could not start its workers for #{inspect(state.repo)}: #{inspect(reason)}"
        )

        state |> release() |> retry()
    end
  end

  # All of them, because a session that took the lock twice has to give it back
  # twice. It holds no other.
  defp release(state) do
    Connection.query(state.conn, "select pg_advisory_unlock_all()", [], timeout: @query_timeout)

    state
  end

  defp retry(state) do
    if state.retry, do: Process.cancel_timer(state.retry)
    %{state | retry: Process.send_after(self(), :campaign, @retry_interval)}
  end

  defp stop_workers(%{workers: nil} = state), do: state

  defp stop_workers(%{workers: workers} = state) do
    # Unlinked first, so that the exit is not taken for a crash.
    Process.unlink(workers)

    try do
      Supervisor.stop(workers, :shutdown)
    catch
      :exit, _already_gone -> :ok
    end

    %{state | workers: nil}
  end
end
