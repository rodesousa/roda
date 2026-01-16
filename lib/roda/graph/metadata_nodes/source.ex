defmodule Roda.Graph.MetadataNodes.Source do
  use Ecto.Schema
  import Ecto.Changeset

  def type(), do: "source"

  @primary_key false
  embedded_schema do
    field :done, :boolean, default: false
    field :link, :string
    field :payload, :map
  end

  # @primary_key false
  # embedded_schema do
  #   field :done, :boolean, default: false
  #   field :link, :string
  #   field :payload, :map
  #   field :extracted_quotes, :map
  # end

  def changeset(attrs) do
    changeset(%__MODULE__{}, attrs)
  end

  def changeset(%__MODULE__{} = source, attrs) do
    source
    |> cast(attrs, __schema__(:fields))
  end
end
