defmodule PgAshDashboard.Page.Components.Internals do
  @moduledoc """
  "Internals" tab panels: per-database breakdown, daily peak backends,
  collapsible sampler-internals dump.
  """
  use Phoenix.Component

  import PgAshDashboard.Page.Format,
    only: [
      fmt_pct: 1,
      fmt_secs: 1,
      fmt_dec: 1,
      format_age: 1,
      health_text_class: 1,
      window_caption: 1
    ]

  alias PgAshDashboard.Page.Components.Shared

  attr :range_label, :string, required: true
  attr :by_database, :list, required: true
  attr :periods, :list, required: true
  attr :status_details_rows, :list, required: true
  attr :show_status_details, :boolean, required: true
  attr :rollers, :list, required: true
  attr :tz, :string, required: true

  def panels(assigns) do
    ~H"""
    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Rollers
          <Shared.hint text="BEAM-driven maintenance workers. The Sampler captures raw samples; rollers aggregate them into per-minute and per-hour rollup tables, clean up old rollups, and rotate the raw-sample partitions so they stay bounded. One node at a time runs them all, chosen by a lock in the database." />
        </h6>
        <p class="text-muted small mb-3">
          BEAM-driven maintenance workers. One node at a time runs them all.
        </p>
        <table class="table table-sm mb-0">
          <thead>
            <tr>
              <th></th>
              <th>Roller</th>
              <th class="text-right">Interval</th>
              <th>Last run</th>
              <th class="text-right">Last result</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={r <- @rollers}>
              <td>
                <span class={["pgash-health-dot", health_text_class(r.level)]}>●</span>
              </td>
              <td><code>{r.label}</code></td>
              <td class="text-right small">
                <%= if r.available? do %>
                  every {format_interval(r.interval_ms)}
                <% else %>
                  —
                <% end %>
              </td>
              <td class="small">
                <%= if r.available? do %>
                  {format_age(seconds_since(r.last_run))}
                <% else %>
                  {r.note}
                <% end %>
              </td>
              <td class="text-right small">
                {if r.available?, do: r.last_result || "—", else: "—"}
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>

    <div :if={length(@by_database) > 1} class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Per-database breakdown — {window_caption(@range_label)}
          <Shared.hint text="Activity grouped by Postgres database. Hidden when only one database was active in the window." />
        </h6>
        <table class="table table-sm table-striped mb-0">
          <thead>
            <tr>
              <th>Database</th>
              <th class="text-right">Backend-seconds</th>
              <th class="text-right">Share</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- @by_database}>
              <td><code>{row["database_name"]}</code></td>
              <td class="text-right">{fmt_secs(row["backend_seconds"])}</td>
              <td class="text-right">{fmt_pct(row["pct"])}</td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>

    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Recent periods
          <Shared.hint text="Average, peak and 99th-percentile active sessions over pg_ash's standard look-back periods, each read from the finest data that covers it." />
        </h6>
        <table :if={@periods != []} class="table table-sm table-striped mb-0">
          <thead>
            <tr>
              <th>Period</th>
              <th class="text-right">Avg AAS</th>
              <th class="text-right">Peak AAS</th>
              <th class="text-right">p99 AAS</th>
              <th>Read from</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- @periods}>
              <td><code>{row["period"]}</code></td>
              <td class="text-right">{fmt_dec(row["avg_aas"])}</td>
              <td class="text-right">{fmt_dec(row["peak_aas"])}</td>
              <td class="text-right">{fmt_dec(row["p99_aas"])}</td>
              <td class="small text-muted">{row["source"]}</td>
            </tr>
          </tbody>
        </table>
        <p :if={@periods == []} class="text-muted mb-0 small">
          pg_ash returned no periods.
        </p>
      </div>
    </div>

    <div class="card mb-3">
      <div class="card-body">
        <div class="d-flex align-items-center justify-content-between">
          <h6 class="card-title mb-0">
            Sampler internals
            <Shared.hint text="Raw output from ash.status() — the pg_ash schema's view of itself: install version, retention settings, partition state, rotation history. Useful for debugging the sampler itself." />
          </h6>
          <button
            type="button"
            phx-click="toggle_status_details"
            class="btn btn-sm btn-outline-secondary"
          >
            {if @show_status_details, do: "Hide", else: "Show"}
          </button>
        </div>
        <table :if={@show_status_details} class="table table-sm mb-0 mt-2">
          <tbody>
            <tr :for={{metric, value} <- @status_details_rows}>
              <th class="font-weight-normal text-muted">{metric}</th>
              <td><code>{value}</code></td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  defp seconds_since(nil), do: nil

  defp seconds_since(%DateTime{} = ts),
    do: DateTime.diff(DateTime.utc_now(), ts, :second)

  defp format_interval(ms) when is_integer(ms) and ms >= 86_400_000, do: "#{div(ms, 86_400_000)}d"
  defp format_interval(ms) when is_integer(ms) and ms >= 3_600_000, do: "#{div(ms, 3_600_000)}h"
  defp format_interval(ms) when is_integer(ms) and ms >= 60_000, do: "#{div(ms, 60_000)}m"
  defp format_interval(ms) when is_integer(ms), do: "#{ms}ms"
  defp format_interval(_), do: "—"
end
