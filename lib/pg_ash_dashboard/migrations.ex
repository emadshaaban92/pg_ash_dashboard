defmodule PgAshDashboard.Migrations do
  @moduledoc """
  Installs pg_ash from the SQL this library carries, one upstream release per
  migration:

      defmodule MyApp.Repo.Migrations.InstallPgAsh do
        use Ecto.Migration

        # pg_ash's installer owns its transaction and refuses to run inside one.
        @disable_ddl_transaction true

        def up, do: PgAshDashboard.Migrations.up(repo(), version: "2.0")
        def down, do: PgAshDashboard.Migrations.down(repo(), version: "2.0")
      end

  The version is written in the migration so that it keeps doing the same after
  this library is updated. A library release that carries a newer pg_ash says so
  in its changelog, and a new migration of the same shape with that version
  brings the database up to it. Rolling that one back leaves pg_ash as it is.

  Installing creates a schema. Where the app's role may not, whoever runs the
  database installs the same release by hand and the app has no such migration.
  """

  # Oldest first. A release after the first has the SQL that takes the database
  # from the one before it, so that a new database goes through all of them. The
  # first is upstream's `sql/ash-install-standalone.sql`, copied verbatim from
  # https://github.com/NikolayS/pg_ash.
  @releases [{"2.0", "2.0.sql"}]
  @versions Enum.map(@releases, &elem(&1, 0))

  @steps (for {version, file} <- @releases do
            path = Path.expand("../../priv/pg_ash/#{file}", __DIR__)
            @external_resource path
            {version, File.read!(path)}
          end)

  @doc "The pg_ash releases `up/2` can bring a database to, oldest first."
  def versions, do: @versions

  @doc "The pg_ash release installed in `repo`'s database, or `nil`."
  def installed_version(repo) do
    case query!(repo, "select to_regclass('ash.config') is not null") do
      %{rows: [[true]]} ->
        # Early releases may have no such column.
        %{rows: [[version]]} =
          query!(repo, "select coalesce(to_jsonb(c)->>'version', '1.0') from ash.config c")

        version

      %{rows: [[false]]} ->
        nil
    end
  end

  @doc """
  Brings the database to the pg_ash release in `:version` (required). Does
  nothing where that release or a newer one is there already.
  """
  def up(repo, opts) do
    target = version!(opts)

    case pending(installed_version(repo), target) do
      [] ->
        :ok

      steps ->
        refuse_transaction!(repo)
        Enum.each(steps, &run!(repo, &1))
    end
  end

  @doc """
  Undoes `up/2` with the same `:version` (required). For the first release in
  `versions/0` that removes pg_ash and everything it has recorded. For a later
  one it does nothing: pg_ash has no way back to an earlier release, and undoing
  an upgrade must not cost the history.
  """
  def down(repo, opts) do
    if version!(opts) == hd(@versions) and installed_version(repo) != nil do
      query!(repo, "select ash.uninstall('yes')")
    end

    :ok
  end

  defp version!(opts) do
    version = opts |> Keyword.validate!([:version]) |> Keyword.get(:version)

    if version not in @versions do
      raise ArgumentError,
            "expected :version to be one of #{inspect(@versions)}, got: #{inspect(version)}"
    end

    version
  end

  defp pending(installed, target) do
    if installed && compare(installed, hd(@versions)) == :lt do
      raise "pg_ash #{installed} is installed, which is older than this library can upgrade. " <>
              "Bring it to #{hd(@versions)} with the migrations at " <>
              "https://github.com/NikolayS/pg_ash first."
    end

    for {version, sql} <- @steps,
        compare(version, target) != :gt,
        installed == nil or compare(version, installed) == :gt,
        do: sql
  end

  # Upstream numbers releases as "2.0", which `Version` does not take.
  defp compare(a, b), do: Version.compare(three_part(a), three_part(b))

  defp three_part(version) do
    [number | pre] = String.split(version, "-", parts: 2)
    parts = String.split(number, ".")
    padding = List.duplicate("0", max(3 - length(parts), 0))
    Enum.join([Enum.join(parts ++ padding, ".") | pre], "-")
  end

  # The installer checks for itself, but only sees a transaction that has
  # written something.
  defp refuse_transaction!(repo) do
    if repo.in_transaction?() do
      raise "pg_ash cannot be installed inside a transaction. " <>
              "Set @disable_ddl_transaction true in the migration."
    end
  end

  # The file is many statements, which only the simple protocol accepts.
  defp run!(repo, sql) do
    Ecto.Adapters.SQL.query!(repo, sql, [],
      query_type: :text,
      timeout: :timer.minutes(2),
      log: false
    )
  end

  # Every statement is a literal in this module.
  defp query!(repo, sql), do: Ecto.Adapters.SQL.query!(repo, sql, [], log: false)
end
