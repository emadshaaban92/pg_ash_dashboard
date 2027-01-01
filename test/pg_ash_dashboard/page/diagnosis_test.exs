defmodule PgAshDashboard.Page.DiagnosisTest do
  use ExUnit.Case, async: true

  alias PgAshDashboard.Page.Diagnosis

  defp title(top_wait), do: Diagnosis.interpret(top_wait, %{cpu_pct: nil, wait_pct: nil}).title

  test "the headline names the wait and the split, without the wait's own share" do
    assert %{level: :red, headline: headline} =
             Diagnosis.interpret("Lock:transactionid (62.5%)", %{cpu_pct: 20, wait_pct: 80.0})

    assert headline == "Top wait: Lock:transactionid · 20.0% CPU / 80.0% Wait"
  end

  test "an event with advice of its own is not given its family's" do
    assert title("IO:DataFileRead (50%)") =~ "cache miss"
    assert title("IO:BufFileWrite (50%)") == "Disk-bound"
    assert title("LWLock:LockManager (50%)") == "Lock-manager contention"
    assert title("LWLock:WALWrite (50%)") == "Internal Postgres contention"
  end

  test "an event nobody wrote advice for still says something" do
    assert title("Extension:Something (50%)") == "Wait event present"
  end

  test "no activity has no interpretation" do
    assert Diagnosis.interpret(nil, %{cpu_pct: nil, wait_pct: nil}) == nil
  end
end
