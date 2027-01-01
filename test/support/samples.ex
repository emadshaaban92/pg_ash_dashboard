defmodule PgAshDashboard.Test.Samples do
  @moduledoc "Something for pg_ash's readers to read, sampled inside the test's own transaction."

  alias PgAshDashboard.Test.Repo

  @doc "A connection outside the sandbox."
  def connect do
    {:ok, conn} =
      Repo.config()
      |> Keyword.take([:hostname, :port, :username, :password, :database])
      |> Postgrex.start_link()

    conn
  end

  @doc "Samples a backend that sits in `pg_sleep`. Returns the statement's `query_id`."
  def sample_a_sleeping_backend do
    conn = connect()
    %{rows: [[pid]]} = Postgrex.query!(conn, "select pg_backend_pid()", [])

    # pg_stat_statements only learns a statement's text when it finishes.
    Postgrex.query!(conn, "select pg_sleep($1)", [0.0])
    sleeper = Task.async(fn -> Postgrex.query(conn, "select pg_sleep($1)", [10.0]) end)
    query_id = await_sleep(pid)

    wait_out_the_minute()
    %{rows: [[backends]]} = Repo.query!("select ash.take_sample()")
    true = backends >= 1

    Repo.query!("select pg_cancel_backend($1)", [pid])
    {:error, %Postgrex.Error{postgres: %{code: :query_canceled}}} = Task.await(sleeper)
    GenServer.stop(conn)
    query_id
  end

  # pg_ash rounds a sample's time to the second, so one taken in the last half
  # second of a minute falls just after a window that ends with that minute.
  defp wait_out_the_minute do
    if DateTime.utc_now().second == 59, do: Process.sleep(1_000)
  end

  defp await_sleep(pid, attempts \\ 100) do
    Repo.query!("select pg_stat_clear_snapshot()")

    sql = "select query_id from pg_stat_activity where pid = $1 and wait_event = 'PgSleep'"

    case Repo.query!(sql, [pid]) do
      %{rows: [[query_id]]} -> query_id
      _ when attempts > 0 -> Process.sleep(20) && await_sleep(pid, attempts - 1)
    end
  end
end
