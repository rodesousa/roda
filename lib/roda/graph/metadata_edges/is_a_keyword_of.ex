defmodule Roda.Graph.MetadataEdges.IsAKeywordOf do
  use Ecto.Schema
  import Ecto.Changeset

  alias Roda.Graph.MetadataNodes
  alias Roda.Graph.{Node, Edge}

  @primary_key false
  embedded_schema do
  end

  def source(), do: MetadataNodes.Keyword
  def target(), do: MetadataNodes.Quote
  def type(), do: "is_a_keyword_of"

  def new(), do: %__MODULE__{}

  def changeset(%__MODULE__{} = metadata, attrs \\ %{}) do
    metadata
    |> cast(attrs, __schema__(:fields))
  end

  @doc """
  Returns an `%Ecto.Changeset{}` of `%Edge{}`
  """
  def edge_changeset(
        %Node{type: "keyword"} = keyword,
        %Node{type: "quote"} = quote,
        args \\ %{}
      ) do
    Edge.edge_changeset(
      __MODULE__,
      keyword,
      quote,
      args
    )
  end
end
