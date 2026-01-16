defmodule Roda.Graph.MetadataEdges.SessionHasTheme do
  use Ecto.Schema
  import Ecto.Changeset

  alias Roda.Graph.MetadataNodes
  alias Roda.Graph.{Node, Edge}

  @primary_key false
  embedded_schema do
    field :enabled, :boolean, default: true
  end

  def source(), do: MetadataNodes.Session
  def target(), do: MetadataNodes.SessionTheme
  def type(), do: "session_has_theme"

  def new(), do: %__MODULE__{}

  def changeset(%__MODULE__{} = metadata, attrs \\ %{}) do
    metadata
    |> cast(attrs, __schema__(:fields))
  end

  @doc """
  Returns an `%Ecto.Changeset{}` of `%Edge{}`
  """
  def edge_changeset(
        %Node{type: "session"} = session,
        %Node{type: "session_theme"} = session_theme,
        args
      ) do
    Edge.edge_changeset(
      __MODULE__,
      session,
      session_theme,
      args
    )
  end
end
