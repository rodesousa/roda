defmodule Roda.Providers do
  @moduledoc """
  Provides functions for managing and retrieving LLM providers for organizations.
  """

  import Ecto.Query
  alias Roda.Organizations.Organization
  alias Roda.LLM.Provider
  alias Roda.Repo

  @doc """
  Gets the active provider for an organization by provider type.

  Accepts either an Organization struct or an organization ID string.
  Returns the first active provider matching the organization and type.

  ## Parameters
    - `organization`: Either an `%Organization{}` struct or organization ID string
    - `provider_type`: Type of provider to retrieve (default: "chat")

  ## Returns
    - `%Provider{}` - The active provider if found
    - `nil` - If no matching provider exists

  ## Example

      iex> org = %Roda.Organizations.Organization{id: "org-123"}
      iex> Roda.Providers.get_provider_by_organization(org, "chat")
      %Roda.LLM.Provider{organization_id: "org-123", type: "chat", is_active: true}

      iex> Roda.Providers.get_provider_by_organization("org-123", "embedding")
      %Roda.LLM.Provider{organization_id: "org-123", type: "embedding", is_active: true}
  """
  def get_provider_by_organization(organization, provider_type \\ "chat")

  def get_provider_by_organization(%Organization{} = organization, provider_type) do
    get_provider_by_organization(organization.id, provider_type)
  end

  def get_provider_by_organization(organization_id, provider_type)
      when is_binary(organization_id) do
    Provider
    |> where(
      [p],
      p.organization_id == ^organization_id and p.is_active == true and p.type == ^provider_type
    )
    |> Repo.one()
  end
end
