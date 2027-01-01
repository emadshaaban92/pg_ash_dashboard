defmodule PgAshDashboard.Page.Blocking do
  @moduledoc """
  Shapes `PgAshDashboard.Reports.sessions/1` rows for the Now tab: who is blocking
  whom, who sits idle in a transaction, and what has been running longest.
  """

  @longest_running 20

  @doc """
  The blocking forest as a flat list, each session followed by the sessions
  it blocks, with a `:depth` for indentation. Roots are the sessions that
  block others while waiting on nobody; sessions that wait on each other have
  no such root, so one of them stands in. A session waiting on several is
  listed under the first and carries the rest in `:also_blocked_by`.
  `:blocking` counts every session that waits on this one, listed under it or
  not.
  """
  def tree(sessions) do
    # Postgres repeats a blocker that holds the lock through parallel workers.
    sessions = Enum.map(sessions, &Map.update!(&1, "blocked_by", fn pids -> Enum.uniq(pids) end))
    by_pid = Map.new(sessions, &{&1["pid"], &1})
    waiters = Enum.filter(sessions, &(&1["blocked_by"] != []))
    children = Enum.group_by(waiters, &hd(&1["blocked_by"]))
    blocking = blocking_counts(sessions)

    roots =
      waiters
      |> Enum.flat_map(& &1["blocked_by"])
      |> Enum.uniq()
      |> Enum.reject(&(Map.fetch!(by_pid_or_unseen(by_pid, &1), "blocked_by") != []))
      |> Enum.sort()

    # The starts that a tree already covers add nothing.
    starts = roots ++ Enum.map(waiters, &cycle_start(&1["pid"], by_pid, MapSet.new()))

    {rows, _seen} =
      Enum.flat_map_reduce(starts, MapSet.new(), fn pid, seen ->
        descend(by_pid_or_unseen(by_pid, pid), 0, {children, blocking}, seen)
      end)

    rows
  end

  # Follows a waiter to the session at the top of its chain, or, where the chain
  # runs in a circle, to the first session it meets twice.
  defp cycle_start(pid, by_pid, seen) do
    case by_pid_or_unseen(by_pid, pid)["blocked_by"] do
      [next | _] ->
        if MapSet.member?(seen, pid),
          do: pid,
          else: cycle_start(next, by_pid, MapSet.put(seen, pid))

      [] ->
        pid
    end
  end

  defp blocking_counts(sessions),
    do: sessions |> Enum.flat_map(&Enum.uniq(&1["blocked_by"])) |> Enum.frequencies()

  # A blocker this role may not see, or a prepared transaction (pid 0).
  defp by_pid_or_unseen(by_pid, pid) do
    Map.get(by_pid, pid, %{"pid" => pid, "blocked_by" => [], "unseen?" => true})
  end

  defp descend(session, depth, {children, blocking} = links, seen) do
    pid = session["pid"]

    if MapSet.member?(seen, pid) do
      {[], seen}
    else
      blocked = Map.get(children, pid, [])

      row = %{
        session: session,
        depth: depth,
        blocking: Map.get(blocking, pid, 0),
        also_blocked_by:
          if(depth == 0, do: session["blocked_by"], else: tl(session["blocked_by"]))
      }

      {rows, seen} =
        Enum.flat_map_reduce(
          blocked,
          MapSet.put(seen, pid),
          &descend(&1, depth + 1, links, &2)
        )

      {[row | rows], seen}
    end
  end

  @doc "Sessions idle in a transaction, oldest transaction first, with how many sessions each blocks."
  def idle_in_transaction(sessions) do
    blocking = blocking_counts(sessions)

    sessions
    |> Enum.filter(&String.starts_with?(&1["state"] || "", "idle in transaction"))
    |> Enum.map(&Map.put(&1, "blocking", Map.get(blocking, &1["pid"], 0)))
    |> Enum.sort_by(&(&1["xact_seconds"] || 0), :desc)
  end

  @doc "Active sessions, longest-running statement first."
  def longest_running(sessions) do
    sessions
    |> Enum.filter(&(&1["state"] == "active"))
    |> Enum.sort_by(&(&1["query_seconds"] || 0), :desc)
    |> Enum.take(@longest_running)
  end
end
