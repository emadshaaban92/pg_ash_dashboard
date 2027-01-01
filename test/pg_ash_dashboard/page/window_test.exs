defmodule PgAshDashboard.Page.WindowTest do
  use ExUnit.Case, async: true

  alias PgAshDashboard.Page.Window

  defp cairo(from, to), do: Window.parse_custom(from, to, "Africa/Cairo")

  test "picked times are read in the page's timezone" do
    # Seconds are left out by some browsers.
    assert cairo("2026-01-05T10:00", "2026-01-05T12:30:15") ==
             {:ok, {~U[2026-01-05 08:00:00Z], ~U[2026-01-05 10:30:15Z]}}
  end

  test "the hour that autumn repeats is taken whole" do
    # Clocks in Cairo went from 24:00 back to 23:00 on Thursday 29 October 2026.
    assert cairo("2026-10-29T23:00:00", "2026-10-29T23:30:00") ==
             {:ok, {~U[2026-10-29 20:00:00Z], ~U[2026-10-29 21:30:00Z]}}
  end

  test "a time that spring skips is the moment the clocks change" do
    # They went from 00:00 to 01:00 on Friday 24 April 2026.
    assert cairo("2026-04-24T00:30:00", "2026-04-24T02:00:00") ==
             {:ok, {~U[2026-04-23 22:00:00Z], ~U[2026-04-23 23:00:00Z]}}
  end

  test "what cannot be a window says why" do
    assert {:error, "Could not parse" <> _} = cairo("yesterday", "2026-01-05T12:00")
    assert {:error, "Both From and To" <> _} = cairo(nil, "2026-01-05T12:00")
    assert {:error, "From must be earlier" <> _} = cairo("2026-01-05T12:00", "2026-01-05T12:00")
  end

  test "a custom window survives the URL" do
    window = {~U[2026-01-05 08:00:00Z], ~U[2026-01-05 10:30:15Z]}
    params = Map.new(Window.to_params(window), fn {key, value} -> {to_string(key), value} end)
    assert Window.from_params(params) == {:custom, elem(window, 0), elem(window, 1), nil}
  end

  test "baselines are as long as the window" do
    window = {~U[2026-01-05 08:00:00Z], ~U[2026-01-05 10:00:00Z]}

    assert Window.baseline("previous", window) ==
             {~U[2026-01-05 06:00:00Z], ~U[2026-01-05 08:00:00Z]}

    assert Window.baseline("day", window) == {~U[2026-01-04 08:00:00Z], ~U[2026-01-04 10:00:00Z]}
    assert Window.baseline("week", window) == {~U[2025-12-29 08:00:00Z], ~U[2025-12-29 10:00:00Z]}
  end
end
