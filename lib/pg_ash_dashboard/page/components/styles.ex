defmodule PgAshDashboard.Page.Components.Styles do
  @moduledoc """
  The page's own classes, all named `pgash-`. LiveDashboard ships Bootstrap 4.6
  and a content security policy that blocks inline styles, so whatever its
  stylesheet lacks is a class here.
  """
  use Phoenix.Component

  attr :nonce, :string, required: true

  def styles(assigns) do
    ~H"""
    <style nonce={@nonce}>
      /* Header — uniform input/select/button so they read as one row of siblings.
         LiveDashboard's base CSS overrides Bootstrap's form-select sizing, so
         we don't rely on .form-select-sm / .form-control-sm here. */
      .pgash-header h5 { font-weight: 600; }
      .pgash-header .form-label { font-weight: 500; letter-spacing: 0.02em; text-transform: uppercase; font-size: 0.7rem; }
      .pgash-input { display: inline-block; height: 32px; padding: 0 0.6rem; font-size: 0.875rem; line-height: 1.4; color: var(--bs-body-color, #212529); background-color: var(--bs-body-bg, #fff); border: 1px solid var(--bs-border-color, #ced4da); border-radius: 0.25rem; vertical-align: middle; box-sizing: border-box; }
      select.pgash-input { padding-right: 1.75rem; appearance: none; -webkit-appearance: none; -moz-appearance: none; background-image: url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'%3E%3Cpath fill='none' stroke='%236c757d' stroke-linecap='round' stroke-linejoin='round' stroke-width='2' d='m2 5 6 6 6-6'/%3E%3C/svg%3E"); background-repeat: no-repeat; background-position: right 0.5rem center; background-size: 12px; cursor: pointer; }
      .pgash-input:focus { outline: 2px solid rgba(13, 110, 253, 0.35); outline-offset: -1px; border-color: #86b7fe; }
      .pgash-btn { display: inline-flex; align-items: center; gap: 0.25rem; height: 32px; padding: 0 0.75rem; font-size: 0.875rem; line-height: 1; font-weight: 500; border: 1px solid transparent; border-radius: 0.25rem; cursor: pointer; vertical-align: middle; background: transparent; box-sizing: border-box; }
      .pgash-btn-primary { color: #0d6efd; border-color: #0d6efd; }
      .pgash-btn-primary:hover { background: #0d6efd; color: #fff; }
      .pgash-btn-success { color: #198754; border-color: #198754; }
      .pgash-btn-success:hover { background: #198754; color: #fff; }
      .pgash-btn-warning { color: #b06000; border-color: #fd7e14; }
      .pgash-btn-warning:hover { background: #fd7e14; color: #fff; }
      .pgash-bar { font-family: var(--bs-font-monospace, monospace); letter-spacing: 0; line-height: 1; white-space: nowrap; display: inline-block; max-width: 100%; overflow: hidden; vertical-align: middle; }
      .pgash-pct-bar { position: relative; width: 100%; height: 1.4em; background: rgba(108, 117, 125, 0.18); border-radius: 2px; overflow: hidden; }
      .pgash-pct-bar-svg { position: absolute; top: 0; left: 0; width: 100%; height: 100%; }
      /* SVG rects pick up colour from the bar-class via currentColor, so the
         same per-type palette below works for text glyphs and bar fills. */
      .pgash-pct-bar-svg rect { fill: currentColor; }
      /* Per-type colours mirror ash._wait_color() in the upstream SQL. */
      .pgash-bar-cpu { color: #50fa7b; }
      .pgash-bar-idletx { color: #f1fa8c; }
      .pgash-bar-io { color: #1e64ff; }
      .pgash-bar-lock { color: #ff5555; }
      .pgash-bar-lwlock { color: #ff79c6; }
      .pgash-bar-ipc { color: #00c8ff; }
      .pgash-bar-client { color: #ffdc64; }
      .pgash-bar-timeout { color: #ffa500; }
      .pgash-bar-bufferpin { color: #00d2b4; }
      .pgash-bar-activity { color: #9664ff; }
      .pgash-bar-extension { color: #be96ff; }
      .pgash-bar-other { color: #b4b4b4; }
      .pgash-pct-bar-label { position: absolute; inset: 0; display: flex; align-items: center; justify-content: flex-end; padding: 0 0.5em; font-size: 0.85em; line-height: 1; font-variant-numeric: tabular-nums; }
      .pgash-g1 { color: #dc3545; }
      .pgash-g2 { color: #fd7e14; }
      .pgash-g3 { color: #0d6efd; }
      .pgash-g4 { color: #6c757d; }
      .pgash-clickable { cursor: pointer; }
      .pgash-fixed { table-layout: fixed; width: 100%; }
      .pgash-c-w28 { width: 28px; }
      .pgash-c-w70 { width: 70px; }
      .pgash-c-w80 { width: 80px; }
      .pgash-c-w90 { width: 90px; }
      .pgash-c-w40p { width: 40%; }
      .pgash-c-w30p { width: 30%; }
      .pgash-q-preview { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; margin: 0; }
      /* Takes the width the other columns leave, so a long query is cut, not the card. */
      .pgash-q-cell { width: 40%; min-width: 12rem; max-width: 0; }
      .pgash-q-full { white-space: pre-wrap; overflow-wrap: anywhere; margin: 0; }
      .pgash-health-dot { font-size: 1.2em; line-height: 1; }
      .pgash-gap-2 { gap: 0.5rem; }
      .pgash-gap-4 { gap: 1.5rem; }
      .pgash-nested { background: rgba(108, 117, 125, 0.08); }
      .pgash-badge { color: #495057; background: rgba(108, 117, 125, 0.2); }
      .pgash-help { cursor: help; }
      .pgash-metric-label { font-size: 0.7rem; letter-spacing: 0.04em; }
      .pgash-indent { padding-left: 1.5rem; }
      .pgash-delta-up { color: #dc3545; }
      .pgash-delta-down { color: #198754; }
      .pgash-load-svg { display: block; width: 100%; height: 140px; background: rgba(108, 117, 125, 0.08); border-radius: 2px; }
      .pgash-load-total { fill: #9ec5fe; color: #9ec5fe; }
      .pgash-load-cpu { fill: #198754; color: #198754; }
      .pgash-load-over { fill: #dc3545; color: #dc3545; }
      .pgash-capacity-line { stroke: #b06000; stroke-width: 2; stroke-dasharray: 6 4; }
      .pgash-capacity-key { color: #b06000; }
    </style>
    """
  end
end
