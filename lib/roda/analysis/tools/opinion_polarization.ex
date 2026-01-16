defmodule Roda.Analysis.Tools.OpinionPolarization do
  @moduledoc """
  Classifies quotes into multiple opinion poles on a topic.

  Unlike binary pour/contre classification, this tool identifies
  distinct positions (poles) that emerge from the data. Poles are
  not necessarily opposed - they represent different sensibilities.

  ## Example

      iex> args = %{
      ...>   topic: "fiscalité",
      ...>   poles: [
      ...>     %{label: "redistribution", phrase: "Augmenter les impôts des plus riches pour financer les services publics"},
      ...>     %{label: "réduction dépenses", phrase: "Réduire les dépenses publiques et le nombre de fonctionnaires"},
      ...>     %{label: "anti-fraude", phrase: "Lutter contre l'évasion et la fraude fiscale"}
      ...>   ]
      ...> }
      iex> OpinionPolarization.execute(provider, args, ids, collection)
      {:ok, %{
        topic: "fiscalité",
        poles: [
          %{label: "redistribution", count: 45, ids: [...], representatives: [...]},
          %{label: "réduction dépenses", count: 32, ids: [...], representatives: [...]},
          %{label: "anti-fraude", count: 28, ids: [...], representatives: [...]}
        ],
        total_analyzed: 105,
        filtered_count: 15
      }}
  """

  @behaviour Roda.Analysis.Tools.Tool

  alias Roda.LLM
  alias Roda.Vector.Qdrant, as: Q

  require Logger

  @relevance_threshold 0.45

  @impl true
  def name, do: "opinion_polarization"

  @impl true
  def description do
    """
    ### opinion_polarization
    Identifie les différents pôles d'opinion sur un sujet donné.

    Contrairement à une classification binaire pour/contre, cet outil détecte
    les positions distinctes (pôles) qui émergent des témoignages. Les pôles
    ne sont pas forcément opposés — ils représentent des sensibilités différentes.

    Arguments:
    - topic: le sujet analysé (ex: "fiscalité", "démocratie participative")
    - poles: liste de 3-4 pôles de position identifiés dans les quotes
      - label: nom court du pôle (ex: "redistribution", "anti-fraude")
      - phrase: phrase descriptive de cette position (sera embedded)

    IMPORTANT pour les poles:
    - Chaque pôle doit représenter une position RÉELLE présente dans les quotes
    - Les phrases doivent reprendre le VOCABULAIRE des citoyens
    - Les pôles ne sont PAS des opposés — ce sont des positions distinctes
    - 3-4 pôles maximum par topic

    Exemple de BONNES formulations:
    - topic: "fiscalité"
      poles:
        - label: "redistribution", phrase: "Augmenter la progressivité de l'impôt pour réduire les inégalités"
        - label: "réduction dépenses", phrase: "Réduire les dépenses publiques et le nombre de fonctionnaires"
        - label: "anti-fraude", phrase: "Renforcer la lutte contre l'évasion et la fraude fiscale"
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
        poles: %{
          type: "array",
          minItems: 2,
          maxItems: 5,
          description: "Liste des pôles de position identifiés (3-4 recommandé)",
          items: %{
            type: "object",
            additionalProperties: false,
            properties: %{
              label: %{
                type: "string",
                description: "Nom court du pôle (2-3 mots, ex: 'redistribution', 'anti-fraude')"
              },
              phrase: %{
                type: "string",
                description:
                  "Phrase descriptive de cette position. DOIT reprendre le vocabulaire des citoyens."
              }
            },
            required: ["label", "phrase"]
          }
        }
      },
      required: ["topic", "poles"]
    }
  end

  @impl true
  def tool_to_prompt(prompt, result) do
    total = Enum.reduce(result.poles, 0, fn p, acc -> acc + p.count end)
    # Get tool_index if available (injected by Turn2.build_prompt)
    tool_index = Map.get(result, :tool_index, 0)

    metrics_block =
      result.poles
      |> Enum.sort_by(& &1.count, :desc)
      |> Enum.with_index()
      |> Enum.map(fn {pole, pole_index} ->
        pct = if total > 0, do: Float.round(pole.count / total * 100, 1), else: 0

        quotes_lines =
          pole.representatives
          |> Enum.map(fn rep -> "    - \"#{rep.quote}\"" end)
          |> Enum.join("\n")

        # Include clickable link reference for the LLM
        link_ref = "(→ lien: #tool:#{tool_index}:pole:#{pole_index})"

        """
        - **#{pole.label}**: #{pole.count} témoignages (#{pct}% de ce thème) #{link_ref}
        #{quotes_lines}
        """
      end)
      |> Enum.join("\n")

    block = """
    ### Thème: #{result.topic}
    **Couverture**: #{total} témoignages parlent de ce thème (#{result.filtered_count} hors-sujet filtrés)
    **ATTENTION**: Les pourcentages ci-dessous sont RELATIFS à ce thème uniquement, pas au corpus total.

    **Distribution au sein de ce thème**:
    #{metrics_block}
    """

    String.replace(prompt, "{tool_results}", block <> "\n{tool_results}")
  end

  @impl true
  def tool_to_save(result) do
    %{
      type: "opinion_polarization",
      topic: result.topic,
      total_analyzed: result.total_analyzed,
      filtered_count: result.filtered_count,
      poles:
        Enum.map(result.poles, fn pole ->
          %{
            label: pole.label,
            phrase: pole.phrase,
            count: pole.count,
            ids: pole.ids,
            representatives: Enum.map(pole.representatives, &Map.take(&1, [:id, :quote]))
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
      "Executing opinion_polarization for topic: #{args.topic} with #{length(args.poles)} poles and #{length(ids)} quotes"
    )

    with {:ok, centroids} <- embed_poles(provider_embedding, args.poles),
         {:ok, search_results} <- search_poles_parallel(centroids, ids, collection) do
      result = classify_by_search_results(search_results, centroids, args, length(ids))

      Logger.info(
        "Polarization complete: #{Enum.map(result.poles, &"#{&1.label}=#{&1.count}") |> Enum.join(", ")}"
      )

      report_progress(pid, :complete, %{result: result})

      {:ok, result}
    end
  end

  # Searches all poles in parallel using Qdrant's native similarity
  defp search_poles_parallel(centroids, ids, collection) do
    results =
      centroids
      |> Task.async_stream(
        fn centroid ->
          case Q.search_by_ids(collection, centroid.embedding, ids, score_threshold: 0.0) do
            {:ok, matches} -> {centroid.label, matches}
            {:error, reason} -> {centroid.label, {:error, reason}}
          end
        end,
        max_concurrency: 4,
        timeout: 30_000
      )
      |> Enum.map(fn {:ok, result} -> result end)
      |> Map.new()

    # Check for errors
    errors = Enum.filter(results, fn {_, v} -> match?({:error, _}, v) end)

    if errors == [] do
      {:ok, results}
    else
      {:error, {:search_failed, errors}}
    end
  end

  @impl true
  def tool_to_methodology do
    """
    ## Classification multi-pôles : comment ça marche ?

    ### Principe général

    Plutôt que de forcer les témoignages dans des catégories binaires (pour/contre),
    cette analyse identifie **plusieurs positions distinctes** qui émergent naturellement
    des données. Chaque position est appelée un **pôle**.

    ### Étapes du processus

    **1. Définition des pôles**

    L'analyse commence par identifier 3 à 5 positions principales dans les témoignages.
    Chaque pôle est défini par :
    - Un **label** court (ex: "redistribution", "anti-fraude")
    - Une **phrase descriptive** qui capture l'essence de cette position

    **Exemple pour le thème "fiscalité" :**
    - **redistribution** : "Augmenter la progressivité de l'impôt pour réduire les inégalités"
    - **réduction dépenses** : "Réduire les dépenses publiques et le nombre de fonctionnaires"
    - **anti-fraude** : "Renforcer la lutte contre l'évasion et la fraude fiscale"

    **2. Transformation en embeddings**

    Chaque phrase de pôle est convertie en **embedding** (vecteur mathématique qui
    représente son sens sémantique). Voir la section sur les embeddings pour plus de détails.

    **3. Calcul des similarités**

    Pour chaque témoignage, nous calculons sa **similarité cosinus** avec chacun des pôles.
    Cela donne un score de 0 à 1 indiquant à quel point le témoignage est proche de chaque position.

    **Exemple :**
    ```
    Témoignage : "Il faut taxer davantage les très hauts revenus"

    Similarité avec "redistribution" : 0.82 ✓ (le plus proche)
    Similarité avec "réduction dépenses" : 0.28
    Similarité avec "anti-fraude" : 0.41
    ```

    **4. Attribution au pôle le plus proche**

    Chaque témoignage est attribué au pôle avec lequel il a la **similarité la plus élevée**,
    à condition que cette similarité dépasse le seuil de pertinence.

    ### Seuil de pertinence : 0.45

    Un témoignage n'est classifié que si sa similarité avec le meilleur pôle est **≥ 0.45**.
    En dessous de ce seuil, le témoignage est considéré comme **hors-sujet** et filtré.

    **Pourquoi ce seuil ?**
    - Évite d'attribuer des témoignages peu pertinents au thème
    - Garantit que seuls les témoignages vraiment liés au sujet sont comptabilisés
    - Réduit le bruit dans les résultats

    ### Cas d'usage

    **Quand utiliser cet outil ?**
    - Pour explorer les **nuances** d'un débat complexe
    - Quand les opinions ne se réduisent pas à pour/contre
    - Pour identifier les **consensus transversaux** (positions partagées par différents groupes)
    - Sur des thèmes avec **plusieurs dimensions** (ex: fiscalité, démocratie, santé)

    **Exemple : Convention citoyenne sur la fiscalité**

    Au lieu de simplement compter qui est "pour" ou "contre" la fiscalité, cette analyse
    peut révéler que 40% des citoyens privilégient la redistribution, 30% la lutte contre
    la fraude, et 25% la réduction des dépenses — des positions distinctes mais non opposées.

    ### Limites et précautions

    - **Qualité des phrases de pôle** : Les résultats dépendent fortement de la qualité
      des phrases descriptives. Elles doivent être spécifiques et représentatives.
    - **Nombre de pôles** : Trop de pôles (>5) diluent les résultats, trop peu (<3)
      masquent la diversité des opinions.
    - **Interprétation** : Les pôles ne sont pas nécessairement en opposition — ce sont
      des sensibilités différentes qui peuvent coexister.
    """
  end

  @impl true
  def report_progress(nil, _stage, _context), do: :ok

  def report_progress(pid, :start, context) do
    poles_labels = Enum.map(context.args.poles, & &1.label)

    poles_list =
      poles_labels
      |> Enum.map(&"  - #{&1}")
      |> Enum.join("\n")

    message = """
    🔍 **Analyse des positions** sur *#{context.args.topic}*

    Classification de **#{context.quote_count} témoignages** selon #{length(poles_labels)} pôles d'opinion :

    #{poles_list}

    *Calcul des similarités en cours...*
    """

    send(pid, {:analysis_progress, :tool_start, %{
      message: String.trim(message),
      data: %{
        tool: name(),
        topic: context.args.topic,
        poles: poles_labels,
        quote_count: context.quote_count
      }
    }})
    :ok
  end

  def report_progress(pid, :complete, context) do
    result = context.result

    distribution_list =
      result.poles
      |> Enum.sort_by(& &1.count, :desc)
      |> Enum.map(fn pole ->
        pct = if result.total_analyzed > 0 do
          Float.round(pole.count / result.total_analyzed * 100, 1)
        else
          0
        end
        "  - **#{pole.label}** : #{pole.count} témoignages (~#{pct}%)"
      end)
      |> Enum.join("\n")

    message = """
    ✅ **Analyse terminée** — *#{result.topic}*

    **#{result.total_analyzed}** témoignages classifiés :

    #{distribution_list}

    *#{result.filtered_count} témoignages hors-sujet filtrés*
    """

    send(pid, {:analysis_progress, :tool_complete, %{
      message: String.trim(message),
      data: %{
        tool: name(),
        topic: result.topic,
        total_analyzed: result.total_analyzed,
        filtered_count: result.filtered_count,
        distribution: Enum.map(result.poles, &{&1.label, &1.count})
      }
    }})
    :ok
  end

  defp embed_poles(provider, poles) do
    phrases = Enum.map(poles, & &1.phrase)

    case LLM.embeddings(provider, phrases) do
      {:ok, embeddings} ->
        centroids =
          poles
          |> Enum.zip(embeddings)
          |> Enum.map(fn {pole, emb} ->
            %{
              label: pole.label,
              phrase: pole.phrase,
              embedding: emb["embedding"]
            }
          end)

        {:ok, centroids}

      {:error, reason} ->
        Logger.error("Failed to embed poles: #{inspect(reason)}")
        {:error, {:embedding_failed, reason}}
    end
  end

  # Aggregates search results: each quote goes to the pole with highest score
  defp classify_by_search_results(search_results, centroids, args, total_ids) do
    # Build a map of id -> best pole assignment
    # search_results = %{pole_label => [%{id, score, payload}, ...]}

    # Collect all scores per quote across all poles
    scores_by_id =
      search_results
      |> Enum.flat_map(fn {pole_label, matches} ->
        Enum.map(matches, fn m -> {m.id, pole_label, m.score, m.payload} end)
      end)
      |> Enum.group_by(&elem(&1, 0))

    # For each quote, pick the best pole (highest score above threshold)
    classified =
      scores_by_id
      |> Enum.map(fn {id, pole_scores} ->
        # Find best pole for this quote
        {_id, best_pole, best_score, payload} =
          Enum.max_by(pole_scores, &elem(&1, 2))

        if best_score >= @relevance_threshold do
          %{
            id: id,
            quote: payload["quote"] || "",
            region: payload["region"] || "",
            pole_label: best_pole,
            score: best_score
          }
        else
          %{
            id: id,
            quote: payload["quote"] || "",
            region: payload["region"] || "",
            pole_label: :hors_sujet,
            score: best_score
          }
        end
      end)

    # Separate relevant from irrelevant
    {hors_sujet, relevant} = Enum.split_with(classified, &(&1.pole_label == :hors_sujet))

    # Count quotes not found in any search (shouldn't happen but safety)
    missing_count = total_ids - length(classified)

    # Group by pole
    grouped = Enum.group_by(relevant, & &1.pole_label)

    # Build results for each pole
    poles_result =
      centroids
      |> Enum.map(fn centroid ->
        items = Map.get(grouped, centroid.label, [])

        # Sort by score for representatives
        sorted = Enum.sort_by(items, & &1.score, :desc)

        representatives =
          sorted
          |> Enum.take(2)
          |> Enum.map(&%{id: &1.id, quote: &1.quote, region: &1.region})

        %{
          label: centroid.label,
          phrase: centroid.phrase,
          count: length(items),
          ids: Enum.map(items, & &1.id),
          representatives: representatives
        }
      end)

    %{
      topic: args.topic,
      poles: poles_result,
      total_analyzed: length(relevant),
      filtered_count: length(hors_sujet) + missing_count
    }
  end
end
