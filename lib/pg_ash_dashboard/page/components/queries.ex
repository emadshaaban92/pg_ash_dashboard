defmodule PgAshDashboard.Page.Components.Queries do
  @moduledoc "Top queries table with per-query wait breakdown drill-down."
  use Phoenix.Component

  import PgAshDashboard.Page.Format,
    only: [fmt_secs: 1, fmt_dec: 1, fmt_int: 1, fmt_pct: 1, window_caption: 1]

  import PgAshDashboard.Page.Reductions, only: [section_caption: 1]

  alias PgAshDashboard.Page.Components.{QueryDrill, Shared}

  attr :range_label, :string, required: true
  attr :summary, :map, required: true
  attr :top_queries, :list, required: true
  attr :selected_query_id, :any, required: true
  attr :selected_query_wait, :any, required: true
  attr :query_drill, :list, required: true
  attr :blocker_candidates, :any, required: true
  attr :query_path_fn, :any, default: nil

  def card(assigns) do
    ~H"""
    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Top queries — {window_caption(@range_label)}
          <Shared.hint text="Queries ranked by the backend-seconds they account for. Same query_id can have many distinct calls; we sum them. Click a row for the wait breakdown — what THAT query was spending its time on." />
          <small class="text-muted">
            {section_caption(@summary)} · click a row for its wait breakdown
          </small>
        </h6>
        <table class="table table-sm table-striped mb-0 pgash-fixed">
          <colgroup>
            <col class="pgash-c-w28" />
            <col class="pgash-c-w70" />
            <col class="pgash-c-w80" />
            <col class="pgash-c-w80" />
            <col class="pgash-c-w90" />
            <col class="pgash-c-w90" />
            <col />
          </colgroup>
          <thead>
            <tr>
              <th></th>
              <th class="text-right">%</th>
              <th class="text-right">Backend-seconds</th>
              <th class="text-right">Calls</th>
              <th class="text-right">Mean ms</th>
              <th class="text-right">Total ms</th>
              <th>Query</th>
            </tr>
          </thead>
          <tbody>
            <%= for row <- @top_queries do %>
              <% query_id = row["query_id"] %>
              <% open? = query_id != nil and @selected_query_id == query_id %>
              <tr
                phx-click={query_id && "select_query"}
                phx-value-query-id={query_id}
                class={[query_id && "pgash-clickable", open? && "table-active"]}
              >
                <td class="text-muted small">
                  <span :if={query_id}>{if open?, do: "▾", else: "▸"}</span>
                </td>
                <td class="text-right">{fmt_pct(row["pct"])}</td>
                <td class="text-right">{fmt_secs(row["backend_seconds"])}</td>
                <td class="text-right">{fmt_int(row["calls"])}</td>
                <td class="text-right">{fmt_dec(row["mean_exec_time_ms"])}</td>
                <td class="text-right">{fmt_dec(row["total_exec_time_ms"])}</td>
                <td>
                  <Shared.query_cell :if={query_id} text={row["query_text"]} />
                  <span :if={is_nil(query_id)} class="text-muted small">
                    activity without a query id
                  </span>
                </td>
              </tr>
              <tr :if={open?}>
                <td></td>
                <td colspan="6" class="pgash-nested">
                  <div class="d-flex justify-content-between align-items-start mb-1">
                    <div class="small text-muted">Query — select to copy:</div>
                    <.detail_link query_id={row["query_id"]} query_path_fn={@query_path_fn} />
                  </div>
                  <Shared.query_cell text={row["query_text"]} expanded={true} />
                  <QueryDrill.drill
                    rows={@query_drill}
                    selected_wait={@selected_query_wait}
                    blocker_candidates={@blocker_candidates}
                    click_event="select_query_wait"
                    query_path_fn={@query_path_fn}
                  />
                </td>
              </tr>
            <% end %>
            <tr :if={@top_queries == []}>
              <td colspan="7" class="text-muted">no activity yet</td>
            </tr>
          </tbody>
        </table>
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
      class="small text-decoration-none"
      title="Open the per-query detail tab — full text, metrics, waits, timeline, samples"
    >
      Open detail ↗
    </.link>
    """
  end
end
