defmodule Roda.Analysis.MethodologicalContext do
  @moduledoc """
  Builds methodological context for Phase 3 analysis prompts.

  Formats exceptions, counter-examples and geographic dispersion
  into a structured markdown block for LLM context.

  ## Example

      iex> test_results = %{
      ...>   quote_count: 42,
      ...>   exceptions: [%{quote: "Une exception...", distance: 0.42}],
      ...>   counter_examples: [%{quote: "Un contre-exemple...", markers: ["mais"]}],
      ...>   geo: %{score: 0.72, coverage: 8, dominant_region: "Bretagne"}
      ...> }
      iex> context = MethodologicalContext.build(test_results)
      iex> String.contains?(context, "Contexte methodologique")
      true
  """

  @max_items 5
  @max_quote_length 200

  @doc """
  Builds the methodological context block from test results.

  Returns a markdown string containing exceptions, counter-examples,
  and geographic dispersion data formatted for LLM consumption.

  ## Parameters
    - `test_results`: Map containing:
      - `:quote_count` - Total number of quotes in the Piste
      - `:exceptions` - List of exception maps with `:quote` and `:distance`
      - `:counter_examples` - List of counter-example maps with `:quote` and `:markers`
      - `:geo` - Map with `:score`, `:coverage`, and `:dominant_region`

  ## Returns
    A markdown-formatted string with the methodological context.

  ## Example

      iex> MethodologicalContext.build(%{
      ...>   quote_count: 42,
      ...>   exceptions: [%{quote: "Quote atypique", distance: 0.42}],
      ...>   counter_examples: [%{quote: "Position opposee", markers: ["mais", "cependant"]}],
      ...>   geo: %{score: 0.72, coverage: 8, dominant_region: "Bretagne"}
      ...> })
      "## Contexte methodologique\\n\\nCette analyse porte sur une Piste de 42 quotes qui a ete eprouvee.\\n\\n..."
  """
  def build(test_results) do
    quote_count = Map.get(test_results, :quote_count, 0)
    exceptions = Map.get(test_results, :exceptions, [])
    counter_examples = Map.get(test_results, :counter_examples, [])
    geo = Map.get(test_results, :geo, %{})

    """
    ## Contexte methodologique

    Cette analyse porte sur une Piste de #{quote_count} quotes qui a ete eprouvee.

    #{format_exceptions(exceptions)}

    #{format_counter_examples(counter_examples)}

    #{format_geo_dispersion(geo)}
    """
    |> String.trim()
  end

  @doc """
  Formats exceptions list into markdown.

  Returns a markdown section listing atypical quotes that are far from the centroid.
  Limited to #{@max_items} items maximum.

  ## Parameters
    - `exceptions`: List of maps with `:quote` and `:distance` keys

  ## Returns
    A markdown-formatted string section.

  ## Example

      iex> MethodologicalContext.format_exceptions([
      ...>   %{quote: "Une quote atypique", distance: 0.45},
      ...>   %{quote: "Autre quote eloignee", distance: 0.52}
      ...> ])
      "### Exceptions identifiees (2)\\nLes quotes suivantes font partie du corpus mais sont atypiques (eloignees du centroide) :\\n- \\"Une quote atypique\\" (distance: 0.45)\\n- \\"Autre quote eloignee\\" (distance: 0.52)"
  """
  def format_exceptions([]), do: "### Exceptions identifiees (0)\nAucune exception identifiee."

  def format_exceptions(exceptions) when is_list(exceptions) do
    limited = Enum.take(exceptions, @max_items)
    count = length(exceptions)

    items =
      limited
      |> Enum.map(fn ex ->
        quote = truncate_quote(Map.get(ex, :quote, ""))
        distance = Map.get(ex, :distance, 0)
        distance_formatted = Float.round(distance * 1.0, 2)
        "- \"#{quote}\" (distance: #{distance_formatted})"
      end)
      |> Enum.join("\n")

    suffix = if count > @max_items, do: "\n- ... et #{count - @max_items} autres", else: ""

    """
    ### Exceptions identifiees (#{count})
    Les quotes suivantes font partie du corpus mais sont atypiques (eloignees du centroide) :
    #{items}#{suffix}
    """
    |> String.trim()
  end

  @doc """
  Formats counter-examples list into markdown.

  Returns a markdown section listing quotes with opposing or nuanced positions.
  Limited to #{@max_items} items maximum.

  ## Parameters
    - `counter_examples`: List of maps with `:quote` and `:markers` keys

  ## Returns
    A markdown-formatted string section.

  ## Example

      iex> MethodologicalContext.format_counter_examples([
      ...>   %{quote: "Oui mais en fait non", markers: ["mais", "en fait"]},
      ...>   %{quote: "Cependant il faut nuancer", markers: ["cependant"]}
      ...> ])
      "### Contre-exemples (2)\\nDes positions opposees ou nuancees existent dans le corpus :\\n- \\"Oui mais en fait non\\" (marqueurs: mais, en fait)\\n- \\"Cependant il faut nuancer\\" (marqueurs: cependant)"
  """
  def format_counter_examples([]),
    do: "### Contre-exemples (0)\nAucun contre-exemple identifie."

  def format_counter_examples(counter_examples) when is_list(counter_examples) do
    limited = Enum.take(counter_examples, @max_items)
    count = length(counter_examples)

    items =
      limited
      |> Enum.map(fn ce ->
        quote = truncate_quote(Map.get(ce, :quote, ""))
        markers = Map.get(ce, :markers, []) |> Enum.join(", ")
        "- \"#{quote}\" (marqueurs: #{markers})"
      end)
      |> Enum.join("\n")

    suffix = if count > @max_items, do: "\n- ... et #{count - @max_items} autres", else: ""

    """
    ### Contre-exemples (#{count})
    Des positions opposees ou nuancees existent dans le corpus :
    #{items}#{suffix}
    """
    |> String.trim()
  end

  @doc """
  Formats geographic dispersion into markdown.

  Returns a markdown section with dispersion score, coverage, and dominant region.

  ## Parameters
    - `geo_result`: Map with `:score`, `:coverage`, and `:dominant_region` keys

  ## Returns
    A markdown-formatted string section.

  ## Example

      iex> MethodologicalContext.format_geo_dispersion(%{
      ...>   score: 0.72,
      ...>   coverage: 8,
      ...>   dominant_region: "Bretagne"
      ...> })
      "### Distribution geographique\\n- Score de dispersion : 0.72 (0 = concentre, 1 = disperse)\\n- Regions representees : 8\\n- Region dominante : Bretagne"
  """
  def format_geo_dispersion(nil), do: "### Distribution geographique\nDonnees non disponibles."
  def format_geo_dispersion(geo) when geo == %{}, do: format_geo_dispersion(nil)

  def format_geo_dispersion(geo) when is_map(geo) do
    score = Map.get(geo, :score)
    coverage = Map.get(geo, :coverage)
    dominant_region = Map.get(geo, :dominant_region)

    if is_nil(score) and is_nil(coverage) and is_nil(dominant_region) do
      "### Distribution geographique\nDonnees non disponibles."
    else
      score_formatted = if score, do: Float.round(score * 1.0, 2), else: "N/A"

      """
      ### Distribution geographique
      - Score de dispersion : #{score_formatted} (0 = concentre, 1 = disperse)
      - Regions representees : #{coverage || "N/A"}
      - Region dominante : #{dominant_region || "N/A"}
      """
      |> String.trim()
    end
  end

  # Truncates a quote to max length, adding ellipsis if needed.
  defp truncate_quote(quote) when is_binary(quote) do
    if String.length(quote) > @max_quote_length do
      String.slice(quote, 0, @max_quote_length - 3) <> "..."
    else
      quote
    end
  end

  defp truncate_quote(_), do: ""
end
