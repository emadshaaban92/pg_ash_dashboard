defmodule PgAshDashboard.MigrationsTest do
  @moduledoc """
  Sync because the installer commits, so each test has a database of its own,
  and `PgAshDashboard.Test.Scratch.Repo` is on one at a time.
  """
  use ExUnit.Case, async: false

  alias PgAshDashboard.Migrations
  alias PgAshDashboard.Test.Scratch
  alias PgAshDashboard.Test.Scratch.Repo

  setup do
    name = Scratch.create_empty()
    on_exit(fn -> Scratch.drop(name) end)
    start_supervised!({Repo, pool_size: 1})
    :ok
  end

  test "installs the version asked for, once, and removes it" do
    assert Migrations.installed_version(Repo) == nil
    assert Migrations.up(Repo, version: "2.0") == :ok
    assert Migrations.installed_version(Repo) == "2.0"

    # A second run would put back a function that is gone.
    Repo.query!("drop function ash.periods")
    assert Migrations.up(Repo, version: "2.0") == :ok
    assert Repo.query!("select 1 from pg_proc where proname = 'periods'").num_rows == 0

    assert Migrations.down(Repo, version: "2.0") == :ok
    assert Migrations.installed_version(Repo) == nil
    assert Migrations.down(Repo, version: "2.0") == :ok
  end

  test "leaves a newer pg_ash alone and refuses one too old to upgrade" do
    Migrations.up(Repo, version: "2.0")

    Repo.query!("update ash.config set version = '2.1'")
    assert Migrations.up(Repo, version: "2.0") == :ok
    assert Migrations.installed_version(Repo) == "2.1"

    Repo.query!("update ash.config set version = '1.5'")

    assert_raise RuntimeError, ~r/pg_ash 1.5 is installed/, fn ->
      Migrations.up(Repo, version: "2.0")
    end
  end

  test "a release without a version on record counts as the first one" do
    Migrations.up(Repo, version: "2.0")
    Repo.query!("alter table ash.config drop column version")
    assert Migrations.installed_version(Repo) == "1.0"
  end

  test "a migration that forgot to turn its transaction off is told so" do
    assert_raise RuntimeError, ~r/@disable_ddl_transaction true/, fn ->
      Repo.transaction(fn -> Migrations.up(Repo, version: "2.0") end)
    end
  end

  test "the version has to be given, and known" do
    for opts <- [[], [version: "9.9"], [version: 2]] do
      assert_raise ArgumentError, ~r/one of \["2.0"\]/, fn -> Migrations.up(Repo, opts) end
      assert_raise ArgumentError, ~r/one of \["2.0"\]/, fn -> Migrations.down(Repo, opts) end
    end
  end
end
