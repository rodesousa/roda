defmodule Roda.Analysis.Orchestrators.Tools do
  @moduledoc """
  Tool Execution for the analysis pipeline.

  Executes computational tools in parallel using `Task.async_stream`.
  Each tool performs quantitative analysis on the quote corpus and returns
  metrics with representative quotes.

  ## Available Tools

  - `OpinionPolarization`: Clusters quotes into 3-4 distinct opinion poles using embeddings
  - `OpinionDistribution`: Binary classification (for/against) on a specific topic

  ## Output

  Returns a list of `{tool_module, {:ok, result}}` tuples.

  ## Example

      iex> tool_results = Tools.execute_parallel(
      ...>   turn1_result.tool_calls,
      ...>   provider_embedding,
      ...>   ids,
      ...>   collection
      ...> )
      [
        {OpinionPolarization, {:ok, %{topic: "fiscalité", poles: [...]}}},
        {OpinionDistribution, {:ok, %{topic: "services", opinions: [...]}}}
      ]

  ## Technical Debt

  - TLDR: Consolidate `execute/5` and `execute_parallel/5` into single function
  """

  alias Roda.Analysis.Orchestrators.Turn1

  require Logger

  @doc """
  Executes tools in parallel using Task.async_stream.

  ## Parameters
    - `tool_calls`: List of tool calls from Turn 1
    - `provider_embedding`: Provider for embeddings
    - `ids`: List of quote IDs
    - `collection`: Qdrant collection name
    - `opts`: Options (e.g., `progress_pid: pid`)

  ## Returns
    List of `{tool_module, {:ok, result}}` tuples

  ## Example

      iex> Tools.execute_parallel(tool_calls, provider, ids, "quotes_123")
      [{OpinionPolarization, {:ok, %{topic: "fiscalité", poles: [...]}}}]
  """
  def execute_parallel(tool_calls, provider_embedding, ids, collection, opts \\ []) do
    tool_calls
    |> Task.async_stream(
      fn %{tool: tool_name, args: args} ->
        tool_mod = Turn1.tool_module(tool_name)

        {time, result} =
          :timer.tc(fn ->
            tool_mod.execute(provider_embedding, args, ids, collection, opts)
          end)

        Logger.info("⏱️  Tool #{tool_name} completed in #{format_time(time)}")
        {tool_mod, result}
      end,
      timeout: 60_000,
      max_concurrency: 4
    )
    |> Enum.map(fn {:ok, result} -> result end)
  end

  @doc """
  Executes all tool calls sequentially and returns results.

  ## Parameters
    - `tool_calls`: List of tool calls from Turn 1 result
    - `provider_embedding`: Provider configured for embeddings
    - `ids`: List of quote IDs to analyze
    - `collection`: Qdrant collection name
    - `opts`: Options (e.g., `progress_pid: pid`)

  ## Returns
    List of `{tool_module, {:ok, result}}` or `{nil, {:error, reason}}` for each tool call

  ## Example

      iex> results = Tools.execute(tool_calls, provider_embedding, ids, collection)
      [{OpinionPolarization, {:ok, %{topic: "fiscalité", poles: [...]}}}]
  """
  def execute(tool_calls, provider_embedding, ids, collection, opts \\ []) do
    Enum.map(tool_calls, fn %{tool: tool_name, args: args} ->
      case Turn1.tool_module(tool_name) do
        nil ->
          Logger.warning("Unknown tool: #{tool_name}")
          {nil, {:error, {:unknown_tool, tool_name}}}

        tool_mod ->
          result = tool_mod.execute(provider_embedding, args, ids, collection, opts)
          {tool_mod, result}
      end
    end)
  end

  # ===========================================================================
  # Private Helpers
  # ===========================================================================

  defp format_time(microseconds) do
    seconds = microseconds / 1_000_000
    "#{Float.round(seconds, 2)}s"
  end
end
