defmodule Roda.Graph.MetadataNodes.SessionTheme do
  use Ecto.Schema
  import Ecto.Changeset

  def type(), do: "session_theme"

  @primary_key false
  embedded_schema do
    field :theme, :string
    field :subtheme, {:array, :string}
    field :embedding, {:array, :float}
    field :subtheme_embedding, {:array, {:array, :float}}
  end

  def changeset(attrs) do
    changeset(%__MODULE__{}, attrs)
  end

  def changeset(%__MODULE__{} = source, attrs) do
    source
    |> cast(attrs, __schema__(:fields))
    |> validate_required([:theme, :embedding])
  end
end
