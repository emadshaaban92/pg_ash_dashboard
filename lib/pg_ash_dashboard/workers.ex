defmodule PgAshDashboard.Workers do
  @moduledoc """
  Finds and calls the workers wherever they run. They run on the leading node
  only (`PgAshDashboard.Leader`); a node connected to it over Erlang distribution
  reaches them too, and any other node is told they are not there.

  Workers are found by their repo and their module or name.
  """

  @doc false
  def child_spec(repo), do: %{id: __MODULE__, start: {:pg, :start_link, [scope(repo)]}}

  @doc "The name of the process that lists `repo`'s workers."
  def scope(repo), do: PgAshDashboard.process_name(__MODULE__, repo)

  @doc "Makes the calling process findable as `name`. It is forgotten when it exits."
  def register(repo, name), do: :pg.join(scope(repo), name, self())

  def whereis(repo, name), do: repo |> scope() |> :pg.get_members(name) |> List.first()

  @doc "The worker's answer, or why there is none. A worker that is busy in the database is `:unresponsive`."
  def call(repo, name, message) do
    case whereis(repo, name) do
      nil -> {:error, :not_found}
      pid -> GenServer.call(pid, message, 1_000)
    end
  catch
    :exit, _ -> {:error, :unresponsive}
  end
end
