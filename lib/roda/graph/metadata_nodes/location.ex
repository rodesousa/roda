defmodule Roda.Graph.MetadataNodes.Location do
  use Ecto.Schema
  import Ecto.Changeset

  def type(), do: "location"

  @primary_key false
  embedded_schema do
    field :city, :string
    field :region, :string
    field :department, :string
  end

  def changeset(attrs) do
    changeset(%__MODULE__{}, attrs)
  end

  def changeset(%__MODULE__{} = source, attrs) do
    source
    |> cast(attrs, __schema__(:fields))
  end
end
