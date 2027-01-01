defmodule PgAshDashboard.Page.FormatTest do
  use ExUnit.Case, async: true

  import PgAshDashboard.Page.Format, only: [format_custom_window: 3]

  test "a window within one day names the day once" do
    assert format_custom_window(~U[2026-12-01 10:00:00Z], ~U[2026-12-01 12:00:00Z], "Etc/UTC") ==
             "2026-12-01 10:00 → 12:00 Etc/UTC"
  end

  test "a window over several days names both" do
    assert format_custom_window(~U[2026-12-01 10:00:00Z], ~U[2026-12-05 12:00:00Z], "Etc/UTC") ==
             "2026-12-01 10:00 → 2026-12-05 12:00 Etc/UTC"
  end

  test "the day is the one in the timezone shown" do
    assert format_custom_window(
             ~U[2026-12-01 21:00:00Z],
             ~U[2026-12-01 23:00:00Z],
             "Africa/Cairo"
           ) ==
             "2026-12-01 23:00 → 2026-12-02 01:00 Africa/Cairo"
  end
end
