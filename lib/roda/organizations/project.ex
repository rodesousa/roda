defmodule Roda.Organizations.Project do
  @moduledoc """

  Fields:
  - type: 
    - "analysis": Civic tech use case
    - "evolutive": QVCT use case
  - is_active: not implemented but can be archived


  Technical debt:
  - must be renamed by Group ... not prio... but one day... GOOD LUCK
  """
  use Ecto.Schema
  import Ecto.Changeset
  use Gettext, backend: RodaWeb.Gettext

  alias Roda.{Repo, Organizations.Organization}

  @primary_key {:id, Uniq.UUID, autogenerate: true, version: 7}
  schema "projects" do
    field :name, :string
    field :type, :string
    field :is_active, :boolean, default: true

    belongs_to :organization, Organization, type: :binary_id
    timestamps(type: :utc_datetime)
  end

  def changeset(%__MODULE__{} = p, attrs) do
    p
    |> cast(attrs, __schema__(:fields))
    |> validate_required([:name, :organization_id, :type])
    |> validate_length(:name, min: 1, max: 255)
    |> validate_inclusion(:type, ["analysis", "evolutive"])
    |> unsafe_validate_unique([:name, :organization_id], Repo,
      message: gettext("A group with this name already exists in this organization")
    )
    |> unique_constraint(:name,
      name: :projects_organization_id_name_index,
      message: gettext("A group with this name already exists in this organization")
    )
  end

  def changeset(attrs) do
    changeset(%__MODULE__{}, attrs)
  end
end
