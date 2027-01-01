defmodule PgAshDashboard.Page.Format do
  @moduledoc """
  Pure formatting helpers used across the pg_ash LiveDashboard panels.
  Lives separately from `PgAshDashboard.Page` so the page module can
  stay focused on LiveView callbacks and data loading.

  All functions in here are deterministic, side-effect free, and safe to
  call from HEEx templates.
  """

  # Glyph → CSS class, in the order pg_ash assigns them (highest share first).
  # Inline `style="color:..."` is blocked by LiveDashboard's CSP, so we map
  # each glyph to a class defined in the page's CSP-nonced <style> block.
  @glyph_classes %{
    "█" => "pgash-g1",
    "▓" => "pgash-g2",
    "░" => "pgash-g3",
    "·" => "pgash-g4"
  }

  # Reuse the four colour classes for the per-event sparklines so the same
  # event keeps its colour in both the legend and the wait-series panel.
  # Ranks beyond 4 fall back to the muted grey class.
  def series_class(1), do: "pgash-g1"
  def series_class(2), do: "pgash-g2"
  def series_class(3), do: "pgash-g3"
  def series_class(_), do: "pgash-g4"

  def health_text_class(:green), do: "text-success"
  def health_text_class(:yellow), do: "text-warning"
  def health_text_class(:red), do: "text-danger"

  def health_label(:green), do: "healthy"
  def health_label(:yellow), do: "degraded"
  def health_label(:red), do: "unhealthy"

  # Display formatters take the active dashboard timezone (`tz`) and shift
  # the DateTime before strftime. `NaiveDateTime` is treated as already
  # zoned (we have nothing to shift it from); rare path — pg_ash returns
  # timestamptz everywhere we care about.
  def format_time(%DateTime{} = dt, tz), do: dt |> shift(tz) |> Calendar.strftime("%H:%M")
  def format_time(%NaiveDateTime{} = ndt, _tz), do: Calendar.strftime(ndt, "%H:%M")
  def format_time(_, _tz), do: "—"

  # Raw samples want seconds — they're a one-row-per-tick view, so the bucket
  # is the second.
  def format_sample_time(%DateTime{} = dt, tz),
    do: dt |> shift(tz) |> Calendar.strftime("%H:%M:%S")

  def format_sample_time(%NaiveDateTime{} = ndt, _tz), do: Calendar.strftime(ndt, "%H:%M:%S")
  def format_sample_time(_, _tz), do: "—"

  def format_full_time(%DateTime{} = dt, tz) do
    Calendar.strftime(shift(dt, tz), "%Y-%m-%d %H:%M:%S") <> " " <> tz
  end

  def format_full_time(%NaiveDateTime{} = ndt, _tz),
    do: Calendar.strftime(ndt, "%Y-%m-%d %H:%M:%S")

  def format_full_time(_, _tz), do: "—"

  # Apply the dashboard's selected timezone. Falls back to the original
  # DateTime (typically UTC) if `tz` is invalid or unknown to tzdata —
  # better to show *some* time than crash the page.
  defp shift(%DateTime{} = dt, tz) when is_binary(tz) do
    case DateTime.shift_zone(dt, tz) do
      {:ok, shifted} -> shifted
      {:error, _} -> dt
    end
  end

  defp shift(%DateTime{} = dt, _), do: dt

  def format_active(%Decimal{} = d), do: Decimal.to_string(Decimal.round(d, 1))
  def format_active(n) when is_number(n), do: :erlang.float_to_binary(n / 1, decimals: 1)
  def format_active(_), do: "0"

  def ts_iso(%DateTime{} = dt), do: DateTime.to_iso8601(dt)
  def ts_iso(%NaiveDateTime{} = ndt), do: NaiveDateTime.to_iso8601(ndt) <> "Z"
  def ts_iso(_), do: ""

  # Bucket equality for selection. Compares with second precision because
  # pg_ash stores microseconds while user clicks come back as ISO 8601.
  def sample_selected?(nil, _), do: false

  def sample_selected?(%DateTime{} = a, %DateTime{} = b),
    do: DateTime.diff(a, b, :second) == 0

  def sample_selected?(_, _), do: false

  # `<input type="datetime-local">` value: the local clock time the user
  # picks (no zone). We render the moment *as it appears in `tz`* so the
  # picker round-trips correctly when the user is on a non-UTC zone.
  def fmt_datetime_local(%DateTime{} = dt, tz) do
    dt
    |> shift(tz)
    |> DateTime.truncate(:second)
    |> NaiveDateTime.to_iso8601()
  end

  def fmt_datetime_local(_, _), do: ""

  def format_custom_window(%DateTime{} = from, %DateTime{} = to, tz) do
    f = shift(from, tz)
    t = shift(to, tz)
    to_format = if DateTime.to_date(f) == DateTime.to_date(t), do: "%H:%M", else: "%Y-%m-%d %H:%M"
    "#{Calendar.strftime(f, "%Y-%m-%d %H:%M")} → #{Calendar.strftime(t, to_format)} #{tz}"
  end

  def format_custom_window(_, _, _), do: "custom"

  # Preset ranges read as "last 1 hour"; custom windows already include their
  # own from→to text, so don't prepend "last" to those.
  def window_caption("custom"), do: "custom window"
  def window_caption("last " <> _ = label), do: label

  def window_caption(label) when is_binary(label) do
    if String.contains?(label, "→"), do: label, else: "last #{label}"
  end

  def window_caption(_), do: "—"

  def timeline_empty_msg(label) do
    "No active backends sampled in the #{window_caption(label)}. " <>
      "pg_ash only records ticks where pg_stat_activity has at least one " <>
      "active session — an idle dev DB shows up as empty. Try a longer " <>
      "range or generate some traffic."
  end

  def trim_text(nil, _), do: "—"

  def trim_text(text, len) when is_binary(text) do
    if String.length(text) > len, do: String.slice(text, 0, len) <> "…", else: text
  end

  def trim_text(other, _), do: to_string(other)

  def fmt_int(n) when is_integer(n), do: Integer.to_string(n)
  def fmt_int(_), do: "—"

  # Backend-seconds: whole at a one-second cadence, fractional after a rollup
  # averaged them.
  def fmt_secs(n) when is_integer(n), do: Integer.to_string(n)
  def fmt_secs(n) when is_float(n) and trunc(n) == n, do: Integer.to_string(trunc(n))
  def fmt_secs(n) when is_float(n), do: :erlang.float_to_binary(n, decimals: 2)
  def fmt_secs(_), do: "—"

  def fmt_pct(%Decimal{} = d), do: "#{Decimal.to_string(Decimal.round(d, 2))}%"
  def fmt_pct(n) when is_number(n), do: :erlang.float_to_binary(n / 1, decimals: 2) <> "%"
  def fmt_pct(_), do: "—"

  @doc """
  Coerce a percentage value (Decimal or number) to a float clamped to
  [0, 100]. Used for the SVG width attribute on `Shared.pct_bar/1`.
  """
  def pct_clamped(%Decimal{} = d), do: d |> Decimal.to_float() |> pct_clamped()
  def pct_clamped(n) when is_number(n), do: n |> max(0) |> min(100) |> Kernel./(1)
  def pct_clamped(_), do: 0.0

  def fmt_pct_value(nil), do: "—"

  def fmt_pct_value(n) when is_number(n),
    do: :erlang.float_to_binary(n / 1, decimals: 1) <> "%"

  def fmt_dec(%Decimal{} = d), do: Decimal.to_string(Decimal.round(d, 2))
  def fmt_dec(n) when is_number(n), do: :erlang.float_to_binary(n / 1, decimals: 2)
  def fmt_dec(_), do: "—"

  @doc "A signed change in average active sessions; `nil` (nothing to compare) is a dash."
  def fmt_delta(n) when is_number(n) and n > 0, do: "+" <> fmt_dec(n)
  def fmt_delta(n) when is_number(n) and n < 0, do: "−" <> fmt_dec(abs(n))
  def fmt_delta(n) when is_number(n), do: fmt_dec(n)
  def fmt_delta(_), do: "—"

  @doc "A length of time in seconds as `42s`, `3m 05s` or `2h 07m`."
  def fmt_duration(secs) when is_number(secs) and secs < 60, do: "#{trunc(max(secs, 0))}s"

  def fmt_duration(secs) when is_number(secs) and secs < 3_600,
    do: "#{div(trunc(secs), 60)}m #{pad2(rem(trunc(secs), 60))}s"

  def fmt_duration(secs) when is_number(secs),
    do: "#{div(trunc(secs), 3_600)}h #{pad2(div(rem(trunc(secs), 3_600), 60))}m"

  def fmt_duration(_), do: "—"

  defp pad2(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")

  def format_age(nil), do: "—"
  def format_age(secs) when secs < 1, do: "<1s ago"

  def format_age(secs) when secs < 60,
    do: "#{:erlang.float_to_binary(secs / 1, decimals: 1)}s ago"

  def format_age(secs) when secs < 3_600, do: "#{round(secs / 60)}m ago"
  def format_age(secs), do: "#{round(secs / 3_600)}h ago"

  # Parses the HH:MM:SS[.ffffff] form pg_ash uses for time_since_last_sample
  # and sample_interval. Returns nil for anything else (we don't need to parse
  # retention or rotation strings — we just display them).
  def parse_interval_seconds(nil), do: nil

  def parse_interval_seconds(text) when is_binary(text) do
    case String.split(text, ":") do
      [h, m, s] ->
        with {hh, ""} <- Integer.parse(h),
             {mm, ""} <- Integer.parse(m),
             {ss, _} <- Float.parse(s) do
          hh * 3600 + mm * 60 + ss
        else
          _ -> nil
        end

      _ ->
        nil
    end
  end

  def parse_interval_seconds(_), do: nil

  def parse_int(nil), do: 0

  def parse_int(text) when is_binary(text) do
    case Integer.parse(text) do
      {n, _} -> n
      :error -> 0
    end
  end

  def parse_int(n) when is_integer(n), do: n
  def parse_int(_), do: 0

  def sample_rate_label(%{interval_ms: ms}) when is_integer(ms) and ms > 0 do
    hz = 1000 / ms
    "#{Float.round(hz, 2)} Hz (every #{ms} ms)"
  end

  def sample_rate_label(_), do: "—"

  # Renders a glyph string as a safe HTML iolist of class-coloured spans with
  # NO whitespace between them. We can't use inline `style="color:..."` because
  # LiveDashboard's CSP omits `'unsafe-inline'` for style-src-attr; the colour
  # classes (`pgash-g1`..`pgash-g4`) are defined in the page's CSP-nonced
  # `<style>` block. Returning an iolist (rather than a list consumed by `:for`)
  # avoids the inter-tag whitespace HEEx introduces between iterations.
  #
  # XSS-safe: every grapheme is HTML-escaped via `Phoenix.HTML.html_escape/1`
  # before being wrapped, and the only literal HTML is a static `<span class>`
  # tag with one of four allow-listed class names from `@glyph_classes`. The
  # `chart` input itself is not user-controlled — it originates from pg_ash's
  # SQL reader functions, which emit a fixed glyph alphabet (`█▓░·`).
  def colored_bar(chart, glyph_classes \\ nil)

  def colored_bar(nil, _), do: Phoenix.HTML.raw("")

  def colored_bar(chart, glyph_classes) when is_binary(chart) do
    # `ash._bar()` appends `lpad(pct || '%', 8)` for terminal/pspg output.
    # Every bar column in the web UI already has its own `%` column next
    # to it, so drop the trailing percentage to keep the bar from
    # overflowing the cell (and to avoid showing the value twice).
    classes = glyph_classes || @glyph_classes

    iolist =
      chart
      |> strip_trailing_pct()
      |> String.graphemes()
      |> Enum.map(fn ch ->
        escaped = Phoenix.HTML.html_escape(ch) |> elem(1)

        case Map.get(classes, ch) do
          nil -> escaped
          cls -> [~s(<span class="), cls, ~s(">), escaped, "</span>"]
        end
      end)

    Phoenix.HTML.raw(iolist)
  end

  def colored_bar(_, _), do: Phoenix.HTML.raw("")

  defp strip_trailing_pct(text), do: Regex.replace(~r/\s+\d+(\.\d+)?%\s*\z/, text, "")
end
