defmodule PgAshDashboard.Connection do
  @moduledoc """
  The workers' own connections to the database, apart from the repo's pool:
  a pool the app has used up must not stop sampling, because that is when the
  samples matter most.

  The options are the repo's (`c:Ecto.Repo.config/0`) with
  `PgAshDashboard`'s `:connection` on top. Queries bypass the repo, so they do
  not appear in its telemetry, its logs or a test's sandbox.
  """

  # Options of the repo or its pool that mean nothing to a single connection.
  @repo_only [
    :name,
    :pool,
    :pool_size,
    :pool_count,
    :log,
    :timeout,
    :telemetry_prefix,
    :otp_app,
    :migration_lock,
    :priv
  ]

  # Postgres frees a session's locks when it notices that the client is gone.
  # Without these a node that lost its network could hold leadership for the
  # server's default, two hours on most systems.
  # The last one, in milliseconds, covers a client lost while a reply is on its
  # way to it, when keepalives are not sent.
  @keepalives [
    tcp_keepalives_idle: "10",
    tcp_keepalives_interval: "5",
    tcp_keepalives_count: "3",
    tcp_user_timeout: "25000"
  ]

  @doc """
  Starts one connection, linked to the caller. `:connection` and `:parameters`
  (Postgres settings for the session) go on top of the repo's options; any
  other option is passed to `Postgrex.start_link/1`.
  """
  def start_link(repo, opts) do
    {overrides, opts} = Keyword.pop(opts, :connection, [])
    {parameters, opts} = Keyword.pop(opts, :parameters, [])
    base = repo.config() |> Keyword.drop(@repo_only) |> Keyword.merge(overrides)

    parameters =
      @keepalives
      |> Keyword.merge(Keyword.new(base[:parameters] || []))
      |> Keyword.merge(parameters)

    base
    |> Keyword.merge(pool_size: 1, backoff_max: :timer.seconds(5), parameters: parameters)
    |> Keyword.merge(opts)
    |> Postgrex.start_link()
  end

  @doc "Runs `sql`, giving an error as its message."
  # Every statement is a literal in this library.
  def query(conn, sql, params, opts) do
    case Postgrex.query(conn, sql, params, opts) do
      {:ok, result} -> {:ok, result}
      {:error, error} -> {:error, Exception.message(error)}
    end
  end
end
