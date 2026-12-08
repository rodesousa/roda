defmodule Roda.Analysis.GeoDispersion2 do
  @moduledoc """
  Calculates geographic dispersion of quotes.

  Returns a dispersion score (0 = concentrated, 1 = dispersed) based on
  how quotes are distributed across regions. Uses the inverted Simpson index
  to measure diversity in geographic distribution.

  ## Example

      iex> GeoDispersion2.analyze(["q1", "q2", "q3"], collection: "project-456")
      {:ok, %{
        score: 0.72,
        by_region: %{"Bretagne" => 12, "PACA" => 8},
        by_department: %{"75" => 5, "13" => 3},
        dominant_region: "Bretagne",
        coverage: 8
      }}
  """

  require Logger

  alias Roda.Analysis.VectorStore

  @doc """
  Analyzes the geographic dispersion of quotes.

  Retrieves geographic metadata (region, department) for all quotes,
  then computes a dispersion score using the inverted Simpson index:
  - 0 = all quotes in one region (concentrated)
  - 1 = uniform distribution across regions (dispersed)

  ## Parameters
    - `quote_ids`: List of quote UUIDs
    - `opts`: Options
      - `:collection` - Qdrant collection name (required)

  ## Returns
    `{:ok, result}` where result contains:
      - `:score` - Dispersion score (0-1, float)
      - `:by_region` - Map of region => count
      - `:by_department` - Map of department => count
      - `:dominant_region` - Region with most quotes (string or nil)
      - `:coverage` - Number of distinct regions represented (integer)

    `{:error, reason}` on failure

  ## Example

      iex> GeoDispersion2.analyze(["q1", "q2", "q3"], collection: "project-456")
      {:ok, %{
        score: 0.72,
        by_region: %{"Bretagne" => 12, "PACA" => 8, "IDF" => 5},
        by_department: %{"29" => 12, "13" => 8, "75" => 5},
        dominant_region: "Bretagne",
        coverage: 3
      }}
  """
  def analyze(quote_ids, opts \\ [])

  def analyze([], _opts) do
    {:ok, empty_result()}
  end

  def analyze(quote_ids, opts) when is_list(quote_ids) do
    collection = Keyword.fetch!(opts, :collection)

    with {:ok, points} <- VectorStore.get_points_by_ids_batched(collection, quote_ids),
         true <- length(points) > 0 || {:error, :no_points_found} do
      result = compute_dispersion(points)
      {:ok, result}
    else
      {:error, reason} ->
        Logger.error("Geographic dispersion analysis failed: #{inspect(reason)}")
        {:error, reason}

      false ->
        {:error, :no_points_found}
    end
  end

  # Returns the empty result structure
  defp empty_result do
    %{
      score: 0.0,
      by_region: %{},
      by_department: %{},
      dominant_region: nil,
      coverage: 0
    }
  end

  # Computes the dispersion metrics from points
  defp compute_dispersion(points) do
    # Aggregate by region and department
    by_region = aggregate_by_field(points, :region)
    by_department = aggregate_by_field(points, :department)

    # Calculate Simpson's diversity index
    score = calculate_simpson_index(by_region, length(points))

    # Find dominant region
    dominant_region = find_dominant(by_region)

    # Count distinct regions
    coverage = map_size(by_region)

    %{
      score: score,
      by_region: by_region,
      by_department: by_department,
      dominant_region: dominant_region,
      coverage: coverage
    }
  end

  # Aggregates points by a given field (region or department)
  # Filters out empty/nil values
  defp aggregate_by_field(points, field) do
    points
    |> Enum.map(&Map.get(&1, field))
    |> Enum.reject(&is_nil_or_empty/1)
    |> Enum.frequencies()
  end

  # Checks if a value is nil or empty string
  defp is_nil_or_empty(nil), do: true
  defp is_nil_or_empty(""), do: true
  defp is_nil_or_empty(_), do: false

  # Calculates the inverted Simpson index: D = 1 - Σ(pi²)
  # where pi = proportion of quotes in region i
  # Returns 0.0 if only one region (concentrated)
  # Returns higher values (up to 1.0) for more dispersed distributions
  defp calculate_simpson_index(region_counts, total) when total > 0 do
    if map_size(region_counts) <= 1 do
      # All in one region or no regions = no dispersion
      0.0
    else
      sum_of_squares =
        region_counts
        |> Map.values()
        |> Enum.reduce(0.0, fn count, acc ->
          proportion = count / total
          acc + proportion * proportion
        end)

      # D = 1 - Σ(pi²)
      # Round to 3 decimal places for readability
      (1.0 - sum_of_squares)
      |> Float.round(3)
    end
  end

  defp calculate_simpson_index(_region_counts, 0), do: 0.0

  # Finds the region with the most quotes
  defp find_dominant(region_counts) when map_size(region_counts) == 0, do: nil

  defp find_dominant(region_counts) do
    region_counts
    |> Enum.max_by(fn {_region, count} -> count end)
    |> elem(0)
  end
end
