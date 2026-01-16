defmodule Roda.Workers.Jobs do
  alias Roda.Repo
  import Ecto.Query

  @doc """
  Lists all Oban jobs for a specific question.

  ## Parameters
    - question_id: The ID of the question to filter jobs by

  ## Example

      iex> Roda.Workers.Jobs.list_question_jobs(123)
      [%Oban.Job{...}, ...]
  """
  def list_question_jobs(question_id) do
    Oban.Job
    |> where(
      [j],
      fragment("?->>'question_id' = ?", j.args, ^to_string(question_id)) and
        j.worker == "Roda.Workers.QuestionWorker"
    )
    |> Repo.all()
  end

  def delete_question_worker(question_id, period_start, period_end) do
    Oban.Job
    |> where(
      [j],
      fragment("?->>'question_id' = ?", j.args, ^to_string(question_id)) and
        fragment("?->>'period_start' = ?", j.args, ^to_string(period_start)) and
        fragment("?->>'period_end' = ?", j.args, ^to_string(period_end)) and
        j.worker == "Roda.Workers.QuestionWorker"
    )
    |> Repo.all()
    |> Enum.each(&Repo.delete!(&1))
  end

  @doc """
  Gets the Turn3Worker job status for a given analysis_id.

  Returns one of:
  - :not_found - No job exists
  - :scheduled - Job is waiting to run
  - :available - Job is ready to be picked up
  - :executing - Job is currently running
  - :completed - Job finished successfully
  - :retryable - Job failed and will retry
  - :discarded - Job failed permanently

  ## Example

      iex> get_turn3_job_status("analysis-uuid")
      :completed
  """
  def get_turn3_job_status(analysis_id) do
    query =
      from j in Oban.Job,
        where: j.worker == "Roda.Workers.Turn3Worker",
        where: fragment("?->>'analysis_id' = ?", j.args, ^analysis_id),
        order_by: [desc: j.inserted_at],
        limit: 1,
        select: j.state

    case Repo.one(query) do
      nil -> :not_found
      state -> String.to_existing_atom(state)
    end
  end

  @doc """
  Gets the Turn3Worker job details for a given analysis_id.

  Returns the most recent job or nil if not found.

  ## Example

      iex> get_turn3_job("analysis-uuid")
      %Oban.Job{state: "completed", ...}
  """
  def get_turn3_job(analysis_id) do
    from(j in Oban.Job,
      where: j.worker == "Roda.Workers.Turn3Worker",
      where: fragment("?->>'analysis_id' = ?", j.args, ^analysis_id),
      order_by: [desc: j.inserted_at],
      limit: 1
    )
    |> Repo.one()
  end

  @doc """
  Returns the exploration status for an analysis.

  Checks both the payload and the job status to determine the current state.

  Returns one of:
  - `{:completed, explore_data}` - Exploration finished with data
  - `:not_started` - No job has been created
  - `:completed_no_data` - Job finished but no data in payload (error case)
  - `{:in_progress, status}` - Job is running, where status is one of :scheduled, :available, :executing, :retryable

  ## Example

      iex> get_exploration_status(%{id: "uuid", metadata: %{"payload" => %{"tools" => %{"explore" => data}}}})
      {:completed, data}

      iex> get_exploration_status(%{id: "uuid", metadata: %{}})
      :not_started
  """
  def get_exploration_status(analysis) do
    explore_data = get_in(analysis.metadata, ["payload", "tools", "explore"])

    cond do
      explore_data != nil ->
        {:completed, explore_data}

      true ->
        case get_turn3_job_status(analysis.id) do
          :not_found -> :not_started
          :completed -> :completed_no_data
          status -> {:in_progress, status}
        end
    end
  end
end
