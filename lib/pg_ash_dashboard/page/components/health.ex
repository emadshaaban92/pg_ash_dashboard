defmodule PgAshDashboard.Page.Components.Health do
  @moduledoc "Sampler health card."
  use Phoenix.Component

  import PgAshDashboard.Page.Format, only: [health_text_class: 1, health_label: 1]

  alias PgAshDashboard.Page.Components.Shared

  attr :health, :map, required: true

  def health_card(assigns) do
    ~H"""
    <div class="card h-100">
      <div class="card-body">
        <h6 class="card-title d-flex align-items-center">
          <span class={["mr-2", "pgash-health-dot", health_text_class(@health.level)]}>●</span>
          Sampler {health_label(@health.level)}
          <Shared.hint text="Health of the BEAM-side sampler that drives ash.take_sample(). Green = sampling, no errors. Yellow = some samples skipped (usually a long-running query). Red = sampling disabled or insert errors." />
        </h6>
        <table class="table table-sm mb-0">
          <tbody>
            <tr :for={{metric, value} <- @health.rows}>
              <th class="font-weight-normal text-muted">{metric}</th>
              <td><code>{value}</code></td>
            </tr>
          </tbody>
        </table>
        <p :if={@health.note} class="small text-muted mb-0 mt-2">{@health.note}</p>
      </div>
    </div>
    """
  end
end
