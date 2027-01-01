defmodule PgAshDashboard.Page.Components.Header do
  @moduledoc """
  Range picker (preset + Custom…), datetime inputs, baseline picker, sampler controls.
  Stays visible across all tabs because every panel is bound to the
  selected window.
  """
  use Phoenix.Component

  import PgAshDashboard.Page.Format,
    only: [fmt_datetime_local: 2, sample_rate_label: 1]

  attr :ranges, :list, required: true
  attr :range, :any, required: true
  attr :custom_from, :any, required: true
  attr :custom_to, :any, required: true
  attr :custom_error, :any, required: true
  attr :sampler, :map, required: true
  attr :paused?, :boolean, required: true
  attr :allow_pause?, :boolean, required: true
  attr :pause_error, :any, required: true
  attr :tz, :string, required: true
  attr :available_tzs, :list, required: true
  attr :compare, :any, required: true
  attr :compare_options, :list, required: true

  def header(assigns) do
    ~H"""
    <div class="pgash-header mb-4">
      <h5 class="mb-3">
        pg_ash <small class="text-muted font-weight-normal">— Active Session History</small>
      </h5>

      <div class="d-flex flex-wrap align-items-start pgash-gap-4 mb-3">
        <div>
          <label class="form-label text-muted small mb-1 d-block">Window</label>
          <div class="d-flex align-items-center flex-wrap pgash-gap-2">
            <form id="pgash-range-form" phx-change="set_range" class="d-inline-block">
              <select name="range" class="pgash-input">
                <option
                  :for={{label, value} <- @ranges}
                  value={value}
                  selected={value == @range}
                >
                  {label}
                </option>
                <option value="custom" selected={@range == :custom}>Custom…</option>
              </select>
            </form>

            <%= if @range == :custom do %>
              <form
                id="pgash-custom-range-form"
                phx-change="apply_custom"
                phx-debounce="500"
                class="d-inline-flex align-items-center pgash-gap-2"
              >
                <input
                  type="datetime-local"
                  name="from"
                  value={fmt_datetime_local(@custom_from, @tz)}
                  class="pgash-input"
                  step="1"
                  required
                />
                <span class="text-muted small">→</span>
                <input
                  type="datetime-local"
                  name="to"
                  value={fmt_datetime_local(@custom_to, @tz)}
                  class="pgash-input"
                  step="1"
                  required
                />
              </form>
            <% end %>
          </div>
        </div>

        <div>
          <label for="pgash-compare-select" class="form-label text-muted small mb-1 d-block">
            Compare with
          </label>
          <form id="pgash-compare-form" phx-change="set_compare" class="d-inline-block">
            <select
              id="pgash-compare-select"
              name="compare"
              class="pgash-input"
              title="Show what changed between the window and an earlier one of the same length"
            >
              <option value="" selected={is_nil(@compare)}>Nothing</option>
              <option
                :for={{label, value} <- @compare_options}
                value={value}
                selected={value == @compare}
              >
                {label}
              </option>
            </select>
          </form>
        </div>

        <div>
          <label class="form-label text-muted small mb-1 d-block">Timezone</label>
          <form id="pgash-tz-form" phx-change="select_tz" class="d-inline-block">
            <select
              name="tz"
              class="pgash-input"
              title="Display timezone — used for all rendered times and the custom-window picker"
            >
              <option :for={zone <- @available_tzs} value={zone} selected={zone == @tz}>
                {zone}
              </option>
            </select>
          </form>
        </div>
      </div>

      <div>
        <label class="form-label text-muted small mb-1 d-block">Sampler</label>
        <div class="d-flex align-items-center pgash-gap-2">
          <.sampler_controls sampler={@sampler} paused?={@paused?} allow_pause?={@allow_pause?} />
        </div>
      </div>

      <div :if={@custom_error} class="alert alert-warning py-1 px-2 small mt-3 mb-0">
        {@custom_error}
      </div>
      <div :if={@pause_error} class="alert alert-warning py-1 px-2 small mt-3 mb-0">
        Sampling was not changed: {@pause_error}
      </div>
    </div>
    """
  end

  attr :sampler, :map, required: true
  attr :paused?, :boolean, required: true
  attr :allow_pause?, :boolean, required: true

  defp sampler_controls(assigns) do
    ~H"""
    <small
      class="text-muted mr-2"
      title={
        @sampler.available? &&
          "Set with :sampler_interval. pg_ash refuses a change while it holds history."
      }
    >
      {if @sampler.available?, do: sample_rate_label(@sampler), else: @sampler.note}{if @paused?,
        do: " · paused"}
    </small>

    <button
      :if={@allow_pause? and @paused?}
      type="button"
      phx-click="sampler_resume"
      class="pgash-btn pgash-btn-success"
      title="Sample again, on whichever node does it"
    >
      ▶ Resume
    </button>
    <button
      :if={@allow_pause? and not @paused?}
      type="button"
      phx-click="sampler_pause"
      class="pgash-btn pgash-btn-warning"
      title="Stop sampling for everyone until it is resumed, also through restarts"
    >
      ⏸ Pause
    </button>
    """
  end
end
