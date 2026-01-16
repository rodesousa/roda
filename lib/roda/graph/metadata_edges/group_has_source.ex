defmodule Roda.Graph.MetadataEdges.GroupHasSource do
  use Ecto.Schema
  import Ecto.Changeset

  alias Roda.Graph.MetadataNodes
  alias Roda.Graph.{Node, Edge}

  @primary_key false
  embedded_schema do
  end

  def source(), do: MetadataNodes.Group
  def target(), do: MetadataNodes.Source
  def type(), do: "group_has_source"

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
        %Node{type: "source"} = source,
        args
      ) do
    Edge.edge_changeset(
      __MODULE__,
      group,
      source,
      args
    )
  end
end
