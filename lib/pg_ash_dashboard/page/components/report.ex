defmodule PgAshDashboard.Page.Components.Report do
  @moduledoc """
  ASH-style postmortem report — a static, shareable single-page summary
  of a chosen window. Modeled on Oracle's ASH report: header, top wait
  events, top queries, "Top SQL with their top events" (nested), "Top
  events with their top SQL" (nested), and an activity strip showing the
  dominant wait per sub-bucket.

  All sections render from data assembled in `PgAshDashboard.Page` —
  no extra reader calls happen here. Designed to be screenshottable /
  copy-pasteable in incident chat.
  """
  use Phoenix.Component

  import PgAshDashboard.Page.Format,
    only: [
      fmt_dec: 1,
      fmt_secs: 1,
      fmt_pct: 1,
      fmt_pct_value: 1,
      format_custom_window: 3,
      trim_text: 2
    ]

  alias PgAshDashboard.Page.Components.{Shared, WaitEvents}

  attr :bucket_label, :string, required: true
  attr :window_from, :any, required: true
  attr :window_to, :any, required: true
  attr :tz, :string, required: true
  attr :summary, :map, required: true
  attr :cpu_wait, :map, required: true
  attr :top_waits, :list, required: true
  attr :top_queries, :list, required: true
  attr :top_query_waits, :list, required: true
  attr :top_event_queries, :list, required: true
  attr :wait_series, :map, required: true
  attr :load_report, :any, default: nil
  attr :vcpus, :any, default: nil
  attr :query_path_fn, :any, default: nil

  def report(assigns) do
    ~H"""
    <div class="card mb-3">
      <div class="card-body">
        <h5 class="card-title mb-3">
          ASH report — {format_custom_window(@window_from, @window_to, @tz)}
          <Shared.hint text="Static, shareable summary for a chosen window — modeled on Oracle's ASH report. Take a screenshot or copy a link with the window in the URL and paste it in incident chat." />
        </h5>

        <.report_header summary={@summary} cpu_wait={@cpu_wait} />
      </div>
    </div>

    <.load_by_class load_report={@load_report} vcpus={@vcpus} />

    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Top wait events
          <Shared.hint text="The headline ranking. What backends spent their active time on, in this window." />
        </h6>
        <table class="table table-sm table-striped mb-0">
          <thead>
            <tr>
              <th>Event</th>
              <th class="text-right">Backend-seconds</th>
              <th>Distribution</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- Enum.take(@top_waits, 10)}>
              <td><WaitEvents.event_link event={row["wait_event"]} /></td>
              <td class="text-right">{fmt_secs(row["backend_seconds"])}</td>
              <td><Shared.pct_bar pct={row["pct"]} event={row["wait_event"]} /></td>
            </tr>
            <tr :if={@top_waits == []}>
              <td colspan="3" class="text-muted">no activity in window</td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>

    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Top queries
          <Shared.hint text="Queries ranked by share of activity in the window. Same logical query (matching query_id) is summed across pg_stat_statements rows." />
        </h6>
        <table class="table table-sm table-striped mb-0">
          <thead>
            <tr>
              <th class="text-right">%</th>
              <th class="text-right">Backend-seconds</th>
              <th>Query</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- Enum.take(@top_queries, 10)}>
              <td class="text-right">{fmt_pct(row["pct"])}</td>
              <td class="text-right">{fmt_secs(row["backend_seconds"])}</td>
              <td>
                <Shared.query_cell text={row["query_text"]} expanded />
                <.detail_link query_id={row["query_id"]} query_path_fn={@query_path_fn} />
              </td>
            </tr>
            <tr :if={@top_queries == []}>
              <td colspan="3" class="text-muted">no activity in window</td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>

    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Top SQL with their top events
          <Shared.hint text="For each top query, what wait events it ran into. 'Lock' here means this specific query waited on locks; 'Client' means it spent time waiting on the client; etc." />
        </h6>
        <p class="text-muted small mb-3">
          For each top query, the wait events it spent the most time on.
        </p>
        <%= for entry <- @top_query_waits do %>
          <div class="mb-3">
            <div class="small text-muted mb-1">
              {fmt_pct(entry.pct)} · {fmt_secs(entry.backend_seconds)} backend-seconds
              <.detail_link query_id={entry.query_id} query_path_fn={@query_path_fn} />
            </div>
            <pre class="mb-2 small text-monospace pgash-q-full">{entry.query_text}</pre>
            <table class="table table-sm mb-0">
              <thead>
                <tr>
                  <th>Wait event</th>
                  <th class="text-right">Backend-seconds</th>
                  <th>% of query</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={w <- entry.waits}>
                  <td><WaitEvents.event_link event={w["wait_event"]} /></td>
                  <td class="text-right">{fmt_secs(w["backend_seconds"])}</td>
                  <td><Shared.pct_bar pct={w["pct"]} event={w["wait_event"]} /></td>
                </tr>
                <tr :if={entry.waits == []}>
                  <td colspan="3" class="text-muted">no waits recorded</td>
                </tr>
              </tbody>
            </table>
          </div>
        <% end %>
        <p :if={@top_query_waits == []} class="text-muted small mb-0">
          No top queries to break down.
        </p>
      </div>
    </div>

    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Top events with their top SQL
          <Shared.hint text="The inverse view. For each top wait event, which queries caused it. Lets you go from 'we have a Lock problem' to 'these are the queries that were waiting on locks.'" />
        </h6>
        <p class="text-muted small mb-3">
          For each top wait event, the queries that contributed most to it.
        </p>
        <%= for entry <- @top_event_queries do %>
          <div class="mb-3">
            <div class="mb-1">
              <WaitEvents.event_link event={entry.event} />
              <span class="text-muted small">
                · {fmt_pct(entry.pct)} · {fmt_secs(entry.backend_seconds)} backend-seconds
              </span>
            </div>
            <table class="table table-sm mb-0">
              <thead>
                <tr>
                  <th class="text-right">% of event</th>
                  <th class="text-right">Backend-seconds</th>
                  <th>Query</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={q <- entry.queries}>
                  <td class="text-right">{fmt_pct(q["pct"])}</td>
                  <td class="text-right">{fmt_secs(q["backend_seconds"])}</td>
                  <td>
                    <Shared.query_cell text={q["query_text"]} expanded />
                    <.detail_link query_id={q["query_id"]} query_path_fn={@query_path_fn} />
                  </td>
                </tr>
                <tr :if={entry.queries == []}>
                  <td colspan="3" class="text-muted">no queries recorded</td>
                </tr>
              </tbody>
            </table>
          </div>
        <% end %>
        <p :if={@top_event_queries == []} class="text-muted small mb-0">
          No top events to break down.
        </p>
      </div>
    </div>

    <div :if={@wait_series.events != []} class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Activity strip — dominant wait per {@bucket_label} bucket
          <Shared.hint text="Same per-event sparklines as the Timeline tab, embedded here so the report is self-contained." />
        </h6>
        <p class="text-muted small mb-2">
          Each row is one bucket. The dominant column shows the wait event with
          the most activity in that bucket; sparkline shows that event's
          intensity across the window.
        </p>
        <table class="table table-sm table-borderless mb-0">
          <thead>
            <tr>
              <th class="text-muted small">Wait event (ranked by total)</th>
              <th class="text-right text-muted small">Peak AAS</th>
              <th class="text-muted small w-100">Sparkline</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={s <- @wait_series.events}>
              <td><WaitEvents.event_link event={s.event} class="small" /></td>
              <td class="text-right small">{fmt_dec(s.peak)}</td>
              <td class="w-100">
                <span class="pgash-bar">{s.sparkline}</span>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  @load_classes [
    {"cpu", "CPU"},
    {"io", "IO"},
    {"lock", "Lock"},
    {"lwlock", "LWLock"},
    {"ipc", "IPC"},
    {"buffer", "Buffer"},
    {"total", "Total"}
  ]

  attr :load_report, :any, required: true
  attr :vcpus, :any, required: true

  defp load_by_class(assigns) do
    assigns = assign(assigns, :classes, @load_classes)

    ~H"""
    <div class="card mb-3" id="pgash-load-by-class">
      <div class="card-body">
        <h6 class="card-title">
          Load by wait class
          <Shared.hint text="Average active sessions per wait class at one-minute resolution, from pg_ash's load report. Only classes that are database load are counted: sessions waiting on the client, idle in a transaction or sleeping are left out, so Total can be lower than AAS above." />
          <small :if={@load_report} class="text-muted">
            · {@load_report["coverage"]["minutes_with_data"]} of {@load_report["coverage"][
              "minutes_expected"
            ]} minutes with data
          </small>
        </h6>
        <table :if={@load_report} class="table table-sm table-striped mb-0">
          <thead>
            <tr>
              <th>Class</th>
              <th class="text-right">Average</th>
              <th class="text-right">p99 minute</th>
              <th class="text-right">Worst minute</th>
              <th
                :if={@vcpus}
                class="text-right"
                title="Worst minute as a share of the configured CPU cores"
              >
                Worst minute / {@vcpus} vCPUs
              </th>
            </tr>
          </thead>
          <tbody>
            <tr
              :for={{key, label} <- @classes}
              data-class={key}
              class={key == "total" && "font-weight-bold"}
            >
              <td>{label}</td>
              <td class="text-right">{fmt_dec(@load_report["aas_avg"][key])}</td>
              <td class="text-right">{fmt_dec(@load_report["aas_p99"][key])}</td>
              <td class="text-right">{fmt_dec(@load_report["aas_worst1m"][key])}</td>
              <td :if={@vcpus} class="text-right">
                {capacity_share(@load_report["aas_worst1m"][key], @vcpus)}
              </td>
            </tr>
          </tbody>
        </table>
        <p :if={!@load_report} class="text-muted mb-0 small">
          No minute rollup covers this window yet. The rollup runs once a minute and only for minutes that have ended.
        </p>
      </div>
    </div>
    """
  end

  defp capacity_share(aas, vcpus) when is_number(aas),
    do: fmt_pct_value(Float.round(aas * 100 / vcpus, 1))

  defp capacity_share(_aas, _vcpus), do: "—"

  attr :summary, :map, required: true
  attr :cpu_wait, :map, required: true

  defp report_header(assigns) do
    ~H"""
    <table class="table table-sm mb-0">
      <tbody>
        <tr>
          <th class="font-weight-normal text-muted">AAS (avg active sessions)</th>
          <td><code>{aas_value(@summary)}</code></td>
        </tr>
        <tr>
          <th class="font-weight-normal text-muted">CPU / Wait split</th>
          <td><code>{cpu_wait_value(@cpu_wait)}</code></td>
        </tr>
        <tr>
          <th class="font-weight-normal text-muted">Backend-seconds</th>
          <td><code>{fmt_secs(@summary["backend_seconds"])}</code></td>
        </tr>
        <tr>
          <th class="font-weight-normal text-muted">Top wait</th>
          <td><code>{@summary["top_wait_1"] || "—"}</code></td>
        </tr>
        <tr>
          <th class="font-weight-normal text-muted">Top query</th>
          <td><code>{trim_text(@summary["top_query_1"], 100)}</code></td>
        </tr>
      </tbody>
    </table>
    """
  end

  defp aas_value(%{"avg_aas" => v}) when is_number(v), do: fmt_dec(v)
  defp aas_value(_), do: "—"

  defp cpu_wait_value(%{cpu_pct: nil}), do: "—"

  defp cpu_wait_value(%{cpu_pct: cpu, wait_pct: wait, top_wait: top_wait}) do
    suffix = if top_wait, do: " (#{top_wait})", else: ""
    "#{fmt_pct_value(cpu)} CPU · #{fmt_pct_value(wait)} Wait#{suffix}"
  end

  defp cpu_wait_value(_), do: "—"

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
