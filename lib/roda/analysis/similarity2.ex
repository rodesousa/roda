defmodule Roda.Analysis.Similarity2 do
  @moduledoc """
  Finds quotes similar to a given quote using vector similarity search.

  Uses Qdrant to retrieve the embedding of a quote and find similar quotes
  in the same collection based on cosine similarity.

  ## Example

      iex> Similarity2.find_similar("quote_uuid", collection: "project_id", limit: 20)
      {:ok, [%{id: "...", quote: "...", score: 0.89}, ...]}
  """

  require Logger

  alias Roda.Analysis.VectorStore

  @default_limit 20
  @default_score_threshold 0.4

  @doc """
  Finds quotes similar to the given quote.

  Retrieves the embedding of the source quote from Qdrant, then searches
  for similar quotes in the same collection using cosine similarity.

  ## Parameters
    - `quote_id`: The UUID of the quote to find similars for
    - `opts`: Options
      - `:collection` - Qdrant collection name (required, usually project_id)
      - `:limit` - Maximum number of results (default: 20)
      - `:score_threshold` - Minimum similarity score (default: 0.4)

  ## Returns
    `{:ok, results}` where results is a list of `%{id, quote, score, region, department, city}`
    `{:error, reason}` on failure

  ## Example

      iex> Similarity2.find_similar("abc-123", collection: "project-456", limit: 10)
      {:ok, [
        %{id: "def-789", quote: "...", score: 0.92, region: "IDF", department: "75", city: "Paris"},
        %{id: "ghi-012", quote: "...", score: 0.87, region: "PACA", department: "13", city: "Marseille"}
      ]}
  """
  def find_similar(quote_id, opts \\ []) do
    collection = Keyword.fetch!(opts, :collection)
    limit = Keyword.get(opts, :limit, @default_limit)
    score_threshold = Keyword.get(opts, :score_threshold, @default_score_threshold)

    with {:ok, [source_point]} <- VectorStore.get_points_by_ids(collection, [quote_id]),
         {:ok, results} <- search_similar(collection, source_point.embedding, quote_id, limit, score_threshold) do
      {:ok, results}
    else
      {:ok, []} ->
        Logger.warning("Quote not found in Qdrant: #{quote_id}")
        {:error, :quote_not_found}

      {:error, reason} ->
        Logger.error("Similarity search failed: #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Finds quotes similar to multiple source quotes.

  Computes the centroid (average) of the source quotes' embeddings,
  then searches for similar quotes. Useful for finding quotes similar
  to a Piste (collection of quotes).

  ## Parameters
    - `quote_ids`: List of quote UUIDs
    - `opts`: Same as find_similar/2

  ## Returns
    Same as find_similar/2

  ## Example

      iex> Similarity2.find_similar_to_cluster(["abc", "def", "ghi"], collection: "project-456")
      {:ok, [%{id: "jkl", quote: "...", score: 0.78}, ...]}
  """
  def find_similar_to_cluster(quote_ids, opts \\ []) when is_list(quote_ids) do
    collection = Keyword.fetch!(opts, :collection)
    limit = Keyword.get(opts, :limit, @default_limit)
    score_threshold = Keyword.get(opts, :score_threshold, @default_score_threshold)

    with {:ok, points} <- VectorStore.get_points_by_ids_batched(collection, quote_ids),
         true <- length(points) > 0 || {:error, :no_points_found},
         centroid <- compute_centroid(points),
         {:ok, results} <- search_similar_excluding(collection, centroid, quote_ids, limit, score_threshold) do
      {:ok, results}
    else
      {:error, reason} ->
        Logger.error("Cluster similarity search failed: #{inspect(reason)}")
        {:error, reason}

      false ->
        {:error, :no_points_found}
    end
  end

  # Searches for similar quotes using Qdrant
  defp search_similar(collection, embedding, exclude_id, limit, score_threshold) do
    # Request more results than needed to account for filtering
    body = %{
      vector: embedding,
      limit: limit + 1,
      with_payload: true,
      with_vector: false,
      score_threshold: score_threshold
    }

    case Qdrant.search_points(collection, body) do
      {:ok, %{body: %{"result" => results}}} ->
        formatted =
          results
          |> Enum.reject(fn r -> r["id"] == exclude_id end)
          |> Enum.take(limit)
          |> Enum.map(&format_result/1)

        {:ok, formatted}

      {:ok, %{body: body}} ->
        Logger.error("Unexpected Qdrant search response: #{inspect(body)}")
        {:error, :unexpected_response}

      {:error, reason} ->
        Logger.error("Qdrant search error: #{inspect(reason)}")
        {:error, reason}
    end
  end

  # Searches for similar quotes excluding a list of IDs
  defp search_similar_excluding(collection, embedding, exclude_ids, limit, score_threshold) do
    # Use a filter to exclude the source IDs
    body = %{
      vector: embedding,
      limit: limit,
      with_payload: true,
      with_vector: false,
      score_threshold: score_threshold,
      filter: %{
        must_not: [%{has_id: exclude_ids}]
      }
    }

    case Qdrant.search_points(collection, body) do
      {:ok, %{body: %{"result" => results}}} ->
        formatted = Enum.map(results, &format_result/1)
        {:ok, formatted}

      {:ok, %{body: body}} ->
        Logger.error("Unexpected Qdrant search response: #{inspect(body)}")
        {:error, :unexpected_response}

      {:error, reason} ->
        Logger.error("Qdrant search error: #{inspect(reason)}")
        {:error, reason}
    end
  end

  # Computes the centroid (average) of embeddings
  defp compute_centroid(points) do
    embeddings = Enum.map(points, & &1.embedding)
    count = length(embeddings)

    # Sum all embeddings element-wise, then divide by count
    embeddings
    |> Enum.reduce(fn emb, acc ->
      Enum.zip(emb, acc)
      |> Enum.map(fn {a, b} -> a + b end)
    end)
    |> Enum.map(&(&1 / count))
  end

  # Formats a Qdrant result into our structure
  defp format_result(result) do
    %{
      id: result["id"],
      quote: get_in(result, ["payload", "quote"]) || "",
      score: result["score"],
      region: get_in(result, ["payload", "region"]) || "",
      department: get_in(result, ["payload", "department"]) || "",
      city: get_in(result, ["payload", "city"]) || ""
    }
  end
end
