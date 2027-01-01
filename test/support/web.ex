defmodule PgAshDashboard.Test.Router do
  @moduledoc "Mounts the page as an app does."
  use Phoenix.Router

  import Phoenix.LiveDashboard.Router

  pipeline :browser do
    plug :fetch_session
    plug :protect_from_forgery
  end

  scope "/" do
    pipe_through :browser

    live_dashboard "/dashboard",
      additional_pages: [
        pg_ash:
          {PgAshDashboard.Page,
           repo: PgAshDashboard.Test.Repo,
           vcpus: {Application, :get_env, [:pg_ash_dashboard, :test_vcpus]},
           default_tz: "Africa/Cairo"}
      ]
  end
end

defmodule PgAshDashboard.Test.Endpoint do
  @moduledoc false
  use Phoenix.Endpoint, otp_app: :pg_ash_dashboard

  @session_options [
    store: :cookie,
    key: "_pg_ash_dashboard_test",
    signing_salt: "pg_ash_dashboard"
  ]

  socket "/live", Phoenix.LiveView.Socket, websocket: [connect_info: [session: @session_options]]

  plug Plug.Parsers, parsers: [:urlencoded], pass: ["*/*"]
  plug Plug.Session, @session_options
  plug PgAshDashboard.Test.Router
end

defmodule PgAshDashboard.Test.ErrorHTML do
  @moduledoc false
  def render(template, _assigns), do: Phoenix.Controller.status_message_from_template(template)
end
