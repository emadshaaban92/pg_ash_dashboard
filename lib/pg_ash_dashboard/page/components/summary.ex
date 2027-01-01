defmodule PgAshDashboard.Page.Components.Summary do
  @moduledoc "Activity summary card — AAS, CPU/Wait split, totals."
  use Phoenix.Component

  import PgAshDashboard.Page.Format, only: [window_caption: 1]
  import PgAshDashboard.Page.Reductions, only: [summary_rows: 2]

  alias PgAshDashboard.Page.Components.Shared

  attr :range_label, :string, required: true
  attr :summary, :map, required: true
  attr :cpu_wait, :map, required: true

  def summary_card(assigns) do
    ~H"""
    <div class="card h-100">
      <div class="card-body">
        <h6 class="card-title">
          Activity — {window_caption(@range_label)}
          <Shared.hint text="Headline numbers for this window. AAS = Average Active Sessions (Oracle ASH's metric). CPU/Wait split tells you whether the DB is CPU-bound or wait-bound." />
        </h6>
        <table class="table table-sm mb-0">
          <tbody>
            <tr :for={{metric, value} <- summary_rows(@summary, @cpu_wait)}>
              <th class="font-weight-normal text-muted">{metric}</th>
              <td><code>{value}</code></td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end
end
