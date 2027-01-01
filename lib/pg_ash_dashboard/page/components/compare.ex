defmodule PgAshDashboard.Page.Components.Compare do
  @moduledoc """
  "What changed": the selected window against a baseline window, overall and
  for the wait events and queries whose activity moved most.
  """
  use Phoenix.Component

  import PgAshDashboard.Page.Format,
    only: [fmt_dec: 1, fmt_delta: 1, fmt_pct: 1, format_custom_window: 3]

  alias PgAshDashboard.Page.Components.{Shared, WaitEvents}

  attr :comparison, :map, required: true
  attr :tz, :string, required: true
  attr :query_path_fn, :any, default: nil

  def card(assigns) do
    ~H"""
    <div class="card mb-3" id="pgash-compare">
      <div class="card-body">
        <h6 class="card-title">
          What changed — vs {@comparison.label}
          <Shared.hint text="The selected window against the baseline window. Change is the selected window's average active sessions minus the baseline's: positive means more load now." />
          <small class="text-muted">
            · baseline {format_custom_window(@comparison.from, @comparison.to, @tz)}
          </small>
        </h6>

        <%= if @comparison.covered? do %>
          <p class="mb-3">
            AAS <code>{fmt_dec(@comparison.overall["avg_aas_1"])}</code>
            → <code>{fmt_dec(@comparison.overall["avg_aas_2"])}</code>
            <span class={["font-weight-bold", delta_class(@comparison.overall["avg_delta"])]}>
              {fmt_delta(@comparison.overall["avg_delta"])}
            </span>
            <span class="text-muted ml-3">
              peak {fmt_dec(@comparison.overall["peak_aas_1"])} → {fmt_dec(
                @comparison.overall["peak_aas_2"]
              )}
            </span>
          </p>

          <div class="row">
            <div class="col-lg-5">
              <.delta_table title="Wait events" rows={@comparison.waits}>
                <:key :let={row}><WaitEvents.event_link event={row["key"]} /></:key>
              </.delta_table>
            </div>
            <div class="col-lg-7">
              <.delta_table title="Queries" rows={@comparison.queries}>
                <:key :let={row}>
                  <Shared.query_cell text={row["query_text"] || row["key"] || "(no query id)"} />
                  <.link
                    :if={@query_path_fn && row["query_id"]}
                    patch={@query_path_fn.(row["query_id"])}
                    class="small text-decoration-none"
                    title="Open the per-query detail tab"
                  >
                    ↗
                  </.link>
                </:key>
              </.delta_table>
            </div>
          </div>
        <% else %>
          <p class="text-muted mb-0 small">
            pg_ash holds no data for the baseline window, so there is nothing to compare against.
          </p>
        <% end %>
      </div>
    </div>
    """
  end

  attr :title, :string, required: true
  attr :rows, :list, required: true
  slot :key, required: true

  defp delta_table(assigns) do
    ~H"""
    <table class="table table-sm pgash-fixed mb-0">
      <thead>
        <tr>
          <th>{@title}</th>
          <th class="text-right pgash-c-w80" title="Average active sessions in the baseline window">
            Before
          </th>
          <th class="text-right pgash-c-w80" title="Average active sessions in the selected window">
            Now
          </th>
          <th class="text-right pgash-c-w80">Change</th>
          <th class="text-right pgash-c-w90" title="Share of all activity in the selected window">
            Share now
          </th>
        </tr>
      </thead>
      <tbody>
        <tr :for={row <- @rows} data-key={row["key"]}>
          <td>{render_slot(@key, row)}</td>
          <td class="text-right">{fmt_dec(row["avg_aas_1"] || 0)}</td>
          <td class="text-right">{fmt_dec(row["avg_aas_2"] || 0)}</td>
          <td class={["text-right font-weight-bold", delta_class(row["avg_delta"])]}>
            {fmt_delta(row["avg_delta"])}
          </td>
          <td class="text-right">{fmt_pct(row["pct_2"] || 0)}</td>
        </tr>
        <tr :if={@rows == []}>
          <td colspan="5" class="text-muted">no activity in either window</td>
        </tr>
      </tbody>
    </table>
    """
  end

  defp delta_class(delta) when is_number(delta) and delta > 0, do: "pgash-delta-up"
  defp delta_class(delta) when is_number(delta) and delta < 0, do: "pgash-delta-down"
  defp delta_class(_delta), do: "text-muted"
end
