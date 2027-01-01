defmodule PgAshDashboard.Page do
  @moduledoc """
  LiveDashboard page for pg_ash. Coordinates the LiveView lifecycle and
  data loading; per-panel rendering lives under
  `PgAshDashboard.Page.Components.*` and pure helpers under
  `PgAshDashboard.Page.Format` / `.Reductions`.

  The tab (`?nav=`), the window (`?range=`, or `?from=`/`?to=` for a custom
  one) and the baseline it is compared with (`?compare=`) are all in the URL,
  so a link reproduces the view. Each tab loads only what it draws, to keep
  refresh cost bounded.

  Mount with:

      additional_pages: [
        pg_ash: {PgAshDashboard.Page, repo: MyApp.Repo}
      ]

  Options:

    * `:repo` - required. What the page reads through, and whose workers it
      shows: the one given to `PgAshDashboard`.
    * `:title` - the name in the dashboard's menu, `"pg_ash"` by default. Tells
      the pages of several databases apart.
    * `:vcpus` - how many CPU cores the database server has. Postgres cannot
      report it, so the capacity line is drawn only when this is set. A router
      is compiled before the server is known, so it can also be a
      `{module, function, args}` that is called when the dashboard is opened,
      such as `{Application, :get_env, [:my_app, :database_vcpus]}`.
    * `:allow_pause?` - whether the page has the button that pauses sampling
      (`PgAshDashboard.pause/1`), for everyone who can open it. `true` by default.
    * `:default_tz` - the timezone times are shown in, `"Etc/UTC"` by default.
    * `:available_tzs` - the timezones to choose from. The default one and
      `"Etc/UTC"` unless given. Any but UTC needs a timezone database.
  """

  use Phoenix.LiveDashboard.PageBuilder

  alias PgAshDashboard.Page.Components.{
    Compare,
    Diagnosis,
    Glossary,
    Header,
    Health,
    Internals,
    LoadChart,
    Now,
    Queries,
    QueryDetail,
    RawActivity,
    Report,
    Styles,
    Summary,
    Timeline,
    WaitSeries,
    Waits
  }

  alias PgAshDashboard.Page.{Loader, Options, Window}
  alias PgAshDashboard.Reports

  @tabs [
    {"overview", "Overview"},
    {"now", "Now"},
    {"timeline", "Timeline"},
    {"internals", "Internals"},
    {"report", "Report"},
    {"query", "Query"},
    {"glossary", "Glossary"}
  ]
  @default_nav "overview"
  @valid_navs Enum.map(@tabs, fn {n, _} -> n end)

  @impl true
  def init(opts), do: {:ok, Options.validate!(opts)}

  @impl true
  def menu_link(%{title: title}, _capabilities), do: {:ok, title}

  @impl true
  def mount(_params, session, socket) do
    socket =
      socket
      |> assign(:repo, session.repo)
      |> assign(:vcpus, session.vcpus)
      |> assign(:allow_pause?, session.allow_pause?)
      |> assign(:default_tz, session.default_tz)
      |> assign(:available_tzs, session.available_tzs)
      |> assign(:show_status_details, false)
      |> assign(:show_samples, false)
      |> assign(:pause_error, nil)

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _url, socket) do
    nav = if params["nav"] in @valid_navs, do: params["nav"], else: @default_nav
    tz = decode_tz(params["tz"], socket.assigns)
    {range, custom_from, custom_to, custom_error} = Window.from_params(params)
    compare = if Window.compare?(params["compare"]), do: params["compare"]

    socket =
      socket
      |> assign(:nav, nav)
      |> assign(:tz, tz)
      |> assign(:range, range)
      |> assign(:custom_from, custom_from)
      |> assign(:custom_to, custom_to)
      |> assign(:custom_error, custom_error)
      |> assign(:compare, compare)
      |> assign(:pause_error, nil)
      |> reset_drill_selections()
      |> assign(:detail_query_id, Reports.parse_query_id(params["query_id"]))
      |> assign(:detail_selected_wait, nil)
      |> load_data()

    {:noreply, socket}
  end

  @impl true
  def handle_refresh(socket), do: {:noreply, load_data(socket)}

  @impl true
  def handle_event("set_range", %{"range" => "custom"}, socket) do
    window = Window.default_custom(socket.assigns.range)
    {:noreply, push_patch(socket, to: dashboard_path(socket, Window.to_params(window)))}
  end

  def handle_event("set_range", %{"range" => range}, socket) do
    if Window.range?(range) do
      extra = [range: range, from: nil, to: nil]
      {:noreply, push_patch(socket, to: dashboard_path(socket, extra))}
    else
      {:noreply, socket}
    end
  end

  def handle_event("set_compare", %{"compare" => compare}, socket) do
    compare = if Window.compare?(compare), do: compare
    {:noreply, push_patch(socket, to: dashboard_path(socket, compare: compare))}
  end

  def handle_event("apply_custom", %{"from" => from_raw, "to" => to_raw}, socket) do
    case Window.parse_custom(from_raw, to_raw, socket.assigns.tz) do
      {:ok, window} ->
        {:noreply, push_patch(socket, to: dashboard_path(socket, Window.to_params(window)))}

      {:error, msg} ->
        {:noreply, assign(socket, :custom_error, msg)}
    end
  end

  def handle_event("select_type", %{"type" => type}, socket) do
    selection = if socket.assigns.selected_type == type, do: nil, else: type

    socket
    |> assign(:selected_type, selection)
    |> assign(:selected_event, nil)
    |> load_data()
    |> then(&{:noreply, &1})
  end

  def handle_event("select_event", %{"event" => event}, socket) do
    selection = if socket.assigns.selected_event == event, do: nil, else: event
    {:noreply, socket |> assign(:selected_event, selection) |> load_data()}
  end

  def handle_event("select_query", %{"query-id" => qid_text}, socket) do
    case Integer.parse(qid_text) do
      {qid, _} ->
        selection = if socket.assigns.selected_query_id == qid, do: nil, else: qid

        {:noreply,
         socket
         |> assign(:selected_query_id, selection)
         |> assign(:selected_query_wait, nil)
         |> load_data()}

      :error ->
        {:noreply, socket}
    end
  end

  def handle_event("select_query_wait", %{"event" => event}, socket) do
    selection = if socket.assigns.selected_query_wait == event, do: nil, else: event
    {:noreply, socket |> assign(:selected_query_wait, selection) |> load_data()}
  end

  def handle_event("select_detail_wait", %{"event" => event}, socket) do
    selection = if socket.assigns.detail_selected_wait == event, do: nil, else: event
    {:noreply, socket |> assign(:detail_selected_wait, selection) |> load_data()}
  end

  def handle_event("toggle_status_details", _, socket) do
    {:noreply, assign(socket, :show_status_details, not socket.assigns.show_status_details)}
  end

  def handle_event("toggle_samples", _, socket) do
    {:noreply,
     socket
     |> assign(:show_samples, not socket.assigns.show_samples)
     |> load_data()}
  end

  def handle_event("select_sample", %{"ts" => raw}, socket) do
    case DateTime.from_iso8601(raw) do
      {:ok, ts, _offset} ->
        selection = if socket.assigns.selected_sample_ts == ts, do: nil, else: ts
        {:noreply, socket |> assign(:selected_sample_ts, selection) |> load_data()}

      _ ->
        {:noreply, socket}
    end
  end

  # The button is not there without `:allow_pause?`, but the event can be sent.
  def handle_event("sampler_" <> action, _, %{assigns: %{allow_pause?: true}} = socket)
      when action in ["pause", "resume"] do
    result =
      case action do
        "pause" -> PgAshDashboard.pause(socket.assigns.repo)
        "resume" -> PgAshDashboard.resume(socket.assigns.repo)
      end

    pause_error =
      case result do
        :ok -> nil
        {:error, message} -> message
      end

    {:noreply, socket |> assign(:pause_error, pause_error) |> load_data()}
  end

  def handle_event("sampler_" <> _action, _, socket), do: {:noreply, socket}

  def handle_event("select_tz", %{"tz" => tz}, socket) do
    if tz in socket.assigns.available_tzs do
      {:noreply, push_patch(socket, to: dashboard_path(socket, tz: tz))}
    else
      {:noreply, socket}
    end
  end

  # A timezone the host has since removed falls back to the default, so that a
  # bookmarked URL still opens.
  defp decode_tz(tz, %{available_tzs: available, default_tz: default}),
    do: if(tz in available, do: tz, else: default)

  defp reset_drill_selections(socket) do
    socket
    |> assign(:selected_type, nil)
    |> assign(:selected_event, nil)
    |> assign(:selected_query_id, nil)
    |> assign(:selected_query_wait, nil)
    |> assign(:selected_sample_ts, nil)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <Styles.styles nonce={@csp_nonces.style} />

      <Header.header
        ranges={Window.ranges()}
        range={@range}
        custom_from={@custom_from}
        custom_to={@custom_to}
        custom_error={@custom_error}
        sampler={@sampler}
        paused?={@paused?}
        allow_pause?={@allow_pause? and is_nil(@status_error)}
        pause_error={@pause_error}
        tz={@tz}
        available_tzs={@available_tzs}
        compare={@compare}
        compare_options={Window.compare_options()}
      />

      <div :if={not @pgss_available?} class="alert alert-warning">
        <strong>pg_stat_statements is not installed</strong>
        — query texts are unavailable across the dashboard, and the per-event Top SQL panels will fail to load. To enable it, add
        <code>pg_stat_statements</code>
        to <code>shared_preload_libraries</code>, restart Postgres, and run
        <code>CREATE EXTENSION pg_stat_statements;</code> in this database.
      </div>

      <%= if @status_error do %>
        <div class="alert alert-warning">
          pg_ash schema unreachable: {@status_error}
        </div>
      <% else %>
        <ul class="nav nav-tabs mb-3">
          <li :for={{nav, label} <- tabs()} class="nav-item">
            <.link
              patch={dashboard_path(@socket, @page, nav: nav)}
              class={["nav-link", nav == @nav && "active"]}
            >
              {label}
            </.link>
          </li>
        </ul>

        <.tab_panel assigns={assigns} />
      <% end %>
    </div>
    """
  end

  attr :assigns, :map, required: true

  defp tab_panel(%{assigns: %{nav: "timeline"}} = assigns) do
    ~H"""
    <LoadChart.card
      range_label={@assigns.range_label}
      bucket_label={@assigns.bucket_label}
      chart={@assigns.data.load_chart}
    />
    <Timeline.card
      range_label={@assigns.range_label}
      bucket_label={@assigns.bucket_label}
      summary={@assigns.data.summary}
      timeline_legend={@assigns.data.timeline_legend}
      timeline_buckets={@assigns.data.timeline_buckets}
      selected_sample_ts={@assigns.selected_sample_ts}
      sample_drill={@assigns.data.sample_drill}
      tz={@assigns.tz}
      query_path_fn={@assigns.query_path_fn}
    />
    <WaitSeries.card
      range_label={@assigns.range_label}
      bucket_label={@assigns.bucket_label}
      wait_series={@assigns.data.wait_series}
    />
    <RawActivity.card
      range_label={@assigns.range_label}
      show_samples={@assigns.show_samples}
      samples={@assigns.data.samples}
      samples_limit={@assigns.data.samples_limit}
      tz={@assigns.tz}
      query_path_fn={@assigns.query_path_fn}
    />
    """
  end

  defp tab_panel(%{assigns: %{nav: "now"}} = assigns) do
    ~H"""
    <Now.panel now={@assigns.data.now} query_path_fn={@assigns.query_path_fn} />
    """
  end

  defp tab_panel(%{assigns: %{nav: "internals"}} = assigns) do
    ~H"""
    <Internals.panels
      range_label={@assigns.range_label}
      by_database={@assigns.data.by_database}
      periods={@assigns.data.periods}
      status_details_rows={@assigns.data.status_details_rows}
      show_status_details={@assigns.show_status_details}
      rollers={@assigns.data.rollers}
      tz={@assigns.tz}
    />
    """
  end

  defp tab_panel(%{assigns: %{nav: "glossary"}} = assigns) do
    ~H"""
    <Glossary.panel />
    """
  end

  defp tab_panel(%{assigns: %{nav: "report"}} = assigns) do
    ~H"""
    <Compare.card
      :if={@assigns.data.comparison}
      comparison={@assigns.data.comparison}
      tz={@assigns.tz}
      query_path_fn={@assigns.query_path_fn}
    />
    <Report.report
      load_report={@assigns.data.load_report}
      vcpus={@assigns.vcpus}
      bucket_label={@assigns.bucket_label}
      window_from={elem(@assigns.window, 0)}
      window_to={elem(@assigns.window, 1)}
      tz={@assigns.tz}
      summary={@assigns.data.summary}
      cpu_wait={@assigns.data.cpu_wait}
      top_waits={@assigns.data.top_waits}
      top_queries={@assigns.data.top_queries}
      top_query_waits={@assigns.data.top_query_waits}
      top_event_queries={@assigns.data.top_event_queries}
      wait_series={@assigns.data.wait_series}
      query_path_fn={@assigns.query_path_fn}
    />
    """
  end

  defp tab_panel(%{assigns: %{nav: "query"}} = assigns) do
    ~H"""
    <QueryDetail.panel
      range_label={@assigns.range_label}
      detail={@assigns.data.query_detail}
      selected_wait={@assigns.detail_selected_wait}
      blocker_candidates={@assigns.data.blocker_candidates}
      tz={@assigns.tz}
      query_path_fn={@assigns.query_path_fn}
    />
    """
  end

  defp tab_panel(assigns) do
    ~H"""
    <Diagnosis.card diagnosis={@assigns.data.diagnosis} />

    <Compare.card
      :if={@assigns.data.comparison}
      comparison={@assigns.data.comparison}
      tz={@assigns.tz}
      query_path_fn={@assigns.query_path_fn}
    />

    <LoadChart.card
      range_label={@assigns.range_label}
      bucket_label={@assigns.bucket_label}
      chart={@assigns.data.load_chart}
    />

    <div class="row">
      <div class="col-lg-6 mb-3">
        <Health.health_card health={@assigns.data.health} />
      </div>
      <div class="col-lg-6 mb-3">
        <Summary.summary_card
          range_label={@assigns.range_label}
          summary={@assigns.data.summary}
          cpu_wait={@assigns.data.cpu_wait}
        />
      </div>
    </div>

    <Waits.card
      range_label={@assigns.range_label}
      summary={@assigns.data.summary}
      top_by_type={@assigns.data.top_by_type}
      top_waits={@assigns.data.top_waits}
      selected_type={@assigns.selected_type}
      selected_event={@assigns.selected_event}
      event_drill={@assigns.data.event_drill}
      query_path_fn={@assigns.query_path_fn}
    />

    <Queries.card
      range_label={@assigns.range_label}
      summary={@assigns.data.summary}
      top_queries={@assigns.data.top_queries}
      selected_query_id={@assigns.selected_query_id}
      selected_query_wait={@assigns.selected_query_wait}
      query_drill={@assigns.data.query_drill}
      blocker_candidates={@assigns.data.blocker_candidates}
      query_path_fn={@assigns.query_path_fn}
    />
    """
  end

  defp tabs, do: @tabs

  defp load_data(socket) do
    loaded = Loader.load(socket.assigns)

    socket
    |> drop_outdated_pause_error(loaded)
    |> assign(loaded)
    |> assign(:query_path_fn, build_query_path_fn(socket))
  end

  # Sampling has since been paused or resumed, here or from elsewhere.
  defp drop_outdated_pause_error(socket, loaded) do
    if socket.assigns[:paused?] == loaded.paused?,
      do: socket,
      else: assign(socket, :pause_error, nil)
  end

  # Builds the per-query detail-link function once per render. Components
  # downstream call `query_path_fn.(query_id)` to compute a path that
  # preserves the active window/tz. Returns `nil` when `socket.assigns.page`
  # is missing (test sockets that bypass the dashboard route).
  defp build_query_path_fn(%{assigns: %{page: %{} = page}} = socket) do
    fn qid -> query_path(socket, page, qid) end
  end

  defp build_query_path_fn(_), do: nil

  # ── URL helpers ─────────────────────────────────────────────────────

  @doc """
  Path to the per-query Detail tab for the given `query_id`, preserving
  the current window/tz on the URL. Public so components can render
  link-outs from the Top queries / sample drill / report rows.
  """
  def query_path(socket, page, query_id) when is_integer(query_id) do
    dashboard_path(socket, page, nav: "query", query_id: Integer.to_string(query_id))
  end

  def query_path(_socket, _page, _query_id), do: nil

  # Build a path to this page with the given params merged onto whatever's
  # already in the URL. `nil` values drop the param (used to clear from / to
  # when switching back to a preset).
  defp dashboard_path(socket, extra), do: dashboard_path(socket, socket.assigns.page, extra)

  defp dashboard_path(socket, %{} = page, extra) do
    merged =
      extra
      |> Enum.reduce(page.params, fn
        {k, nil}, acc -> Map.delete(acc, key_to_string(k))
        {k, v}, acc -> Map.put(acc, key_to_string(k), v)
      end)

    Phoenix.LiveDashboard.PageBuilder.live_dashboard_path(
      socket,
      page.route,
      page.node,
      page.params,
      merged
    )
  end

  defp key_to_string(k) when is_atom(k), do: Atom.to_string(k)
  defp key_to_string(k) when is_binary(k), do: k
end
