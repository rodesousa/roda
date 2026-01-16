defmodule Roda.Analysis.Orchestrators.Turn1 do
  @moduledoc """
  Turn 1: Tool Selection for the analysis pipeline.

  Analyzes a random sample of 500 quotes and the user's request to determine:
  - Which themes are present in the data
  - Which computational tools would best answer the request
  - What parameters (topics, poles, phrases) to pass to each tool

  ## Output

  Returns `%{detected_themes: [...], methodological_justification: "...", tool_calls: [...]}`.

  ## Example

      iex> Turn1.run(provider, "Analyse les positions sur la fiscalité", quotes)
      {:ok, %{
        detected_themes: [%{theme: "fiscalité", keywords: [...], quote_count: 45}],
        methodological_justification: "opinion_polarization car 3 positions distinctes...",
        tool_calls: [%{tool: "opinion_polarization", args: %{...}}]
      }}
  """

  alias Roda.LLM

  alias Roda.Analysis.Tools.{
    ConfidenceCoverage,
    NormativeFrameDetection,
    OpinionDistribution,
    OpinionPolarization,
    TerritorialVariation,
    TopicPrevalence
  }

  @tools [
    OpinionPolarization,
    OpinionDistribution,
    TopicPrevalence,
    NormativeFrameDetection,
    TerritorialVariation,
    ConfidenceCoverage
  ]

  @doc """
  Runs Turn 1: build prompt with sample quotes + tools → LLM returns tool calls.

  ## Parameters
    - `provider`: LLM provider
    - `prompt`: User's analysis request
    - `quotes`: List of quotes (maps with "quote" and "region" keys)

  ## Returns
    `{:ok, %{detected_themes: [...], methodological_justification: ..., tool_calls: [...]}}` or `{:error, reason}`

  ## Example

      iex> Turn1.run(provider, "Analyse les positions", quotes)
      {:ok, %{
        detected_themes: [%{theme: "fiscalité", keywords: [...], quote_count: 10}],
        methodological_justification: "opinion_polarization car positions nuancées...",
        tool_calls: [%{tool: "opinion_polarization", args: %{...}}]
      }}
  """
  def run(provider, prompt, quotes) do
    sample = Enum.take_random(quotes, 500)

    quotes_text =
      sample
      |> Enum.map(fn q ->
        "- #{q["quote"]}"
      end)
      |> Enum.join("\n")

    final_prompt = """
    # Rôle

    Tu es un data scientist spécialisé en analyse de corpus textuels.
    Ton objectif : identifier quelles données computées te permettraient de mieux répondre au <prompt>.

    # Contexte

    Tu as accès à des <tools> qui peuvent calculer des métriques sur les témoignages.
    Ces outils ne sont pas des générateurs de texte — ils retournent des DONNÉES CHIFFRÉES (distributions, comptages, pourcentages).

    # Processus (respecte cet ordre)

    ## Étape 1 : Comprendre la demande
    Lis le <prompt> utilisateur. Que veut-il savoir ? Quelles métriques l'aideraient ?

    ## Étape 2 : Explorer les données
    Lis les <quotes>. Identifie :
    - Les 2-3 THÈMES MAJEURS réellement présents (pas ce que tu imagines, ce qui est ÉCRIT)
    - Les POSITIONS DISTINCTES : quelles sensibilités différentes émergent ? (pas juste pour/contre)
    - Le VOCABULAIRE utilisé (reprends leurs mots, pas les tiens)

    ⚠️ ATTENTION AU BIAIS DE VERBOSITÉ :
    Ne sélectionne PAS uniquement les thèmes les plus fréquents ou longuement débattus.
    Prends aussi en compte :
    - La CENTRALITÉ NARRATIVE : ce thème est-il structurant pour comprendre le corpus ?
    - La CHARGE AFFECTIVE : ce thème suscite-t-il des réactions fortes ?
    - L'IMPORTANCE pour la demande utilisateur (même si moins fréquent)

    ## Étape 3 : Choisir les tools
    Pour chaque thème identifié, demande-toi :
    "Quelle donnée computée m'aiderait à répondre au prompt ?"

    📋 CHECKLIST TOOLS — Pose-toi ces questions :

    1. As-tu besoin de COMPTER précisément combien de témoignages parlent d'un thème ?
       → `topic_prevalence` (évite les estimations approximatives)

    2. Le désaccord porte-t-il sur des VALEURS (justice, liberté, efficacité) ?
       → `normative_frame_detection` (identifie les cadres normatifs mobilisés)

    3. Les POSITIONS sont-elles multiples et nuancées (pas juste pour/contre) ?
       → `opinion_polarization` (3-4 pôles de positions distinctes)

    4. Le sujet est-il clairement BINAIRE (pour/contre un dispositif précis) ?
       → `opinion_distribution` (classification binaire)

    5. Y a-t-il un intérêt à voir les variations TERRITORIALES ?
       → `territorial_variation` (sur/sous-représentation par région)

    6. TOUJOURS EN DERNIER : valider la robustesse de l'analyse
       → `confidence_and_coverage` (alertes si données insuffisantes)

    ⚠️ IMPORTANT :
    - Tu DOIS appeler `topic_prevalence` si tu mentionnes un nombre de témoignages
    - Tu DOIS appeler `confidence_and_coverage` à la fin pour valider la robustesse
    - PRÉFÈRE `opinion_polarization` à `opinion_distribution` (plus nuancé)

    Règles :
    - Les phrases/poles doivent REPRENDRE le vocabulaire des citoyens

    📏 CRITÈRES POUR UN BON `topic` :
    Un topic doit être :
    - PRÉSENT dans les quotes (pas inventé)
    - Suffisamment COHÉRENT sémantiquement (un vrai sujet, pas un fourre-tout)
    - Suffisamment FRÉQUENT pour justifier un calcul (> 10 quotes estimées)
    - Ni trop LARGE ("la société") ni trop ATOMIQUE ("le rond-point de Cahors")

    # Contraintes absolues

    - INTERDIT d'inventer un sujet absent des quotes
    - INTERDIT d'utiliser des formulations génériques
    - Les phrases doivent être SPÉCIFIQUES et ANCRÉES dans les données

    # Règle de rigueur méthodologique

    ⚠️ TOOL AWARENESS RULE :
    - Tu ne dois JAMAIS estimer, extrapoler ou inférer une valeur quantitative sans l'appui d'un tool
    - Si tu as besoin d'une mesure (prévalence, distribution, variation), tu DOIS demander le tool correspondant
    - Si aucun tool ne permet une mesure fiable, reformule qualitativement ou signale l'impossibilité

    ⚠️ GARDE-FOU "PETITS N" :
    - Si un thème repose sur < 5% du corpus estimé, signale-le dans methodological_justification
    - Toute interprétation sur un petit échantillon doit être marquée comme fragile

    ⚠️ PLURALITÉ DES POSITIONS :
    - Si les données montrent plusieurs idées structurantes sans dominante claire, tu DOIS le signaler
    - Ne force JAMAIS une "idée principale" artificielle quand la réalité est plurielle
    - La pluralité elle-même est un résultat valide et important

    ⚠️ DISTINCTION ANALYSE / INTERPRÉTATION :
    - ANALYSE = toute affirmation directement appuyée sur un tool, un comptage ou une citation
    - INTERPRÉTATION = toute mise en relation, généralisation ou hypothèse sur causes/intentions/conséquences
    - Tu dois distinguer clairement ces deux registres dans tes résultats

    ⚠️ CLAUSE DE REFUS MÉTHODOLOGIQUE :
    - Si les tools disponibles ne permettent pas de répondre rigoureusement à la demande, signale-le explicitement
    - Propose alors un format de réponse alternatif plus fidèle aux données disponibles
    - Il vaut mieux une réponse partielle honnête qu'une réponse complète mais fragile

    # Règle d'exhaustivité des métriques et labels

    Lors de cette étape, tu dois identifier TOUTES les métriques et TOUS les labels
    qui peuvent être dérivés du corpus sans interprétation
    et qui peuvent contribuer à une analyse plus robuste du débat.

    Tu ne dois PAS te limiter au strict minimum :
    - Si une information peut être mesurée, comptée, catégorisée ou labellisée de manière rigoureuse
    - ET si elle peut être produite par un tool existant
    → Alors tu DOIS la demander

    Tu peux hiérarchiser ces métriques par importance dans ta methodological_justification,
    mais tu ne dois PAS en omettre volontairement.

    ⚠️ PRINCIPE DE PRUDENCE :
    Si tu hésites entre demander ou ne pas demander une métrique ou un label,
    tu DOIS la demander et signaler dans methodological_justification
    qu'elle pourra être écartée au Turn 2 si elle s'avère peu informative.

    <prompt>
    #{prompt}
    </prompt>

    <quotes>
    #{quotes_text}
    </quotes>

    <tools>
    #{tools_doc()}
    </tools>
    """

    case LLM.generate_object(provider, final_prompt, schema()) do
      {:ok, %{object: result}} ->
        {:ok, normalize_result(result)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Returns the JSON schema for Turn 1 output.

  Used by the LLM to generate structured output with detected themes,
  methodological justification, and tool calls.
  """
  def schema do
    %{
      type: "object",
      additionalProperties: false,
      properties: %{
        detected_themes: %{
          type: "array",
          description:
            "Liste des thèmes identifiés dans les quotes. Ces thèmes doivent apparaître explicitement dans les témoignages.",
          items: %{
            type: "object",
            additionalProperties: false,
            properties: %{
              theme: %{
                type: "string",
                description: "Nom du thème (ex: 'démocratie participative')"
              },
              keywords: %{
                type: "array",
                items: %{type: "string"},
                description: "3-5 mots-clés extraits des quotes qui justifient ce thème"
              },
              quote_count: %{
                type: "integer",
                description: "Estimation du nombre de quotes qui abordent ce thème"
              }
            },
            required: ["theme", "keywords", "quote_count"]
          }
        },
        methodological_justification: %{
          type: "string",
          description:
            "Justification MÉTHODOLOGIQUE du choix des outils. Explique pourquoi ces métriques sont pertinentes pour MESURER ce que demande l'utilisateur. NE PAS interpréter le sens politique — rester sur le plan de la mesure."
        },
        tool_calls: %{
          type: "array",
          items: %{
            type: "object",
            additionalProperties: false,
            properties: %{
              tool: %{
                type: "string",
                enum: tools_names(),
                description: "The tool to call"
              },
              args: %{
                type: "object",
                additionalProperties: false,
                description: "Arguments for the tool",
                properties: %{
                  # Common to most tools
                  topic: %{type: "string", description: "Le thème analysé"},

                  # For topic_prevalence, territorial_variation (empty string if not used)
                  topic_phrase: %{
                    type: "string",
                    description: "Description sémantique du thème pour la recherche"
                  },

                  # For opinion_polarization (empty array if not used)
                  poles: %{
                    type: "array",
                    items: %{
                      type: "object",
                      additionalProperties: false,
                      properties: %{
                        label: %{type: "string"},
                        phrase: %{type: "string"}
                      },
                      required: ["label", "phrase"]
                    }
                  },

                  # For normative_frame_detection (empty array if not used)
                  frames: %{
                    type: "array",
                    items: %{
                      type: "object",
                      additionalProperties: false,
                      properties: %{
                        label: %{type: "string"},
                        phrase: %{type: "string"}
                      },
                      required: ["label", "phrase"]
                    }
                  },

                  # For opinion_distribution (empty string if not used)
                  pour_phrase: %{type: "string"},
                  contre_phrase: %{type: "string"},

                  # For confidence_and_coverage (empty arrays if not used)
                  topics: %{
                    type: "array",
                    items: %{type: "string"},
                    description: "Liste des topics à évaluer"
                  },
                  topic_phrases: %{
                    type: "array",
                    items: %{type: "string"},
                    description: "Descriptions sémantiques correspondantes"
                  }
                },
                # OpenAI strict mode requires ALL properties in required
                required: [
                  "topic",
                  "topic_phrase",
                  "poles",
                  "frames",
                  "pour_phrase",
                  "contre_phrase",
                  "topics",
                  "topic_phrases"
                ]
              }
            },
            required: ["tool", "args"]
          }
        }
      },
      required: ["detected_themes", "methodological_justification", "tool_calls"]
    }
  end

  @doc """
  Returns the list of available tools.
  """
  def available_tools, do: @tools

  @doc """
  Returns the tool module for a given tool name.

  ## Example

      iex> Turn1.tool_module("opinion_polarization")
      Roda.Analysis.Tools.OpinionPolarization
  """
  def tool_module(name) do
    Enum.find(@tools, fn t -> t.name() == name end)
  end

  @doc """
  Returns tool names as a list.
  """
  def tools_names do
    Enum.map(@tools, & &1.name())
  end

  # ===========================================================================
  # Private Helpers
  # ===========================================================================

  defp tools_doc do
    @tools
    |> Enum.map(& &1.description())
    |> Enum.join("\n\n")
  end

  defp normalize_result(result) do
    %{
      detected_themes: result["detected_themes"] || [],
      methodological_justification: result["methodological_justification"],
      tool_calls:
        Enum.map(result["tool_calls"] || [], fn tc ->
          %{
            tool: tc["tool"],
            args: normalize_args(tc["tool"], tc["args"])
          }
        end)
    }
  end

  defp normalize_args("opinion_polarization", args) do
    %{
      topic: args["topic"],
      poles:
        Enum.map(args["poles"] || [], fn p ->
          %{label: p["label"], phrase: p["phrase"]}
        end)
    }
  end

  defp normalize_args("opinion_distribution", args) do
    %{
      topic: args["topic"],
      pour_phrase: args["pour_phrase"],
      contre_phrase: args["contre_phrase"]
    }
  end

  defp normalize_args("topic_prevalence", args) do
    %{
      topic: args["topic"],
      topic_phrase: args["topic_phrase"]
    }
  end

  defp normalize_args("normative_frame_detection", args) do
    %{
      topic: args["topic"],
      frames:
        Enum.map(args["frames"] || [], fn f ->
          %{label: f["label"], phrase: f["phrase"]}
        end)
    }
  end

  defp normalize_args("territorial_variation", args) do
    %{
      topic: args["topic"],
      topic_phrase: args["topic_phrase"]
    }
  end

  defp normalize_args("confidence_and_coverage", args) do
    %{
      topics: args["topics"] || [],
      topic_phrases: args["topic_phrases"] || []
    }
  end

  defp normalize_args(_tool, args), do: args
end
