defmodule PgAshDashboard.Page.PageTest do
  @moduledoc """
  Direct callback-level tests for the pg_ash LiveDashboard page.

  Window state (range, custom from/to, active tab) lives in the URL and
  is decoded by `handle_params/3`, so most tests drive that callback
  directly. `handle_event/3` is exercised only for events that don't
  go through `push_patch` (toggle_samples, select_sample) — the rest
  push patches that handle_params would then process, and we test the
  end state via handle_params instead of trying to simulate the round
  trip.

  Async is intentionally `false`: the page reads from the shared
  `ash.*` schema, which lives outside the Ecto sandbox.
  """
  use ExUnit.Case, async: false

  import PgAshDashboard.Test.Samples, only: [sample_a_sleeping_backend: 0]

  alias PgAshDashboard.Page

  setup do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(PgAshDashboard.Test.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    :ok
  end

  defp fake_page(params) do
    %{
      route: :pg_ash,
      node: node(),
      params: Map.merge(%{"page" => "pg_ash"}, params)
    }
  end

  defp build_socket(extra_params) do
    page = fake_page(extra_params)

    %Phoenix.LiveView.Socket{
      assigns: %{__changed__: %{}, page: page}
    }
  end

  defp session(opts) do
    {:ok, session} =
      Page.init([repo: PgAshDashboard.Test.Repo, default_tz: "Africa/Cairo"] ++ opts)

    session
  end

  defp start_page(params \\ %{}, opts \\ []) do
    socket = build_socket(params)
    {:ok, socket} = Page.mount(:not_mounted_at_router, session(opts), socket)
    {:noreply, socket} = Page.handle_params(socket.assigns.page.params, "/test", socket)
    socket
  end

  describe "init/1" do
    test "a repo is enough" do
      assert {:ok, session} = Page.init(repo: PgAshDashboard.Test.Repo)
      assert Page.menu_link(session, %{}) == {:ok, "pg_ash"}
      assert %{vcpus: nil, allow_pause?: true} = session
      assert %{default_tz: "Etc/UTC", available_tzs: ["Etc/UTC"]} = session
    end

    test "pages of several databases are told apart by their title" do
      {:ok, session} = Page.init(repo: PgAshDashboard.Test.Repo, title: "pg_ash reporting")
      assert Page.menu_link(session, %{}) == {:ok, "pg_ash reporting"}
    end

    test "options the page cannot use are refused" do
      for opts <- [
            [],
            [repo: PgAshDashboard.Test.Repo, vcpus: "4"],
            [repo: "PgAshDashboard.Test.Repo"],
            [repo: PgAshDashboard.Test.Repo, title: 5],
            [repo: PgAshDashboard.Test.Repo, allow_pause?: nil],
            [repo: PgAshDashboard.Test.Repo, default_tz: "Africa/Nope"],
            [repo: PgAshDashboard.Test.Repo, available_tzs: "Etc/UTC"],
            [repo: PgAshDashboard.Test.Repo, available_tzs: ["Etc/UTC", "Africa/Nope"]],
            [
              repo: PgAshDashboard.Test.Repo,
              default_tz: "Africa/Cairo",
              available_tzs: ["Etc/UTC"]
            ],
            [repo: PgAshDashboard.Test.Repo, tz: "Africa/Cairo"]
          ] do
        assert_raise ArgumentError, fn -> Page.init(opts) end
      end
    end

    test "a wrong core count found at runtime costs the capacity line, not the dashboard" do
      count = fn value ->
        {:ok, session} =
          Page.init(repo: PgAshDashboard.Test.Repo, vcpus: {Function, :identity, [value]})

        session.vcpus
      end

      assert count.(8) == 8
      assert count.(nil) == nil

      log = ExUnit.CaptureLog.capture_log(fn -> assert count.("4") == nil end)
      assert log =~ "draws no capacity line"
    end
  end

  describe "handle_params/3 — defaults" do
    test "no range param → 1 hour preset" do
      socket = start_page()

      assert socket.assigns.range == "1 hour"
      assert socket.assigns.range_label == "1 hour"
      assert socket.assigns.custom_from == nil
      assert socket.assigns.custom_to == nil
      assert is_list(socket.assigns.data.top_waits)
      assert is_list(socket.assigns.data.top_queries)
      assert socket.assigns.nav == "overview"
    end

    test "unknown range falls back to the default" do
      socket = start_page(%{"range" => "bogus"})
      assert socket.assigns.range == "1 hour"
    end

    test "unknown nav falls back to overview" do
      socket = start_page(%{"nav" => "bogus"})
      assert socket.assigns.nav == "overview"
    end
  end

  describe "handle_params/3 — preset range" do
    test "valid preset switches range and recomputes bucket" do
      socket = start_page(%{"range" => "5 minutes"})
      assert socket.assigns.range == "5 minutes"
      assert socket.assigns.range_label == "5 minutes"
      assert socket.assigns.bucket_label == "1 minute"
    end
  end

  describe "handle_params/3 — custom window" do
    test "valid from/to switches into custom mode" do
      socket =
        start_page(%{
          "range" => "custom",
          # Unix seconds: 2026-01-01 10:00 UTC and 12:00 UTC.
          "from" => "1767261600",
          "to" => "1767268800"
        })

      assert socket.assigns.range == :custom
      assert socket.assigns.custom_from == ~U[2026-01-01 10:00:00Z]
      assert socket.assigns.custom_to == ~U[2026-01-01 12:00:00Z]
      assert socket.assigns.custom_error == nil
      assert socket.assigns.bucket_label == "5 minutes"
      assert socket.assigns.range_label =~ "→"
      assert is_list(socket.assigns.data.top_by_type)
    end

    test "from later than to surfaces an error and falls back to default" do
      socket =
        start_page(%{
          "range" => "custom",
          # 12:00 UTC, then 10:00 UTC — ordered backwards on purpose.
          "from" => "1767268800",
          "to" => "1767261600"
        })

      assert socket.assigns.custom_error =~ "From must be earlier"
      assert socket.assigns.range == "1 hour"
    end

    test "unparseable timestamp surfaces an error" do
      socket =
        start_page(%{"range" => "custom", "from" => "not-a-date", "to" => "also-not"})

      assert socket.assigns.custom_error
      assert socket.assigns.range == "1 hour"
    end

    test "custom mode without from/to falls back to default" do
      socket = start_page(%{"range" => "custom"})
      assert socket.assigns.range == "1 hour"
    end
  end

  describe "handle_event/3 — apply_custom error path" do
    # Successful set_range / apply_custom go through push_patch which needs
    # router/endpoint infra not present in this lightweight socket; the
    # equivalent end state is verified by the URL-driven tests above. Only
    # the error path stays in-place (no push_patch).
    test "apply_custom with bad input sets the error in place (no push_patch)" do
      socket = start_page()

      {:noreply, socket} =
        Page.handle_event(
          "apply_custom",
          %{"from" => "2026-01-01T12:00:00", "to" => "2026-01-01T10:00:00"},
          socket
        )

      assert socket.redirected == nil
      assert socket.assigns.custom_error =~ "From must be earlier"
    end
  end

  describe "handle_event/3 — pausing" do
    defp sampling_enabled? do
      PgAshDashboard.Test.Repo.query!("select sampling_enabled from ash.config").rows == [[true]]
    end

    test "without allow_pause? the event is ignored too, not only the button gone" do
      socket = start_page(%{}, allow_pause?: false)
      {:noreply, _socket} = Page.handle_event("sampler_pause", %{}, socket)
      assert sampling_enabled?()
    end

    defp refused_pause do
      socket = start_page()

      PgAshDashboard.Test.Repo.query!("""
      alter table ash.config add constraint always_on check (sampling_enabled)
      """)

      {:noreply, socket} = Page.handle_event("sampler_pause", %{}, socket)
      PgAshDashboard.Test.Repo.query!("alter table ash.config drop constraint always_on")
      socket
    end

    test "a pause the database refuses is reported, also after a refresh" do
      socket = refused_pause()
      assert socket.assigns.pause_error =~ "always_on"
      refute socket.assigns.paused?

      {:noreply, socket} = Page.handle_refresh(socket)
      assert socket.assigns.pause_error =~ "always_on"
    end

    test "the report goes once sampling is paused from elsewhere" do
      socket = refused_pause()
      :ok = PgAshDashboard.pause(PgAshDashboard.Test.Repo)

      {:noreply, socket} = Page.handle_refresh(socket)
      assert socket.assigns.paused?
      assert socket.assigns.pause_error == nil
    end

    test "the report goes when another tab is opened" do
      {:noreply, socket} = Page.handle_params(%{"nav" => "timeline"}, "", refused_pause())
      assert socket.assigns.pause_error == nil
    end

    test "a pause that changes nothing is an error" do
      PgAshDashboard.Test.Repo.query!("delete from ash.config")
      assert {:error, message} = PgAshDashboard.pause(PgAshDashboard.Test.Repo)
      assert message =~ "no row"
    end
  end

  describe "handle_event/3 — toggle_samples" do
    test "starts collapsed and skips the samples reader" do
      socket = start_page(%{"nav" => "timeline"})
      assert socket.assigns.show_samples == false
      assert socket.assigns.data.samples == []
    end

    test "toggling on populates the samples list" do
      sample_a_sleeping_backend()
      socket = start_page(%{"nav" => "timeline"})
      {:noreply, socket} = Page.handle_event("toggle_samples", %{}, socket)
      assert socket.assigns.show_samples == true
      assert "Timeout:PgSleep" in Enum.map(socket.assigns.data.samples, & &1["wait_event"])
    end

    test "toggling off again clears the loaded samples" do
      socket = start_page(%{"nav" => "timeline"})
      {:noreply, socket} = Page.handle_event("toggle_samples", %{}, socket)
      {:noreply, socket} = Page.handle_event("toggle_samples", %{}, socket)
      assert socket.assigns.show_samples == false
      assert socket.assigns.data.samples == []
    end
  end

  describe "handle_event/3 — select_sample" do
    test "starts unselected" do
      socket = start_page(%{"nav" => "timeline"})
      assert socket.assigns.selected_sample_ts == nil
      assert socket.assigns.data.sample_drill == []
    end

    test "a bucket's timestamp selects it and loads its samples" do
      sample_a_sleeping_backend()
      socket = start_page(%{"nav" => "timeline"})
      bucket = Enum.find(socket.assigns.data.timeline_buckets, &(&1.detail =~ "Timeout:PgSleep"))

      {:noreply, socket} = Page.handle_event("select_sample", %{"ts" => bucket.ts_iso}, socket)
      assert socket.assigns.selected_sample_ts == bucket.ts
      assert "Timeout:PgSleep" in Enum.map(socket.assigns.data.sample_drill, & &1["wait_event"])
    end

    test "ignores garbage timestamps" do
      socket = start_page(%{"nav" => "timeline"})

      {:noreply, socket} = Page.handle_event("select_sample", %{"ts" => "not-iso"}, socket)
      assert socket.assigns.selected_sample_ts == nil
    end
  end

  test "the summary splits activity between CPU and waits" do
    sample_a_sleeping_backend()
    %{cpu_wait: split, summary: summary} = start_page().assigns.data

    assert split.wait > 0
    assert split.total == split.cpu + split.wait
    assert_in_delta split.cpu_pct + split.wait_pct, 100.0, 0.2
    assert summary["backend_seconds"] >= 1
  end

  describe "query detail tab" do
    test "without query_id assigns nil — empty state will render" do
      socket = start_page(%{"nav" => "query"})

      assert socket.assigns.nav == "query"
      assert socket.assigns.detail_query_id == nil
      assert socket.assigns.data.query_detail == nil
    end

    test "non-integer query_id is dropped" do
      socket = start_page(%{"nav" => "query", "query_id" => "not-an-id"})
      assert socket.assigns.detail_query_id == nil
      assert socket.assigns.data.query_detail == nil
    end

    test "a query_id loads everything about that query, on this tab only" do
      query_id = sample_a_sleeping_backend()
      params = %{"nav" => "query", "query_id" => Integer.to_string(query_id)}

      detail = start_page(params).assigns.data.query_detail
      assert %{query_id: ^query_id, query_text: "select pg_sleep($1)"} = detail
      assert ["Timeout:PgSleep"] = Enum.map(detail.waits, & &1["wait_event"])

      assert PgAshDashboard.Test.Repo.config()[:database] in Enum.map(
               detail.per_database,
               & &1.database
             )

      assert [%{segments: [%{event: "Timeout:PgSleep"}]}] = detail.timeline
      assert [_ | _] = detail.sample_rows
      assert detail.backend_seconds >= 1
      assert detail.pct > 0 and detail.pct <= 100

      # Other tabs keep it in the URL without reading any of it.
      socket = start_page(%{params | "nav" => "overview"})
      assert socket.assigns.detail_query_id == query_id
      refute is_map_key(socket.assigns.data, :query_detail)
    end

    test "a query that is not among the top ones gets its share of the window" do
      sample_a_sleeping_backend()
      socket = start_page(%{"nav" => "query", "query_id" => "1"})
      assert %{pct: +0.0, waits: [], query_text: nil} = socket.assigns.data.query_detail
    end

    test "clicking a wait selects it, and again deselects it" do
      query_id = sample_a_sleeping_backend()
      socket = start_page(%{"nav" => "query", "query_id" => Integer.to_string(query_id)})
      click = &Page.handle_event("select_detail_wait", %{"event" => "Timeout:PgSleep"}, &1)

      {:noreply, socket} = click.(socket)
      assert socket.assigns.detail_selected_wait == "Timeout:PgSleep"
      assert %{candidates: _} = socket.assigns.data.blocker_candidates

      {:noreply, socket} = click.(socket)
      assert socket.assigns.detail_selected_wait == nil
      assert socket.assigns.data.blocker_candidates == nil
    end
  end

  test "each wait event has a sparkline of one glyph per bucket, busiest first" do
    sample_a_sleeping_backend()

    %{events: events, buckets: buckets} =
      start_page(%{"nav" => "timeline"}).assigns.data.wait_series

    assert "Timeout:PgSleep" in Enum.map(events, & &1.event)
    assert length(events) <= 6
    assert Enum.map(events, & &1.rank) == Enum.to_list(1..length(events))
    assert events == Enum.sort_by(events, & &1.total, :desc)

    for %{sparkline: sparkline} <- events do
      assert String.length(sparkline) == length(buckets)
      assert sparkline =~ ~r/\A[ ·░▓█]*[░▓█][ ·░▓█]*\z/u
    end
  end
end
