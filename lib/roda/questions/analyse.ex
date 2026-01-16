defmodule Roda.Questions.Analyse do
  @moduledoc """
  Ecto schema for analyses (legacy).

  > **Note**: New analyses are stored as `Roda.Graph.Node` with type
  > `MetadataNodes.Analysis`. This schema is kept for backwards compatibility.

  ## Analysis Node Metadata Structure

  When stored as a Graph Node, the analysis metadata contains:

      %{
        "content" => "# Analysis markdown...",
        "title" => "Analysis title",
        "prompt" => "Original user request",
        "type" => "text",
        "ids" => ["quote-uuid-1", "quote-uuid-2", ...],
        "payload" => %{
          "tools" => [tool_result_1, tool_result_2, ...]
        }
      }

  ### Tool Result Structure (opinion_polarization)

      %{
        "type" => "opinion_polarization",
        "topic" => "fiscalité",
        "total_analyzed" => 324,
        "filtered_count" => 15,
        "poles" => [
          %{
            "label" => "redistribution",
            "phrase" => "Phrase used for embedding",
            "count" => 120,
            "ids" => ["uuid1", "uuid3", ...],
            "representatives" => [%{"id" => "...", "quote" => "..."}]
          }
        ]
      }

  ### Tool Result Structure (opinion_distribution)

      %{
        "type" => "opinion_distribution",
        "topic" => "écologie",
        "total_analyzed" => 274,
        "filtered_count" => 10,
        "opinions" => [
          %{
            "label" => "pour",
            "count" => 180,
            "ids" => ["uuid2", "uuid4", ...],
            "representatives" => [%{"id" => "...", "quote" => "..."}]
          }
        ]
      }

  ## Technical Debt

  - TLDR: Migrate to use only Graph Nodes, remove this Ecto schema
  - TLDR: The `project_id` foreign key should reference the Graph Node, not Organizations.Project
  """
  use Ecto.Schema
  import Ecto.Changeset
  alias Roda.Organizations.Project

  @primary_key {:id, Uniq.UUID, autogenerate: true, version: 7}
  schema "analyses" do
    field :name, :string

    belongs_to :project, Project, type: :binary_id

    timestamps(type: :utc_datetime)
  end

  def changeset(attrs) do
    %__MODULE__{}
    |> cast(attrs, __schema__(:fields))
    |> validate_required([:name, :project_id])
  end
end
