defmodule Roda.Analysis.Tools.TerritorialVariation do
  @moduledoc """
  Measures geographic variation in topic prevalence.

  Answers the question: "Is this topic more present in some regions than others?"
  Returns over/under-representation by territory.

  ## Example

      iex> args = %{
      ...>   topic: "désertification médicale",
      ...>   topic_phrase: "Manque de médecins et difficultés d'accès aux soins dans les territoires"
      ...> }
      iex> TerritorialVariation.execute(provider, args, ids, collection)
      {:ok, %{
        topic: "désertification médicale",
        global_percentage: 4.68,
        by_region: [
          %{region: "Centre-Val de Loire", count: 45, percentage: 8.2, deviation: "+3.52"},
          %{region: "IDF", count: 23, percentage: 2.1, deviation: "-2.58"}
        ],
        significant_variations: ["Centre-Val de Loire", "Bourgogne-Franche-Comté"]
      }}
  """

  @behaviour Roda.Analysis.Tools.Tool

  alias Roda.LLM
  alias Roda.Vector.Qdrant, as: Q

  require Logger

  @relevance_threshold 0.40
  @significance_threshold 2.0  # Deviation threshold to flag as significant

  @impl true
  def name, do: "territorial_variation"

  @impl true
  def description do
    """
    ### territorial_variation
    Mesure si un thème est sur/sous-représenté selon les territoires.

    Cet outil répond à la question : "Ce sujet est-il plus présent dans certaines régions ?"
    Il compare la prévalence régionale à la prévalence globale.

    Arguments:
    - topic: le nom du thème
    - topic_phrase: description sémantique du thème

    QUAND UTILISER CET OUTIL :
    - Pour identifier les variations territoriales d'un thème
    - Pour détecter des préoccupations spécifiquement locales
    - Pour nuancer une analyse nationale avec des données régionales

    CE QUE CET OUTIL NE FAIT PAS :
    - Il ne mesure PAS les différences d'opinion (pour/contre) par région
    - Il ne dit PAS pourquoi il y a des variations
    - Il n'infère PAS de causalité

    Exemple:
    - topic: "désertification médicale"
    - topic_phrase: "Manque de médecins, difficultés d'accès aux soins, fermeture d'hôpitaux"

    Retourne: prévalence globale, prévalence par région, écarts significatifs
    """
  end

  @impl true
  def schema do
    %{
      type: "object",
      additionalProperties: false,
      properties: %{
        topic: %{
          type: "string",
          description: "Nom du thème à analyser géographiquement"
        },
        topic_phrase: %{
          type: "string",
          description:
            "Description sémantique complète du thème"
        }
      },
      required: ["topic", "topic_phrase"]
    }
  end

  @impl true
  def execute(provider_embedding, args, ids, collection, opts \\ []) do
    pid = Keyword.get(opts, :progress_pid)

    report_progress(pid, :start, %{
      args: args,
      quote_count: length(ids)
    })

    Logger.info(
      "Executing territorial_variation for topic: #{args.topic} with #{length(ids)} quotes"
    )

    with {:ok, topic_embedding} <- embed_topic(provider_embedding, args.topic_phrase),
         {:ok, matches} <- search_topic(topic_embedding, ids, collection) do
      # Filter relevant matches
      relevant_matches = Enum.filter(matches, fn m -> m.score >= @relevance_threshold end)

      # Calculate global prevalence
      total = length(ids)
      global_count = length(relevant_matches)
      global_percentage = if total > 0, do: global_count / total * 100, else: 0.0

      # Group by region
      by_region = group_by_region(matches, relevant_matches, total, global_percentage)

      # Find significant variations
      significant_variations =
        by_region
        |> Enum.filter(fn r -> abs(r.deviation_value) >= @significance_threshold end)
        |> Enum.map(& &1.region)

      result = %{
        topic: args.topic,
        topic_phrase: args.topic_phrase,
        global_count: global_count,
        global_percentage: Float.round(global_percentage, 2),
        total: total,
        by_region: by_region,
        significant_variations: significant_variations,
        regions_analyzed: length(by_region)
      }

      Logger.info(
        "TerritorialVariation complete: #{args.topic} - #{length(significant_variations)} significant variations"
      )

      report_progress(pid, :complete, %{result: result})

      {:ok, result}
    end
  end

  @impl true
  def tool_to_prompt(prompt, result) do
    # Sort by deviation (most over-represented first)
    sorted_regions =
      result.by_region
      |> Enum.sort_by(& &1.deviation_value, :desc)

    over_represented =
      sorted_regions
      |> Enum.filter(fn r -> r.deviation_value > 0 end)
      |> Enum.take(3)
      |> Enum.map(fn r -> "  - **#{r.region}**: #{r.percentage}% (#{r.deviation})" end)
      |> Enum.join("\n")

    under_represented =
      sorted_regions
      |> Enum.filter(fn r -> r.deviation_value < 0 end)
      |> Enum.take_while(fn r -> r.deviation_value < -1 end)
      |> Enum.take(3)
      |> Enum.map(fn r -> "  - **#{r.region}**: #{r.percentage}% (#{r.deviation})" end)
      |> Enum.join("\n")

    over_block = if over_represented != "", do: "**Sur-représenté:**\n#{over_represented}\n", else: ""
    under_block = if under_represented != "", do: "**Sous-représenté:**\n#{under_represented}\n", else: ""

    significance_note =
      if result.significant_variations != [] do
        "Variations significatives (écart > #{@significance_threshold}pts): #{Enum.join(result.significant_variations, ", ")}"
      else
        "Aucune variation territoriale significative détectée."
      end

    block = """
    ### Variation territoriale: #{result.topic}
    **Prévalence globale**: #{result.global_percentage}% (#{result.global_count}/#{result.total})

    #{over_block}#{under_block}
    #{significance_note}
    """

    String.replace(prompt, "{tool_results}", block <> "\n{tool_results}")
  end

  @impl true
  def tool_to_save(result) do
    %{
      type: "territorial_variation",
      topic: result.topic,
      topic_phrase: result.topic_phrase,
      global_count: result.global_count,
      global_percentage: result.global_percentage,
      total: result.total,
      by_region: result.by_region,
      significant_variations: result.significant_variations,
      regions_analyzed: result.regions_analyzed
    }
  end

  @impl true
  def tool_to_methodology do
    """
    ## Variation territoriale : comment ça marche ?

    ### Principe général

    Cet outil mesure si un thème est **plus ou moins présent** dans certaines régions
    par rapport à la moyenne nationale. Il ne mesure pas les **opinions** (pour/contre),
    seulement la **fréquence** du sujet.

    ### Métriques calculées

    **Prévalence globale**
    Pourcentage de témoignages qui abordent le thème sur l'ensemble du corpus.

    **Prévalence régionale**
    Pourcentage de témoignages qui abordent le thème dans chaque région.

    **Écart (deviation)**
    Différence entre la prévalence régionale et la prévalence globale.
    - Écart positif = thème **sur-représenté** dans cette région
    - Écart négatif = thème **sous-représenté** dans cette région

    ### Seuil de significativité : #{@significance_threshold} points

    Un écart est considéré comme **significatif** s'il dépasse #{@significance_threshold} points
    de pourcentage. En dessous, la variation peut être due au hasard.

    **Exemple :**
    - Prévalence globale : 5%
    - Région A : 8% → écart +3 → **significatif** (sur-représenté)
    - Région B : 4% → écart -1 → non significatif

    ### Interprétation

    **Sur-représentation**
    Le thème est plus fréquent dans cette région. Causes possibles :
    - Préoccupation locale forte (ex: désertification médicale en zones rurales)
    - Contexte régional spécifique
    - Événement récent local

    **Sous-représentation**
    Le thème est moins fréquent dans cette région. Causes possibles :
    - Préoccupation moins pertinente localement
    - Autres sujets prioritaires
    - Biais d'échantillonnage

    ### Cas d'usage

    **Quand utiliser cet outil ?**
    - Pour identifier les préoccupations **spécifiquement locales**
    - Pour nuancer une analyse nationale
    - Pour comparer les priorités entre régions

    ### Limites et précautions

    - **Pas de causalité** : L'outil ne dit pas POURQUOI il y a des variations
    - **Taille d'échantillon** : Les régions avec peu de témoignages ont des résultats moins fiables
    - **Biais de collecte** : Les variations peuvent refléter la méthode de collecte, pas la réalité
    - **Métadonnée région** : La qualité dépend de la fiabilité de la métadonnée "région"
    """
  end

  @impl true
  def report_progress(nil, _stage, _context), do: :ok

  def report_progress(pid, :start, context) do
    message = """
    🗺️ **Analyse territoriale** — *#{context.args.topic}*

    Analyse de **#{context.quote_count} témoignages** par région

    *Calcul des variations en cours...*
    """

    send(pid, {:analysis_progress, :tool_start, %{
      message: String.trim(message),
      data: %{
        tool: name(),
        topic: context.args.topic,
        quote_count: context.quote_count
      }
    }})

    :ok
  end

  def report_progress(pid, :complete, context) do
    result = context.result

    significant_text =
      if result.significant_variations != [] do
        "#{length(result.significant_variations)} variation(s) significative(s)"
      else
        "Aucune variation significative"
      end

    message = """
    🗺️ **Analyse territoriale terminée** — *#{result.topic}*

    Prévalence globale: **#{result.global_percentage}%**
    Régions analysées: #{result.regions_analyzed}
    #{significant_text}
    """

    send(pid, {:analysis_progress, :tool_complete, %{
      message: String.trim(message),
      data: %{
        tool: name(),
        topic: result.topic,
        global_percentage: result.global_percentage,
        significant_count: length(result.significant_variations)
      }
    }})

    :ok
  end

  # ===========================================================================
  # Private Helpers
  # ===========================================================================

  defp embed_topic(provider, topic_phrase) do
    case LLM.embeddings(provider, [topic_phrase]) do
      {:ok, [embedding]} ->
        {:ok, embedding["embedding"]}

      {:error, reason} ->
        Logger.error("Failed to embed topic phrase: #{inspect(reason)}")
        {:error, {:embedding_failed, reason}}
    end
  end

  defp search_topic(embedding, ids, collection) do
    case Q.search_by_ids(collection, embedding, ids, score_threshold: 0.0) do
      {:ok, matches} ->
        {:ok, matches}

      {:error, reason} ->
        Logger.error("Failed to search topic: #{inspect(reason)}")
        {:error, {:search_failed, reason}}
    end
  end

  defp group_by_region(all_matches, relevant_matches, total, global_percentage) do
    # Group all matches by region to get regional totals
    regional_totals =
      all_matches
      |> Enum.group_by(fn m -> m.payload["region"] || "Inconnu" end)
      |> Enum.map(fn {region, matches} -> {region, length(matches)} end)
      |> Map.new()

    # Group relevant matches by region to get regional counts
    regional_counts =
      relevant_matches
      |> Enum.group_by(fn m -> m.payload["region"] || "Inconnu" end)
      |> Enum.map(fn {region, matches} -> {region, length(matches)} end)
      |> Map.new()

    # Calculate metrics for each region
    regional_totals
    |> Enum.map(fn {region, region_total} ->
      region_count = Map.get(regional_counts, region, 0)

      region_percentage =
        if region_total > 0 do
          region_count / region_total * 100
        else
          0.0
        end

      deviation_value = region_percentage - global_percentage

      deviation_str =
        if deviation_value >= 0 do
          "+#{Float.round(deviation_value, 2)}"
        else
          "#{Float.round(deviation_value, 2)}"
        end

      %{
        region: region,
        count: region_count,
        region_total: region_total,
        percentage: Float.round(region_percentage, 2),
        deviation: deviation_str,
        deviation_value: deviation_value
      }
    end)
    |> Enum.filter(fn r -> r.region_total >= 10 end)  # Filter out regions with too few quotes
    |> Enum.sort_by(& &1.deviation_value, :desc)
  end
end
