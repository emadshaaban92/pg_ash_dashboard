defmodule PgAshDashboard.Test.Scratch do
  @moduledoc """
  Databases of their own for tests of pg_ash's workers. The workers use real
  connections that no sandbox rolls back, and they compete for one lock per
  database.
  """

  defmodule Repo do
    @moduledoc "An ordinary repo, without the sandbox, on the current scratch database."
    use Ecto.Repo, otp_app: :pg_ash_dashboard, adapter: Ecto.Adapters.Postgres

    @impl true
    def init(_type, config) do
      {:ok, Keyword.merge(config, Application.fetch_env!(:pg_ash_dashboard, :test_scratch))}
    end
  end

  @doc "Creates a database with pg_ash installed, for `create/1` to copy."
  def create_template do
    name = create_empty()
    {:ok, repo} = Repo.start_link(pool_size: 1)
    PgAshDashboard.Migrations.up(Repo, version: "2.0")
    Supervisor.stop(repo)
    name
  end

  @doc "Creates a database without pg_ash and points `Repo` at it. Returns its name."
  def create_empty do
    name = "pg_ash_template_#{System.unique_integer([:positive])}_#{System.pid()}"
    admin("create database #{name}")
    use_database(name)
    name
  end

  @doc "Creates a scratch database and points `Repo` at it. Returns its connection options."
  def create(template) do
    name = "pg_ash_scratch_#{System.unique_integer([:positive])}_#{System.pid()}"
    admin("create database #{name} template #{template}")
    use_database(name)
  end

  def drop(name), do: admin("drop database if exists #{name} with (force)")

  def use_database(name) do
    opts =
      PgAshDashboard.Test.Repo.config()
      |> Keyword.take([:hostname, :port, :username, :password])
      |> Keyword.put(:database, name)

    use_connection(opts)
    opts
  end

  def use_connection(opts), do: Application.put_env(:pg_ash_dashboard, :test_scratch, opts)

  @doc """
  Starts another node that is not connected to this one, running the workers on
  the same scratch database. Returns the peer, for `:peer.call/4` and
  `:peer.stop/1`.
  """
  def start_node(connection_opts, worker_opts \\ []) do
    {:ok, peer, _node} =
      :peer.start(%{connection: :standard_io, args: [~c"-pa" | :code.get_path()]})

    for app <- [:elixir, :logger, :ecto_sql, :postgrex] do
      {:ok, _} = :peer.call(peer, Application, :ensure_all_started, [app])
    end

    :ok = :peer.call(peer, Logger, :configure, [[level: :none]])
    :ok = :peer.call(peer, __MODULE__, :use_connection, [connection_opts])
    :ok = :peer.call(peer, __MODULE__, :start_workers, [worker_opts])
    peer
  end

  @doc false
  def start_workers(opts) do
    {:ok, pid} = PgAshDashboard.start_link([repo: Repo] ++ opts)
    # The caller is a process of `:peer`'s that ends with this call.
    Process.unlink(pid)
    :ok
  end

  defp admin(sql) do
    {:ok, conn} =
      PgAshDashboard.Test.Repo.config()
      |> Keyword.take([:hostname, :port, :username, :password])
      |> Keyword.put(:database, "postgres")
      |> Postgrex.start_link()

    Postgrex.query!(conn, sql, [])
    GenServer.stop(conn)
  end
end
