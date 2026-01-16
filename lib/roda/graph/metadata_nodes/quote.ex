defmodule Roda.Graph.MetadataNodes.Quote do
  use Ecto.Schema
  import Ecto.Changeset

  def type(), do: "quote"

  @primary_key false
  embedded_schema do
    field :quote, :string
  end

  def changeset(attrs) do
    changeset(%__MODULE__{}, attrs)
  end

  def changeset(%__MODULE__{} = source, attrs) do
    source
    |> cast(attrs, __schema__(:fields))
    |> validate_required([:quote])
  end
end
