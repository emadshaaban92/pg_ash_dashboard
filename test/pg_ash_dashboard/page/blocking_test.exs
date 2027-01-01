defmodule PgAshDashboard.Page.BlockingTest do
  use ExUnit.Case, async: true

  alias PgAshDashboard.Page.Blocking

  defp session(pid, blocked_by \\ []), do: %{"pid" => pid, "blocked_by" => blocked_by}

  defp rows(sessions) do
    for row <- Blocking.tree(sessions),
        do: {row.session["pid"], row.depth, row.blocking, row.also_blocked_by}
  end

  test "a chain lists each session under the one it waits on" do
    assert rows([session(1), session(2, [1]), session(3, [2])]) ==
             [{1, 0, 1, []}, {2, 1, 1, []}, {3, 2, 0, []}]
  end

  test "a session waiting on two is counted for both and listed under the first" do
    assert rows([session(1), session(2), session(3, [1, 2])]) ==
             [{1, 0, 1, []}, {3, 1, 0, [2]}, {2, 0, 1, []}]
  end

  test "sessions waiting on each other are shown, with whoever queues behind them" do
    assert rows([session(3, [1]), session(1, [2]), session(2, [1])]) ==
             [{1, 0, 2, [2]}, {3, 1, 0, []}, {2, 1, 1, []}]
  end

  test "a blocker reported twice, once per parallel worker, is one blocker" do
    assert rows([session(1), session(2, [1, 1])]) == [{1, 0, 1, []}, {2, 1, 0, []}]
  end

  test "a blocker that is not in the list is still a root" do
    assert [%{session: %{"pid" => 9, "unseen?" => true}, blocking: 1}, %{depth: 1}] =
             Blocking.tree([session(1, [9])])
  end

  test "nothing blocked is an empty tree" do
    assert Blocking.tree([session(1), session(2)]) == []
  end
end
