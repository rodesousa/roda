defmodule Roda.Graph.Node do
  @moduledoc """
  """
  use Ecto.Schema

  import Ecto.Changeset
  alias Roda.Graph.Edge
  alias Roda.Organizations.Organization
  import Ecto.Query
  alias Roda.Repo

  require Logger

  @primary_key {:id, Uniq.UUID, autogenerate: true, version: 7}
  schema "nodes" do
    field(:type, :string)
    # field(:active, :boolean, default: true)
    field(:metadata, :map, default: %{})

    has_many(:source_edges, Edge, foreign_key: :source_id)
    has_many(:target_edges, Edge, foreign_key: :target_id)

    belongs_to(:orga, Organization, type: :binary_id)

    timestamps()
  end

  def changeset(attrs) do
    %__MODULE__{}
    |> changeset(attrs)
  end

  def changeset(node, attrs) do
    node
    |> cast(attrs, __schema__(:fields))
    |> validate_required([:type, :orga_id])
  end

  def node_changeset(%__MODULE__{} = node, metadata_node, args) do
    metadata = args[:metadata] || raise "need payload for node"
    # I apply_changes/1 because  `and` `node.metadata` can be a map with atom or string keys
    # So i use the power of changeset to handle it
    metadata_node.changeset(node.metadata)
    |> Ecto.Changeset.apply_changes()
    |> metadata_node.changeset(metadata)
    |> case do
      %{valid?: false} = changeset ->
        raise "unvalid node changeset during a transaction #{inspect(changeset.errors)}"

      changeset ->
        changeset(node, %{
          updated_at: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second),
          metadata: changeset_to_map(changeset)
        })
    end
  end

  def node_changeset(nil, metadata_node, args) do
    metadata = args[:metadata] || raise "need metadata field for node"

    case metadata_node.changeset(metadata) do
      %{valid?: false} = changeset ->
        raise "unvalid node changeset during a transaction #{inspect(changeset)}"

      changeset ->
        orga_id = args[:orga_id] || raise "need orga_id to create node"

        %__MODULE__{
          type: metadata_node.type(),
          metadata: changeset_to_map(changeset),
          orga_id: orga_id
        }
    end
  end

  def node_changeset(id, metadata_node, args) do
    metadata = args[:metadata] || raise "need metadata field for node"

    case metadata_node.changeset(metadata) do
      %{valid?: false} = changeset ->
        raise message: "unvalid node changeset during a transaction #{inspect(changeset)}"

      changeset ->
        orga_id = args[:orga_id] || raise "need orga_id to create node"

        %__MODULE__{
          id: id,
          type: metadata_node.type(),
          metadata: changeset_to_map(changeset),
          orga_id: orga_id
        }
    end
  end

  @doc """
  Takes a %Ecto.Changeset{} and returns to map()
  """
  def changeset_to_map(changeset) do
    changeset
    |> Ecto.Changeset.apply_changes()
    |> Map.from_struct()
    |> Map.delete(:__meta__)
  end

  def get_all_by_type(module) when is_atom(module) do
    __MODULE__
    |> where([e], e.type == ^module.type())
    |> Repo.all()
  end
end
