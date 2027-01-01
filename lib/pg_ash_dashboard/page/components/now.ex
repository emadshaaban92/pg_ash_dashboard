defmodule PgAshDashboard.Page.Components.Now do
  @moduledoc """
  The Now tab: the server's sessions at this moment, read from
  `pg_stat_activity` rather than from samples. Read-only.
  """
  use Phoenix.Component

  import PgAshDashboard.Page.Format, only: [fmt_duration: 1]

  alias PgAshDashboard.Page.Components.{Shared, WaitEvents}

  attr :now, :map, required: true
  attr :query_path_fn, :any, default: nil

  def panel(assigns) do
    ~H"""
    <div :if={@now.error} class="alert alert-warning">
      Could not read pg_stat_activity: {@now.error}
    </div>

    <div class="card mb-3" id="pgash-blocking">
      <div class="card-body">
        <h6 class="card-title">
          Blocking right now
          <Shared.hint text="Sessions waiting on a lock, each listed under the session that holds it. A session at the left edge waits on nobody: it is the one to look at. If it does say what it waits on, the sessions wait on each other: a deadlock, which Postgres ends by itself. This is what Postgres reports at this moment (pg_blocking_pids), not a guess from samples." />
          <small class="text-muted">
            · {@now.blocked_count} blocked · refreshes with the page
          </small>
        </h6>
        <div class="table-responsive">
          <table :if={@now.tree != []} class="table table-sm mb-0">
            <thead>
              <tr>
                <th>Session</th>
                <th>Database</th>
                <th>User · application</th>
                <th>State</th>
                <th class="text-right" title="How long this session has waited for its lock">
                  Waiting
                </th>
                <th class="text-right" title="How long this session's transaction has been open">
                  In transaction
                </th>
                <th>Query</th>
              </tr>
            </thead>
            <tbody>
              <tr
                :for={row <- @now.tree}
                data-pid={row.session["pid"]}
                data-role={if row.depth == 0, do: "blocker", else: "blocked"}
              >
                <td class="text-nowrap">
                  <span class="text-muted">{String.duplicate("　", row.depth)}{if row.depth > 0,
                    do: "└ "}</span>
                  <code>{row.session["pid"]}</code>
                  <span :if={row.depth == 0} class="badge badge-danger ml-1">
                    blocks {row.blocking}
                  </span>
                  <span
                    :if={row.also_blocked_by != []}
                    class="small text-muted"
                    title="This session waits on these sessions"
                  >
                    {if row.depth == 0, do: "waits on", else: "also waits on"} {Enum.join(
                      row.also_blocked_by,
                      ", "
                    )}
                  </span>
                </td>
                <%= if row.session["unseen?"] do %>
                  <td colspan="6" class="text-muted small">
                    not visible to this role, or a prepared transaction
                  </td>
                <% else %>
                  <td><code class="small">{row.session["database_name"]}</code></td>
                  <td class="small">{who(row.session)}</td>
                  <td class="small"><.state session={row.session} /></td>
                  <td class="text-right small">{fmt_duration(row.session["wait_seconds"])}</td>
                  <td class="text-right small">{fmt_duration(row.session["xact_seconds"])}</td>
                  <td class="pgash-q-cell">
                    <.query session={row.session} query_path_fn={@query_path_fn} />
                  </td>
                <% end %>
              </tr>
            </tbody>
          </table>
        </div>
        <p :if={@now.tree == []} class="text-muted mb-0 small">Nothing is blocked.</p>
      </div>
    </div>

    <div class="card mb-3" id="pgash-idle-in-transaction">
      <div class="card-body">
        <h6 class="card-title">
          Idle in a transaction
          <Shared.hint text="Sessions that opened a transaction and are doing nothing in it. They keep every lock they took, so an old one is the usual root of a blocking chain." />
        </h6>
        <div class="table-responsive">
          <table :if={@now.idle_in_transaction != []} class="table table-sm mb-0">
            <thead>
              <tr>
                <th>Session</th>
                <th>Database</th>
                <th>User · application</th>
                <th class="text-right">In transaction</th>
                <th class="text-right">Idle for</th>
                <th class="text-right">Blocks</th>
                <th>Last query</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={session <- @now.idle_in_transaction} data-pid={session["pid"]}>
                <td><code>{session["pid"]}</code></td>
                <td><code class="small">{session["database_name"]}</code></td>
                <td class="small">{who(session)}</td>
                <td class="text-right small">{fmt_duration(session["xact_seconds"])}</td>
                <td class="text-right small">{fmt_duration(session["state_seconds"])}</td>
                <td class={[
                  "text-right small",
                  session["blocking"] > 0 && "pgash-delta-up font-weight-bold"
                ]}>
                  {session["blocking"]}
                </td>
                <td class="pgash-q-cell">
                  <.query session={session} query_path_fn={@query_path_fn} />
                </td>
              </tr>
            </tbody>
          </table>
        </div>
        <p :if={@now.idle_in_transaction == []} class="text-muted mb-0 small">
          No session is idle in a transaction.
        </p>
      </div>
    </div>

    <div class="card mb-3" id="pgash-longest-running">
      <div class="card-body">
        <h6 class="card-title">
          Longest running
          <Shared.hint text="Active sessions by how long their current statement has run." />
        </h6>
        <div class="table-responsive">
          <table :if={@now.longest_running != []} class="table table-sm mb-0">
            <thead>
              <tr>
                <th>Session</th>
                <th>Database</th>
                <th>User · application</th>
                <th>Waiting on</th>
                <th class="text-right">Running for</th>
                <th>Query</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={session <- @now.longest_running} data-pid={session["pid"]}>
                <td><code>{session["pid"]}</code></td>
                <td><code class="small">{session["database_name"]}</code></td>
                <td class="small">{who(session)}</td>
                <td class="small"><WaitEvents.event_link event={wait_event(session)} /></td>
                <td class="text-right small">{fmt_duration(session["query_seconds"])}</td>
                <td class="pgash-q-cell">
                  <.query session={session} query_path_fn={@query_path_fn} />
                </td>
              </tr>
            </tbody>
          </table>
        </div>
        <p :if={@now.longest_running == []} class="text-muted mb-0 small">
          No other session is running a statement.
        </p>
      </div>
    </div>
    """
  end

  attr :session, :map, required: true

  defp state(assigns) do
    ~H"""
    {@session["state"] || "—"}
    <span :if={@session["blocked_by"] != []} class="text-muted">
      · <WaitEvents.event_link event={wait_event(@session)} />
      <span :if={@session["lock_mode"]}>({@session["lock_mode"]})</span>
    </span>
    """
  end

  attr :session, :map, required: true
  attr :query_path_fn, :any, required: true

  defp query(assigns) do
    ~H"""
    <Shared.query_cell text={@session["query"]} />
    <.link
      :if={@query_path_fn && @session["query_id"]}
      patch={@query_path_fn.(@session["query_id"])}
      class="small text-decoration-none"
      title="Open the per-query detail tab"
    >
      ↗
    </.link>
    """
  end

  defp who(session) do
    [session["user_name"], session["application_name"]]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  defp wait_event(%{"wait_event_type" => nil}), do: "CPU*"
  defp wait_event(%{"wait_event_type" => type, "wait_event" => event}), do: "#{type}:#{event}"
end
