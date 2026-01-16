defmodule Roda.Analysis.Tools.NormativeFrameDetection do
  @moduledoc """
  Detects normative frames (values) mobilized in testimonies.

  Answers the question: "What values or principles justify the positions expressed?"
  Identifies frames like justice, equality, freedom, efficiency, solidarity, dignity.

  ## Example

      iex> args = %{
      ...>   topic: "fiscalité",
      ...>   frames: [
      ...>     %{label: "justice redistributive", phrase: "Réduire les inégalités par la redistribution des richesses"},
      ...>     %{label: "efficacité économique", phrase: "Optimiser l'utilisation des ressources et la compétitivité"},
      ...>     %{label: "liberté individuelle", phrase: "Laisser les individus libres de disposer de leur argent"}
      ...>   ]
      ...> }
      iex> NormativeFrameDetection.execute(provider, args, ids, collection)
      {:ok, %{
        topic: "fiscalité",
        frames: [
          %{label: "justice redistributive", count: 89, percentage: 38.0, representatives: [...]},
          %{label: "efficacité économique", count: 67, percentage: 28.6, representatives: [...]}
        ],
        multi_frame_quotes: 34
      }}
  """

  @behaviour Roda.Analysis.Tools.Tool

  alias Roda.LLM
  alias Roda.Vector.Qdrant, as: Q

  require Logger

  @relevance_threshold 0.42
  @multi_frame_threshold 0.08  # Difference threshold to assign multiple frames

  @impl true
  def name, do: "normative_frame_detection"

  @impl true
  def description do
    """
    ### normative_frame_detection
    Identifie les cadres normatifs (valeurs) mobilisés dans les témoignages sur un thème.

    Cet outil répond à la question : "Quelles valeurs ou principes justifient les positions exprimées ?"
    Il permet de comprendre le DÉSACCORD NORMATIF : les citoyens ne s'opposent pas sur les faits,
    mais sur les valeurs qui devraient guider les décisions.

    Arguments:
    - topic: le sujet analysé
    - frames: liste de 3-5 cadres normatifs à détecter
      - label: nom du cadre (ex: "justice redistributive", "efficacité économique")
      - phrase: description sémantique de cette valeur/ce principe

    CADRES NORMATIFS TYPIQUES :
    - Justice / Équité : redistribution, égalité des chances, mérite
    - Liberté : autonomie individuelle, non-intervention de l'État
    - Solidarité : entraide, cohésion sociale, protection des plus faibles
    - Efficacité : optimisation, performance, compétitivité
    - Dignité : respect, reconnaissance, considération
    - Responsabilité : engagement, devoir, accountability

    QUAND UTILISER CET OUTIL :
    - Quand le débat porte sur des valeurs, pas seulement des faits
    - Pour comprendre POURQUOI les citoyens sont en désaccord
    - Pour identifier des consensus de valeurs transversaux

    Exemple:
    - topic: "fiscalité"
    - frames:
      - label: "justice redistributive", phrase: "Taxer les plus riches pour réduire les inégalités"
      - label: "liberté économique", phrase: "Laisser les individus libres de disposer de leurs revenus"
      - label: "efficacité collective", phrase: "Financer efficacement les services publics"

    Retourne: distribution des cadres normatifs avec citations représentatives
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
          description: "Le sujet sur lequel analyser les cadres normatifs"
        },
        frames: %{
          type: "array",
          minItems: 2,
          maxItems: 6,
          description: "Liste des cadres normatifs à détecter (3-5 recommandé)",
          items: %{
            type: "object",
            additionalProperties: false,
            properties: %{
              label: %{
                type: "string",
                description: "Nom du cadre normatif (ex: 'justice redistributive')"
              },
              phrase: %{
                type: "string",
                description:
                  "Description sémantique de cette valeur. DOIT être une formulation de principe, pas une position politique."
              }
            },
            required: ["label", "phrase"]
          }
        }
      },
      required: ["topic", "frames"]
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
      "Executing normative_frame_detection for topic: #{args.topic} with #{length(args.frames)} frames and #{length(ids)} quotes"
    )

    with {:ok, frame_embeddings} <- embed_frames(provider_embedding, args.frames),
         {:ok, search_results} <- search_frames_parallel(frame_embeddings, ids, collection) do
      result = classify_by_frames(search_results, frame_embeddings, args, length(ids))

      Logger.info(
        "NormativeFrameDetection complete: #{Enum.map(result.frames, &"#{&1.label}=#{&1.count}") |> Enum.join(", ")}"
      )

      report_progress(pid, :complete, %{result: result})

      {:ok, result}
    end
  end

  @impl true
  def tool_to_prompt(prompt, result) do
    total = Enum.reduce(result.frames, 0, fn f, acc -> acc + f.count end)

    frames_block =
      result.frames
      |> Enum.sort_by(& &1.count, :desc)
      |> Enum.map(fn frame ->
        pct = if total > 0, do: Float.round(frame.count / total * 100, 1), else: 0

        quotes_lines =
          frame.representatives
          |> Enum.map(fn rep -> "    - \"#{rep.quote}\"" end)
          |> Enum.join("\n")

        """
        - **#{frame.label}**: #{frame.count} témoignages (~#{pct}%)
        #{quotes_lines}
        """
      end)
      |> Enum.join("\n")

    multi_frame_note =
      if result.multi_frame_quotes > 0 do
        "\n*Note: #{result.multi_frame_quotes} témoignages mobilisent plusieurs cadres normatifs simultanément.*"
      else
        ""
      end

    block = """
    ### Cadres normatifs: #{result.topic}
    **Distribution des valeurs mobilisées** (#{total} témoignages analysés)

    #{frames_block}
    #{multi_frame_note}
    """

    String.replace(prompt, "{tool_results}", block <> "\n{tool_results}")
  end

  @impl true
  def tool_to_save(result) do
    %{
      type: "normative_frame_detection",
      topic: result.topic,
      total_analyzed: result.total_analyzed,
      filtered_count: result.filtered_count,
      multi_frame_quotes: result.multi_frame_quotes,
      frames:
        Enum.map(result.frames, fn frame ->
          %{
            label: frame.label,
            phrase: frame.phrase,
            count: frame.count,
            ids: frame.ids,
            representatives: Enum.map(frame.representatives, &Map.take(&1, [:id, :quote]))
          }
        end)
    }
  end

  @impl true
  def tool_to_methodology do
    """
    ## Détection des cadres normatifs : comment ça marche ?

    ### Principe général

    Les désaccords politiques ne portent pas toujours sur les **faits** mais souvent sur les
    **valeurs** qui devraient guider les décisions. Cet outil identifie les **cadres normatifs**
    mobilisés par les citoyens pour justifier leurs positions.

    **Exemple concret :**

    Sur la fiscalité, deux citoyens peuvent reconnaître les mêmes faits (inégalités de revenus)
    mais être en désaccord sur les valeurs :
    - "Il faut taxer les riches" → cadre **justice redistributive**
    - "Chacun doit garder ce qu'il gagne" → cadre **liberté individuelle**

    ### Qu'est-ce qu'un cadre normatif ?

    Un cadre normatif est un **système de valeurs** qui structure la façon de penser un problème.
    Les cadres les plus courants :

    | Cadre | Description | Mots-clés typiques |
    |-------|-------------|-------------------|
    | **Justice** | Équité, redistribution, égalité | "juste", "inégalités", "mérite" |
    | **Liberté** | Autonomie, non-intervention | "choix", "libre", "contrainte" |
    | **Solidarité** | Entraide, cohésion sociale | "ensemble", "partager", "aider" |
    | **Efficacité** | Performance, optimisation | "efficace", "gaspillage", "résultat" |
    | **Dignité** | Respect, reconnaissance | "dignité", "considéré", "respecté" |
    | **Responsabilité** | Engagement, devoir | "responsable", "devoir", "assumer" |

    ### Étapes du processus

    **1. Définition des cadres**

    L'analyste définit 3-5 cadres normatifs pertinents pour le sujet, chacun avec :
    - Un **label** court (ex: "justice redistributive")
    - Une **phrase descriptive** qui capture l'essence de cette valeur

    **2. Transformation en embeddings**

    Chaque phrase de cadre est convertie en vecteur sémantique.

    **3. Classification**

    Pour chaque témoignage, on calcule sa similarité avec chaque cadre.
    Le témoignage est attribué au(x) cadre(s) le(s) plus proche(s).

    **4. Multi-attribution**

    Un témoignage peut mobiliser plusieurs cadres simultanément.
    Si deux cadres ont des scores proches (écart < #{@multi_frame_threshold}), les deux sont attribués.

    ### Seuil de pertinence : #{@relevance_threshold}

    Un témoignage n'est classifié que si sa similarité avec au moins un cadre est ≥ #{@relevance_threshold}.

    ### Cas d'usage

    **Quand utiliser cet outil ?**
    - Pour comprendre le **désaccord normatif** (pas seulement factuel)
    - Pour identifier des **valeurs partagées** entre groupes opposés
    - Pour structurer un débat autour des **principes** en jeu
    - Pour révéler des **consensus de valeurs** transversaux

    ### Limites et précautions

    - **Simplification** : Les cadres normatifs réels sont plus nuancés et mélangés
    - **Biais de formulation** : La qualité des phrases descriptives influence fortement les résultats
    - **Pas de jugement** : L'outil ne dit pas quel cadre est "meilleur"
    - **Contexte ignoré** : Un même mot peut renvoyer à différents cadres selon le contexte
    """
  end

  @impl true
  def report_progress(nil, _stage, _context), do: :ok

  def report_progress(pid, :start, context) do
    frames_list =
      context.args.frames
      |> Enum.map(&"  - #{&1.label}")
      |> Enum.join("\n")

    message = """
    🎯 **Détection des cadres normatifs** — *#{context.args.topic}*

    Analyse de **#{context.quote_count} témoignages** selon #{length(context.args.frames)} cadres de valeurs :

    #{frames_list}

    *Identification des valeurs mobilisées...*
    """

    send(pid, {:analysis_progress, :tool_start, %{
      message: String.trim(message),
      data: %{
        tool: name(),
        topic: context.args.topic,
        frames: Enum.map(context.args.frames, & &1.label),
        quote_count: context.quote_count
      }
    }})

    :ok
  end

  def report_progress(pid, :complete, context) do
    result = context.result

    distribution_list =
      result.frames
      |> Enum.sort_by(& &1.count, :desc)
      |> Enum.take(3)
      |> Enum.map(fn frame ->
        pct =
          if result.total_analyzed > 0 do
            Float.round(frame.count / result.total_analyzed * 100, 1)
          else
            0
          end

        "  - **#{frame.label}** : #{frame.count} (~#{pct}%)"
      end)
      |> Enum.join("\n")

    message = """
    ✅ **Cadres normatifs identifiés** — *#{result.topic}*

    **#{result.total_analyzed}** témoignages analysés :

    #{distribution_list}

    *#{result.multi_frame_quotes} témoignages multi-cadres*
    """

    send(pid, {:analysis_progress, :tool_complete, %{
      message: String.trim(message),
      data: %{
        tool: name(),
        topic: result.topic,
        total_analyzed: result.total_analyzed,
        multi_frame_quotes: result.multi_frame_quotes,
        distribution: Enum.map(result.frames, &{&1.label, &1.count})
      }
    }})

    :ok
  end

  # ===========================================================================
  # Private Helpers
  # ===========================================================================

  defp embed_frames(provider, frames) do
    phrases = Enum.map(frames, & &1.phrase)

    case LLM.embeddings(provider, phrases) do
      {:ok, embeddings} ->
        frame_embeddings =
          frames
          |> Enum.zip(embeddings)
          |> Enum.map(fn {frame, emb} ->
            %{
              label: frame.label,
              phrase: frame.phrase,
              embedding: emb["embedding"]
            }
          end)

        {:ok, frame_embeddings}

      {:error, reason} ->
        Logger.error("Failed to embed frames: #{inspect(reason)}")
        {:error, {:embedding_failed, reason}}
    end
  end

  defp search_frames_parallel(frame_embeddings, ids, collection) do
    results =
      frame_embeddings
      |> Task.async_stream(
        fn frame ->
          case Q.search_by_ids(collection, frame.embedding, ids, score_threshold: 0.0) do
            {:ok, matches} -> {frame.label, matches}
            {:error, reason} -> {frame.label, {:error, reason}}
          end
        end,
        max_concurrency: 4,
        timeout: 30_000
      )
      |> Enum.map(fn {:ok, result} -> result end)
      |> Map.new()

    errors = Enum.filter(results, fn {_, v} -> match?({:error, _}, v) end)

    if errors == [] do
      {:ok, results}
    else
      {:error, {:search_failed, errors}}
    end
  end

  defp classify_by_frames(search_results, frame_embeddings, args, total_ids) do
    # Collect all scores per quote across all frames
    scores_by_id =
      search_results
      |> Enum.flat_map(fn {frame_label, matches} ->
        Enum.map(matches, fn m -> {m.id, frame_label, m.score, m.payload} end)
      end)
      |> Enum.group_by(&elem(&1, 0))

    # For each quote, assign to best frame(s)
    classified =
      scores_by_id
      |> Enum.map(fn {id, frame_scores} ->
        # Sort by score descending
        sorted = Enum.sort_by(frame_scores, &elem(&1, 2), :desc)
        {_id, best_frame, best_score, payload} = hd(sorted)

        if best_score >= @relevance_threshold do
          # Check for multi-frame assignment
          assigned_frames =
            sorted
            |> Enum.filter(fn {_, _, score, _} ->
              score >= @relevance_threshold and (best_score - score) <= @multi_frame_threshold
            end)
            |> Enum.map(fn {_, frame, score, _} -> {frame, score} end)

          %{
            id: id,
            quote: payload["quote"] || "",
            region: payload["region"] || "",
            frames: assigned_frames,
            best_score: best_score
          }
        else
          %{
            id: id,
            quote: payload["quote"] || "",
            region: payload["region"] || "",
            frames: [],
            best_score: best_score
          }
        end
      end)

    # Separate relevant from irrelevant
    {hors_sujet, relevant} = Enum.split_with(classified, &(length(&1.frames) == 0))

    # Count multi-frame quotes
    multi_frame_count = Enum.count(relevant, &(length(&1.frames) > 1))

    # Group by frame (a quote can appear in multiple frames)
    frame_counts =
      relevant
      |> Enum.flat_map(fn item ->
        Enum.map(item.frames, fn {frame, _score} -> {frame, item} end)
      end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    # Build results for each frame
    frames_result =
      frame_embeddings
      |> Enum.map(fn frame ->
        items = Map.get(frame_counts, frame.label, [])

        # Sort by score for representatives
        sorted = Enum.sort_by(items, & &1.best_score, :desc)

        representatives =
          sorted
          |> Enum.take(2)
          |> Enum.map(&%{id: &1.id, quote: &1.quote, region: &1.region})

        %{
          label: frame.label,
          phrase: frame.phrase,
          count: length(items),
          ids: Enum.map(items, & &1.id) |> Enum.uniq(),
          representatives: representatives
        }
      end)

    %{
      topic: args.topic,
      frames: frames_result,
      total_analyzed: length(relevant),
      filtered_count: length(hors_sujet),
      multi_frame_quotes: multi_frame_count
    }
  end
end
