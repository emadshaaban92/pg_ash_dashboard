defmodule PgAshDashboard.Page.Components.QueryDrill do
  @moduledoc """
  Per-query wait breakdown + candidate-blockers panel. Used both inline
  on the Top queries table (Overview tab) and as a section of the
  per-query Detail tab. The two surfaces share state shape: `rows` come
  from `ash.query_waits[_at]`, `selected_wait` is the wait event the
  user has expanded, and `blocker_candidates` is the precomputed
  correlation result for `(query_id, selected_wait)`.

  `click_event` is parametric so the two surfaces don't collide on
  selection state — Overview uses `select_query_wait`, Detail uses
  `select_detail_wait`.
  """
  use Phoenix.Component

  import PgAshDashboard.Page.Format, only: [fmt_secs: 1]

  alias PgAshDashboard.Page.Components.{Shared, WaitEvents}

  attr :rows, :list, required: true
  attr :selected_wait, :any, required: true
  attr :blocker_candidates, :any, required: true
  attr :click_event, :string, default: "select_query_wait"
  attr :query_path_fn, :any, default: nil

  def drill(assigns) do
    ~H"""
    <div class="small mb-1 text-muted">
      Wait breakdown for this query — click an event for likely blockers:
    </div>
    <table :if={@rows != []} class="table table-sm mb-0">
      <thead>
        <tr>
          <th>Wait event</th>
          <th class="text-right">Backend-seconds</th>
          <th>Distribution</th>
        </tr>
      </thead>
      <tbody>
        <%= for row <- @rows do %>
          <% open? = @selected_wait == row["wait_event"] %>
          <tr
            phx-click={@click_event}
            phx-value-event={row["wait_event"]}
            class={["pgash-clickable", open? && "table-active"]}
          >
            <td>
              <span class="text-muted small mr-1">{if open?, do: "▾", else: "▸"}</span>
              <WaitEvents.event_link event={row["wait_event"]} />
            </td>
            <td class="text-right">{fmt_secs(row["backend_seconds"])}</td>
            <td><Shared.pct_bar pct={row["pct"]} event={row["wait_event"]} /></td>
          </tr>
          <tr :if={open?}>
            <td colspan="3" class="pgash-nested">
              <.candidate_blockers
                candidates={@blocker_candidates}
                event={row["wait_event"]}
                query_path_fn={@query_path_fn}
              />
            </td>
          </tr>
        <% end %>
      </tbody>
    </table>
    <p :if={@rows == []} class="text-muted small mb-0">
      No wait samples recorded for this query in the window.
    </p>
    """
  end

  attr :candidates, :any, required: true
  attr :event, :string, required: true
  attr :query_path_fn, :any, default: nil

  def candidate_blockers(%{candidates: nil} = assigns) do
    ~H"""
    <div class="small text-muted">
      <Shared.hint text="No correlation data loaded yet — refresh the page or pick a window ≤ 1 hour." />
      <span class="ml-1">No correlation data for this event.</span>
    </div>
    """
  end

  def candidate_blockers(%{candidates: :window_too_large} = assigns) do
    ~H"""
    <div class="small text-muted">
      <Shared.hint text="Disabled for windows longer than 1 hour — pulling all sample rows for correlation gets heavy. Pick a smaller range or zoom into a custom window of the incident." />
      <span class="ml-1">
        Candidate analysis disabled for this window length. Use a window ≤ 1 hour.
      </span>
    </div>
    """
  end

  def candidate_blockers(%{candidates: %{total_waiting_ticks: 0}} = assigns) do
    ~H"""
    <div class="small text-muted">
      No ticks where this query was waiting on <code>{@event}</code> in the window.
    </div>
    """
  end

  def candidate_blockers(assigns) do
    ~H"""
    <div class="small mb-1">
      <strong>Candidate blockers — while waiting on <code>{@event}</code></strong>
      <Shared.hint text="Queries that were active at the same sample ticks where THIS query was waiting on the selected event. The 'this query' row (always 100% overlap) describes what OTHER concurrent executions of the same SQL shape were doing during these ticks — a smoking gun for same-shape blockers (e.g. two concurrent INSERTs racing on a unique key). Correlation only: pg_ash doesn't capture lock-holder PIDs or lock objects, so rank reflects SQL-shape-level co-occurrence, not causation. A candidate doing Client:ClientRead is the strongest 'likely holder' signal (idle-in-transaction); a candidate also waiting on the same event might be a fellow victim or a chained holder — we can't tell from sample data alone." />
      <span class="text-muted ml-1">
        — {@candidates.total_waiting_ticks} ticks waiting on this event
      </span>
    </div>
    <table :if={@candidates.candidates != []} class="table table-sm mb-0">
      <thead>
        <tr>
          <th class="text-right">Overlap %</th>
          <th class="text-right">Ticks</th>
          <th>
            Wait state during overlap
            <Shared.hint text="What this candidate query was doing during the overlap ticks. 100% Client:ClientRead is the strongest 'likely holder' signal (idle in transaction, still holds locks). 100% on the same wait the target is on means this candidate is also stuck — could be a fellow victim or a chained holder, can't tell from samples alone. Mixed CPU/wait means active work." />
          </th>
          <th>Query</th>
        </tr>
      </thead>
      <tbody>
        <tr :for={c <- @candidates.candidates} class={c.is_self? && "table-warning"}>
          <td class="text-right">{format_pct(c.overlap_pct)}</td>
          <td class="text-right">{c.overlap}</td>
          <td><.wait_distribution_cell distribution={c.wait_distribution} /></td>
          <td>
            <span :if={c.is_self?} class="badge badge-warning mr-1">
              this query
            </span>
            <Shared.query_cell text={c.query_text} expanded={true} />
            <.detail_link query_id={c.query_id} query_path_fn={@query_path_fn} />
          </td>
        </tr>
      </tbody>
    </table>
    <p :if={@candidates.candidates == []} class="text-muted small mb-0">
      No other queries co-occurred while this query was on <code>{@event}</code>.
    </p>
    """
  end

  attr :distribution, :list, required: true

  defp wait_distribution_cell(assigns) do
    ~H"""
    <span class="small text-monospace text-nowrap">
      <%= for {{event, pct}, idx} <- Enum.with_index(@distribution) do %>
        <%= if idx > 0 do %>
          <span class="text-muted"> · </span>
        <% end %>
        <code title={event}>{event}</code> <span class="text-muted">{format_pct_int(pct)}</span>
      <% end %>
    </span>
    """
  end

  defp format_pct(nil), do: "—"
  defp format_pct(n) when is_number(n), do: :erlang.float_to_binary(n / 1, decimals: 1) <> "%"

  defp format_pct_int(n) when is_number(n), do: "#{trunc(n)}%"
  defp format_pct_int(_), do: "—"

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
