defmodule PgAshDashboard.Page.Diagnosis do
  @moduledoc """
  Translates the raw "top wait + CPU/Wait split" numbers into a
  developer-facing interpretation: what's going on, and where to
  look next. Pure data — components render the result.

  Each event family gets one entry with a `level` (green / yellow /
  red), a one-line `title`, a `cause` paragraph (plain English),
  and an `investigate` paragraph (actionable next steps).

  Severity levels are advisory:
    - :green — typical / healthy signature
    - :yellow — worth watching, may or may not be a problem
    - :red — probably a real problem, dig in
  """

  @doc """
  Given the activity summary string for the top wait (e.g.
  `"Client:ClientRead (35.0%)"`) and the cpu_wait split map, returns
  an interpretation map for rendering.

  Returns nil when there's no data to interpret.
  """
  def interpret(summary, cpu_wait)

  def interpret(nil, _), do: nil

  def interpret(top_wait_1, cpu_wait) when is_binary(top_wait_1) do
    event = event_name(top_wait_1)
    base = interpret_event(event)

    %{
      level: base.level,
      title: base.title,
      cause: base.cause,
      investigate: base.investigate,
      headline: headline(event, cpu_wait)
    }
  end

  def interpret(_, _), do: nil

  # ── Per-event interpretations ───────────────────────────────────────

  defp interpret_event("Client:ClientRead") do
    %{
      level: :green,
      title: "Mostly idle, waiting on the client",
      cause:
        "Backends are sitting between queries — the connection is open but the DB has nothing to do. " <>
          "In small doses this means low DB load, which is good.",
      investigate:
        "If the percentage stays high alongside high IdleTx, you have idle-in-transaction connections " <>
          "holding locks. Hunt down places in the app that BEGIN a transaction and don't COMMIT promptly."
    }
  end

  defp interpret_event("CPU*") do
    %{
      level: :green,
      title: "DB is computing",
      cause:
        "Backends are using CPU — running, planning, sorting, scanning. The DB is doing actual work.",
      investigate:
        "Look at the Top queries panel for the heaviest queries. If a slow query dominates, check it for " <>
          "a missing index, a sequential scan that should be an index scan, or an N+1 pattern on the app side."
    }
  end

  defp interpret_event("IdleTx") do
    %{
      level: :red,
      title: "Idle-in-transaction connections",
      cause:
        "Backends have an open transaction but aren't running anything. They're holding every lock they took, " <>
          "blocking VACUUM, and burning a connection slot.",
      investigate:
        "This almost always means the app forgot to COMMIT/ROLLBACK somewhere. Likely culprits: " <>
          "Repo.transaction/2 with a long external call inside (HTTP, file IO), or a connection " <>
          "checked out but not properly returned. Match by query_text where possible."
    }
  end

  defp interpret_event("Lock:" <> _) do
    %{
      level: :red,
      title: "Row-lock contention",
      cause:
        "Backends are queued behind locks held by other transactions. Concurrent transactions are modifying " <>
          "the same rows, and the latecomers wait.",
      investigate:
        "Click the top blocked query and look at Candidate blockers — the queries running while it was waiting " <>
          "are likely lock holders. Look for hot rows being updated by many transactions, or long-running " <>
          "transactions that hold locks."
    }
  end

  defp interpret_event("LWLock:LockManager") do
    %{
      level: :yellow,
      title: "Lock-manager contention",
      cause:
        "The shared lock manager itself is hot. Usually means the workload is acquiring lots of locks fast " <>
          "(e.g. updating many rows or hitting a hot index).",
      investigate:
        "Look at the Top queries panel for high-volume UPDATE / INSERT statements. Often resolved by " <>
          "batching updates or reducing the breadth of touched rows per transaction."
    }
  end

  defp interpret_event("LWLock:" <> _) do
    %{
      level: :yellow,
      title: "Internal Postgres contention",
      cause:
        "A Postgres-internal synchronization primitive is hot. Usually means high concurrency on a shared " <>
          "resource (buffer pool, WAL writer, statistics).",
      investigate:
        "Less actionable from the app side — usually a sign of high concurrency. Worth investigating " <>
          "if sustained: too many concurrent updates to a hot table or a hot index."
    }
  end

  defp interpret_event("IO:DataFileRead") do
    %{
      level: :yellow,
      title: "Reading from disk (cache miss)",
      cause:
        "Backends are pulling data pages off disk because they aren't in shared_buffers. Either the working " <>
          "set is bigger than shared_buffers, or a sequential scan is touching a huge table.",
      investigate:
        "Top queries with high IO:DataFileRead are scanning more than they should. Add or use better " <>
          "indexes; reduce SELECT * over large tables; consider raising shared_buffers if the working set genuinely is big."
    }
  end

  defp interpret_event("IO:WalSync") do
    %{
      level: :yellow,
      title: "WAL sync bottleneck",
      cause:
        "Backends are blocked on fsync at COMMIT — every commit waits for WAL to hit the disk. Either you're " <>
          "committing very frequently or the disk's fsync is slow.",
      investigate:
        "Batch writes if possible (one transaction per N inserts instead of one per insert). Consider " <>
          "synchronous_commit=off for non-critical workloads. Faster disks help."
    }
  end

  defp interpret_event("IO:WalWrite") do
    %{
      level: :yellow,
      title: "WAL write throughput",
      cause:
        "Backends are blocked writing WAL records. The write path can't keep up with how fast you're modifying data.",
      investigate:
        "Same playbook as WalSync — batch writes, faster disk, tune wal_writer settings if you know what you're doing."
    }
  end

  defp interpret_event("IO:" <> _) do
    %{
      level: :yellow,
      title: "Disk-bound",
      cause: "Backends are blocked on disk IO (read or write).",
      investigate:
        "Look at top queries — heavy readers or writers will surface there. Possibly slow disks, possibly " <>
          "queries that need optimization."
    }
  end

  defp interpret_event("IPC:CheckpointDone") do
    %{
      level: :yellow,
      title: "Waiting for a checkpoint",
      cause:
        "A checkpoint is flushing dirty buffers and backends are queued behind it. Often correlates with a " <>
          "burst of writes that filled the WAL.",
      investigate:
        "Tune checkpoint_timeout / max_wal_size so checkpoints happen on a steadier cadence rather than " <>
          "in bursts. Look at the Activity over time panel for write spikes."
    }
  end

  defp interpret_event("IPC:" <> _) do
    %{
      level: :yellow,
      title: "Inter-process coordination",
      cause:
        "Backends are coordinating with another Postgres process — replication, parallel workers, or " <>
          "internal message passing.",
      investigate:
        "Less commonly app-actionable. If sustained, check replication health and parallel_workers settings."
    }
  end

  defp interpret_event("Activity:" <> _) do
    %{
      level: :green,
      title: "Background workers parked",
      cause:
        "Postgres background workers (autovacuum launcher, walwriter, etc.) sitting in their main loop. " <>
          "This is the equivalent of \"idle\" for them.",
      investigate: "Usually safe to ignore — these are normal at low load."
    }
  end

  defp interpret_event("Timeout:" <> _) do
    %{
      level: :yellow,
      title: "Backend in a timeout",
      cause:
        "A backend is intentionally paused — usually pg_sleep or a statement_timeout firing.",
      investigate:
        "Look for stray pg_sleep calls in code or migrations. If statement_timeout is firing, those queries " <>
          "are hitting their limits."
    }
  end

  defp interpret_event("BufferPin") do
    %{
      level: :yellow,
      title: "Buffer-pin contention",
      cause:
        "Rare wait — a backend is waiting to acquire an exclusive buffer pin. Usually only during VACUUM " <>
          "or CREATE INDEX CONCURRENTLY.",
      investigate:
        "Investigate scheduled maintenance (VACUUM, REINDEX) overlapping with normal traffic."
    }
  end

  defp interpret_event(_other) do
    %{
      level: :yellow,
      title: "Wait event present",
      cause: "This wait event is dominating the window.",
      investigate: "Click the event in the Top waits table to read its Postgres docs description."
    }
  end

  # ── Helpers ────────────────────────────────────────────────────────

  # "Client:ClientRead (35.0%)" without the share.
  defp event_name(top_wait), do: String.replace(top_wait, ~r/\s*\([\d.]+%\)\s*$/, "")

  defp headline(event, %{cpu_pct: cpu, wait_pct: wait})
       when is_number(cpu) and is_number(wait) do
    "Top wait: #{event} · #{format_pct(cpu)} CPU / #{format_pct(wait)} Wait"
  end

  defp headline(event, _), do: "Top wait: #{event}"

  defp format_pct(n), do: :erlang.float_to_binary(n / 1, decimals: 1) <> "%"
end
