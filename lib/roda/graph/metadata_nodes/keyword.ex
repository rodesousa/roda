defmodule Roda.Graph.MetadataNodes.Keyword do
  use Ecto.Schema
  import Ecto.Changeset

  def type(), do: "keyword"

  @primary_key false
  embedded_schema do
    field :keyword, :string
  end

  def changeset(attrs) do
    changeset(%__MODULE__{}, attrs)
  end

  def changeset(%__MODULE__{} = source, attrs) do
    source
    |> cast(attrs, __schema__(:fields))
    |> validate_required([:keyword])
  end
end
