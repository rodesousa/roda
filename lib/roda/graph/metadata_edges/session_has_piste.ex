defmodule Roda.Graph.MetadataEdges.SessionHasPiste do
  @moduledoc """
  Edge connecting a Session to its Pistes.

  A Session can have multiple Pistes created during exploration.
  Each Piste belongs to exactly one Session.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias Roda.Graph.MetadataNodes
  alias Roda.Graph.{Node, Edge}

  @primary_key false
  embedded_schema do
  end

  def source(), do: MetadataNodes.Session
  def target(), do: MetadataNodes.Piste
  def type(), do: "session_has_piste"

  def new(), do: %__MODULE__{}

  @doc """
  Creates a changeset for the edge metadata.

  ## Example

      iex> SessionHasPiste.changeset(%SessionHasPiste{}, %{})
      #Ecto.Changeset<...>
  """
  def changeset(%__MODULE__{} = metadata, attrs \\ %{}) do
    metadata
    |> cast(attrs, [])
  end

  @doc """
  Creates an edge changeset connecting a Session to a Piste.

  ## Example

      iex> SessionHasPiste.edge_changeset(session_node, piste_node, orga_id: "...")
      %Edge{}
  """
  def edge_changeset(
        %Node{type: "session"} = session,
        %Node{type: "piste"} = piste,
        args
      ) do
    Edge.edge_changeset(
      __MODULE__,
      session,
      piste,
      args
    )
  end
end
