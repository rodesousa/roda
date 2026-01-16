defmodule Roda.Graph.MetadataEdges.SourceIsLocatedAt do
  use Ecto.Schema
  import Ecto.Changeset

  alias Roda.Graph.MetadataNodes
  alias Roda.Graph.{Node, Edge}

  @primary_key false
  embedded_schema do
  end

  def source(), do: MetadataNodes.Source
  def target(), do: MetadataNodes.Location
  def type(), do: "source_is_located_at"

  def new(), do: %__MODULE__{}

  def changeset(%__MODULE__{} = metadata, attrs \\ %{}) do
    metadata
    |> cast(attrs, __schema__(:fields))
  end

  @doc """
  Returns an `%Ecto.Changeset{}` of `%Edge{}`
  """
  def edge_changeset(
        %Node{type: "theme"} = subtheme,
        %Node{type: "location"} = location,
        args \\ %{}
      ) do
    Edge.edge_changeset(
      __MODULE__,
      subtheme,
      location,
      args
    )
  end
end
