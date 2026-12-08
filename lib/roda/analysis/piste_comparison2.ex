defmodule Roda.Analysis.PisteComparison2 do
  @moduledoc """
  Compares two Pistes to find similarities and differences.

  Analyzes overlap (shared quotes), specific vocabulary, and geographic distribution
  to highlight what makes each Piste unique or similar.

  ## Technical Debt

  - TLDR: Consider caching stopwords as module attribute for performance
  - TLDR: Geographic comparison could be extracted to shared module with geo_dispersion2
  """

  alias Roda.Analysis.VectorStore

  @stopwords ~w(
    le la les de du des un une et est que qui dans pour sur avec ce cette il elle on
    nous vous ils elles ne pas plus au aux son sa ses leur leurs je tu a été être
    avoir fait faire dit dire voir tout tous comme si ou où mais donc car ni quand
    très bien aussi même après avant encore entre
  )

  @doc """
  Compares two Pistes by analyzing their overlap, specific words, and geographic distribution.

  Returns analysis of what makes each Piste unique and what they share in common.

  ## Options

  - `:collection` (required) - Qdrant collection name (project_id)
  - `:min_word_length` - Minimum word length to consider (default: 4)
  - `:specific_words_count` - Number of specific words to return per piste (default: 10)
  - `:min_tf_ratio` - Minimum term frequency ratio to consider word specific (default: 2.0)

  ## Example

      iex> PisteComparison2.compare(
      ...>   ["uuid1", "uuid2", "uuid3"],
      ...>   ["uuid4", "uuid5", "uuid3"],
      ...>   collection: "project_123"
      ...> )
      {:ok, %{
        overlap: %{
          count: 1,
          percentage: 33.3,
          quote_ids: ["uuid3"]
        },
        specific_words: %{
          piste_a: ["hôpital", "fermeture", "rural"],
          piste_b: ["impôt", "taxe", "augmentation"]
        },
        geo: %{
          piste_a: %{score: 0.72, dominant_region: "Bretagne"},
          piste_b: %{score: 0.25, dominant_region: "Île-de-France"}
        }
      }}
  """
  def compare(piste_a_quote_ids, piste_b_quote_ids, opts \\ [])

  def compare([], _piste_b_quote_ids, _opts) do
    {:error, :empty_piste_a}
  end

  def compare(_piste_a_quote_ids, [], _opts) do
    {:error, :empty_piste_b}
  end

  def compare(piste_a_quote_ids, piste_b_quote_ids, opts) do
    collection = Keyword.fetch!(opts, :collection)
    min_word_length = Keyword.get(opts, :min_word_length, 4)
    specific_words_count = Keyword.get(opts, :specific_words_count, 10)
    min_tf_ratio = Keyword.get(opts, :min_tf_ratio, 2.0)

    with {:ok, points_a} <- VectorStore.get_points_by_ids_batched(collection, piste_a_quote_ids),
         {:ok, points_b} <- VectorStore.get_points_by_ids_batched(collection, piste_b_quote_ids) do
      overlap = calculate_overlap(piste_a_quote_ids, piste_b_quote_ids)

      specific_words =
        calculate_specific_words(
          points_a,
          points_b,
          min_word_length: min_word_length,
          count: specific_words_count,
          min_ratio: min_tf_ratio
        )

      geo = calculate_geographic_comparison(points_a, points_b)

      {:ok,
       %{
         overlap: overlap,
         specific_words: specific_words,
         geo: geo
       }}
    end
  end

  @doc """
  Calculates the overlap between two sets of quote IDs.

  Returns count, percentage, and list of shared quote IDs.

  ## Example

      iex> PisteComparison2.calculate_overlap(["a", "b", "c"], ["b", "c", "d"])
      %{count: 2, percentage: 66.7, quote_ids: ["b", "c"]}
  """
  def calculate_overlap(piste_a_ids, piste_b_ids) do
    set_a = MapSet.new(piste_a_ids)
    set_b = MapSet.new(piste_b_ids)

    overlap_set = MapSet.intersection(set_a, set_b)
    overlap_ids = MapSet.to_list(overlap_set)
    count = length(overlap_ids)

    max_size = max(length(piste_a_ids), length(piste_b_ids))
    percentage = if max_size > 0, do: Float.round(count / max_size * 100, 1), else: 0.0

    %{
      count: count,
      percentage: percentage,
      quote_ids: overlap_ids
    }
  end

  @doc """
  Calculates specific words for each Piste by comparing term frequencies.

  Returns the most distinctive words for each Piste that don't appear frequently in the other.

  ## Example

      iex> PisteComparison2.calculate_specific_words(points_a, points_b, count: 5)
      %{
        piste_a: ["hôpital", "fermeture", "rural", "proximité", "accès"],
        piste_b: ["impôt", "taxe", "augmentation", "charge", "contribution"]
      }
  """
  def calculate_specific_words(points_a, points_b, opts \\ []) do
    min_word_length = Keyword.get(opts, :min_word_length, 4)
    count = Keyword.get(opts, :count, 10)
    min_ratio = Keyword.get(opts, :min_ratio, 2.0)

    # Extract quotes and build term frequency maps
    quotes_a = Enum.map(points_a, & &1["quote"])
    quotes_b = Enum.map(points_b, & &1["quote"])

    tf_a = build_term_frequencies(quotes_a, min_word_length)
    tf_b = build_term_frequencies(quotes_b, min_word_length)

    # Find words specific to each piste
    specific_a = find_specific_words(tf_a, tf_b, min_ratio, count)
    specific_b = find_specific_words(tf_b, tf_a, min_ratio, count)

    %{
      piste_a: specific_a,
      piste_b: specific_b
    }
  end

  @doc """
  Calculates geographic dispersion score and dominant region for both Pistes.

  Returns geographic analysis for each Piste including dispersion score and dominant region.

  ## Example

      iex> PisteComparison2.calculate_geographic_comparison(points_a, points_b)
      %{
        piste_a: %{score: 0.72, dominant_region: "Bretagne"},
        piste_b: %{score: 0.25, dominant_region: "Île-de-France"}
      }
  """
  def calculate_geographic_comparison(points_a, points_b) do
    %{
      piste_a: calculate_geo_stats(points_a),
      piste_b: calculate_geo_stats(points_b)
    }
  end

  # Private functions

  defp build_term_frequencies(quotes, min_word_length) do
    quotes
    |> Enum.flat_map(&tokenize/1)
    |> Enum.filter(&valid_word?(&1, min_word_length))
    |> Enum.frequencies()
  end

  defp tokenize(text) do
    text
    |> String.downcase()
    |> String.replace(~r/[^\p{L}\s]/u, " ")
    |> String.split()
  end

  defp valid_word?(word, min_length) do
    String.length(word) >= min_length and word not in @stopwords
  end

  defp find_specific_words(tf_target, tf_other, min_ratio, count) do
    tf_target
    |> Enum.map(fn {word, freq_target} ->
      freq_other = Map.get(tf_other, word, 0)
      ratio = if freq_other > 0, do: freq_target / freq_other, else: :infinity
      {word, freq_target, ratio}
    end)
    |> Enum.filter(fn {_word, _freq, ratio} ->
      ratio == :infinity or ratio >= min_ratio
    end)
    |> Enum.sort_by(fn {_word, freq, ratio} ->
      # Sort by ratio first (infinity first), then by frequency
      case ratio do
        :infinity -> {0, -freq}
        ratio -> {1, -ratio, -freq}
      end
    end)
    |> Enum.take(count)
    |> Enum.map(fn {word, _freq, _ratio} -> word end)
  end

  defp calculate_geo_stats(points) do
    # Count quotes per region
    region_counts =
      points
      |> Enum.map(& &1["region"])
      |> Enum.reject(&is_nil/1)
      |> Enum.frequencies()

    total = Enum.sum(Map.values(region_counts))

    if total == 0 do
      %{score: 0.0, dominant_region: nil}
    else
      # Calculate dispersion score: 1 - Σ(pi²)
      # Higher score means more dispersed (closer to 1)
      # Lower score means more concentrated (closer to 0)
      sum_of_squares =
        region_counts
        |> Map.values()
        |> Enum.map(fn count -> :math.pow(count / total, 2) end)
        |> Enum.sum()

      score = Float.round(1 - sum_of_squares, 2)

      # Find dominant region
      {dominant_region, _count} = Enum.max_by(region_counts, fn {_region, count} -> count end)

      %{
        score: score,
        dominant_region: dominant_region
      }
    end
  end
end
