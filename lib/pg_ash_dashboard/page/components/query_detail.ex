defmodule PgAshDashboard.Page.Components.QueryDetail do
  @moduledoc """
  Per-query detail tab. Composes everything pg_ash knows about a single
  `query_id` over the active window: identity, headline metrics, wait
  breakdown (reused from Top queries' inline drill), per-bucket activity
  scoped to this query, per-database split, and a sample list.

  The data is built in `PgAshDashboard.Page.QueryDetail.load/3` from
  `query_waits[_at]` (exact wait counts), `query_stats_by_id` (cumulative
  pg_stat_statements counters), and a bounded sweep of `samples[_at]`
  filtered to this `query_id` (per-bucket / per-database / sample list).
  When the samples sweep hits its cap, the timeline / per-db sections
  surface a banner — the wait breakdown stays exact regardless.
  """
  use Phoenix.Component

  import PgAshDashboard.Page.Format,
    only: [
      fmt_secs: 1,
      fmt_dec: 1,
      fmt_int: 1,
      fmt_pct_value: 1,
      format_full_time: 2,
      format_sample_time: 2,
      window_caption: 1
    ]

  alias PgAshDashboard.Page.Components.{QueryDrill, Shared, WaitEvents}

  attr :range_label, :string, required: true
  attr :detail, :any, required: true
  attr :selected_wait, :any, required: true
  attr :blocker_candidates, :any, required: true
  attr :tz, :string, required: true
  attr :query_path_fn, :any, default: nil

  def panel(%{detail: nil} = assigns) do
    ~H"""
    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">Query detail</h6>
        <p class="text-muted mb-0">
          Pick a query from the <strong>Overview</strong>
          (Top queries · Open detail ↗), the <strong>Timeline</strong>
          (sample drill / raw activity), or the <strong>Report</strong>
          tab to see the per-query view here.
        </p>
      </div>
    </div>
    """
  end

  def panel(assigns) do
    ~H"""
    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Query <code>{@detail.query_id}</code> — {window_caption(@range_label)}
          <Shared.hint text="Everything pg_ash knows about a single query_id over the active window. Wait counts come from the exact reader; timeline / per-database / sample sections come from a bounded sweep of raw samples and may be truncated on long windows (a banner shows when this happens)." />
        </h6>
        <pre class="mb-0 small text-monospace pgash-q-full">{@detail.query_text || "—"}</pre>
      </div>
    </div>

    <.metrics_card detail={@detail} tz={@tz} />

    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Wait breakdown
          <Shared.hint text="Same data as the inline drill on Overview's Top queries — what THIS query was spending its time on. Click an event to see candidate blockers." />
        </h6>
        <QueryDrill.drill
          rows={@detail.waits}
          selected_wait={@selected_wait}
          blocker_candidates={@blocker_candidates}
          click_event="select_detail_wait"
          query_path_fn={@query_path_fn}
        />
      </div>
    </div>

    <.timeline_card detail={@detail} tz={@tz} />
    <.per_database_card detail={@detail} />
    <.sample_list_card detail={@detail} tz={@tz} />
    """
  end

  attr :detail, :map, required: true
  attr :tz, :string, required: true

  defp metrics_card(assigns) do
    ~H"""
    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Metrics
          <Shared.hint text="Window-scoped counts (samples / %) come from pg_ash's wait reader. pg_stat_statements counters (calls / mean / total) are cumulative since the extension was last reset, not window-scoped — same caveat as the Top queries table." />
        </h6>
        <div class="row small">
          <.metric label="Backend-seconds in window" value={fmt_secs(@detail.backend_seconds)} />
          <.metric label="% of window" value={fmt_pct_value(@detail.pct)} />
          <.metric
            label="Calls (cumulative)"
            value={fmt_int(@detail.calls)}
            hint="Cumulative since pg_stat_statements was last reset, not window-scoped."
          />
          <.metric
            label="Mean exec ms"
            value={fmt_dec(@detail.mean_exec_time_ms)}
            hint="Cumulative since reset."
          />
          <.metric
            label="Total exec ms"
            value={fmt_dec(@detail.total_exec_time_ms)}
            hint="Cumulative since reset."
          />
          <.metric
            label="First seen"
            value={format_seen(@detail.first_seen, @tz)}
            hint="Earliest sample tick where this query appeared in the window."
          />
          <.metric
            label="Last seen"
            value={format_seen(@detail.last_seen, @tz)}
            hint="Latest sample tick where this query appeared in the window."
          />
        </div>
      </div>
    </div>
    """
  end

  attr :label, :string, required: true
  attr :value, :string, required: true
  attr :hint, :string, default: nil

  defp metric(assigns) do
    ~H"""
    <div class="col-md-3 col-sm-6 mb-2">
      <div class="text-muted text-uppercase pgash-metric-label">
        {@label}<Shared.hint :if={@hint} text={@hint} />
      </div>
      <div class="text-monospace">{@value}</div>
    </div>
    """
  end

  attr :detail, :map, required: true
  attr :tz, :string, required: true

  defp timeline_card(assigns) do
    ~H"""
    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Activity over time
          <Shared.hint text="Samples per bucket where this query was active. Same bucket size as the main Timeline tab so the two line up. Stacked by wait event — CPU* vs IO vs Lock vs … — when a bucket has multiple events." />
        </h6>
        <p :if={@detail.samples_truncated?} class="text-muted small mb-2">
          ⚠ Samples truncated for this window — the timeline / per-database / sample-list sections may be approximate. Wait counts above remain exact. Pick a smaller window for a complete view.
        </p>
        <p :if={@detail.bucket_label} class="text-muted small mb-2">
          {@detail.bucket_label} buckets · {fmt_secs(@detail.backend_seconds)} backend-seconds in window
        </p>
        <table :if={@detail.timeline != []} class="table table-sm mb-0">
          <thead>
            <tr>
              <th class="text-muted small">Time</th>
              <th class="text-right text-muted small">Samples</th>
              <th class="text-muted small">Wait mix</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={b <- @detail.timeline}>
              <td>
                <code class="small">{format_sample_time(b.bucket_start, @tz)}</code>
              </td>
              <td class="text-right small">{fmt_int(b.samples)}</td>
              <td><.wait_mix_bar segments={b.segments} /></td>
            </tr>
          </tbody>
        </table>
        <p :if={@detail.timeline == []} class="text-muted small mb-0">
          No sample ticks recorded for this query in the window.
        </p>
      </div>
    </div>
    """
  end

  attr :segments, :list, required: true

  # Renders a horizontal stacked bar — one rect per wait event in the
  # bucket. Mirrors `Shared.pct_bar/1`'s structure so we inherit the
  # CSP-safe SVG approach (inline `style` is blocked under LiveDashboard's
  # CSP). `pgash-pct-bar-svg rect { fill: currentColor }` is already
  # defined in the page's nonced <style> block; the per-event colour
  # comes from `pgash-bar-*` classes on each rect.
  defp wait_mix_bar(assigns) do
    segments = layout_segments(assigns.segments)
    assigns = assign(assigns, :laid_out, segments)

    ~H"""
    <div class="pgash-pct-bar">
      <svg
        class="pgash-pct-bar-svg"
        viewBox="0 0 100 1"
        preserveAspectRatio="none"
        aria-hidden="true"
      >
        <rect
          :for={s <- @laid_out}
          class={WaitEvents.bar_class(s.event)}
          x={s.x}
          y="0"
          width={s.width}
          height="1"
        >
          <title>{s.event} · {s.samples} samples ({Float.round(s.pct, 1)}%)</title>
        </rect>
      </svg>
    </div>
    """
  end

  defp layout_segments(segments) do
    {laid_out, _} =
      Enum.map_reduce(segments, 0.0, fn seg, x ->
        width = seg.pct |> max(0) |> min(100 - x) |> Kernel./(1)
        entry = Map.merge(seg, %{x: x, width: width})
        {entry, x + width}
      end)

    laid_out
  end

  attr :detail, :map, required: true

  defp per_database_card(assigns) do
    ~H"""
    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          By database
          <Shared.hint text="Same query running across multiple databases? Useful when the same SQL shape is in both report and prod." />
        </h6>
        <table :if={@detail.per_database != []} class="table table-sm mb-0">
          <thead>
            <tr>
              <th>Database</th>
              <th class="text-right">Samples</th>
              <th>Distribution</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={d <- @detail.per_database}>
              <td><code>{d.database || "—"}</code></td>
              <td class="text-right">{fmt_int(d.samples)}</td>
              <td><Shared.pct_bar pct={d.pct} /></td>
            </tr>
          </tbody>
        </table>
        <p :if={@detail.per_database == []} class="text-muted small mb-0">
          No samples to break down by database.
        </p>
      </div>
    </div>
    """
  end

  attr :detail, :map, required: true
  attr :tz, :string, required: true

  defp sample_list_card(assigns) do
    ~H"""
    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Recent samples
          <Shared.hint text="Raw sample ticks where this query was active, newest first. Up to 200 rows. Useful for 'when did this run' / 'what was it waiting on at this exact moment'." />
          <small class="text-muted">· up to 200 newest ticks</small>
        </h6>
        <table :if={@detail.sample_rows != []} class="table table-sm table-striped mb-0">
          <thead>
            <tr>
              <th>Time</th>
              <th>Database</th>
              <th
                class="text-right"
                title="Number of backends running this (wait_event, query_id) combo at this exact sample tick."
              >
                Backends
              </th>
              <th>Wait event</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- @detail.sample_rows}>
              <td><code class="small">{format_sample_time(row["sample_time"], @tz)}</code></td>
              <td><code class="small">{row["database_name"]}</code></td>
              <td class="text-right">{fmt_int(row["active_backends"])}</td>
              <td><WaitEvents.event_link event={row["wait_event"] || "CPU*"} class="small" /></td>
            </tr>
          </tbody>
        </table>
        <p :if={@detail.sample_rows == []} class="text-muted small mb-0">
          No sample ticks for this query in the window.
        </p>
      </div>
    </div>
    """
  end

  defp format_seen(nil, _tz), do: "—"
  defp format_seen(%DateTime{} = dt, tz), do: format_full_time(dt, tz)
  defp format_seen(%NaiveDateTime{} = ndt, tz), do: format_full_time(ndt, tz)
  defp format_seen(_, _), do: "—"
end
