defmodule PgAshDashboard.Page.Components.LoadChart do
  @moduledoc """
  Active sessions per bucket as bars, the part on CPU overlaid, with a line
  at the database's CPU core count when it is configured.
  """
  use Phoenix.Component

  import PgAshDashboard.Page.Format, only: [fmt_dec: 1, window_caption: 1]

  alias PgAshDashboard.Page.Components.Shared

  attr :range_label, :string, required: true
  attr :bucket_label, :string, required: true
  attr :chart, :map, required: true

  def card(assigns) do
    ~H"""
    <div class="card mb-3" id="pgash-load-chart">
      <div class="card-body">
        <h6 class="card-title">
          Load — {window_caption(@range_label)}
          <Shared.hint text="Average active sessions per bucket. The darker part of a bar is sessions on CPU. Sessions on CPU reaching the capacity line means the CPUs are saturated; bars above it mean sessions are queueing or waiting." />
          <small class="text-muted">· {@bucket_label} buckets</small>
        </h6>

        <%= if @chart.bars == [] do %>
          <p class="text-muted mb-0 small">no activity in window</p>
        <% else %>
          <div class="small text-muted mb-1">top of scale: {fmt_dec(@chart.scale_max)} AAS</div>
          <svg
            class="pgash-load-svg"
            viewBox={"0 0 #{@chart.count} 100"}
            preserveAspectRatio="none"
            role="img"
            aria-label="Active sessions per bucket"
          >
            <g :for={bar <- @chart.bars}>
              <title>{bar.title}</title>
              <rect
                class={if bar.over?, do: "pgash-load-over", else: "pgash-load-total"}
                x={bar.x}
                y={100 - bar.height}
                width="0.85"
                height={bar.height}
              />
              <rect
                class="pgash-load-cpu"
                x={bar.x}
                y={100 - bar.cpu_height}
                width="0.85"
                height={bar.cpu_height}
              />
            </g>
            <line
              :if={@chart.vcpus}
              class="pgash-capacity-line"
              x1="0"
              x2={@chart.count}
              y1={@chart.line_y}
              y2={@chart.line_y}
              vector-effect="non-scaling-stroke"
            />
          </svg>
          <div class="small mt-1">
            <span class="pgash-load-total mr-1">■</span><span class="text-muted mr-3">all active sessions</span>
            <span class="pgash-load-cpu mr-1">■</span><span class="text-muted mr-3">on CPU</span>
            <%= if @chart.vcpus do %>
              <span class="pgash-capacity-key mr-1">━</span>
              <span class="text-muted mr-3">capacity: {vcpus_label(@chart.vcpus)}</span>
              <span class={
                if @chart.over_count > 0, do: "pgash-load-over font-weight-bold", else: "text-muted"
              }>
                {@chart.over_count} of {@chart.count} buckets above capacity
              </span>
            <% else %>
              <span class="text-muted">
                Give the page <code>:vcpus</code> to draw the capacity line.
              </span>
            <% end %>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp vcpus_label(1), do: "1 vCPU"
  defp vcpus_label(n), do: "#{n} vCPUs"
end
