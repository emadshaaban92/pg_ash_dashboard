defmodule PgAshDashboard.Page.Components.Waits do
  @moduledoc "Top wait events table with type → event → top-queries drill-down."
  use Phoenix.Component

  import PgAshDashboard.Page.Format,
    only: [fmt_secs: 1, window_caption: 1]

  import PgAshDashboard.Page.Reductions, only: [events_for_type: 2, section_caption: 1]

  alias PgAshDashboard.Page.Components.{Shared, WaitEvents}

  attr :range_label, :string, required: true
  attr :summary, :map, required: true
  attr :top_by_type, :list, required: true
  attr :top_waits, :list, required: true
  attr :selected_type, :any, required: true
  attr :selected_event, :any, required: true
  attr :event_drill, :list, required: true
  attr :query_path_fn, :any, default: nil

  def card(assigns) do
    ~H"""
    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Top waits — {window_caption(@range_label)}
          <Shared.hint text="What backends were waiting on (or running on CPU) during the window. Grouped by wait event type — Lock / LWLock / IO / Client / IPC / etc. Click a type for its events, then an event for the queries that caused it." />
          <small class="text-muted">
            {section_caption(@summary)} · click a type to expand events, then an event for top queries
          </small>
        </h6>
        <table class="table table-sm table-striped mb-0 pgash-fixed">
          <colgroup>
            <col class="pgash-c-w28" />
            <col />
            <col class="pgash-c-w90" />
            <col class="pgash-c-w40p" />
          </colgroup>
          <thead>
            <tr>
              <th></th>
              <th>Type / event</th>
              <th class="text-right">Backend-seconds</th>
              <th>Distribution</th>
            </tr>
          </thead>
          <tbody>
            <%= for type_row <- @top_by_type do %>
              <% type = type_row["wait_event_type"] %>
              <% type_open? = @selected_type == type %>
              <tr
                phx-click="select_type"
                phx-value-type={type}
                class={["pgash-clickable", type_open? && "table-active"]}
              >
                <td class="text-muted small">{if type_open?, do: "▾", else: "▸"}</td>
                <td><WaitEvents.type_label type={type} /></td>
                <td class="text-right">{fmt_secs(type_row["backend_seconds"])}</td>
                <td><Shared.pct_bar pct={type_row["pct"]} event={type} /></td>
              </tr>

              <%= if type_open? do %>
                <%= for event_row <- events_for_type(@top_waits, type) do %>
                  <% event = event_row["wait_event"] %>
                  <% event_open? = @selected_event == event %>
                  <tr phx-click="select_event" phx-value-event={event} class="pgash-clickable">
                    <td></td>
                    <td class="pl-4">
                      <span class="text-muted small mr-1">
                        {if event_open?, do: "▾", else: "▸"}
                      </span>
                      <WaitEvents.event_link event={event} />
                    </td>
                    <td class="text-right">{fmt_secs(event_row["backend_seconds"])}</td>
                    <td><Shared.pct_bar pct={event_row["pct"]} event={event} /></td>
                  </tr>
                  <tr :if={event_open?}>
                    <td></td>
                    <td colspan="3" class="pgash-nested">
                      <.event_drill_table
                        event={event}
                        rows={@event_drill}
                        query_path_fn={@query_path_fn}
                      />
                    </td>
                  </tr>
                <% end %>
              <% end %>
            <% end %>
            <tr :if={@top_by_type == []}>
              <td colspan="4" class="text-muted">no activity yet</td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  attr :event, :string, required: true
  attr :rows, :list, required: true
  attr :query_path_fn, :any, default: nil

  defp event_drill_table(assigns) do
    ~H"""
    <div class="small mb-1 text-muted">
      Top queries causing <code>{@event}</code>:
    </div>
    <table :if={@rows != []} class="table table-sm mb-0 pgash-fixed">
      <colgroup>
        <col class="pgash-c-w80" />
        <col class="pgash-c-w30p" />
        <col />
      </colgroup>
      <thead>
        <tr>
          <th class="text-right">Backend-seconds</th>
          <th>Distribution</th>
          <th>Query</th>
        </tr>
      </thead>
      <tbody>
        <tr :for={row <- @rows}>
          <td class="text-right">{fmt_secs(row["backend_seconds"])}</td>
          <td><Shared.pct_bar pct={row["pct"]} event={@event} /></td>
          <td>
            <Shared.query_cell text={row["query_text"]} expanded />
            <.detail_link query_id={row["query_id"]} query_path_fn={@query_path_fn} />
          </td>
        </tr>
      </tbody>
    </table>
    <p :if={@rows == []} class="text-muted small mb-0">
      No queries recorded for this event in the window.
    </p>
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
