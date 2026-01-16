defmodule Roda.Graph.MetadataEdges.HasAnalysis do
  use Ecto.Schema
  import Ecto.Changeset

  alias Roda.Graph.MetadataNodes
  alias Roda.Graph.{Node, Edge}

  @primary_key false
  embedded_schema do
  end

  def source(), do: MetadataNodes.Rapport
  def target(), do: MetadataNodes.Analysis
  def type(), do: "has_analysis"

  def new(), do: %__MODULE__{}

  def changeset(%__MODULE__{} = metadata, attrs \\ %{}) do
    metadata
    |> cast(attrs, __schema__(:fields))
  end

  @doc """
  Returns an `%Ecto.Changeset{}` of `%Edge{}`
  """
  def edge_changeset(
        %Node{type: "rapport"} = rapport,
        %Node{type: "analysis"} = analysis,
        args
      ) do
    Edge.edge_changeset(
      __MODULE__,
      rapport,
      analysis,
      args
    )
  end
end
