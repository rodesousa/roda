defmodule Roda.Analysis.Tools.Tool do
  @moduledoc """
  Behaviour for analysis tools.

  Each tool must implement:
  - `execute/5` - Run the tool computation
  - `schema/0` - JSON schema for tool arguments (used in Turn 1)
  - `description/0` - Human-readable description for LLM prompt
  - `name/0` - Tool identifier string
  - `tool_to_prompt/2` - Format result for Turn 2 prompt
  - `tool_to_save/1` - Format result for persistence
  - `report_progress/3` - Report progress to LiveView (optional pid)
  """

  @doc """
  Executes the tool with the given parameters.

  ## Parameters
    - `provider_embedding`: Provider configured for embeddings
    - `args`: Tool-specific arguments (validated against schema)
    - `ids`: List of quote IDs to analyze
    - `collection`: Qdrant collection name
    - `opts`: Options (e.g., `progress_pid: pid`)

  ## Returns
    `{:ok, result}` or `{:error, reason}`
  """
  @callback execute(
              provider_embedding :: map(),
              args :: map(),
              ids :: list(String.t()),
              collection :: String.t(),
              opts :: keyword()
            ) :: {:ok, map()} | {:error, term()}

  @doc """
  Returns the JSON schema for this tool's arguments.
  Used by the LLM in Turn 1 to generate valid tool calls.
  """
  @callback schema() :: map()

  @doc """
  Returns a description of the tool for the LLM prompt.
  Should explain what the tool does and how to use it.
  """
  @callback description() :: String.t()

  @doc """
  Returns the tool's identifier string.
  Used to match tool_calls from LLM response.
  """
  @callback name() :: String.t()

  @doc """
  Formats the tool result for the Turn 2 prompt.

  Receives the current prompt and the tool's result, returns the updated prompt
  with the tool's formatted output inserted.

  ## Parameters
    - `prompt`: The current prompt string (with placeholders)
    - `result`: The result map from `execute/4`

  ## Returns
    The updated prompt string with this tool's output inserted

  ## Example

      iex> Tool.tool_to_prompt(prompt, %{topic: "fiscalité", poles: [...]})
      "...\\n## Analyse: fiscalité\\n- **redistribution**: 54%\\n..."
  """
  @callback tool_to_prompt(prompt :: String.t(), result :: map()) :: String.t()

  @doc """
  Formats the tool result for persistence (database/JSON).

  ## Parameters
    - `result`: The result map from `execute/5`

  ## Returns
    A map suitable for storage (JSON-encodable)

  ## Example

      iex> Tool.tool_to_save(%{topic: "fiscalité", poles: [...]})
      %{type: "opinion_polarization", topic: "fiscalité", ...}
  """
  @callback tool_to_save(result :: map()) :: map()

  @doc """
  Reports progress to the LiveView process.

  Each tool decides what information is important to share at each stage.
  No-op if pid is nil.

  ## Parameters
    - `pid`: The LiveView process to notify (or nil)
    - `stage`: The current stage (:start, :progress, :complete)
    - `context`: Tool-specific context (args, intermediate results, final result)

  ## Example

      iex> Tool.report_progress(pid, :start, %{topic: "fiscalité", quote_count: 100})
      :ok

      iex> Tool.report_progress(pid, :complete, %{result: result})
      :ok
  """
  @callback report_progress(
              pid :: pid() | nil,
              stage :: :start | :progress | :complete,
              context :: map()
            ) :: :ok

  @doc """
  Returns a pedagogical explanation of how tool_to_methodology works (for end users).

  Callback that each tool must implement to explain its specific methodology
  in markdown format for non-technical users.

  ## Returns
    Markdown string explaining the tool's algorithm, thresholds, and use cases

  ## Example

      iex> OpinionPolarization.tool_to_methodology()
      "## Classification multi-pôles\\n\\n..."
  """
  @callback tool_to_methodology() :: String.t()

  @doc """
  Returns a pedagogical explanation of embeddings and vector search.

  Explains the core concepts that power all analysis tools:
  - What are embeddings (semantic vectors)
  - How similarity is measured (cosine distance)
  - Why this works for opinion analysis

  This is a shared utility function, NOT a callback.

  ## Example

      iex> Tool.embedding_explanation()
      "## Les embeddings : représenter le sens des mots\\n\\n..."
  """
  def embedding_explanation do
    """
    ## Les embeddings : représenter le sens des mots

    ### Qu'est-ce qu'un embedding ?

    Un **embedding** (ou "plongement sémantique") est une représentation mathématique
    du sens d'un texte sous forme de vecteur de nombres. Par exemple :

    - "J'aime les chats" → `[0.2, -0.5, 0.8, ...]` (1024 dimensions)
    - "J'adore les félins" → `[0.18, -0.48, 0.82, ...]`

    Des phrases qui ont un **sens similaire** auront des vecteurs **proches** dans
    l'espace mathématique, même si les mots exacts sont différents.

    ### Comment mesure-t-on la similarité ?

    Nous utilisons la **similarité cosinus** pour mesurer la proximité sémantique
    entre deux vecteurs. Le score va de -1 (opposés) à 1 (identiques).

    **Exemple concret :**

    ```
    Phrase de référence : "Augmenter les impôts pour financer les services publics"
    Embedding de référence : [0.2, 0.5, -0.3, ...]

    Citation 1 : "Il faut taxer davantage les plus riches"
    Similarité : 0.78 → Proche sémantiquement

    Citation 2 : "On doit réduire la pression fiscale"
    Similarité : 0.32 → Éloigné sémantiquement
    ```

    ### Pourquoi ça marche pour l'analyse d'opinion ?

    Les embeddings capturent non seulement les mots, mais aussi leur **contexte**
    et leur **intention**. Deux citoyens peuvent exprimer la même idée avec des
    mots complètement différents — les embeddings permettent de les regrouper.

    **Avantages :**
    - Robuste aux variations lexicales (synonymes, paraphrases)
    - Fonctionne même avec des fautes d'orthographe
    - Capture les nuances sémantiques (ex: ironie, intensité)

    **Limites :**
    - Ne comprend pas le contexte conversationnel long
    - Peut confondre des positions proches mais distinctes
    - Sensible à la qualité de la phrase de référence
    """
  end
end
