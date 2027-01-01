defmodule PgAshDashboard.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/emadshaaban92/pg_ash_dashboard"

  def project do
    [
      app: :pg_ash_dashboard,
      version: @version,
      elixir: "~> 1.19",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),
      name: "PgAshDashboard",
      description:
        "A Phoenix LiveDashboard page for pg_ash, Active Session History for Postgres, " <>
          "with a sampler that needs no pg_cron",
      package: package(),
      docs: docs(),
      source_url: @source_url
    ]
  end

  def application do
    [
      extra_applications: [:logger]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp aliases do
    [test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"]]
  end

  defp deps do
    [
      {:ecto_sql, "~> 3.11"},
      {:postgrex, "~> 0.17"},
      # `mix phx.new` still writes 0.8. CI runs the tests on both.
      {:phoenix_live_dashboard, "~> 0.8.7 or ~> 0.9.0"},
      {:phoenix_live_view, "~> 1.0"},

      # The app the tests open the page in, and a timezone database for it.
      {:phoenix_test, "~> 0.7", only: :test, runtime: false},
      {:lazy_html, ">= 0.0.0", only: :test},
      {:floki, "~> 0.38", only: :test},
      {:tz, "~> 0.28", only: :test},

      # Tooling.
      {:ex_doc, "~> 0.40", only: :dev, runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false}
    ]
  end

  defp package do
    [
      # MIT is this library's. The SQL in priv/pg_ash is pg_ash's own.
      licenses: ["MIT", "Apache-2.0"],
      links: %{
        "GitHub" => @source_url,
        "pg_ash" => "https://github.com/NikolayS/pg_ash"
      },
      files: [
        "lib",
        "priv/pg_ash",
        ".formatter.exs",
        "mix.exs",
        "README.md",
        "CHANGELOG.md",
        "LICENSE"
      ]
    ]
  end

  defp docs do
    [
      main: "readme",
      extras: ["README.md", "CHANGELOG.md", "LICENSE"],
      # What an app uses comes first and ungrouped; the rest explains how it works.
      groups_for_modules: [
        "Internals of the page": ~r/^PgAshDashboard\.Page\./,
        "Internals of the sampler":
          ~r/^PgAshDashboard\.(Connection|Leader|Reports|Roller|Sampler|Supervisor|Workers)$/
      ]
    ]
  end
end
