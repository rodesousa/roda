defmodule Roda.Graph.MetadataEdges.SessionHasPiste2 do
  @moduledoc """
  Edge connecting a Session to its Piste2s.

  A Session can have multiple Piste2s created during exploration.
  Each Piste2 belongs to exactly one Session.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias Roda.Graph.MetadataNodes
  alias Roda.Graph.{Node, Edge}

  @primary_key false
  embedded_schema do
  end

  def source(), do: MetadataNodes.Session
  def target(), do: MetadataNodes.Piste2
  def type(), do: "session_has_piste2"

  def new(), do: %__MODULE__{}

  @doc """
  Creates a changeset for the edge metadata.

  ## Example

      iex> SessionHasPiste2.changeset(%SessionHasPiste2{}, %{})
      #Ecto.Changeset<...>
  """
  def changeset(%__MODULE__{} = metadata, attrs \\ %{}) do
    metadata
    |> cast(attrs, [])
  end

  @doc """
  Creates an edge changeset connecting a Session to a Piste2.

  ## Example

      iex> SessionHasPiste2.edge_changeset(session_node, piste2_node, orga_id: "...")
      %Edge{}
  """
  def edge_changeset(
        %Node{type: "session"} = session,
        %Node{type: "piste2"} = piste2,
        args
      ) do
    Edge.edge_changeset(
      __MODULE__,
      session,
      piste2,
      args
    )
  end
end
