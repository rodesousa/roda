defmodule Roda.Graph.MetadataNodes.Rapport do
  use Ecto.Schema
  import Ecto.Changeset

  def type(), do: "rapport"

  @primary_key false
  embedded_schema do
    field :raw, :string
    field :question, :string
    field :payload, :map
    field :ids, {:array, :string}
  end

  def changeset(attrs) do
    changeset(%__MODULE__{}, attrs)
  end

  def changeset(%__MODULE__{} = source, attrs) do
    source
    |> cast(attrs, __schema__(:fields))
    |> validate_required([:raw, :question, :ids])
  end
end
