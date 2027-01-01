defmodule PgAshDashboard.Page.Components.WaitEvents do
  @moduledoc """
  Helpers for rendering wait events with explanations.

  - Wait event TYPES (`Lock`, `LWLock`, `IO`, etc.) get short inline
    tooltips. Only ~10 categories, low maintenance.
  - Individual wait event NAMES become external links to the relevant
    Postgres documentation table. There are ~150 distinct events and
    they grow per Postgres release; let pg keep that table current
    instead of duplicating it here.
  """
  use Phoenix.Component

  @docs_base "https://www.postgresql.org/docs/current/monitoring-stats.html"

  # Wait event type → Postgres docs anchor for the table that lists every
  # event in that type. `nil` for synthetic types pg_ash adds (CPU*, IdleTx).
  @type_anchors %{
    "Lock" => "WAIT-EVENT-LOCK-TABLE",
    "LWLock" => "WAIT-EVENT-LWLOCK-TABLE",
    "IO" => "WAIT-EVENT-IO-TABLE",
    "Client" => "WAIT-EVENT-CLIENT-TABLE",
    "IPC" => "WAIT-EVENT-IPC-TABLE",
    "Activity" => "WAIT-EVENT-ACTIVITY-TABLE",
    "Timeout" => "WAIT-EVENT-TIMEOUT-TABLE",
    "BufferPin" => "WAIT-EVENT-BUFFERPIN-TABLE",
    "Extension" => "WAIT-EVENT-EXTENSION-TABLE"
  }

  # Plain-English summary of each category. Shown as a hover tooltip on
  # the type label in the Top-by-type panel.
  @type_descriptions %{
    "Lock" =>
      "Heavyweight lock waits — row, table, transaction-id locks. Sustained activity here means transactions are blocking each other.",
    "LWLock" =>
      "Lightweight lock waits — Postgres-internal synchronization. Usually fast; sustained activity points to a hot internal resource.",
    "IO" =>
      "Disk reads or writes. High activity = disk-bound (slow disk, cold cache, or very large scans).",
    "Client" =>
      "Waiting on the client — receiving the next query or sending results. Frequently `Client:ClientRead` for idle-in-transaction or chatty clients.",
    "IPC" =>
      "Inter-process communication — checkpoints, replication, parallel-worker coordination, message-queue waits.",
    "Activity" =>
      "Backend is parked in its main loop (autovacuum launcher, walwriter, etc.). Mostly noise; usually safe to ignore.",
    "Timeout" => "Backend is intentionally paused — `pg_sleep`, statement timeouts, etc.",
    "BufferPin" =>
      "Waiting to acquire a buffer pin. Rare — usually only during VACUUM / CREATE INDEX CONCURRENTLY.",
    "Extension" => "Wait events emitted by Postgres extensions.",
    "CPU*" =>
      "pg_ash's synthetic label for backends actively running on CPU (no wait event reported). Not from Postgres — added by the sampler so on-CPU time has a name.",
    "IdleTx" =>
      "pg_ash's synthetic label for `idle in transaction` connections. These hold the locks they took and block VACUUM."
  }

  attr :type, :string, required: true

  @doc """
  Renders a wait event type with a hover-tooltip explanation. Use in panels
  that group rows by type (e.g. the Top by type table).
  """
  def type_label(assigns) do
    description = Map.get(@type_descriptions, assigns.type, "Wait event type.")
    assigns = Map.put(assigns, :description, description)

    ~H"""
    <code title={@description}>{@type}</code>
    """
  end

  attr :event, :string, required: true
  attr :class, :string, default: nil

  @doc """
  Renders a wait event name. Real Postgres events become links to the
  relevant docs table; synthetic events (`CPU*`, `IdleTx`) get a tooltip
  but no link, since they're invented by pg_ash and not in Postgres docs.
  """
  def event_link(assigns) do
    {href, tooltip} = classify(assigns.event)
    assigns = Map.merge(assigns, %{href: href, tooltip: tooltip})

    ~H"""
    <%= if @href do %>
      <a href={@href} target="_blank" rel="noopener noreferrer" title={@tooltip} class={@class}>
        <code>{@event}</code>
      </a>
    <% else %>
      <code title={@tooltip} class={@class}>{@event}</code>
    <% end %>
    """
  end

  defp classify(nil), do: {nil, "(no wait event reported — usually means on CPU)"}

  defp classify(event) when is_binary(event) do
    type = type_of(event)
    anchor = Map.get(@type_anchors, type)
    description = Map.get(@type_descriptions, type, "Wait event.")

    tooltip =
      if anchor,
        do: "#{description} Click for the Postgres docs table.",
        else: description

    href = if anchor, do: @docs_base <> "#" <> anchor, else: nil

    {href, tooltip}
  end

  defp classify(_), do: {nil, ""}

  defp type_of(event) do
    case String.split(event, ":", parts: 2) do
      [type, _rest] -> type
      [type] -> type
    end
  end

  # Mirrors `ash._wait_color()` in the vendored install SQL — same per-type
  # palette so the web bar matches the colours of pspg / terminal output.
  @bar_classes %{
    "CPU*" => "pgash-bar-cpu",
    "IdleTx" => "pgash-bar-idletx",
    "IO" => "pgash-bar-io",
    "Lock" => "pgash-bar-lock",
    "LWLock" => "pgash-bar-lwlock",
    "IPC" => "pgash-bar-ipc",
    "Client" => "pgash-bar-client",
    "Timeout" => "pgash-bar-timeout",
    "BufferPin" => "pgash-bar-bufferpin",
    "Activity" => "pgash-bar-activity",
    "Extension" => "pgash-bar-extension"
  }

  @default_bar_class "pgash-bar-other"

  @doc """
  CSS class for the percentage-bar fill, keyed by wait event or wait
  event type. Mirrors upstream pg_ash's `_wait_color()` palette so the
  web UI stays visually consistent with the terminal/pspg output.
  Accepts a bare type (`"Lock"`) or a full event (`"Lock:tuple"`).
  """
  def bar_class(nil), do: @default_bar_class

  def bar_class(event) when is_binary(event) do
    Map.get(@bar_classes, type_of(event), @default_bar_class)
  end

  def bar_class(_), do: @default_bar_class
end
