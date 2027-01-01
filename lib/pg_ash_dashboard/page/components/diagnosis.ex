defmodule PgAshDashboard.Page.Components.Diagnosis do
  @moduledoc """
  Renders a developer-facing interpretation of the dominant wait event
  for the current window. Pure presentation — the analysis happens in
  `PgAshDashboard.Page.Diagnosis`.
  """
  use Phoenix.Component

  import PgAshDashboard.Page.Format, only: [health_text_class: 1]

  alias PgAshDashboard.Page.Components.Shared

  attr :diagnosis, :any, required: true

  def card(%{diagnosis: nil} = assigns), do: ~H""

  def card(assigns) do
    ~H"""
    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title d-flex align-items-center">
          <span class={["mr-2", "pgash-health-dot", health_text_class(@diagnosis.level)]}>●</span>
          Reading the data — {@diagnosis.title}
          <Shared.hint text="Plain-English interpretation of the dominant wait event in the current window. Green = typical/healthy signature. Yellow = worth watching. Red = probably a real problem." />
        </h6>
        <p class="text-muted small mb-2">{@diagnosis.headline}</p>
        <p class="mb-2"><strong>What it means:</strong> {@diagnosis.cause}</p>
        <p class="mb-0"><strong>What to investigate:</strong> {@diagnosis.investigate}</p>
      </div>
    </div>
    """
  end
end
