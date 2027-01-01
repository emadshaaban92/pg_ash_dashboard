defmodule PgAshDashboard.Page.WorkerStatus do
  @moduledoc "What the page says about the workers `PgAshDashboard` runs for a repo."

  @doc "The sampler, or why it cannot be asked from this node."
  def sampler(repo) do
    case PgAshDashboard.Sampler.status(repo) do
      %{} = info ->
        Map.put(info, :available?, true)

      {:error, reason} ->
        %{available?: false, interval_ms: nil, note: absent_note(repo, reason)}
    end
  end

  # Why a worker cannot be asked from this node.
  defp absent_note(_repo, :unresponsive), do: "busy in the database, not answering"

  defp absent_note(repo, :not_found) do
    case PgAshDashboard.role(repo) do
      :standby -> "running on another node"
      :disconnected -> "no database connection for sampling"
      :not_running -> "not run by this node"
      _starting -> "starting"
    end
  end

  @doc "The four maintenance workers, as rows for the Internals tab."
  def rollers(repo) do
    for {label, name} <- [
          {"minute", PgAshDashboard.MinuteRoller},
          {"hour", PgAshDashboard.HourRoller},
          {"cleanup", PgAshDashboard.CleanupRoller},
          {"rotate", PgAshDashboard.RotateRoller}
        ] do
      case PgAshDashboard.Roller.status(repo, name) do
        {:error, reason} ->
          %{label: label, available?: false, note: absent_note(repo, reason), level: :yellow}

        s ->
          %{
            label: label,
            available?: true,
            last_run: s.last_run,
            last_result: s.last_result,
            interval_ms: s.interval_ms,
            level: roller_level(s)
          }
      end
    end
  end

  # Healthy if the last run was within twice the configured interval —
  # leaves room for the natural backoff after a failure without flipping
  # red on the first stutter.
  defp roller_level(%{last_run: nil}), do: :yellow

  defp roller_level(%{last_run: %DateTime{} = ts, interval_ms: int}) do
    age_secs = DateTime.diff(DateTime.utc_now(), ts, :second)
    threshold = trunc(int / 1000) * 2
    if age_secs <= threshold, do: :green, else: :red
  end

  defp roller_level(_), do: :yellow
end
