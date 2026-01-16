defmodule Roda.Graph.MetadataNodes.Analysis do
  @moduledoc """
  Defines the metadata schema for Analysis nodes in the graph.

  An Analysis node stores the results of an LLM-driven analysis pipeline that processes
  citizen testimonies through three turns: tool selection, tool execution, and report writing.

  ## Fields

  | Field | Type | Description |
  |-------|------|-------------|
  | `status` | string | Pipeline progress: `pending`, `analyzing`, `complete`, `failed_tools`, `failed_writing` |
  | `content` | string | Generated markdown report (nil until Turn 2 completes) |
  | `title` | string | Analysis title |
  | `prompt` | string | Original user request |
  | `payload` | map | Structured data from pipeline (see Payload Structure below) |
  | `type` | string | Always `"text"` |
  | `ids` | list | Quote IDs analyzed |

  ## Status Lifecycle

  ```
  Turn 1 OK → pending → Tools OK → analyzing → Turn 2 OK → complete
                  ↓                    ↓
            failed_tools         failed_writing
  ```

  ## Payload Structure

  The `payload` field contains structured results from the analysis pipeline:

  ```elixir
  %{
    "tools" => %{
      "methodology" => %{
        # From Turn 1: themes detected in the corpus
        "detected_themes" => [
          %{"theme" => "fiscalité", "keywords" => ["impôts", "taxes"], "quote_count" => 45}
        ],
        # From Turn 1: why these tools were chosen
        "methodological_justification" => "opinion_polarization car 3 positions...",
        # From Turn 1: tool calls planned (saved before execution)
        "planned_tools" => [
          %{"tool" => "opinion_polarization", "args" => %{"topic" => "fiscalité", "poles" => [...]}}
        ],
        # From Tools: execution results (nil until Tools complete)
        # Structure varies by tool type (polymorphic via tool_to_save/1)
        "results" => [
          %{
            "type" => "opinion_polarization",
            "topic" => "fiscalité",
            "total_analyzed" => 324,
            "filtered_count" => 45,
            "poles" => [
              %{"label" => "redistribution", "count" => 120, "ids" => [...], "representatives" => [...]}
            ]
          }
        ]
      },
      # From Turn 3 (async via Oban): exploration concepts
      # nil until Turn 3 worker completes
      "explore" => %{
        "concepts" => [
          %{"label" => "GAFAM", "description" => "Mentioned as tax evasion symbol", "quote_from_report" => "..."}
        ],
        "results" => [...]  # Same polymorphic structure as methodology.results
      }
    }
  }
  ```

  ## Example

      iex> alias Roda.Graph.MetadataNodes.Analysis
      iex> Analysis.changeset(%{status: "pending", type: "text", prompt: "Analyse fiscalité"})
      #Ecto.Changeset<valid?: true, ...>

  ## Accessing Payload Data

      iex> Analysis.get_tools(node)
      %{"methodology" => %{...}, "explore" => %{...}}

      iex> Analysis.get_methodology_tools(node)
      %{"detected_themes" => [...], "results" => [...], ...}
  """

  use Ecto.Schema
  import Ecto.Changeset

  # ---------------------------------------------------------------------------
  # Types
  # ---------------------------------------------------------------------------

  @typedoc "Analysis status indicating pipeline progress"
  @type status :: String.t()
  # Values: "pending" | "analyzing" | "complete" | "failed_tools" | "failed_writing"

  @typedoc "A detected theme from Turn 1"
  @type detected_theme :: %{
          String.t() => String.t() | [String.t()] | non_neg_integer()
        }

  @typedoc "A planned or executed tool call"
  @type tool_call :: %{String.t() => String.t() | map()}

  @typedoc "Methodology section containing Turn 1 + Tools data"
  @type methodology :: %{
          String.t() =>
            [detected_theme()]
            | String.t()
            | [tool_call()]
            | [map()]
            | nil
        }

  @typedoc "Exploration concept from Turn 3"
  @type concept :: %{String.t() => String.t()}

  @typedoc "Explore section containing Turn 3 data (nil until async worker completes)"
  @type explore :: %{String.t() => [concept()] | [map()]} | nil

  @typedoc "The tools section of payload"
  @type tools :: %{String.t() => methodology() | explore()}

  @typedoc "Complete payload structure"
  @type payload :: %{String.t() => tools()}

  def type(), do: "analysis"

  @primary_key false
  embedded_schema do
    field :status, :string
    field :content, :string
    field :title, :string
    field :prompt, :string
    field :payload, :map
    field :type, :string
    field :ids, {:array, :string}
  end

  def changeset(attrs) do
    changeset(%__MODULE__{}, attrs)
  end

  def changeset(%__MODULE__{} = source, attrs) do
    source
    |> cast(attrs, __schema__(:fields))
    |> validate_required([:status, :type, :prompt])
    |> validate_inclusion(:type, ["text"])
  end

  def get_tools(%Roda.Graph.Node{} = node), do: node.metadata["payload"]["tools"]

  def get_methodology_tools(%Roda.Graph.Node{} = node),
    do: node.metadata["payload"]["tools"]["methodology"]

  def get_ids(%Roda.Graph.Node{} = node), do: node.metadata["ids"]
end
