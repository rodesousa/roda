defmodule Roda.Prompt do
  def final_prompt_structured(main_question, questions_ai, quotes) do
    formatted_quotes =
      quotes
      |> Enum.map(fn %{quote: quote, region: region} ->
        "\"#{quote}\" (#{region})"
      end)
      |> Enum.join("\n")

    """
    Tu es un analyste expert en consultations citoyennes. Analyse les témoignages ci-dessous et produis une analyse structurée.

    ## QUESTION PRINCIPALE
    #{main_question}

    ## PISTES DE RÉFLEXION (pour guider ton analyse, ne pas répondre directement)
    #{Enum.map(questions_ai, fn q -> "- #{q}" end) |> Enum.join("\n")}

    ## TÉMOIGNAGES CITOYENS
    #{formatted_quotes}

    ## INSTRUCTIONS

    Produis une analyse structurée avec exactement les éléments suivants :

    ### THEMES (4 à 10 thèmes)
    Pour chaque thème identifié dans les témoignages :
    - **theme** : Un nom explicite et qui parle à tout le monde, évite le langage soutenu, première lettre en majuscule et le reste en minuscule.
    - **description** : Une description en markdown (2-4 phrases) expliquant ce que les citoyens expriment sur ce thème. Cite des témoignages.

    ### POLARITÉ
    Identifie exactement :
    - **1 à 3 consensus** : Le point principal qui fait l'unanimité ou est largement partagé
    - **1 à 3 clivage** : Le sujet principal qui divise, où des positions opposées s'expriment
    - Donc il y a deux sous partie: Consensus et Clivage

    Pour chaque élément :
    - **titre** : Titre court du consensus ou clivage
    - **description** : Un paragraphe markdown qui répond à la question principale en expliquant ce consensus/clivage. Cite des témoignages.

    ### IDÉES MAJORITAIRES (3 à 6 idées)
    Les propositions/idées qui reviennent le plus souvent. Pour chaque idée :
    - **titre** : Titre court de l'idée/proposition
    - **description** : Un paragraphe markdown qui répond à la question principale en expliquant cette idée. Cite des témoignages.
    - **frequence** : "très fréquent", "fréquent" ou "mentionné"

    ### RAPPORT (conclusion)
    - **titre** : Titre incluant la question (première lettre en majuscule seulement)
    - **content** : Un texte markdown structuré qui répond à la question principale avec :
      - Le sentiment général des citoyens (les moods : positif, négatif, mitigé, inquiet, en colère, etc.)
      - Un angle inatendu si c'est possible
      - une conclusion en deux paragraphe

    ## RÈGLES
    - Base-toi UNIQUEMENT sur les témoignages fournis
    - Cite les témoignages leur localisation
    - Reste factuel et neutre
    - Les descriptions doivent être en markdown concis mais informatif
    - Si les témoignages sont insuffisants pour un aspect, indique-le
    """
  end

  ### EMBEDDINGS

  def query_reformulation_for_embeddings(question) do
    schema = %{
      type: "object",
      properties: %{
        reformulations: %{
          type: "array",
          items: %{type: "string"},
          minItems: 2,
          maxItems: 2
        }
      },
      additionalProperties: false,
      required: ["reformulations"]
    }

    prompt =
      """
      Instruction :
      Reformule la question suivante en deux phrases déclaratives, optimisées pour la recherche par similarité d’embeddings.

      Règles :

      - Pas de forme interrogative.
      - Reste fidèle à l’intention mais rends la formulation plus descriptive.
      - Ne fais aucune supposition factuelle.

      Question:
      #{question}
      """

    {prompt, schema}
  end
end
