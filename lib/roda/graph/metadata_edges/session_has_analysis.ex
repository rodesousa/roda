defmodule Roda.Graph.MetadataEdges.SessionHasAnalysis do
  use Ecto.Schema
  import Ecto.Changeset
  alias Roda.Graph, as: G

  @primary_key false
  embedded_schema do
  end

  def source(), do: G.MetadataNodes.Session
  def target(), do: G.MetadataNodes.Analysis
  def type(), do: "session_has_analysis"

  def new(), do: %__MODULE__{}

  def changeset(%__MODULE__{} = metadata, attrs \\ %{}) do
    metadata
    |> cast(attrs, __schema__(:fields))
  end

  @doc """
  Returns an `%Ecto.Changeset{}` of `%Edge{}`
  """
  def edge_changeset(
        %G.Node{type: "session"} = session,
        %G.Node{type: "analysis"} = analysis,
        args
      ) do
    G.Edge.edge_changeset(
      __MODULE__,
      session,
      analysis,
      args
    )
  end
end
