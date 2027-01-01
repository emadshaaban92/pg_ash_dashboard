import Config

alias PgAshDashboard.Test

config :pg_ash_dashboard, ecto_repos: [Test.Repo]

config :pg_ash_dashboard, Test.Repo,
  priv: "priv/test_repo",
  username: System.get_env("DATABASE_USER", "admin"),
  password: System.get_env("DATABASE_PASSWORD", "admin"),
  hostname: System.get_env("DATABASE_HOST", "db"),
  port: String.to_integer(System.get_env("DATABASE_PORT", "5432")),
  database: "pg_ash_dashboard_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox

config :pg_ash_dashboard, Test.Endpoint,
  secret_key_base: String.duplicate("pg_ash_dashboard", 4),
  live_view: [signing_salt: "pg_ash_dashboard"],
  render_errors: [formats: [html: Test.ErrorHTML]],
  server: false

config :phoenix, :json_library, JSON
config :phoenix_test, endpoint: Test.Endpoint
config :elixir, :time_zone_database, Tz.TimeZoneDatabase
config :logger, level: :warning
