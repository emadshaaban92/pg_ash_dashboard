defmodule PgAshDashboard.Page.Components.Shared do
  @moduledoc "Function components shared across multiple panels."
  use Phoenix.Component

  import PgAshDashboard.Page.Format, only: [fmt_pct: 1, pct_clamped: 1]

  attr :text, :string, required: true

  @doc """
  Inline "?" pill next to a section title. Hover for the full explanation.
  Use as `<.hint text="..."/>`.
  """
  def hint(assigns) do
    ~H"""
    <span
      class="badge pgash-badge pgash-help ml-1 align-middle"
      title={@text}
    >
      ?
    </span>
    """
  end

  attr :text, :any, required: true
  attr :expanded, :boolean, default: false

  @doc """
  Single-line preview by default; full wrapped text when the row is expanded.
  `overflow-wrap: anywhere` lets long unbroken identifiers (param markers,
  generated column lists, UUIDs) break inside the column instead of pushing
  the whole table wider than its container.
  """
  def query_cell(assigns) do
    ~H"""
    <%= cond do %>
      <% is_nil(@text) -> %>
        <span class="text-muted">—</span>
      <% @expanded -> %>
        <pre class="mb-0 small text-monospace pgash-q-full">{@text}</pre>
      <% true -> %>
        <div class="small text-monospace pgash-q-preview" title={@text}>{@text}</div>
    <% end %>
    """
  end

  attr :pct, :any, required: true
  attr :event, :any, default: nil

  @doc """
  A horizontal percentage bar with the value overlaid as a label. Width
  is set via SVG `<rect width>` rather than inline CSS so it survives
  LiveDashboard's strict CSP (`style-src-attr` has no `'unsafe-inline'`).
  Replaces the older textual block-character bar from `ash._bar()`,
  which scaled to the result-set max — making the top row always look
  100% full regardless of its actual percentage.

  When `event` is given, the bar fill picks up the per-type colour
  from `WaitEvents.bar_class/1`, mirroring upstream pg_ash's
  `_wait_color()` palette so the web bar matches pspg / terminal
  output. Without an event the bar falls back to neutral gray.
  """
  def pct_bar(assigns) do
    assigns =
      assigns
      |> assign(:width, pct_clamped(assigns.pct))
      |> assign(:bar_class, PgAshDashboard.Page.Components.WaitEvents.bar_class(assigns.event))

    ~H"""
    <div class="pgash-pct-bar">
      <svg
        class={["pgash-pct-bar-svg", @bar_class]}
        viewBox="0 0 100 1"
        preserveAspectRatio="none"
        aria-hidden="true"
      >
        <rect x="0" y="0" width={@width} height="1"></rect>
      </svg>
      <span class="pgash-pct-bar-label">{fmt_pct(@pct)}</span>
    </div>
    """
  end
end
