defmodule Roda.Analysis.Orchestrator do
  @moduledoc """
  Orchestrates LLM-driven qualitative analysis of citizen testimonies using a three-turn pipeline.

  ## Pipeline Architecture

  The orchestrator implements a multi-turn pipeline with **progressive saves** for resilience.
  Each step saves to the database, so work is not lost if a timeout occurs.

  ```
  ┌──────────────────────────────────────────────────────────────────────────────────────┐
  │                         PIPELINE D'ANALYSE (avec saves progressifs)                  │
  ├──────────────────────────────────────────────────────────────────────────────────────┤
  │                                                                                      │
  │  ┌─────────────┐     ┌─────────────┐     ┌─────────────┐     ┌─────────────┐        │
  │  │   Turn 1    │ ──► │   Tools     │ ──► │   Turn 2    │ ──► │   Turn 3    │        │
  │  │  (sync)     │     │   (sync)    │     │   (sync)    │     │   (async)   │        │
  │  │             │     │             │     │             │     │             │        │
  │  │ Quels tools │     │ Exécution   │     │ Rédaction   │     │ Concepts    │        │
  │  │ utiliser ?  │     │ des tools   │     │ du rapport  │     │ à explorer  │        │
  │  └──────┬──────┘     └──────┬──────┘     └──────┬──────┘     └─────────────┘        │
  │         │                   │                   │                                    │
  │         ▼                   ▼                   ▼                                    │
  │    ┌─────────┐        ┌─────────┐        ┌─────────┐                                │
  │    │ SAVE #1 │        │UPDATE #1│        │UPDATE #2│                                │
  │    │ pending │        │analyzing│        │complete │                                │
  │    └─────────┘        └─────────┘        └─────────┘                                │
  │                                                                                      │
  └──────────────────────────────────────────────────────────────────────────────────────┘
  ```

  ## Analysis Status

  | Status | Description | Data available |
  |--------|-------------|----------------|
  | `pending` | Turn 1 OK, Tools not started | themes, planned_tools |
  | `analyzing` | Tools OK, Turn 2 not started | + results |
  | `failed_tools` | Error during Tools | themes, planned_tools |
  | `failed_writing` | Error during Turn 2 | + results |
  | `complete` | All steps OK | + content |

  ## Module Structure

  The pipeline is split into focused modules:

  - `Roda.Analysis.Orchestrators.Turn1` - Tool selection based on quotes and user request
  - `Roda.Analysis.Orchestrators.Turn2` - Analysis writing with computed metrics
  - `Roda.Analysis.Orchestrators.Tools` - Parallel tool execution
  - `Roda.Workers.Turn3Worker` - Async concept exploration via Oban

  ## Payload Schema

  The `Analysis.payload` field stores structured data from the pipeline:

  ```elixir
  %{
    tools: %{
      methodology: %{
        detected_themes: [
          %{
            theme: "fiscalité",
            keywords: ["impôts", "redistribution", "services publics"],
            quote_count: 45
          }
        ],
        methodological_justification: "opinion_polarization car 3 positions distinctes...",
        planned_tools: [
          # Tool calls planned by Turn 1 (saved before execution)
          %{tool: "opinion_polarization", args: %{topic: "fiscalité", poles: [...]}}
        ],
        results: [
          # Tool execution results (nil until Tools complete)
          %{
            tool: "opinion_polarization",
            topic: "fiscalité",
            poles: [
              %{label: "redistribution", count: 45, representatives: [...]},
              %{label: "réduction impôts", count: 32, representatives: [...]}
            ]
          }
        ]
      },
      explore: nil  # Turn 3 results (filled async by Oban)
    }
  }
  ```

  ## Example Usage

  ### Basic Analysis

      iex> provider = LLM.Provider.new(:openai, model: "gpt-4o", api_key: key)
      iex> provider_emb = LLM.Provider.new(:openai, model: "text-embedding-3-small", api_key: key)
      iex> quotes = [%{"quote" => "Je pense que...", "region" => "IDF"}, ...]
      iex> ids = ["id1", "id2", ...]
      iex> {:ok, result} = Orchestrator.run_analysis(
      ...>   "Analysez les positions sur la fiscalité",
      ...>   quotes,
      ...>   ids,
      ...>   "project-abc-123",
      ...>   provider: provider,
      ...>   provider_embedding: provider_emb
      ...> )

  ## Performance Notes

  - Turn 1: ~2-5s (depends on LLM latency)
  - Tools: ~5-15s (parallel execution, depends on quote count and embeddings)
  - Turn 2: ~3-8s (depends on context size and LLM latency)
  - **Total**: ~10-30s for full synchronous pipeline

  Turn 3 (concept exploration) runs asynchronously via Oban and does not block the response.
  """

  alias Roda.Analysis.Orchestrators.{Turn1, Turn2, Tools}
  alias Roda.Graph.{Node, MetadataNodes, Transaction}
  alias Roda.Repo
  alias Roda.Workers.Turn3Worker

  require Logger

  # ===========================================================================
  # Main Entry Point
  # ===========================================================================

  @doc """
  Runs the complete analysis pipeline.

  ## Parameters
    - `user_request`: The user's analysis request
    - `quotes`: List of quote maps with "quote" key
    - `ids`: List of quote IDs for Qdrant lookup
    - `collection`: Qdrant collection name
    - `opts`: Options
      - `:provider` - LLM provider for chat (required)
      - `:provider_embedding` - Provider for embeddings (required)
      - `:progress_pid` - Optional PID for progress updates
      - `:methodological_context` - Optional markdown context for Phase 3 analysis

  ## Returns
    `{:ok, %{content: analysis, tool_results: [...], turn1: %{...}}}` or `{:error, reason}`

  ## Example

      iex> Orchestrator.run_analysis(
      ...>   "Analyse les opinions sur la fiscalité",
      ...>   quotes,
      ...>   ids,
      ...>   "project-123",
      ...>   provider: provider,
      ...>   provider_embedding: provider_embedding
      ...> )
      {:ok, %{
        content: "# Analyse...",
        tool_results: [...],
        turn1: %{detected_themes: [...], methodological_justification: "..."}
      }}
  """
  def run_analysis(user_request, quotes, ids, collection, opts) do
    provider = Keyword.fetch!(opts, :provider)
    provider_embedding = Keyword.fetch!(opts, :provider_embedding)
    progress_pid = Keyword.get(opts, :progress_pid)
    methodological_context = Keyword.get(opts, :methodological_context)

    # Measure Turn 1
    {turn1_time, turn1_result} =
      :timer.tc(fn -> Turn1.run(provider, user_request, quotes) end)

    Logger.info("⏱️  Turn 1 completed in #{format_time(turn1_time)}")

    with {:ok, turn1_data} <- turn1_result do
      # Measure tools execution
      {tools_time, tool_results} =
        :timer.tc(fn ->
          Tools.execute_parallel(turn1_data.tool_calls, provider_embedding, ids, collection,
            progress_pid: progress_pid
          )
        end)

      Logger.info("⏱️  Tools execution completed in #{format_time(tools_time)}")

      turn2_opts = if methodological_context, do: [methodological_context: methodological_context], else: []

      with {:ok, final_prompt} <- Turn2.build_prompt(user_request, quotes, tool_results, turn2_opts) do
        # Measure Turn 2
        {turn2_time, turn2_result} =
          :timer.tc(fn -> Turn2.run(provider, final_prompt) end)

        Logger.info("⏱️  Turn 2 completed in #{format_time(turn2_time)}")

        Logger.info(
          "⏱️  Total analysis time: #{format_time(turn1_time + tools_time + turn2_time)}"
        )

        with {:ok, turn2_data} <- turn2_result do
          {:ok,
           %{
             content: turn2_data.content,
             tool_results:
               Enum.map(tool_results, fn {mod, {:ok, res}} -> {mod, mod.tool_to_save(res)} end),
             turn1: %{
               detected_themes: turn1_data.detected_themes,
               methodological_justification: turn1_data.methodological_justification
             }
           }}
        end
      end
    end
  end

  @doc """
  Runs the complete analysis pipeline and saves to database.

  ## Parameters
    - `user_request`: The user's analysis request
    - `quotes`: List of quote maps with "quote" key
    - `ids`: List of quote IDs
    - `collection`: Qdrant collection name
    - `session_node`: The session Node to attach analysis to
    - `scope`: Current scope (organization, project)
    - `opts`: Options
      - `:provider` - LLM provider for chat (required)
      - `:provider_embedding` - Provider for embeddings (required)
      - `:title` - Analysis title (optional, defaults to "Analyse")
      - `:methodological_context` - Optional markdown context for Phase 3 analysis

  ## Returns
    `{:ok, %{analysis: analysis_node}}` or `{:error, reason}`

  ## Example

      iex> Orchestrator.run_and_save_analysis(
      ...>   "Analyse les opinions",
      ...>   quotes,
      ...>   ids,
      ...>   "project-123",
      ...>   session_node,
      ...>   scope,
      ...>   provider: provider,
      ...>   provider_embedding: provider_emb,
      ...>   title: "Analyse fiscalité"
      ...> )
      {:ok, %{analysis: %Node{...}}}
  """
  def run_and_save_analysis(user_request, quotes, ids, collection, session_node, scope, opts) do
    provider = Keyword.fetch!(opts, :provider)
    provider_embedding = Keyword.fetch!(opts, :provider_embedding)
    progress_pid = Keyword.get(opts, :progress_pid)
    methodological_context = Keyword.get(opts, :methodological_context)

    # ═══════════════════════════════════════════════════════════════════════════
    # TURN 1 + SAVE #1 (status: "pending")
    # ═══════════════════════════════════════════════════════════════════════════
    {turn1_time, turn1_result} = :timer.tc(fn -> Turn1.run(provider, user_request, quotes) end)
    Logger.info("⏱️  Turn 1 completed in #{format_time(turn1_time)}")

    with {:ok, turn1_data} <- turn1_result,
         {:ok, %{analysis: analysis}} <-
           save_after_turn1(turn1_data, user_request, ids, session_node, scope, opts) do
      Logger.info("💾 SAVE #1: Analysis #{analysis.id} saved with status 'pending'")

      # ═══════════════════════════════════════════════════════════════════════════
      # TOOLS + UPDATE #1 (status: "analyzing")
      # ═══════════════════════════════════════════════════════════════════════════
      {tools_time, tools_result} =
        :timer.tc(fn ->
          Tools.execute_parallel(turn1_data.tool_calls, provider_embedding, ids, collection,
            progress_pid: progress_pid
          )
        end)

      Logger.info("⏱️  Tools execution completed in #{format_time(tools_time)}")

      case tools_result do
        tool_results when is_list(tool_results) ->
          {:ok, analysis} = update_after_tools(analysis, tool_results)
          Logger.info("💾 UPDATE #1: Analysis #{analysis.id} updated with status 'analyzing'")

          # ═══════════════════════════════════════════════════════════════════════════
          # TURN 2 + UPDATE #2 (status: "complete")
          # ═══════════════════════════════════════════════════════════════════════════
          turn2_opts = if methodological_context, do: [methodological_context: methodological_context], else: []

          with {:ok, final_prompt} <- Turn2.build_prompt(user_request, quotes, tool_results, turn2_opts) do
            {turn2_time, turn2_result} = :timer.tc(fn -> Turn2.run(provider, final_prompt) end)
            Logger.info("⏱️  Turn 2 completed in #{format_time(turn2_time)}")

            Logger.info(
              "⏱️  Total analysis time: #{format_time(turn1_time + tools_time + turn2_time)}"
            )

            case turn2_result do
              {:ok, turn2_data} ->
                {:ok, analysis} = update_after_turn2(analysis, turn2_data, opts)
                Logger.info("💾 UPDATE #2: Analysis #{analysis.id} updated with status 'complete'")

                # Enqueue Turn 3 asynchronously
                enqueue_turn3(analysis.id, scope, opts)
                {:ok, %{analysis: analysis}}

              {:error, reason} ->
                Logger.error("❌ Turn 2 failed: #{inspect(reason)}")
                {:ok, _} = mark_as_failed(analysis, "failed_writing")
                {:error, {:turn2_failed, reason}}
            end
          end

        {:error, reason} ->
          Logger.error("❌ Tools execution failed: #{inspect(reason)}")
          {:ok, _} = mark_as_failed(analysis, "failed_tools")
          {:error, {:tools_failed, reason}}
      end
    end
  end

  # ===========================================================================
  # Delegated Functions (for backwards compatibility)
  # ===========================================================================

  @doc """
  Runs Turn 1: build prompt with sample quotes + tools → LLM returns tool calls.

  Delegated to `Roda.Analysis.Orchestrators.Turn1.run/3`.
  """
  defdelegate run_turn1(provider, prompt, quotes), to: Turn1, as: :run

  @doc """
  Runs Turn 2: generates the final analysis text based on computed results.

  Delegated to `Roda.Analysis.Orchestrators.Turn2.run/3`.

  ## Options
    - `:timeout` - Request timeout in milliseconds (default: 180_000 = 3 min)
  """
  defdelegate run_turn2(provider, prompt, opts \\ []), to: Turn2, as: :run

  @doc """
  Builds the Turn 2 prompt by letting each tool inject its formatted output.

  Delegated to `Roda.Analysis.Orchestrators.Turn2.build_prompt/4`.

  ## Options
    - `:methodological_context` - Optional markdown context for Phase 3 analysis
  """
  defdelegate build_turn2_prompt(user_request, quotes, tool_results, opts \\ []),
    to: Turn2,
    as: :build_prompt

  @doc """
  Executes tools in parallel using Task.async_stream.

  Delegated to `Roda.Analysis.Orchestrators.Tools.execute_parallel/5`.
  """
  defdelegate execute_tools_parallel(tool_calls, provider_embedding, ids, collection, opts \\ []),
    to: Tools,
    as: :execute_parallel

  @doc """
  Executes all tool calls sequentially and returns results.

  Delegated to `Roda.Analysis.Orchestrators.Tools.execute/5`.
  """
  defdelegate execute_tools(tool_calls, provider_embedding, ids, collection, opts \\ []),
    to: Tools,
    as: :execute

  @doc """
  Generates the Turn 2 prompt for final analysis writing.

  **DEPRECATED**: Use `build_turn2_prompt/3` instead.

  Delegated to `Roda.Analysis.Orchestrators.Turn2.prompt/3`.
  """
  defdelegate turn2_prompt(user_request, results, representative_quotes), to: Turn2, as: :prompt

  @doc """
  Extracts representative quotes from tool results for Turn 2.

  **DEPRECATED**: Representatives are now included directly in tool results.

  Delegated to `Roda.Analysis.Orchestrators.Turn2.extract_representatives/1`.
  """
  defdelegate extract_representatives(results), to: Turn2

  @doc """
  Returns the list of available tools.

  Delegated to `Roda.Analysis.Orchestrators.Turn1.available_tools/0`.
  """
  defdelegate available_tools(), to: Turn1

  @doc """
  Returns the Turn 1 schema for reference.

  Delegated to `Roda.Analysis.Orchestrators.Turn1.schema/0`.
  """
  defdelegate tools_schema(), to: Turn1, as: :schema

  # ===========================================================================
  # Private Helpers
  # ===========================================================================

  defp format_time(microseconds) do
    seconds = microseconds / 1_000_000
    "#{Float.round(seconds, 2)}s"
  end

  # ===========================================================================
  # Progressive Save Helpers
  # ===========================================================================

  # Saves the analysis after Turn 1 completes with status "pending".
  # Stores detected themes, methodological justification, and planned tool calls.
  # IMPORTANT: All keys must be strings for JSONB compatibility with subsequent updates.
  defp save_after_turn1(turn1_data, user_request, ids, session_node, scope, opts) do
    attrs = %{
      status: "pending",
      content: nil,
      title: opts[:title],
      prompt: user_request,
      type: "text",
      ids: ids,
      payload: %{
        "tools" => %{
          "methodology" => %{
            "detected_themes" => stringify_keys(turn1_data.detected_themes),
            "methodological_justification" => turn1_data.methodological_justification,
            "planned_tools" => normalize_tool_calls(turn1_data.tool_calls),
            "results" => nil
          },
          "explore" => nil
        }
      }
    }

    Transaction.add_analysis_session(attrs, session_node, scope)
  end

  # Normalizes tool_calls to a JSON-serializable format for storage.
  defp normalize_tool_calls(tool_calls) do
    Enum.map(tool_calls, fn tc ->
      %{
        "tool" => to_string(tc.tool),
        "args" => stringify_keys(tc.args)
      }
    end)
  end

  # Recursively converts atom keys to string keys for JSON storage.
  defp stringify_keys(map) when is_map(map) do
    Map.new(map, fn {k, v} -> {to_string(k), stringify_keys(v)} end)
  end

  defp stringify_keys(list) when is_list(list) do
    Enum.map(list, &stringify_keys/1)
  end

  defp stringify_keys(value), do: value

  # Updates the analysis after Tools execution with status "analyzing".
  # Adds the computed tool results to the methodology section.
  defp update_after_tools(analysis, tool_results) do
    # Reload from DB to ensure consistent string keys in metadata (JSONB)
    analysis = Repo.get!(Node, analysis.id)
    current_metadata = analysis.metadata
    current_payload = current_metadata["payload"] || %{}
    current_tools = current_payload["tools"] || %{}
    current_methodology = current_tools["methodology"] || %{}

    # Add results to methodology
    results = Enum.map(tool_results, fn {mod, {:ok, res}} -> mod.tool_to_save(res) end)

    updated_methodology = Map.put(current_methodology, "results", results)
    updated_tools = Map.put(current_tools, "methodology", updated_methodology)
    updated_payload = Map.put(current_payload, "tools", updated_tools)

    updated_metadata =
      current_metadata
      |> Map.put("status", "analyzing")
      |> Map.put("payload", updated_payload)

    Node.node_changeset(analysis, MetadataNodes.Analysis, metadata: updated_metadata)
    |> Repo.update()
  end

  # Updates the analysis after Turn 2 completes with status "complete".
  # Adds the generated content and final title.
  defp update_after_turn2(analysis, turn2_data, opts) do
    # Reload from DB to ensure consistent string keys in metadata (JSONB)
    analysis = Repo.get!(Node, analysis.id)
    current_metadata = analysis.metadata

    updated_metadata =
      current_metadata
      |> Map.put("status", "complete")
      |> Map.put("content", turn2_data.content)
      |> Map.put("title", opts[:title] || "Analyse")

    Node.node_changeset(analysis, MetadataNodes.Analysis, metadata: updated_metadata)
    |> Repo.update()
  end

  # Marks the analysis as failed with the given status.
  # Used when Tools or Turn 2 encounters an error.
  defp mark_as_failed(analysis, failure_status) do
    # Reload from DB to ensure consistent string keys in metadata (JSONB)
    analysis = Repo.get!(Node, analysis.id)
    current_metadata = analysis.metadata
    updated_metadata = Map.put(current_metadata, "status", failure_status)

    Node.node_changeset(analysis, MetadataNodes.Analysis, metadata: updated_metadata)
    |> Repo.update()
  end

  # Enqueues Turn 3 worker to extract exploration concepts.
  #
  # This runs asynchronously after the analysis is saved. If enqueueing fails,
  # we log a warning but don't fail the overall operation since Turn 3 is optional.
  defp enqueue_turn3(analysis_id, scope, opts) do
    job_args = %{
      "analysis_id" => analysis_id,
      "scope" => %{
        "organization_id" => scope.organization.id,
        "collection" => opts[:collection] || scope.project.id
      }
    }

    case Turn3Worker.new(job_args) |> Oban.insert() do
      {:ok, _job} ->
        Logger.info("Enqueued Turn3Worker for analysis #{analysis_id}")
        :ok

      {:error, reason} ->
        Logger.warning(
          "Failed to enqueue Turn3Worker for analysis #{analysis_id}: #{inspect(reason)}"
        )

        :ok
    end
  end
end
