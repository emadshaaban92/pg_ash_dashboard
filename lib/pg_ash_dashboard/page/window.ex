defmodule PgAshDashboard.Page.Window do
  @moduledoc """
  The time window the page looks at: the presets, custom windows from the URL
  or the date pickers, and the earlier window one is compared with. Pure apart
  from reading the clock.
  """

  alias PgAshDashboard.Page.Format

  @ranges [
    {"5 min", "5 minutes", 5 * 60},
    {"15 min", "15 minutes", 15 * 60},
    {"1 hour", "1 hour", 3_600},
    {"6 hours", "6 hours", 6 * 3_600},
    {"24 hours", "24 hours", 24 * 3_600}
  ]
  @default_range "1 hour"
  @seconds Map.new(@ranges, fn {_label, value, seconds} -> {value, seconds} end)

  # Baselines for "what changed": the window of the same length this far back.
  @compare_options [
    {"Previous period", "previous"},
    {"Same time yesterday", "day"},
    {"Same time last week", "week"}
  ]

  def default_range, do: @default_range

  @doc "The presets as `{label, value}`."
  def ranges, do: Enum.map(@ranges, fn {label, value, _seconds} -> {label, value} end)
  def range?(value), do: is_map_key(@seconds, value)

  def compare_options, do: @compare_options
  def compare?(value), do: List.keymember?(@compare_options, value, 1)

  @doc """
  The window every reader is given. A preset slides with the clock and ends at
  the next whole minute, so the minute in progress is in it.
  """
  def bounds(%{range: :custom, custom_from: %DateTime{} = from, custom_to: %DateTime{} = to}),
    do: {from, to}

  def bounds(%{range: range}) do
    now = DateTime.to_unix(DateTime.utc_now())
    to = DateTime.from_unix!(now - rem(now, 60) + 60)
    {DateTime.add(to, -seconds(range), :second), to}
  end

  @doc "The custom window to start from when leaving the preset `range`."
  def default_custom(range) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    {DateTime.add(now, -seconds(range), :second), now}
  end

  defp seconds(range), do: Map.get(@seconds, range, @seconds[@default_range])

  def label(%{range: :custom, tz: tz}, {from, to}), do: Format.format_custom_window(from, to, tz)
  def label(%{range: range}, _bounds), do: range

  @doc "The bucket a window is charted in. pg_ash's readers work in whole minutes."
  def bucket({from, to}) do
    seconds = DateTime.diff(to, from, :second)

    cond do
      seconds <= 3_600 -> "1 minute"
      seconds <= 6 * 3_600 -> "5 minutes"
      true -> "15 minutes"
    end
  end

  def bucket_seconds("1 minute"), do: 60
  def bucket_seconds("5 minutes"), do: 5 * 60
  def bucket_seconds("15 minutes"), do: 15 * 60

  @doc "The window `compare` stands for, for one from `from` to `to`."
  def baseline("previous", {from, to}),
    do: {DateTime.add(from, -DateTime.diff(to, from, :second), :second), from}

  def baseline("day", {from, to}), do: {DateTime.add(from, -1, :day), DateTime.add(to, -1, :day)}
  def baseline("week", {from, to}), do: {DateTime.add(from, -7, :day), DateTime.add(to, -7, :day)}

  def compare_label(compare) do
    {label, _value} = List.keyfind(@compare_options, compare, 1)
    String.downcase(label)
  end

  # ── In the URL ─────────────────────────────────────────────────────

  @doc """
  The range in the URL's params as `{range, from, to, error}`. A custom window
  is a pair of Unix seconds. Anything unusable falls back to the default range.
  """
  def from_params(%{"range" => "custom", "from" => from, "to" => to}) do
    with {:ok, from} <- parse_unix(from),
         {:ok, to} <- parse_unix(to),
         :ok <- validate(from, to) do
      {:custom, from, to, nil}
    else
      {:error, message} -> {@default_range, nil, nil, message}
    end
  end

  def from_params(%{"range" => range}) when is_map_key(@seconds, range),
    do: {range, nil, nil, nil}

  def from_params(_params), do: {@default_range, nil, nil, nil}

  @doc "The params `from_params/1` reads a custom window back from."
  def to_params({from, to}), do: [range: "custom", from: unix(from), to: unix(to)]

  defp unix(datetime), do: datetime |> DateTime.to_unix() |> Integer.to_string()

  defp parse_unix(text) when is_binary(text) do
    with {seconds, ""} <- Integer.parse(text),
         {:ok, datetime} <- DateTime.from_unix(seconds) do
      {:ok, datetime}
    else
      _ -> {:error, "Could not parse #{inspect(text)} as a Unix timestamp."}
    end
  end

  defp parse_unix(_), do: {:error, "Both from and to are required."}

  # ── From the date pickers ──────────────────────────────────────────

  @doc """
  A window from two `<input type="datetime-local">` values, which are clock
  times without a zone: they are read as times in `tz`. An hour the clocks
  repeat is taken whole, and one they skip as the moment they skip it.
  """
  def parse_custom(from, to, tz) do
    with {:ok, from} <- parse_local(from, tz, :first),
         {:ok, to} <- parse_local(to, tz, :last),
         :ok <- validate(from, to) do
      {:ok, {from, to}}
    end
  end

  defp parse_local(text, tz, repeated) when is_binary(text) do
    # Browsers leave zero seconds out.
    candidate = if byte_size(text) == 16, do: text <> ":00", else: text

    with {:ok, naive} <- NaiveDateTime.from_iso8601(candidate),
         {:ok, zoned} <- zoned(naive, tz, repeated) do
      DateTime.shift_zone(zoned, "Etc/UTC")
    else
      _ -> {:error, "Could not parse #{inspect(text)} as a date/time."}
    end
  end

  defp parse_local(_, _tz, _repeated), do: {:error, "Both From and To are required."}

  defp zoned(naive, tz, repeated) do
    case DateTime.from_naive(naive, tz) do
      {:ambiguous, first, last} -> {:ok, if(repeated == :first, do: first, else: last)}
      {:gap, _just_before, just_after} -> {:ok, just_after}
      result -> result
    end
  end

  defp validate(from, to) do
    if DateTime.before?(from, to), do: :ok, else: {:error, "From must be earlier than To."}
  end
end
