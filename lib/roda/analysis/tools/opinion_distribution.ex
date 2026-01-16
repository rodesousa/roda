defmodule Roda.Analysis.Tools.OpinionDistribution do
  @moduledoc """
  Classifies quotes into pour/contre/neutre on a topic.

  Uses cosine similarity between quote embeddings and reference centroids
  (pour_phrase vs contre_phrase) to classify opinions.

  Note: Consider using `OpinionPolarization` for more nuanced analysis
  with multiple poles instead of binary classification.

  ## Example

      iex> args = %{
      ...>   topic: "fiscalité",
      ...>   pour_phrase: "Il faut augmenter les impôts pour financer les services publics",
      ...>   contre_phrase: "Il faut réduire la pression fiscale"
      ...> }
      iex> OpinionDistribution.execute(provider, args, ids, collection)
      {:ok, %{
        topic: "fiscalité",
        opinions: [
          %{label: "pour", count: 45, ids: [...], representatives: [...]},
          %{label: "contre", count: 32, ids: [...], representatives: [...]},
          %{label: "neutre", count: 28, ids: [...], representatives: [...]}
        ],
        total_analyzed: 105,
        filtered_count: 15
      }}
  """

  @behaviour Roda.Analysis.Tools.Tool

  alias Roda.LLM
  alias Roda.Vector.Qdrant, as: Q

  require Logger

  @neutral_threshold 0.05
  @relevance_threshold 0.3

  @impl true
  def name, do: "opinion_distribution"

  @impl true
  def description do
    """
    ### opinion_distribution
    Classifie les témoignages en pour/contre/neutre sur un sujet spécifique.

    Arguments:
    - topic: le sujet analysé (ex: "fiscalité", "transition écologique")
    - pour_phrase: phrase déclarative représentant la position FAVORABLE
    - contre_phrase: phrase déclarative représentant la position OPPOSÉE

    IMPORTANT pour pour_phrase et contre_phrase:
    - Formule des phrases déclaratives spécifiques au sujet (PAS de forme interrogative)
    - Les phrases seront transformées en embeddings pour classifier par similarité cosinus
    - Plus la phrase est spécifique et représentative de l'opinion, meilleure sera la classification
    - Évite les formulations génériques comme "je suis pour/contre"

    Exemples de BONNES formulations:
    - topic: "fiscalité"
      pour_phrase: "Il faut augmenter les impôts pour financer les services publics"
      contre_phrase: "Il faut réduire la pression fiscale sur les ménages et les entreprises"

    Exemples de MAUVAISES formulations (trop génériques):
    - pour_phrase: "Je suis en faveur de ce sujet"
    - contre_phrase: "Je suis contre ce sujet"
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
          description: "DOIT être un des thèmes listés dans detected_themes"
        },
        pour_phrase: %{
          type: "string",
          description: "Phrase déclarative représentant la position FAVORABLE"
        },
        contre_phrase: %{
          type: "string",
          description: "Phrase déclarative représentant la position OPPOSÉE"
        }
      },
      required: ["topic", "pour_phrase", "contre_phrase"]
    }
  end

  @impl true
  def tool_to_prompt(prompt, result) do
    total = Enum.reduce(result.opinions, 0, fn o, acc -> acc + o.count end)

    metrics_block =
      result.opinions
      |> Enum.sort_by(& &1.count, :desc)
      |> Enum.map(fn opinion ->
        pct = if total > 0, do: Float.round(opinion.count / total * 100, 1), else: 0

        quotes_lines =
          opinion.representatives
          |> Enum.map(fn rep -> "    - \"#{rep.quote}\"" end)
          |> Enum.join("\n")

        """
        - **#{opinion.label}**: #{opinion.count} témoignages (#{pct}% de ce thème)
        #{quotes_lines}
        """
      end)
      |> Enum.join("\n")

    block = """
    ### Thème: #{result.topic}
    **Couverture**: #{total} témoignages parlent de ce thème (#{result.filtered_count} hors-sujet filtrés)
    **ATTENTION**: Les pourcentages ci-dessous sont RELATIFS à ce thème uniquement, pas au corpus total.

    **Distribution pour/contre au sein de ce thème**:
    #{metrics_block}
    """

    String.replace(prompt, "{tool_results}", block <> "\n{tool_results}")
  end

  @impl true
  def tool_to_save(result) do
    %{
      type: "opinion_distribution",
      topic: result.topic,
      total_analyzed: result.total_analyzed,
      filtered_count: result.filtered_count,
      opinions:
        Enum.map(result.opinions, fn opinion ->
          %{
            label: opinion.label,
            count: opinion.count,
            ids: opinion.ids,
            representatives: Enum.map(opinion.representatives, &Map.take(&1, [:id, :quote]))
          }
        end)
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
      "Executing opinion_distribution for topic: #{args.topic} with #{length(ids)} quotes"
    )

    with {:ok, centroids} <- embed_centroids(provider_embedding, args),
         {:ok, search_results} <- search_centroids_parallel(centroids, ids, collection) do
      result = classify_by_search_results(search_results, args, length(ids))

      Logger.info(
        "Classification complete: #{Enum.map(result.opinions, &"#{&1.label}=#{&1.count}") |> Enum.join(", ")}"
      )

      report_progress(pid, :complete, %{result: result})

      {:ok, result}
    end
  end

  # Searches pour and contre centroids in parallel
  defp search_centroids_parallel(centroids, ids, collection) do
    tasks = [
      Task.async(fn ->
        case Q.search_by_ids(collection, centroids.pour, ids, score_threshold: 0.0) do
          {:ok, matches} -> {:pour, matches}
          {:error, reason} -> {:pour, {:error, reason}}
        end
      end),
      Task.async(fn ->
        case Q.search_by_ids(collection, centroids.contre, ids, score_threshold: 0.0) do
          {:ok, matches} -> {:contre, matches}
          {:error, reason} -> {:contre, {:error, reason}}
        end
      end)
    ]

    results = Task.await_many(tasks, 30_000) |> Map.new()

    # Check for errors
    case {results[:pour], results[:contre]} do
      {{:error, reason}, _} -> {:error, {:search_failed, :pour, reason}}
      {_, {:error, reason}} -> {:error, {:search_failed, :contre, reason}}
      {pour_matches, contre_matches} -> {:ok, %{pour: pour_matches, contre: contre_matches}}
    end
  end

  # Classifies quotes based on pour/contre scores from Qdrant
  defp classify_by_search_results(search_results, args, total_ids) do
    # Build score maps: id -> score
    pour_scores = Map.new(search_results.pour, fn m -> {m.id, {m.score, m.payload}} end)
    contre_scores = Map.new(search_results.contre, fn m -> {m.id, {m.score, m.payload}} end)

    # Get all unique IDs
    all_ids = MapSet.union(
      MapSet.new(Map.keys(pour_scores)),
      MapSet.new(Map.keys(contre_scores))
    )

    # Classify each quote
    classified =
      all_ids
      |> Enum.map(fn id ->
        {sim_pour, payload_pour} = Map.get(pour_scores, id, {0.0, %{}})
        {sim_contre, payload_contre} = Map.get(contre_scores, id, {0.0, %{}})

        # Use payload from whichever has higher score
        payload = if sim_pour >= sim_contre, do: payload_pour, else: payload_contre

        max_sim = max(sim_pour, sim_contre)
        diff = sim_pour - sim_contre

        label =
          cond do
            max_sim < @relevance_threshold -> :hors_sujet
            abs(diff) < @neutral_threshold -> :neutre
            diff > 0 -> :pour
            true -> :contre
          end

        %{
          id: id,
          quote: payload["quote"] || "",
          region: payload["region"] || "",
          label: label,
          sim_pour: sim_pour,
          sim_contre: sim_contre,
          confidence: abs(diff)
        }
      end)

    # Separate relevant from irrelevant
    {hors_sujet, relevant} = Enum.split_with(classified, &(&1.label == :hors_sujet))

    # Count missing quotes (shouldn't happen but safety)
    missing_count = total_ids - MapSet.size(all_ids)

    # Group by label
    grouped = Enum.group_by(relevant, & &1.label)

    # Build results for each category
    opinions =
      [:pour, :contre, :neutre]
      |> Enum.map(fn label ->
        items = Map.get(grouped, label, [])

        # Sort for representatives
        sorted =
          case label do
            :pour -> Enum.sort_by(items, & &1.sim_pour, :desc)
            :contre -> Enum.sort_by(items, & &1.sim_contre, :desc)
            :neutre -> Enum.sort_by(items, & &1.confidence, :asc)
          end

        representatives =
          sorted
          |> Enum.take(2)
          |> Enum.map(&%{id: &1.id, quote: &1.quote, region: &1.region})

        %{
          label: Atom.to_string(label),
          count: length(items),
          ids: Enum.map(items, & &1.id),
          representatives: representatives
        }
      end)

    %{
      topic: args.topic,
      opinions: opinions,
      total_analyzed: length(relevant),
      filtered_count: length(hors_sujet) + missing_count
    }
  end

  @impl true
  def tool_to_methodology do
    """
    ## Classification binaire pour/contre : comment ça marche ?

    ### Principe général

    Cette analyse classifie les témoignages en **trois catégories** selon leur position
    sur un sujet donné : **pour**, **contre**, ou **neutre/équilibré**.

    Contrairement à l'analyse multi-pôles qui explore les nuances, celle-ci structure
    le débat autour d'une opposition claire.

    ### Étapes du processus

    **1. Définition des positions de référence**

    Deux phrases descriptives sont nécessaires :
    - **pour_phrase** : Formulation représentant la position favorable
    - **contre_phrase** : Formulation représentant la position opposée

    **Exemple pour le thème "fiscalité" :**
    - **pour** : "Il faut augmenter les impôts pour financer les services publics"
    - **contre** : "Il faut réduire la pression fiscale sur les ménages et les entreprises"

    **Important :** Ces phrases doivent être **spécifiques au sujet** et refléter le
    vocabulaire réel des citoyens (pas de formulations génériques comme "je suis pour").

    **2. Transformation en embeddings**

    Les deux phrases de référence sont converties en **embeddings** (vecteurs mathématiques
    capturant leur sens sémantique). Voir la section sur les embeddings pour plus de détails.

    **3. Calcul des similarités**

    Pour chaque témoignage, nous calculons sa **similarité cosinus** avec les deux phrases
    de référence. Cela donne deux scores de 0 à 1 :
    - `sim_pour` : proximité avec la position favorable
    - `sim_contre` : proximité avec la position opposée

    **Exemple :**
    ```
    Témoignage : "Il faut taxer davantage les très hauts revenus"

    sim_pour = 0.78 (proche de la position pour)
    sim_contre = 0.31 (éloigné de la position contre)

    Différence = 0.78 - 0.31 = 0.47 → Classifié "pour"
    ```

    **4. Règles de classification**

    La classification suit ces règles dans l'ordre :

    **a) Filtre de pertinence (seuil : 0.3)**
    - Si `max(sim_pour, sim_contre) < 0.3` → **hors-sujet** (témoignage non pertinent)

    **b) Détection des positions neutres (seuil : 0.05)**
    - Si `|sim_pour - sim_contre| < 0.05` → **neutre** (témoignage équilibré/nuancé)

    **c) Attribution pour/contre**
    - Si `sim_pour > sim_contre` → **pour**
    - Sinon → **contre**

    ### Seuils expliqués

    **Seuil de pertinence (0.3) :**
    - Garantit que le témoignage parle bien du sujet analysé
    - Un score trop faible indique un témoignage hors-sujet ou ambigu
    - Évite de forcer des classifications sur du contenu non pertinent

    **Seuil de neutralité (0.05) :**
    - Une différence < 0.05 entre sim_pour et sim_contre indique une position équilibrée
    - Capture les témoignages nuancés qui reconnaissent les deux aspects
    - Exemple : "Il faut des impôts mais sans décourager l'investissement"

    ### Exemples de classification

    ```
    Témoignage A : "Les riches doivent payer plus d'impôts"
    sim_pour = 0.81, sim_contre = 0.25
    → Classifié : pour (différence = 0.56)

    Témoignage B : "Trop d'impôts tue l'économie"
    sim_pour = 0.28, sim_contre = 0.79
    → Classifié : contre (différence = 0.51)

    Témoignage C : "Il faut des impôts justes, ni trop ni pas assez"
    sim_pour = 0.52, sim_contre = 0.49
    → Classifié : neutre (différence = 0.03)

    Témoignage D : "J'aime les pommes de terre"
    sim_pour = 0.12, sim_contre = 0.08
    → Classifié : hors-sujet (max = 0.12 < 0.3)
    ```

    ### Cas d'usage

    **Quand utiliser cet outil ?**
    - Pour mesurer le **rapport de force** sur un sujet polarisé
    - Quand le débat se structure naturellement autour d'une opposition
    - Pour quantifier l'adhésion à une proposition ou réforme
    - Sur des questions à **fort clivage** (ex: nucléaire, immigration, taxation)

    **Exemple : Référendum sur une mesure fiscale**

    "Êtes-vous favorable à l'augmentation de l'ISF ?"
    - **Pour** : 42% des témoignages
    - **Contre** : 38% des témoignages
    - **Neutre** : 20% des témoignages (positions nuancées/conditions)

    ### Limites et précautions

    - **Perte de nuances** : Cette approche binaire masque la diversité des positions
      au sein de chaque camp (voir OpinionPolarization pour plus de finesse)
    - **Qualité des phrases de référence** : Des formulations trop génériques ou biaisées
      faussent les résultats
    - **Seuil arbitraire** : Les valeurs 0.3 et 0.05 sont des choix pragmatiques qui
      peuvent ne pas convenir à tous les cas d'usage
    - **Positions complexes** : Les témoignages avec plusieurs arguments (pour ET contre)
      seront classifiés selon leur tendance dominante, ce qui peut simplifier à l'excès
    """
  end

  @impl true
  def report_progress(nil, _stage, _context), do: :ok

  def report_progress(pid, :start, context) do
    message = """
    ⚖️ **Analyse pour/contre** sur *#{context.args.topic}*

    Classification de **#{context.quote_count} témoignages** en 3 catégories :

      - ✅ **Pour** : "#{truncate(context.args.pour_phrase, 60)}"
      - ❌ **Contre** : "#{truncate(context.args.contre_phrase, 60)}"
      - ➖ **Neutre**

    *Calcul des distances sémantiques...*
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
    total = result.total_analyzed

    distribution_list =
      result.opinions
      |> Enum.map(fn opinion ->
        pct = if total > 0, do: Float.round(opinion.count / total * 100, 1), else: 0
        icon = case opinion.label do
          "pour" -> "✅"
          "contre" -> "❌"
          _ -> "➖"
        end
        "  - #{icon} **#{opinion.label}** : #{opinion.count} témoignages (~#{pct}%)"
      end)
      |> Enum.join("\n")

    message = """
    ✅ **Analyse terminée** — *#{result.topic}*

    **#{total}** témoignages classifiés :

    #{distribution_list}

    *#{result.filtered_count} témoignages hors-sujet filtrés*
    """

    send(pid, {:analysis_progress, :tool_complete, %{
      message: String.trim(message),
      data: %{
        tool: name(),
        topic: result.topic,
        total_analyzed: total,
        filtered_count: result.filtered_count,
        distribution: Enum.map(result.opinions, &{&1.label, &1.count})
      }
    }})
    :ok
  end

  defp truncate(string, max_length) do
    if String.length(string) > max_length do
      String.slice(string, 0, max_length) <> "..."
    else
      string
    end
  end

  defp embed_centroids(provider, args) do
    case LLM.embeddings(provider, [args.pour_phrase, args.contre_phrase]) do
      {:ok, [emb_pour, emb_contre]} ->
        {:ok, %{pour: emb_pour["embedding"], contre: emb_contre["embedding"]}}

      {:ok, embeddings} when is_list(embeddings) ->
        [emb_pour | [emb_contre | _]] = embeddings
        {:ok, %{pour: emb_pour["embedding"], contre: emb_contre["embedding"]}}

      {:error, reason} ->
        Logger.error("Failed to embed centroids: #{inspect(reason)}")
        {:error, {:embedding_failed, reason}}
    end
  end
end
