defmodule PgAshDashboard.Page.Components.RawActivity do
  @moduledoc """
  Collapsible raw activity scroll — one row per sample × wait_event ×
  query_id, lazily loaded when expanded.
  """
  use Phoenix.Component

  import PgAshDashboard.Page.Format,
    only: [fmt_int: 1, format_sample_time: 2, window_caption: 1]

  alias PgAshDashboard.Page.Components.{Shared, WaitEvents}

  attr :range_label, :string, required: true
  attr :show_samples, :boolean, required: true
  attr :samples, :list, required: true
  attr :samples_limit, :integer, required: true
  attr :tz, :string, required: true
  attr :query_path_fn, :any, default: nil

  def card(assigns) do
    ~H"""
    <div class="card mb-3">
      <div class="card-body">
        <div class="d-flex align-items-center justify-content-between">
          <h6 class="card-title mb-0">
            Raw activity — {window_caption(@range_label)}
            <Shared.hint text="The unaggregated view. Every sample tick × database × wait event × query_id, newest first. Useful when an aggregate looks suspicious and you want to see the actual rows." />
            <small class="text-muted">
              · one row per sample × wait_event × query_id (newest first)
            </small>
          </h6>
          <button
            type="button"
            phx-click="toggle_samples"
            class="btn btn-sm btn-outline-secondary"
          >
            {if @show_samples, do: "Hide", else: "Show"}
          </button>
        </div>

        <div :if={@show_samples} class="mt-2">
          <p :if={length(@samples) == @samples_limit} class="text-muted small mb-2">
            Showing the {@samples_limit} newest sample rows in this window. Narrow the window to see more detail.
          </p>
          <table :if={@samples != []} class="table table-sm table-striped mb-0 pgash-fixed">
            <colgroup>
              <col class="pgash-c-w90" />
              <col class="pgash-c-w70" />
              <col class="pgash-c-w70" />
              <col class="pgash-c-w30p" />
              <col />
            </colgroup>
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
                <th>Query</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={row <- @samples}>
                <td><code class="small">{format_sample_time(row["sample_time"], @tz)}</code></td>
                <td><code class="small">{row["database_name"]}</code></td>
                <td class="text-right">{fmt_int(row["active_backends"])}</td>
                <td>
                  <WaitEvents.event_link event={row["wait_event"] || "CPU*"} class="small" />
                </td>
                <td>
                  <Shared.query_cell text={row["query_text"]} />
                  <.detail_link query_id={row["query_id"]} query_path_fn={@query_path_fn} />
                </td>
              </tr>
            </tbody>
          </table>
          <p :if={@samples == []} class="text-muted mb-0 small">
            No sample rows in this window. (pg_ash only records ticks where pg_stat_activity has at least one active backend.)
          </p>
        </div>
      </div>
    </div>
    """
  end

  attr :query_id, :any, required: true
  attr :query_path_fn, :any, required: true

  defp detail_link(%{query_path_fn: nil} = assigns), do: ~H""

  defp detail_link(%{query_id: nil} = assigns), do: ~H""

  defp detail_link(assigns) do
    ~H"""
    <.link
      patch={@query_path_fn.(@query_id)}
      class="small text-decoration-none ml-1"
      title="Open the per-query detail tab"
    >
      ↗
    </.link>
    """
  end
end
