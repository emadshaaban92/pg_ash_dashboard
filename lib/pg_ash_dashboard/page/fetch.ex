defmodule PgAshDashboard.Page.Fetch do
  @moduledoc """
  Reads for the page. A reader that fails is logged and leaves its panel empty,
  so that one slow or missing function does not take the page down.
  """

  require Logger

  @doc "What `fun` returns, or `[]` when it fails."
  def fetch(fun), do: fun |> safe([]) |> elem(0)

  @doc "`{result, nil}`, or `{fallback, message}` when `fun` fails."
  def safe(fun, fallback) do
    {fun.(), nil}
  rescue
    e ->
      Logger.warning("PgAshDashboard.Page fetch failed: #{Exception.message(e)}")
      {fallback, Exception.message(e)}
  end
end
