defmodule Roda.Analysis.OpinionClassifier do
  @moduledoc """
  Classifies quotes into opinion categories using embedding similarity.

  Uses cosine similarity between quote embeddings and reference centroids
  (e.g., "favorable à X" vs "opposé à X") to classify opinions.

  ## Example

      iex> quotes = [%{id: "1", embedding: [...], quote: "..."}]
      iex> centroids = %{pour: [...], contre: [...]}
      iex> Roda.Analysis.OpinionClassifier.classify(quotes, centroids)
      %{
        topic: "fiscalité",
        opinions: [
          %{label: "pour", count: 10, ids: [...], representatives: [...]},
          %{label: "contre", count: 5, ids: [...], representatives: [...]},
          %{label: "neutre", count: 3, ids: [...], representatives: [...]}
        ]
      }
  """

  require Logger

  @neutral_threshold 0.05
  @relevance_threshold 0.3

  @doc """
  Classifies quotes based on similarity to pour/contre centroids.

  ## Parameters
    - `quotes`: List of maps with :id, :embedding, :quote, :region keys
    - `centroids`: Map with :pour and :contre embeddings
    - `opts`: Options
      - `:topic` - The topic name (default: "unknown")
      - `:neutral_threshold` - Similarity diff threshold for neutral (default: 0.05)
      - `:representatives_count` - Number of representative quotes per category (default: 2)

  ## Returns
    Map with :topic and :opinions (list of category results)
  """
  def classify(quotes, centroids, opts \\ []) do
    topic = Keyword.get(opts, :topic, "unknown")
    threshold = Keyword.get(opts, :neutral_threshold, @neutral_threshold)
    rep_count = Keyword.get(opts, :representatives_count, 2)

    # Convert centroids to Nx tensors
    centroid_pour = Nx.tensor(centroids.pour)
    centroid_contre = Nx.tensor(centroids.contre)

    # Classify each quote
    classified =
      quotes
      |> Enum.map(fn quote ->
        embedding = Nx.tensor(quote.embedding)

        sim_pour = cosine_similarity(embedding, centroid_pour)
        sim_contre = cosine_similarity(embedding, centroid_contre)

        diff = Nx.to_number(Nx.subtract(sim_pour, sim_contre))

        label =
          cond do
            abs(diff) < threshold -> :neutre
            diff > 0 -> :pour
            true -> :contre
          end

        %{
          id: quote.id,
          quote: quote.quote,
          region: Map.get(quote, :region, ""),
          label: label,
          sim_pour: Nx.to_number(sim_pour),
          sim_contre: Nx.to_number(sim_contre),
          confidence: abs(diff)
        }
      end)

    # Group by label and build results
    grouped = Enum.group_by(classified, & &1.label)

    opinions =
      [:pour, :contre, :neutre]
      |> Enum.map(fn label ->
        items = Map.get(grouped, label, [])

        # Sort by confidence for representatives
        sorted =
          case label do
            :pour -> Enum.sort_by(items, & &1.sim_pour, :desc)
            :contre -> Enum.sort_by(items, & &1.sim_contre, :desc)
            :neutre -> Enum.sort_by(items, & &1.confidence, :asc)
          end

        representatives =
          sorted
          |> Enum.take(rep_count)
          |> Enum.map(&%{id: &1.id, quote: &1.quote, region: &1.region})

        %{
          label: Atom.to_string(label),
          count: length(items),
          ids: Enum.map(items, & &1.id),
          representatives: representatives
        }
      end)

    %{
      topic: topic,
      opinions: opinions
    }
  end

  @doc """
  Computes cosine similarity between two vectors.

  For normalized vectors, this is equivalent to dot product.

  ## Example

      iex> a = Nx.tensor([1.0, 0.0])
      iex> b = Nx.tensor([1.0, 0.0])
      iex> Roda.Analysis.OpinionClassifier.cosine_similarity(a, b)
      #Nx.Tensor<f32, 1.0>
  """
  def cosine_similarity(a, b) do
    dot = Nx.dot(a, b)
    norm_a = Nx.LinAlg.norm(a)
    norm_b = Nx.LinAlg.norm(b)
    Nx.divide(dot, Nx.multiply(norm_a, norm_b))
  end

  @doc """
  Batch classifies quotes using matrix operations (more efficient for large datasets).

  Quotes that are not relevant to the topic (similarity below relevance_threshold)
  are filtered out and not counted in the results.

  ## Parameters
    - `quotes`: List of maps with :id, :embedding, :quote keys
    - `centroids`: Map with :pour and :contre embeddings
    - `opts`: Options
      - `:topic` - The topic name (default: "unknown")
      - `:neutral_threshold` - Similarity diff threshold for neutral (default: 0.05)
      - `:relevance_threshold` - Min similarity to be considered on-topic (default: 0.3)
      - `:representatives_count` - Number of representative quotes per category (default: 2)

  ## Returns
    Map with :topic, :opinions, :total_analyzed, :filtered_count
  """
  def classify_batch(quotes, centroids, opts \\ []) do
    topic = Keyword.get(opts, :topic, "unknown")
    threshold = Keyword.get(opts, :neutral_threshold, @neutral_threshold)
    relevance = Keyword.get(opts, :relevance_threshold, @relevance_threshold)
    rep_count = Keyword.get(opts, :representatives_count, 2)

    # Build embedding matrix (N x D)
    embeddings_matrix =
      quotes
      |> Enum.map(& &1.embedding)
      |> Nx.tensor()

    # Stack centroids (2 x D)
    centroids_matrix =
      Nx.stack([
        Nx.tensor(centroids.pour),
        Nx.tensor(centroids.contre)
      ])

    # Normalize embeddings
    embeddings_norm = normalize_rows(embeddings_matrix)
    centroids_norm = normalize_rows(centroids_matrix)

    # Compute all similarities at once (N x 2)
    similarities = Nx.dot(embeddings_norm, Nx.transpose(centroids_norm))

    # Extract similarities
    sims_pour = Nx.to_flat_list(similarities[[.., 0]])
    sims_contre = Nx.to_flat_list(similarities[[.., 1]])

    # Classify and filter irrelevant quotes
    all_classified =
      quotes
      |> Enum.zip(Enum.zip(sims_pour, sims_contre))
      |> Enum.map(fn {quote, {sim_pour, sim_contre}} ->
        max_sim = max(sim_pour, sim_contre)
        diff = sim_pour - sim_contre

        label =
          cond do
            max_sim < relevance -> :hors_sujet
            abs(diff) < threshold -> :neutre
            diff > 0 -> :pour
            true -> :contre
          end

        %{
          id: quote.id,
          quote: quote.quote,
          region: Map.get(quote, :region, ""),
          label: label,
          sim_pour: sim_pour,
          sim_contre: sim_contre,
          confidence: abs(diff)
        }
      end)

    # Separate relevant from irrelevant
    {hors_sujet, classified} = Enum.split_with(all_classified, &(&1.label == :hors_sujet))
    filtered_count = length(hors_sujet)

    # Group and format results (only relevant quotes)
    grouped = Enum.group_by(classified, & &1.label)

    opinions =
      [:pour, :contre, :neutre]
      |> Enum.map(fn label ->
        items = Map.get(grouped, label, [])

        sorted =
          case label do
            :pour -> Enum.sort_by(items, & &1.sim_pour, :desc)
            :contre -> Enum.sort_by(items, & &1.sim_contre, :desc)
            :neutre -> Enum.sort_by(items, & &1.confidence, :asc)
          end

        representatives =
          sorted
          |> Enum.take(rep_count)
          |> Enum.map(&%{id: &1.id, quote: &1.quote, region: &1.region})

        %{
          label: Atom.to_string(label),
          count: length(items),
          ids: Enum.map(items, & &1.id),
          representatives: representatives
        }
      end)

    total_analyzed = length(classified)

    %{
      topic: topic,
      opinions: opinions,
      total_analyzed: total_analyzed,
      filtered_count: filtered_count
    }
  end

  # Normalizes each row of a matrix to unit length
  defp normalize_rows(matrix) do
    norms = Nx.LinAlg.norm(matrix, ord: 2, axes: [1], keep_axes: true)
    Nx.divide(matrix, norms)
  end
end
