defmodule Roda.Graph.Edge do
  @moduledoc """

  """
  use Ecto.Schema

  import Ecto.Changeset
  alias Roda.Organizations.Organization
  alias Roda.Graph.Node
  import Ecto.Query
  alias Roda.Repo

  require Logger

  @primary_key {:id, Uniq.UUID, autogenerate: true, version: 7}
  schema "edges" do
    field(:type, :string)
    # field(:active, :boolean, default: true)
    field(:metadata, :map, default: %{})
    belongs_to(:source, Node, type: :binary_id)
    belongs_to(:target, Node, type: :binary_id)

    belongs_to(:orga, Organization, type: :binary_id)

    timestamps()
  end

  def new(metadata_edge_module, source, target, args) when is_atom(metadata_edge_module) do
    if source.type != metadata_edge_module.source().type() or
         target.type != metadata_edge_module.target().type() do
      Logger.debug("source: #{source}")
      Logger.debug("target: #{target}")

      raise "source: #{source.type}, target: #{target.type} not respect the ontology of #{metadata_edge_module}:#{metadata_edge_module.type()}: source: #{metadata_edge_module.source().type()}, target: #{metadata_edge_module.target().type()}"
    end

    id = args[:id] || nil
    orga_id = args[:orga_id] || raise "need orga_id to create edge"
    metadata = args[:metadata] || %{}

    %__MODULE__{
      id: id,
      type: metadata_edge_module.type(),
      source: source,
      target: target,
      metadata: metadata,
      orga_id: orga_id
    }
  end

  def changeset(attrs) do
    %__MODULE__{}
    |> changeset(attrs)
  end

  def changeset(edge, attrs) do
    edge
    |> cast(attrs, __schema__(:fields))
    |> validate_required([:type, :source_id, :target_id, :orga_id])
  end

  def update_edge_changeset(%__MODULE__{} = edge, metadata_edge, metadata)
      when is_atom(metadata_edge) do
    metadata_edge.changeset(edge.metadata)
    |> Ecto.Changeset.apply_changes()
    |> metadata_edge.changeset(metadata)
    |> case do
      %{valid?: false} = changeset ->
        raise "unvalid edge changeset during a transaction #{inspect(changeset)}"

      changeset ->
        changeset(edge, %{
          updated_at: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second),
          metadata: changeset_to_map(changeset)
        })
    end
  end

  def edge_changeset(metadata_edge, source, target, args) when is_atom(metadata_edge) do
    metadata = args[:metadata] || %{}

    case metadata_edge.changeset(metadata_edge.new(), metadata) do
      %{valid?: false} = changeset ->
        raise "unvalid edge changeset during a transaction #{inspect(changeset)}"

      _ ->
        new(metadata_edge, source, target, args)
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
