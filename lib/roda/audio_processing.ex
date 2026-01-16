# defmodule Roda.AudioProcessing do
#   @moduledoc """
#   Context for audio processing pipeline.
#
#   Handles asynchronous audio transcription, embedding generation,
#   and entity extraction through a multi-step Oban worker pipeline.
#   """
#
#   alias Roda.AudioProcessing.Workers.TranscribeWorker
#   alias Roda.Repo
#
#   @doc """
#   Starts the audio processing pipeline for a given audio file.
#
#   Enqueues the first worker (TranscribeWorker) which will chain
#   subsequent workers automatically.
#
#   ## Example
#
#       iex> AudioProcessing.start_pipeline("audio-123", user_id: "user-456")
#       {:ok, %Oban.Job{id: 789}}
#
#   ## Options
#
#     * `:user_id` - User ID for tracking and rate limiting
#     * `:priority` - Job priority (0-3, default: 1)
#     * `:scheduled_at` - Schedule job for later (DateTime)
#
#   """
#   def start_pipeline(audio_id, opts \\ []) do
#     user_id = Keyword.get(opts, :user_id)
#     priority = Keyword.get(opts, :priority, 1)
#     scheduled_at = Keyword.get(opts, :scheduled_at)
#
#     with :ok <- check_rate_limit(user_id),
#          {:ok, _audio_job} <- create_audio_job(audio_id, user_id) do
#       %{audio_id: audio_id, user_id: user_id}
#       |> TranscribeWorker.new(priority: priority, scheduled_at: scheduled_at)
#       |> Oban.insert()
#     end
#   end
#
#   @doc """
#   Cancels an audio processing pipeline.
#
#   Cancels all pending and executing jobs for the given audio ID.
#
#   ## Example
#
#       iex> AudioProcessing.cancel_pipeline("audio-123")
#       {:ok, 3}
#
#   """
#   def cancel_pipeline(audio_id) do
#     import Ecto.Query
#
#     query =
#       Oban.Job
#       |> where([j], j.state in ["available", "scheduled", "executing", "retryable"])
#       |> where([j], fragment("? @> ?", j.args, ^%{audio_id: audio_id}))
#
#     case Repo.update_all(query, set: [state: "cancelled"]) do
#       {count, _} when count > 0 ->
#         broadcast_pipeline_cancelled(audio_id)
#         {:ok, count}
#
#       {0, _} ->
#         {:error, :no_jobs_found}
#     end
#   end
#
#   @doc """
#   Lists all active pipelines for a user.
#
#   ## Example
#
#       iex> AudioProcessing.list_user_pipelines("user-456")
#       [%{audio_id: "audio-123", status: "transcribing", progress: 0.25}]
#
#   """
#   def list_user_pipelines(user_id) do
#     import Ecto.Query
#
#     Oban.Job
#     |> where([j], j.state in ["available", "scheduled", "executing", "retryable"])
#     |> where([j], fragment("? @> ?", j.args, ^%{user_id: user_id}))
#     |> order_by([j], desc: j.inserted_at)
#     |> Repo.all()
#     |> Enum.map(&format_pipeline_status/1)
#   end
#
#   @doc """
#   Retries a failed pipeline from the last successful step.
#
#   ## Example
#
#       iex> AudioProcessing.retry_pipeline("audio-123")
#       {:ok, %Oban.Job{}}
#
#   """
#   def retry_pipeline(audio_id) do
#     case get_last_successful_step(audio_id) do
#       {:ok, last_step, context} ->
#         enqueue_next_step(last_step, context)
#
#       {:error, :no_successful_steps} ->
#         start_pipeline(audio_id)
#
#       error ->
#         error
#     end
#   end
#
#   # Private functions
#
#   defp check_rate_limit(nil), do: :ok
#
#   defp check_rate_limit(user_id) do
#     key = "audio_processing:#{user_id}"
#
#     case Cachex.incr(:rate_limit_cache, key) do
#       {:ok, 1} ->
#         Cachex.expire(:rate_limit_cache, key, :timer.hours(1))
#         :ok
#
#       {:ok, count} when count <= 10 ->
#         :ok
#
#       {:ok, _count} ->
#         {:error, :rate_limit_exceeded}
#
#       error ->
#         error
#     end
#   end
#
#   defp create_audio_job(audio_id, user_id) do
#     # Track pipeline in database for monitoring
#     attrs = %{
#       id: audio_id,
#       user_id: user_id,
#       status: "pending",
#       started_at: DateTime.utc_now()
#     }
#
#     # TODO: Implement AudioJob schema
#     {:ok, attrs}
#   end
#
#   defp broadcast_pipeline_cancelled(audio_id) do
#     Phoenix.PubSub.broadcast(
#       Roda.PubSub,
#       "audio_processing",
#       {:pipeline_cancelled, audio_id}
#     )
#   end
#
#   defp format_pipeline_status(job) do
#     %{
#       audio_id: job.args["audio_id"],
#       status: determine_status(job.worker),
#       progress: calculate_progress(job.worker, job.attempt),
#       inserted_at: job.inserted_at,
#       worker: job.worker,
#       errors: job.errors
#     }
#   end
#
#   defp determine_status("Elixir.Roda.AudioProcessing.Workers.TranscribeWorker"),
#     do: "transcribing"
#
#   defp determine_status("Elixir.Roda.AudioProcessing.Workers.SaveTranscriptionWorker"),
#     do: "saving"
#
#   defp determine_status("Elixir.Roda.AudioProcessing.Workers.EmbeddingWorker"),
#     do: "embedding"
#
#   defp determine_status("Elixir.Roda.AudioProcessing.Workers.EntityExtractionWorker"),
#     do: "extracting_entities"
#
#   defp determine_status(_), do: "unknown"
#
#   defp calculate_progress("Elixir.Roda.AudioProcessing.Workers.TranscribeWorker", _), do: 0.25
#   defp calculate_progress("Elixir.Roda.AudioProcessing.Workers.SaveTranscriptionWorker", _), do: 0.50
#   defp calculate_progress("Elixir.Roda.AudioProcessing.Workers.EmbeddingWorker", _), do: 0.75
#   defp calculate_progress("Elixir.Roda.AudioProcessing.Workers.EntityExtractionWorker", _), do: 1.0
#   defp calculate_progress(_, _), do: 0.0
#
#   defp get_last_successful_step(audio_id) do
#     # TODO: Implement logic to find last successful step
#     {:error, :not_implemented}
#   end
#
#   defp enqueue_next_step(_last_step, _context) do
#     {:error, :not_implemented}
#   end
# end
