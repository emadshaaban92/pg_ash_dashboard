defmodule PgAshDashboard.Test.FeatureCase do
  @moduledoc """
  For tests that open the page. They are all sync: pg_ash is one shared thing
  per database, and the page's process shares the test's connection.
  """
  use ExUnit.CaseTemplate

  alias Ecto.Adapters.SQL.Sandbox

  using do
    quote do
      import PhoenixTest
    end
  end

  setup do
    owner = Sandbox.start_owner!(PgAshDashboard.Test.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    %{conn: Phoenix.ConnTest.build_conn()}
  end
end
