defmodule Roda.Graph.MetadataNodes.Piste2 do
  @moduledoc """
  Represents a Piste2 (exploratory hypothesis) in Lucille.

  A Piste2 is an intermediate interpretive object:
  - Created during exploration
  - Named by the user
  - Explicitly provisional

  A Piste2 is NOT a result, NOT a validated theme, NOT a truth.

  ## Lifecycle

      [Exploration]     [Test]           [Analysis]
           |              |                  |
           v              v                  v
        Creation --> Testing --> Promotion --> Theme
           |              |                     |
           v              v                     v
        Abandon       Revision              Export

  ## Statuses

  - `draft` - Initial state, created during exploration
  - `tested` - Has been through Mode 2 testing (exceptions, counter-examples, etc.)
  - `promoted` - Promoted to Theme status, ready for analysis export
  """

  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(draft tested promoted)

  def type(), do: "piste2"

  @primary_key false
  embedded_schema do
    field :name, :string
    field :status, :string, default: "draft"
    field :quote_ids, {:array, :string}, default: []
    field :notes, :string
    field :test_results, :map
    field :tested_at, :utc_datetime
  end

  @doc """
  Creates a changeset from attributes.

  ## Example

      iex> Piste2.changeset(%{name: "Sentiment d'abandon", quote_ids: ["uuid1", "uuid2"]})
      #Ecto.Changeset<...>
  """
  def changeset(attrs) do
    changeset(%__MODULE__{}, attrs)
  end

  @doc """
  Creates a changeset from an existing struct and attributes.

  ## Example

      iex> piste2 = %Piste2{name: "Old name"}
      iex> Piste2.changeset(piste2, %{name: "New name"})
      #Ecto.Changeset<...>
  """
  def changeset(%__MODULE__{} = piste2, attrs) do
    piste2
    |> cast(attrs, [:name, :status, :quote_ids, :notes, :test_results, :tested_at])
    |> validate_required([:name])
    |> validate_inclusion(:status, @statuses)
  end

  @doc """
  Returns the list of valid statuses.

  ## Example

      iex> Piste2.statuses()
      ["draft", "tested", "promoted"]
  """
  def statuses, do: @statuses
end
