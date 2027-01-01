defmodule PgAshDashboard.Test.Repo.Migrations.InstallPgAsh do
  use Ecto.Migration

  @disable_ddl_transaction true

  def up do
    execute("create extension if not exists pg_stat_statements")
    PgAshDashboard.Migrations.up(repo(), version: "2.0")
  end

  def down, do: PgAshDashboard.Migrations.down(repo(), version: "2.0")
end
