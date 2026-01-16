defmodule Roda.Analysis.VectorStore do
  @moduledoc """
  Wrapper for Qdrant operations needed by the analysis pipeline.

  Provides functions to retrieve embeddings by IDs for classification.

  ## Technical Debt

  - TLDR: Remove `region` from Qdrant payload. Currently fetched but never populated,
    causes LLM hallucinations in Turn 2 when it sees empty region fields.
  - TLDR: Add ETS + GenServer cache for embeddings. Currently fetches from Qdrant on
    every request. Pattern: GenServer manages lifecycle (load/invalidate/refresh),
    ETS stores data for concurrent reads. Avoids network latency on repeated analyses.
  """

  require Logger

  @doc """
  Retrieves points (embeddings + payload) by IDs from Qdrant.

  ## Parameters
    - `collection_name`: The Qdrant collection (usually project_id)
    - `ids`: List of point IDs to retrieve

  ## Returns
    `{:ok, points}` where points is a list of maps with :id, :embedding, :quote, :region
    `{:error, reason}` on failure

  ## Example

      iex> Roda.Analysis.VectorStore.get_points_by_ids("project-123", ["uuid1", "uuid2"])
      {:ok, [
        %{id: "uuid1", embedding: [...], quote: "...", region: "IDF"},
        %{id: "uuid2", embedding: [...], quote: "...", region: "PACA"}
      ]}
  """
  def get_points_by_ids(collection_name, ids) when is_list(ids) do
    body = %{
      ids: ids,
      with_payload: true,
      with_vector: true
    }

    case Qdrant.get_points(collection_name, body) do
      {:ok, %{body: %{"result" => points}}} ->
        formatted =
          points
          |> Enum.map(&format_point/1)

        {:ok, formatted}

      {:ok, %{body: body}} ->
        Logger.error("Unexpected Qdrant response: #{inspect(body)}")
        {:error, :unexpected_response}

      {:error, reason} ->
        Logger.error("Qdrant get_points error: #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Retrieves points in batches to avoid timeout on large requests.

  ## Parameters
    - `collection_name`: The Qdrant collection
    - `ids`: List of point IDs
    - `batch_size`: Number of IDs per batch (default: 100)

  ## Returns
    Same as get_points_by_ids/2
  """
  def get_points_by_ids_batched(collection_name, ids, batch_size \\ 100) do
    ids
    |> Enum.chunk_every(batch_size)
    |> Enum.reduce_while({:ok, []}, fn batch, {:ok, acc} ->
      case get_points_by_ids(collection_name, batch) do
        {:ok, points} -> {:cont, {:ok, acc ++ points}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  @doc """
  Retrieves a random sample of points from a list of IDs.

  Useful for Turn 1 where we only need a sample for context.

  ## Parameters
    - `collection_name`: The Qdrant collection
    - `ids`: List of all available IDs
    - `sample_size`: Number of points to sample (default: 500)

  ## Returns
    Same as get_points_by_ids/2 but with sampled subset
  """
  def get_sample_points(collection_name, ids, sample_size \\ 500) do
    sampled_ids =
      ids
      |> Enum.shuffle()
      |> Enum.take(sample_size)

    get_points_by_ids_batched(collection_name, sampled_ids)
  end

  # Formats a Qdrant point into our internal structure
  defp format_point(point) do
    %{
      id: point["id"],
      embedding: point["vector"],
      quote: get_in(point, ["payload", "quote"]) || "",
      region: get_in(point, ["payload", "region"]) || "",
      department: get_in(point, ["payload", "department"]) || "",
      city: get_in(point, ["payload", "city"]) || ""
    }
  end
end
