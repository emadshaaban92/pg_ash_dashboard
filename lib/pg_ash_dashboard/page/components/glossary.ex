defmodule PgAshDashboard.Page.Components.Glossary do
  @moduledoc """
  Static "what am I looking at?" panel. Explains the dashboard's mental
  model in plain English so a developer landing here for the first time
  can read top-down.
  """
  use Phoenix.Component

  def panel(assigns) do
    ~H"""
    <div class="card mb-3">
      <div class="card-body">
        <h5 class="card-title">What is this?</h5>
        <p>
          A live view of <code>pg_stat_activity</code>
          history. The heavy lifting is done by <a
            href="https://github.com/NikolayS/pg_ash"
            target="_blank"
            rel="noopener noreferrer"
          >
            pg_ash
          </a>, a Postgres extension by
          <a
            href="https://github.com/NikolayS"
            target="_blank"
            rel="noopener noreferrer"
          >
            Nikolay Samokhvalov
          </a>
          that takes a snapshot of every active backend on a fixed interval (1 Hz by default), compresses each snapshot, and stores the result. This dashboard is just the viewer.
        </p>
        <p class="mb-0">
          Rough mental model: <strong>sampling</strong>
          (one process snapshots active sessions every second), <strong>rolling up</strong>
          (three workers aggregate raw samples into per-minute and per-hour rollups), and
          <strong>reading</strong> (the panels here run pg_ash's reader functions).
        </p>
      </div>
    </div>

    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">Core concepts</h6>
        <dl class="row mb-0">
          <dt class="col-sm-3">Sample tick</dt>
          <dd class="col-sm-9">
            One snapshot of <code>pg_stat_activity</code>. At 1 Hz that's one tick per second. Each tick records, for each
            <em>active</em> backend, what wait event it's on (or "on CPU" if not waiting).
          </dd>

          <dt class="col-sm-3">Active backend</dt>
          <dd class="col-sm-9">
            A connection currently doing something — executing a query, waiting on a lock or IO, or sitting idle inside an open transaction. Fully-idle connections aren't counted.
          </dd>

          <dt class="col-sm-3">Bucket</dt>
          <dd class="col-sm-9">
            Many ticks aggregated for charting. The <em>Timeline</em>
            panel auto-picks the bucket size from the chosen window — a 5-minute window uses 5-second buckets, a 24-hour window uses 15-minute buckets.
          </dd>

          <dt class="col-sm-3">AAS</dt>
          <dd class="col-sm-9">
            <em>Average Active Sessions.</em>
            Total active samples ÷ window seconds. The headline number from Oracle ASH and our equivalent: "during this window the DB had on average
            <em>N</em> concurrent things going on."
          </dd>

          <dt class="col-sm-3">CPU vs Wait</dt>
          <dd class="col-sm-9">
            Of all active samples, how many were running on CPU (no wait event) vs waiting on something. A quick read on whether the DB is CPU-bound or wait-bound at a glance.
          </dd>

          <dt class="col-sm-3">query_id</dt>
          <dd class="col-sm-9">
            A normalized identifier for a SQL statement, from <code>pg_stat_statements</code>. Lets you track the same logical query across all its calls regardless of parameter values.
          </dd>

          <dt class="col-sm-3">Synthetic events</dt>
          <dd class="col-sm-9">
            pg_ash adds two events Postgres doesn't have natively:
            <ul class="mb-0">
              <li>
                <code>CPU*</code>
                — backend is active but isn't waiting on anything. It's <em>using</em> CPU.
              </li>
              <li>
                <code>IdleTx</code>
                — backend is <code>idle in transaction</code>. The connection has an open transaction but isn't running anything; it's still holding any locks it took.
              </li>
            </ul>
          </dd>
        </dl>
      </div>
    </div>

    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">Wait event categories</h6>
        <p class="text-muted small">
          Postgres groups wait events by type. The prefix before the colon (<code>Lock:transactionid</code>) is the category. Hover over a type in the Top-by-type table for this same explanation; click an individual event name anywhere to open the Postgres docs table for that category.
        </p>
        <dl class="row mb-0">
          <dt class="col-sm-3"><code>Lock</code></dt>
          <dd class="col-sm-9">
            Heavyweight locks — row, table, transaction-id. Sustained activity here means transactions are blocking each other. The query running inside
            <code>BEGIN ... COMMIT</code>
            on row X has to wait for whatever transaction holds the row's lock.
          </dd>

          <dt class="col-sm-3"><code>LWLock</code></dt>
          <dd class="col-sm-9">
            Lightweight locks — Postgres-internal synchronization (buffer pool, WAL, lock manager, statistics). Usually fast. Sustained activity points to a hot internal resource.
          </dd>

          <dt class="col-sm-3"><code>IO</code></dt>
          <dd class="col-sm-9">
            Disk reads or writes. High activity = disk-bound: slow disk, cold cache, or very large scans.
          </dd>

          <dt class="col-sm-3"><code>Client</code></dt>
          <dd class="col-sm-9">
            Waiting on the client — receiving the next query (<code>ClientRead</code>) or sending results. Frequently the dominant wait for chatty apps and idle-in-transaction connections.
          </dd>

          <dt class="col-sm-3"><code>IPC</code></dt>
          <dd class="col-sm-9">
            Inter-process communication — checkpoints, replication, parallel-worker coordination, message-queue waits.
          </dd>

          <dt class="col-sm-3"><code>Activity</code></dt>
          <dd class="col-sm-9">
            Backend is parked in its main loop (autovacuum launcher, walwriter, etc.). Mostly noise; usually safe to ignore.
          </dd>

          <dt class="col-sm-3"><code>Timeout / BufferPin / Extension</code></dt>
          <dd class="col-sm-9">
            Timeouts (<code>pg_sleep</code>, statement timeout), buffer-pin contention (rare — VACUUM / CREATE INDEX CONCURRENTLY), and waits emitted by extensions.
          </dd>
        </dl>
      </div>
    </div>

    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">A few "Active" gotchas</h6>
        <p class="text-muted small mb-2">
          The word "active" appears in a few places with subtly different meanings.
        </p>
        <ul class="mb-0">
          <li>
            <strong>Timeline chart, "Active" column</strong>
            — average <em>active backends per tick</em>, across the bucket. A 2.7 means "this 1-minute bucket averaged 2.7 backends doing something at any given moment."
          </li>
          <li>
            <strong>Drill-down panels, "Backends" column</strong>
            — count of backends running this exact <code>(wait_event, query_id)</code>
            combo at <em>that</em> sample tick. Two rows from the same tick can have different values.
          </li>
          <li>
            <strong>Activity card, "AAS"</strong>
            — average active sessions across the whole window. Same idea as the Timeline's Active column, just one number for the whole period.
          </li>
        </ul>
      </div>
    </div>
    """
  end
end
