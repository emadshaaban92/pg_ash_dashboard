defmodule PgAshDashboard.Page.Components.Timeline do
  @moduledoc "Bucketed timeline chart with per-bucket sample drill-down."
  use Phoenix.Component

  import PgAshDashboard.Page.Format,
    only: [
      fmt_int: 1,
      format_full_time: 2,
      format_sample_time: 2,
      sample_selected?: 2,
      timeline_empty_msg: 1,
      window_caption: 1
    ]

  import PgAshDashboard.Page.Reductions, only: [section_caption: 1]

  alias PgAshDashboard.Page.Components.{Shared, WaitEvents}

  attr :range_label, :string, required: true
  attr :bucket_label, :string, required: true
  attr :summary, :map, required: true
  attr :timeline_legend, :list, required: true
  attr :timeline_buckets, :list, required: true
  attr :selected_sample_ts, :any, required: true
  attr :sample_drill, :list, required: true
  attr :tz, :string, required: true
  attr :query_path_fn, :any, default: nil

  def card(assigns) do
    ~H"""
    <div class="card mb-3">
      <div class="card-body">
        <h6 class="card-title">
          Timeline — {window_caption(@range_label)}
          <Shared.hint text="Active backends bucketed over time. Each row is one bucket; the colored glyph bar shows the proportion of top wait events in that bucket. Click a row to see every sample tick inside it." />
          <small class="text-muted">· {@bucket_label} buckets{section_caption(@summary)}</small>
        </h6>
        <div :if={@timeline_legend != []} class="mb-2 small">
          <span class="text-muted mr-2">Legend:</span>
          <span :for={{sym, name} <- @timeline_legend} class="mr-3">
            <span class={["text-monospace", WaitEvents.bar_class(name)]}>{sym}</span>
            <WaitEvents.event_link event={name} class="text-muted" />
          </span>
        </div>
        <table :if={@timeline_buckets != []} class="table table-sm table-borderless mb-0">
          <thead>
            <tr>
              <th class="text-muted small">Time</th>
              <th class="text-right text-muted small">Active</th>
              <th class="text-muted small">Distribution</th>
              <th class="text-muted small">Detail</th>
            </tr>
          </thead>
          <tbody>
            <%= for b <- Enum.reverse(@timeline_buckets) do %>
              <% selected? = sample_selected?(@selected_sample_ts, b.ts) %>
              <tr
                phx-click="select_sample"
                phx-value-ts={b.ts_iso}
                class={["pgash-clickable", selected? && "table-active"]}
              >
                <td>
                  <code class="small">
                    {if selected?, do: "▾ ", else: "▸ "}{b.time}
                  </code>
                </td>
                <td class="text-right small">{b.active}</td>
                <td>
                  <span class="pgash-bar">{b.bar_html}</span>
                </td>
                <td class="small text-muted">{b.detail}</td>
              </tr>
              <tr :if={selected?}>
                <td></td>
                <td colspan="3" class="pgash-nested">
                  <.sample_drill_table
                    ts={b.ts}
                    rows={@sample_drill}
                    tz={@tz}
                    query_path_fn={@query_path_fn}
                  />
                </td>
              </tr>
            <% end %>
          </tbody>
        </table>
        <p :if={@timeline_buckets == []} class="text-muted mb-0 small">
          {timeline_empty_msg(@range_label)}
        </p>
      </div>
    </div>
    """
  end

  attr :ts, :any, required: true
  attr :rows, :list, required: true
  attr :tz, :string, required: true
  attr :query_path_fn, :any, default: nil

  defp sample_drill_table(assigns) do
    ~H"""
    <div class="small mb-1 text-muted">
      Bucket starting at <code>{format_full_time(@ts, @tz)}</code>
      — every sample tick recorded inside it:
    </div>
    <table :if={@rows != []} class="table table-sm mb-0">
      <thead>
        <tr>
          <th>Time</th>
          <th>Database</th>
          <th
            class="text-right"
            title="Number of backends running this (wait_event, query_id) combo at this exact sample tick."
          >
            Backends
          </th>
          <th>Wait event</th>
          <th>Query</th>
        </tr>
      </thead>
      <tbody>
        <tr :for={row <- @rows}>
          <td><code class="small">{format_sample_time(row["sample_time"], @tz)}</code></td>
          <td><code class="small">{row["database_name"]}</code></td>
          <td class="text-right">{fmt_int(row["active_backends"])}</td>
          <td><WaitEvents.event_link event={row["wait_event"] || "CPU*"} class="small" /></td>
          <td>
            <Shared.query_cell text={row["query_text"]} expanded />
            <.detail_link query_id={row["query_id"]} query_path_fn={@query_path_fn} />
          </td>
        </tr>
      </tbody>
    </table>
    <p :if={@rows == []} class="text-muted small mb-0">
      No sample recorded inside this bucket — pg_ash only writes rows when the sampler observed at least one active backend.
    </p>
    """
  end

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
