defmodule Roda.Graph.MetadataEdges.GroupHasRapport do
  use Ecto.Schema
  import Ecto.Changeset

  alias Roda.Graph.MetadataNodes
  alias Roda.Graph.{Node, Edge}

  @primary_key false
  embedded_schema do
  end

  def source(), do: MetadataNodes.Group
  def target(), do: MetadataNodes.Rapport
  def type(), do: "group_has_rapport"

  def new(), do: %__MODULE__{}

  def changeset(%__MODULE__{} = metadata, attrs \\ %{}) do
    metadata
    |> cast(attrs, __schema__(:fields))
  end

  @doc """
  Returns an `%Ecto.Changeset{}` of `%Edge{}`
  """
  def edge_changeset(
        %Node{type: "group"} = group,
        %Node{type: "rapport"} = rapport,
        args
      ) do
    Edge.edge_changeset(
      __MODULE__,
      group,
      rapport,
      args
    )
  end
end
