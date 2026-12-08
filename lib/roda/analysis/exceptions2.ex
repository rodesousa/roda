defmodule Roda.Analysis.Exceptions2 do
  @moduledoc """
  Finds quotes in a cluster that are far from the centroid (exceptions).

  Uses cosine distance to identify outliers within a cluster of quotes.
  Useful for finding atypical opinions or edge cases in a group.

  ## Example

      iex> Exceptions2.find(["q1", "q2", "q3"], collection: "project-456", limit: 5)
      {:ok, [%{id: "q2", quote: "...", distance: 0.42}, ...]}
  """

  require Logger

  alias Roda.Analysis.VectorStore

  @default_limit 10

  @doc """
  Finds quotes in the cluster that are far from the centroid.

  Retrieves embeddings for all quotes in the cluster, computes the centroid
  (average embedding), then calculates the cosine distance from each quote
  to the centroid. Returns the quotes sorted by distance (most distant first).

  ## Parameters
    - `quote_ids`: List of quote UUIDs in the cluster
    - `opts`: Options
      - `:collection` - Qdrant collection name (required)
      - `:limit` - Maximum results (default: 10)

  ## Returns
    `{:ok, results}` where results is a list of `%{id, quote, distance, region, department, city}`
    `{:error, reason}` on failure

  ## Example

      iex> Exceptions2.find(["q1", "q2", "q3"], collection: "project-456", limit: 5)
      {:ok, [%{id: "q2", quote: "...", distance: 0.42, region: "IDF", department: "75", city: "Paris"}, ...]}
  """
  def find(quote_ids, opts \\ [])

  def find([], _opts) do
    {:ok, []}
  end

  def find(quote_ids, opts) when is_list(quote_ids) do
    collection = Keyword.fetch!(opts, :collection)
    limit = Keyword.get(opts, :limit, @default_limit)

    with {:ok, points} <- VectorStore.get_points_by_ids_batched(collection, quote_ids),
         true <- length(points) > 0 || {:error, :no_points_found} do
      centroid = compute_centroid(points)

      results =
        points
        |> Enum.map(fn point ->
          distance = cosine_distance(point.embedding, centroid)

          %{
            id: point.id,
            quote: point.quote,
            distance: distance,
            region: point.region,
            department: point.department,
            city: point.city
          }
        end)
        |> Enum.sort_by(& &1.distance, :desc)
        |> Enum.take(limit)

      {:ok, results}
    else
      {:error, reason} ->
        Logger.error("Exception search failed: #{inspect(reason)}")
        {:error, reason}

      false ->
        {:error, :no_points_found}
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

  # Computes cosine distance (1 - cosine_similarity)
  # Cosine similarity = (A . B) / (||A|| * ||B||)
  # Distance = 1 - similarity (0 = identical, 2 = opposite)
  defp cosine_distance(embedding, centroid) do
    dot_product = dot(embedding, centroid)
    norm_a = :math.sqrt(dot(embedding, embedding))
    norm_b = :math.sqrt(dot(centroid, centroid))

    if norm_a == 0 or norm_b == 0 do
      1.0
    else
      similarity = dot_product / (norm_a * norm_b)
      1.0 - similarity
    end
  end

  # Computes dot product of two vectors
  defp dot(a, b) do
    Enum.zip(a, b)
    |> Enum.reduce(0.0, fn {x, y}, acc -> acc + x * y end)
  end
end
