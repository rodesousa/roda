defmodule Roda.Analysis.Tools.ConfidenceCoverage do
  @moduledoc """
  Evaluates the robustness and coverage of an analysis.

  Answers the question: "Is there enough data to draw reliable conclusions?"
  Returns coverage metrics and methodological alerts.

  ## Example

      iex> args = %{
      ...>   topics: ["fiscalité", "démocratie", "vote blanc"],
      ...>   topic_phrases: [
      ...>     "Les questions liées aux impôts et taxes",
      ...>     "La participation citoyenne et représentation",
      ...>     "Le vote blanc comme expression politique"
      ...>   ]
      ...> }
      iex> ConfidenceCoverage.execute(provider, args, ids, collection)
      {:ok, %{
        total_corpus: 5000,
        coverage: %{topics_coverage: 67.3, uncovered_estimate: 32.7},
        alerts: [
          %{topic: "vote blanc", count: 12, alert: "Échantillon trop faible (<1%)"}
        ],
        recommendation: "L'analyse couvre 67% du corpus..."
      }}
  """

  @behaviour Roda.Analysis.Tools.Tool

  alias Roda.LLM
  alias Roda.Vector.Qdrant, as: Q

  require Logger

  @relevance_threshold 0.40

  @impl true
  def name, do: "confidence_and_coverage"

  @impl true
  def description do
    """
    ### confidence_and_coverage
    Évalue la robustesse méthodologique d'une analyse multi-thèmes.

    Cet outil vérifie que les données sont suffisantes pour tirer des conclusions fiables.
    Il retourne des alertes si certains thèmes reposent sur trop peu de témoignages.

    Arguments:
    - topics: liste des noms de thèmes à évaluer
    - topic_phrases: liste des descriptions sémantiques correspondantes

    QUAND UTILISER CET OUTIL :
    - À la fin d'une analyse pour valider sa fiabilité
    - Quand on veut savoir quelle part du corpus est couverte
    - Pour identifier les thèmes à interpréter avec prudence

    Retourne:
    - coverage: % du corpus couvert par au moins un thème
    - alerts: liste des thèmes avec échantillon insuffisant
    - recommendation: conseil méthodologique

    IMPORTANT: Les topics et topic_phrases doivent être dans le même ordre.
    """
  end

  @impl true
  def schema do
    %{
      type: "object",
      additionalProperties: false,
      properties: %{
        topics: %{
          type: "array",
          items: %{type: "string"},
          description: "Liste des noms de thèmes à évaluer"
        },
        topic_phrases: %{
          type: "array",
          items: %{type: "string"},
          description:
            "Liste des descriptions sémantiques (même ordre que topics)"
        }
      },
      required: ["topics", "topic_phrases"]
    }
  end

  @impl true
  def execute(provider_embedding, args, ids, collection, opts \\ []) do
    pid = Keyword.get(opts, :progress_pid)

    report_progress(pid, :start, %{
      args: args,
      quote_count: length(ids)
    })

    topics = args.topics
    topic_phrases = args.topic_phrases

    Logger.info(
      "Executing confidence_and_coverage for #{length(topics)} topics with #{length(ids)} quotes"
    )

    # Embed all topic phrases
    with {:ok, embeddings} <- embed_topics(provider_embedding, topic_phrases) do
      # Search each topic and collect covered IDs
      topic_results =
        topics
        |> Enum.zip(embeddings)
        |> Enum.map(fn {topic, embedding} ->
          case Q.search_by_ids(collection, embedding, ids, score_threshold: 0.0) do
            {:ok, matches} ->
              relevant = Enum.filter(matches, fn m -> m.score >= @relevance_threshold end)
              {topic, relevant}

            {:error, _} ->
              {topic, []}
          end
        end)

      # Calculate coverage
      total = length(ids)

      # Get all unique covered IDs
      all_covered_ids =
        topic_results
        |> Enum.flat_map(fn {_topic, matches} -> Enum.map(matches, & &1.id) end)
        |> Enum.uniq()

      covered_count = length(all_covered_ids)
      coverage_percentage = if total > 0, do: Float.round(covered_count / total * 100, 1), else: 0.0
      uncovered_percentage = Float.round(100.0 - coverage_percentage, 1)

      # Generate alerts for low-count topics
      alerts =
        topic_results
        |> Enum.map(fn {topic, matches} ->
          count = length(matches)
          percentage = if total > 0, do: count / total * 100, else: 0.0

          alert =
            cond do
              count == 0 ->
                "Aucun témoignage trouvé — thème absent ou phrase de recherche inadaptée"

              percentage < 1.0 ->
                "Échantillon trop faible (<1% du corpus), interprétation fragile"

              percentage < 5.0 ->
                "Échantillon modeste (#{Float.round(percentage, 1)}%), prudence requise"

              true ->
                nil
            end

          %{
            topic: topic,
            count: count,
            percentage: Float.round(percentage, 2),
            alert: alert
          }
        end)

      # Count topics with alerts
      topics_with_alerts = Enum.count(alerts, fn a -> a.alert != nil end)

      # Generate recommendation
      recommendation = build_recommendation(coverage_percentage, topics_with_alerts, length(topics))

      result = %{
        total_corpus: total,
        coverage: %{
          topics_coverage: coverage_percentage,
          uncovered_estimate: uncovered_percentage,
          covered_count: covered_count
        },
        topic_details: alerts,
        alerts: Enum.filter(alerts, fn a -> a.alert != nil end),
        recommendation: recommendation
      }

      Logger.info(
        "ConfidenceCoverage complete: #{coverage_percentage}% coverage, #{topics_with_alerts} alerts"
      )

      report_progress(pid, :complete, %{result: result})

      {:ok, result}
    end
  end

  @impl true
  def tool_to_prompt(prompt, result) do
    alerts_text =
      if result.alerts == [] do
        "Aucune alerte — tous les thèmes ont un échantillon suffisant."
      else
        result.alerts
        |> Enum.map(fn a -> "- ⚠️ **#{a.topic}** (#{a.count} témoignages): #{a.alert}" end)
        |> Enum.join("\n")
      end

    block = """
    ### Robustesse méthodologique
    **Couverture du corpus**: #{result.coverage.topics_coverage}% (#{result.coverage.covered_count}/#{result.total_corpus} témoignages)

    **Alertes:**
    #{alerts_text}

    **Recommandation:** #{result.recommendation}
    """

    String.replace(prompt, "{tool_results}", block <> "\n{tool_results}")
  end

  @impl true
  def tool_to_save(result) do
    %{
      type: "confidence_and_coverage",
      total_corpus: result.total_corpus,
      coverage: result.coverage,
      topic_details: result.topic_details,
      alerts: result.alerts,
      recommendation: result.recommendation
    }
  end

  @impl true
  def tool_to_methodology do
    """
    ## Robustesse méthodologique : comment ça marche ?

    ### Principe général

    Avant de tirer des conclusions, il est essentiel de vérifier que les données
    sont **suffisantes** et **représentatives**. Cet outil répond à deux questions :

    1. **Quelle part du corpus est couverte par l'analyse ?**
    2. **Y a-t-il des thèmes avec un échantillon trop faible ?**

    ### Métriques calculées

    **Couverture du corpus**

    Pourcentage de témoignages qui correspondent à au moins un des thèmes analysés.
    - Si la couverture est faible (< 50%), une grande partie du corpus n'est pas prise en compte
    - Cela peut indiquer des thèmes importants non identifiés

    **Alertes par thème**

    Pour chaque thème, on vérifie si l'échantillon est suffisant :

    | Seuil | Alerte |
    |-------|--------|
    | 0% | Thème absent ou phrase de recherche inadaptée |
    | < 1% | Échantillon trop faible, interprétation fragile |
    | 1-5% | Échantillon modeste, prudence requise |
    | > 5% | Échantillon suffisant |

    ### Interprétation

    **Couverture élevée (> 70%)**
    L'analyse capture la majorité des témoignages. Les conclusions peuvent être généralisées.

    **Couverture moyenne (40-70%)**
    Une partie significative du corpus n'est pas couverte. Mentionner cette limite.

    **Couverture faible (< 40%)**
    L'analyse ne couvre qu'une minorité du corpus. Les conclusions doivent être
    fortement nuancées.

    ### Cas d'usage

    **Quand utiliser cet outil ?**
    - À la fin d'une analyse pour valider sa fiabilité
    - Avant de présenter des résultats à des décideurs
    - Pour identifier les thèmes nécessitant une analyse complémentaire

    ### Limites

    - La couverture ne garantit pas la qualité de l'analyse
    - Un thème peu fréquent peut être important qualitativement
    - Les seuils sont des conventions, pas des règles absolues
    """
  end

  @impl true
  def report_progress(nil, _stage, _context), do: :ok

  def report_progress(pid, :start, context) do
    topics_list =
      context.args.topics
      |> Enum.map(&"  - #{&1}")
      |> Enum.join("\n")

    message = """
    🔍 **Évaluation de la robustesse**

    Analyse de **#{context.quote_count} témoignages** sur #{length(context.args.topics)} thèmes :

    #{topics_list}

    *Calcul de la couverture en cours...*
    """

    send(pid, {:analysis_progress, :tool_start, %{
      message: String.trim(message),
      data: %{
        tool: name(),
        topics: context.args.topics,
        quote_count: context.quote_count
      }
    }})

    :ok
  end

  def report_progress(pid, :complete, context) do
    result = context.result

    coverage_emoji =
      cond do
        result.coverage.topics_coverage >= 70 -> "✅"
        result.coverage.topics_coverage >= 40 -> "⚠️"
        true -> "❌"
      end

    alerts_count = length(result.alerts)
    alerts_text = if alerts_count > 0, do: "#{alerts_count} alerte(s)", else: "Aucune alerte"

    message = """
    #{coverage_emoji} **Robustesse évaluée**

    Couverture: **#{result.coverage.topics_coverage}%** du corpus
    #{alerts_text}

    #{result.recommendation}
    """

    send(pid, {:analysis_progress, :tool_complete, %{
      message: String.trim(message),
      data: %{
        tool: name(),
        coverage: result.coverage.topics_coverage,
        alerts_count: alerts_count
      }
    }})

    :ok
  end

  # ===========================================================================
  # Private Helpers
  # ===========================================================================

  defp embed_topics(provider, topic_phrases) do
    case LLM.embeddings(provider, topic_phrases) do
      {:ok, embeddings} ->
        {:ok, Enum.map(embeddings, & &1["embedding"])}

      {:error, reason} ->
        Logger.error("Failed to embed topic phrases: #{inspect(reason)}")
        {:error, {:embedding_failed, reason}}
    end
  end

  defp build_recommendation(coverage, alerts_count, total_topics) do
    cond do
      coverage >= 70 and alerts_count == 0 ->
        "L'analyse couvre #{coverage}% du corpus avec un échantillon suffisant pour tous les thèmes. Les conclusions sont robustes."

      coverage >= 70 and alerts_count > 0 ->
        "L'analyse couvre #{coverage}% du corpus, mais #{alerts_count}/#{total_topics} thème(s) ont un échantillon faible. Nuancer les conclusions sur ces thèmes."

      coverage >= 40 ->
        "L'analyse couvre #{coverage}% du corpus. #{Float.round(100 - coverage, 1)}% des témoignages ne correspondent à aucun thème identifié. Envisager d'explorer d'autres thèmes."

      true ->
        "L'analyse ne couvre que #{coverage}% du corpus. La majorité des témoignages n'est pas prise en compte. Les conclusions doivent être fortement nuancées ou l'analyse élargie."
    end
  end
end
