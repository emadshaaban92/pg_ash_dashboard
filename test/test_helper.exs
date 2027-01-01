{:ok, _} = Application.ensure_all_started([:phoenix_live_dashboard, :ecto_sql, :postgrex, :tz])

{:ok, _} =
  Supervisor.start_link([PgAshDashboard.Test.Repo, PgAshDashboard.Test.Endpoint],
    strategy: :one_for_one
  )

Ecto.Adapters.SQL.Sandbox.mode(PgAshDashboard.Test.Repo, :manual)

# Logs of a passing test are not shown: many cut a connection or kill a worker
# on purpose.
ExUnit.start(capture_log: true, timeout: :timer.minutes(3))
