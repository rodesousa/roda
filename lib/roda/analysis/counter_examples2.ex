defmodule Roda.Analysis.CounterExamples2 do
  @moduledoc """
  Finds quotes semantically close to a cluster but with opposite stance.
  Uses lexical markers to detect opposition (no LLM in V1).

  ## Example

      iex> CounterExamples2.find(["q1", "q2"], collection: "project-456")
      {:ok, [%{id: "q5", quote: "...", score: 0.42, markers: ["mais", "non"]}, ...]}
  """

  require Logger

  alias Roda.Analysis.VectorStore

  @default_limit 10
  @default_score_min 0.35
  @default_score_max 0.50

  # Lexical markers for opposition detection (D006 - decisions.md)
  @opposition_markers ["mais", "cependant", "toutefois", "au contraire", "en revanche"]
  @negation_markers ["non", "pas", "jamais", "refuse", "contre", "opposé"]
  @disagreement_markers ["pas d'accord", "faux", "erreur", "absurde"]

  @all_markers @opposition_markers ++ @negation_markers ++ @disagreement_markers

  @doc """
  Finds counter-examples: quotes close semantically but with opposite position.

  Computes the centroid of the source quotes' embeddings, then searches for
  quotes in the similarity range that contain opposition markers.

  ## Parameters
    - quote_ids: List of quote UUIDs in the cluster
    - opts: Options
      - :collection - Qdrant collection name (required)
      - :limit - Maximum results (default: 10)
      - :score_min - Minimum similarity score (default: 0.35)
      - :score_max - Maximum similarity score (default: 0.50)

  ## Returns
    `{:ok, results}` where results is a list of `%{id, quote, score, markers, region, department, city}`
    `{:error, reason}` on failure

  ## Example

      iex> CounterExamples2.find(["q1", "q2"], collection: "project-456")
      {:ok, [%{id: "q5", quote: "...", score: 0.42, markers: ["mais", "non"]}, ...]}
  """
  def find(quote_ids, opts \\ []) when is_list(quote_ids) do
    collection = Keyword.fetch!(opts, :collection)
    limit = Keyword.get(opts, :limit, @default_limit)
    score_min = Keyword.get(opts, :score_min, @default_score_min)
    score_max = Keyword.get(opts, :score_max, @default_score_max)

    with {:ok, points} <- VectorStore.get_points_by_ids_batched(collection, quote_ids),
         true <- length(points) > 0 || {:error, :no_points_found},
         centroid <- compute_centroid(points),
         {:ok, candidates} <- search_candidates(collection, centroid, quote_ids, score_min, score_max),
         results <- filter_and_rank_by_markers(candidates, limit) do
      {:ok, results}
    else
      {:error, reason} ->
        Logger.error("Counter-examples search failed: #{inspect(reason)}")
        {:error, reason}

      false ->
        {:error, :no_points_found}
    end
  end

  @doc """
  Detects opposition markers in a text.
  Returns list of found markers.

  Performs case-insensitive matching against known opposition, negation,
  and disagreement markers.

  ## Example

      iex> CounterExamples2.detect_markers("Je suis contre cette idee, mais je comprends")
      ["contre", "mais"]
  """
  def detect_markers(text) when is_binary(text) do
    text_lower = String.downcase(text)

    @all_markers
    |> Enum.filter(fn marker ->
      String.contains?(text_lower, marker)
    end)
  end

  def detect_markers(_), do: []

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

  # Searches for candidates in the score range, excluding source IDs
  defp search_candidates(collection, embedding, exclude_ids, score_min, score_max) do
    # Fetch more candidates to account for filtering
    # We request up to 100 candidates to have enough after marker filtering
    body = %{
      vector: embedding,
      limit: 100,
      with_payload: true,
      with_vector: false,
      score_threshold: score_min,
      filter: %{
        must_not: [%{has_id: exclude_ids}]
      }
    }

    case Qdrant.search_points(collection, body) do
      {:ok, %{body: %{"result" => results}}} ->
        # Filter by score_max
        filtered =
          results
          |> Enum.filter(fn r -> r["score"] <= score_max end)
          |> Enum.map(&format_candidate/1)

        {:ok, filtered}

      {:ok, %{body: body}} ->
        Logger.error("Unexpected Qdrant search response: #{inspect(body)}")
        {:error, :unexpected_response}

      {:error, reason} ->
        Logger.error("Qdrant search error: #{inspect(reason)}")
        {:error, reason}
    end
  end

  # Filters candidates by markers and ranks them
  defp filter_and_rank_by_markers(candidates, limit) do
    candidates
    |> Enum.map(fn candidate ->
      markers = detect_markers(candidate.quote)
      Map.put(candidate, :markers, markers)
    end)
    # Keep only candidates with at least 1 marker
    |> Enum.filter(fn c -> length(c.markers) > 0 end)
    # Sort by number of markers (descending), then by score (descending)
    |> Enum.sort_by(fn c -> {-length(c.markers), -c.score} end)
    |> Enum.take(limit)
  end

  # Formats a Qdrant result into our structure (without markers yet)
  defp format_candidate(result) do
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
