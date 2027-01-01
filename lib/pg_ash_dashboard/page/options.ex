defmodule PgAshDashboard.Page.Options do
  @moduledoc """
  Checks the options of `PgAshDashboard.Page`, where they are documented.
  """

  require Logger

  @doc "The options as the map the page is mounted with. A wrong one raises."
  def validate!(opts) do
    opts =
      Keyword.validate!(opts, [
        :repo,
        :available_tzs,
        title: "pg_ash",
        vcpus: nil,
        allow_pause?: true,
        default_tz: "Etc/UTC"
      ])

    default_tz = opts[:default_tz]
    available_tzs = opts[:available_tzs] || Enum.uniq([default_tz, "Etc/UTC"])

    check!(opts, :repo, "an Ecto.Repo module", &(is_atom(&1) and &1 != nil))
    check!(opts, :title, "a string", &is_binary/1)
    check!(opts, :vcpus, "a number of CPU cores or {module, function, args}", &vcpus_option?/1)
    check!(opts, :allow_pause?, "true or false", &is_boolean/1)
    check!(opts, :default_tz, "a timezone the timezone database knows", &tz_known?/1)

    check!(opts, :available_tzs, "a list of known timezones with the default one", fn _given ->
      is_list(available_tzs) and default_tz in available_tzs and
        Enum.all?(available_tzs, &tz_known?/1)
    end)

    %{
      repo: opts[:repo],
      title: opts[:title],
      vcpus: vcpus(opts[:vcpus]),
      allow_pause?: opts[:allow_pause?],
      default_tz: default_tz,
      available_tzs: available_tzs
    }
  end

  defp check!(opts, key, expected, valid?) do
    if not valid?.(opts[key]) do
      raise ArgumentError,
            "the pg_ash page expects #{inspect(key)} to be #{expected}, " <>
              "got: #{inspect(opts[key])}"
    end
  end

  defp vcpus_option?({module, function, args}),
    do: is_atom(module) and is_atom(function) and is_list(args)

  defp vcpus_option?(count), do: is_nil(count) or vcpus_count?(count)

  defp vcpus_count?(count), do: is_integer(count) and count > 0

  # LiveDashboard sets every page up whichever is opened, so a wrong value found
  # at runtime must not raise: it would take the whole dashboard down.
  defp vcpus({module, function, args} = source) do
    count = apply(module, function, args)

    if is_nil(count) or vcpus_count?(count) do
      count
    else
      Logger.warning(
        "The pg_ash page draws no capacity line: #{inspect(source)} gave #{inspect(count)}, " <>
          "not a number of CPU cores"
      )

      nil
    end
  end

  defp vcpus(count), do: count

  defp tz_known?(tz),
    do: is_binary(tz) and match?({:ok, _}, DateTime.shift_zone(DateTime.utc_now(), tz))
end
