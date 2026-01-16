defmodule Roda.Analysis.Tools.TopicPrevalence do
  @moduledoc """
  Measures the prevalence of a topic in the corpus.

  Answers the question: "How many quotes actually talk about this topic?"
  Returns a count, percentage, and confidence level.

  ## Example

      iex> args = %{
      ...>   topic: "fiscalité",
      ...>   topic_phrase: "Les questions liées aux impôts, taxes et redistribution fiscale"
      ...> }
      iex> TopicPrevalence.execute(provider, args, ids, collection)
      {:ok, %{
        topic: "fiscalité",
        count: 234,
        total: 5000,
        percentage: 4.68,
        confidence: "medium",
        threshold_used: 0.4
      }}
  """

  @behaviour Roda.Analysis.Tools.Tool

  alias Roda.LLM
  alias Roda.Vector.Qdrant, as: Q

  require Logger

  @relevance_threshold 0.40

  @impl true
  def name, do: "topic_prevalence"

  @impl true
  def description do
    """
    ### topic_prevalence
    Compte le nombre de témoignages qui parlent réellement d'un thème donné.

    Cet outil répond à la question : "Combien de citations abordent ce sujet ?"
    Il retourne un comptage fiable avec un niveau de confiance.

    Arguments:
    - topic: le nom du thème (ex: "fiscalité", "démocratie")
    - topic_phrase: description sémantique du thème (sera embedded pour la recherche)

    QUAND UTILISER CET OUTIL :
    - Avant de faire des affirmations sur la prévalence d'un thème
    - Pour valider qu'un thème est suffisamment présent avant une analyse approfondie
    - Pour comparer l'importance relative de différents thèmes

    Exemple:
    - topic: "fiscalité"
    - topic_phrase: "Les questions liées aux impôts, taxes, redistribution fiscale et financement des services publics"

    Retourne: count, percentage, confidence (low/medium/high)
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
          description: "Nom du thème à mesurer (doit correspondre à un detected_theme)"
        },
        topic_phrase: %{
          type: "string",
          description:
            "Description sémantique complète du thème. DOIT reprendre le vocabulaire des citoyens et être assez spécifique pour éviter les faux positifs."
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
      "Executing topic_prevalence for topic: #{args.topic} with #{length(ids)} quotes"
    )

    with {:ok, topic_embedding} <- embed_topic(provider_embedding, args.topic_phrase),
         {:ok, matches} <- search_topic(topic_embedding, ids, collection) do
      # Count quotes above threshold
      relevant_matches = Enum.filter(matches, fn m -> m.score >= @relevance_threshold end)
      count = length(relevant_matches)
      total = length(ids)
      percentage = if total > 0, do: Float.round(count / total * 100, 2), else: 0.0

      # Determine confidence level based on count
      confidence = calculate_confidence(count, total)

      # Get top representatives
      representatives =
        relevant_matches
        |> Enum.sort_by(& &1.score, :desc)
        |> Enum.take(3)
        |> Enum.map(fn m ->
          %{
            id: m.id,
            quote: m.payload["quote"] || "",
            score: Float.round(m.score, 3)
          }
        end)

      result = %{
        topic: args.topic,
        topic_phrase: args.topic_phrase,
        count: count,
        total: total,
        percentage: percentage,
        confidence: confidence,
        threshold_used: @relevance_threshold,
        representatives: representatives
      }

      Logger.info(
        "TopicPrevalence complete: #{args.topic} = #{count}/#{total} (#{percentage}%) [#{confidence}]"
      )

      report_progress(pid, :complete, %{result: result})

      {:ok, result}
    end
  end

  @impl true
  def tool_to_prompt(prompt, result) do
    confidence_emoji =
      case result.confidence do
        "high" -> "✅"
        "medium" -> "⚠️"
        "low" -> "❌"
      end

    representatives_text =
      result.representatives
      |> Enum.map(fn rep -> "    - \"#{rep.quote}\" (score: #{rep.score})" end)
      |> Enum.join("\n")

    block = """
    ### Prévalence: #{result.topic}
    **#{result.count}** témoignages sur **#{result.total}** (~#{result.percentage}%)

    Confiance: #{confidence_emoji} #{result.confidence}

    Citations les plus représentatives:
    #{representatives_text}
    """

    String.replace(prompt, "{tool_results}", block <> "\n{tool_results}")
  end

  @impl true
  def tool_to_save(result) do
    %{
      type: "topic_prevalence",
      topic: result.topic,
      topic_phrase: result.topic_phrase,
      count: result.count,
      total: result.total,
      percentage: result.percentage,
      confidence: result.confidence,
      threshold_used: result.threshold_used,
      representatives: result.representatives
    }
  end

  @impl true
  def tool_to_methodology do
    """
    ## Mesure de prévalence : comment ça marche ?

    ### Principe général

    Cet outil répond à une question simple mais essentielle :
    **"Combien de témoignages parlent vraiment de ce sujet ?"**

    Sans cette mesure, il est impossible de savoir si un thème est marginal (1% du corpus)
    ou central (20% du corpus). Cette information est cruciale pour interpréter les résultats.

    ### Étapes du processus

    **1. Description du thème**

    L'analyste fournit :
    - Un **nom court** du thème (ex: "fiscalité")
    - Une **phrase descriptive** qui capture l'essence du sujet

    La phrase descriptive doit être :
    - Spécifique (éviter "les problèmes économiques")
    - Complète (couvrir les différentes facettes du thème)
    - Ancrée dans le vocabulaire des citoyens

    **2. Transformation en embedding**

    La phrase descriptive est convertie en vecteur sémantique (embedding).
    Ce vecteur représente le "centre de gravité" du thème.

    **3. Recherche par similarité**

    Chaque témoignage du corpus est comparé au vecteur du thème.
    Un score de similarité (0 à 1) est calculé pour chaque citation.

    **4. Seuil de pertinence**

    Seuls les témoignages avec un score ≥ **#{@relevance_threshold}** sont comptabilisés.
    Ce seuil garantit que seules les citations vraiment liées au thème sont incluses.

    ### Niveaux de confiance

    Le niveau de confiance dépend du nombre de témoignages trouvés :

    | Niveau | Critère | Interprétation |
    |--------|---------|----------------|
    | **high** | > 5% du corpus | Résultat fiable, échantillon suffisant |
    | **medium** | 1-5% du corpus | Résultat indicatif, prudence requise |
    | **low** | < 1% du corpus | Échantillon trop faible, interprétation fragile |

    ### Cas d'usage

    **Quand utiliser cet outil ?**
    - Pour valider qu'un thème est suffisamment présent avant une analyse approfondie
    - Pour comparer l'importance relative de différents thèmes
    - Pour éviter les affirmations non fondées ("ce thème est très présent")

    ### Limites et précautions

    - **Qualité de la phrase descriptive** : Une phrase trop vague donnera des faux positifs,
      une phrase trop restrictive manquera des témoignages pertinents.
    - **Seuil arbitraire** : Le seuil de #{@relevance_threshold} est un compromis entre
      précision et rappel. Certains témoignages pertinents peuvent être exclus.
    - **Pas de causalité** : Mesurer la prévalence ne dit rien sur l'importance
      qualitative ou l'impact du thème.
    """
  end

  @impl true
  def report_progress(nil, _stage, _context), do: :ok

  def report_progress(pid, :start, context) do
    message = """
    📊 **Mesure de prévalence** — *#{context.args.topic}*

    Analyse de **#{context.quote_count} témoignages**

    Phrase de recherche : "#{context.args.topic_phrase}"

    *Calcul en cours...*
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

    confidence_emoji =
      case result.confidence do
        "high" -> "✅"
        "medium" -> "⚠️"
        "low" -> "❌"
      end

    message = """
    #{confidence_emoji} **Prévalence mesurée** — *#{result.topic}*

    **#{result.count}** témoignages sur #{result.total} (~#{result.percentage}%)

    Confiance: **#{result.confidence}**
    """

    send(pid, {:analysis_progress, :tool_complete, %{
      message: String.trim(message),
      data: %{
        tool: name(),
        topic: result.topic,
        count: result.count,
        total: result.total,
        percentage: result.percentage,
        confidence: result.confidence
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

  defp calculate_confidence(count, total) when total > 0 do
    percentage = count / total * 100

    cond do
      percentage >= 5.0 -> "high"
      percentage >= 1.0 -> "medium"
      true -> "low"
    end
  end

  defp calculate_confidence(_count, _total), do: "low"
end
