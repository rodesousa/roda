defmodule Roda.Graph.MetadataNodes.Theme do
  use Ecto.Schema
  import Ecto.Changeset

  def type(), do: "theme"

  @primary_key false
  embedded_schema do
    field :theme, :string
  end

  def changeset(attrs) do
    changeset(%__MODULE__{}, attrs)
  end

  def changeset(%__MODULE__{} = source, attrs) do
    source
    |> cast(attrs, __schema__(:fields))
    |> validate_required([:theme])
  end
end
