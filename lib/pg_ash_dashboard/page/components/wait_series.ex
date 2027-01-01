defmodule PgAshDashboard.Page.Components.WaitSeries do
  @moduledoc "Per-event sparkline panel — track each wait event over time."
  use Phoenix.Component

  import PgAshDashboard.Page.Format, only: [fmt_dec: 1, series_class: 1, window_caption: 1]

  alias PgAshDashboard.Page.Components.{Shared, WaitEvents}

  attr :range_label, :string, required: true
  attr :bucket_label, :string, required: true
  attr :wait_series, :map, required: true

  def card(assigns) do
    ~H"""
    <div :if={@wait_series.events != []} class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Wait events over time — {window_caption(@range_label)}
          <Shared.hint text="Each top wait event as its own sparkline across the bucket grid. Lets you spot which event spiked when. The Timeline panel shows the proportions WITHIN each bucket; this one tracks each event ACROSS buckets." />
          <small class="text-muted">
            · one sparkline per top wait event · {@bucket_label} buckets
          </small>
        </h6>
        <table class="table table-sm table-borderless mb-0">
          <thead>
            <tr>
              <th class="text-muted small">Wait event</th>
              <th class="text-right text-muted small">Peak AAS</th>
              <th class="text-muted small w-100">
                Sparkline (·░▓█ ranked low→high)
              </th>
            </tr>
          </thead>
          <tbody>
            <tr :for={s <- @wait_series.events}>
              <td><WaitEvents.event_link event={s.event} class="small" /></td>
              <td class="text-right small">{fmt_dec(s.peak)}</td>
              <td class="w-100">
                <span class={["pgash-bar", series_class(s.rank)]}>{s.sparkline}</span>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end
end
