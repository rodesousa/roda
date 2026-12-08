# Architecture de gestion des droits User-Organization

## Vue d'ensemble

Cette architecture permet de gérer les relations entre users et organizations avec un système de rôles (admin, manager, member) via le système de Scopes.

## 1. Table de jointure avec rôles

### Migration

```elixir
defmodule Roda.Repo.Migrations.CreateOrganizationMemberships do
  use Ecto.Migration

  def change do
    create table(:organization_memberships, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :organization_id, references(:organizations, type: :binary_id, on_delete: :delete_all), null: false
      add :role, :string, null: false  # "admin", "manager", "member"

      timestamps(type: :utc_datetime)
    end

    create unique_index(:organization_memberships, [:user_id, :organization_id])
    create index(:organization_memberships, [:organization_id])
    create index(:organization_memberships, [:user_id])
  end
end
```

## 2. Schema `OrganizationMembership`

```elixir
# lib/roda/organizations/organization_membership.ex
defmodule Roda.Organizations.OrganizationMembership do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, Uniq.UUID, autogenerate: true, version: 7}

  @roles ~w(admin manager member)

  schema "organization_memberships" do
    belongs_to :user, Roda.Accounts.User, type: :binary_id
    belongs_to :organization, Roda.Organizations.Organization, type: Uniq.UUID
    field :role, :string

    timestamps(type: :utc_datetime)
  end

  @doc """
  Returns the list of valid roles.
  """
  def roles, do: @roles

  @doc """
  Creates a changeset for an organization membership.
  """
  def changeset(membership, attrs) do
    membership
    |> cast(attrs, [:user_id, :organization_id, :role])
    |> validate_required([:user_id, :organization_id, :role])
    |> validate_inclusion(:role, @roles)
    |> unique_constraint([:user_id, :organization_id])
  end
end
```

## 3. Mise à jour des schemas User et Organization

### User

```elixir
# lib/roda/accounts/user.ex
defmodule Roda.Accounts.User do
  use Ecto.Schema

  schema "users" do
    field :email, :string
    # ... autres fields

    # Nouvelle relation
    many_to_many :organizations, Roda.Organizations.Organization,
      join_through: Roda.Organizations.OrganizationMembership

    timestamps(type: :utc_datetime)
  end
end
```

### Organization

```elixir
# lib/roda/organizations/organization.ex
defmodule Roda.Organizations.Organization do
  use Ecto.Schema

  @primary_key {:id, Uniq.UUID, autogenerate: true, version: 7}

  schema "organizations" do
    field :name, :string
    # ... autres fields

    # Nouvelle relation
    many_to_many :users, Roda.Accounts.User,
      join_through: Roda.Organizations.OrganizationMembership

    timestamps(type: :utc_datetime)
  end
end
```

## 4. Modifier le Scope pour inclure l'organisation courante

```elixir
# lib/roda/accounts/scope.ex
defmodule Roda.Accounts.Scope do
  @moduledoc """
  Defines the scope of the caller to be used throughout the app.

  The scope now includes organization context and role-based permissions.
  """

  alias Roda.Accounts.User
  alias Roda.Organizations.{Organization, OrganizationMembership}

  defstruct user: nil,
            organization: nil,
            membership: nil  # contient le role de l'user dans l'orga

  @doc """
  Creates a scope for the given user (no organization context).
  """
  def for_user(%User{} = user), do: %__MODULE__{user: user}
  def for_user(nil), do: %__MODULE__{user: nil}

  @doc """
  Creates a scope for a user within a specific organization.
  """
  def for_user_in_organization(%User{} = user, %Organization{} = org, %OrganizationMembership{} = membership) do
    %__MODULE__{
      user: user,
      organization: org,
      membership: membership
    }
  end

  # Helpers pour vérifier les droits

  @doc """
  Checks if the current scope has admin rights in the organization.
  """
  def admin?(%__MODULE__{membership: %{role: "admin"}}), do: true
  def admin?(_), do: false

  @doc """
  Checks if the current scope has manager rights (admin or manager).
  """
  def manager?(%__MODULE__{membership: %{role: role}}) when role in ["admin", "manager"], do: true
  def manager?(_), do: false

  @doc """
  Checks if the current scope is a member of the organization.
  """
  def member?(%__MODULE__{membership: %{role: _}}), do: true
  def member?(_), do: false

  @doc """
  Checks if the current scope has a specific role.
  """
  def has_role?(%__MODULE__{membership: %{role: role}}, role), do: true
  def has_role?(_, _), do: false
end
```

## 5. Context Organizations

```elixir
# lib/roda/organizations.ex
defmodule Roda.Organizations do
  import Ecto.Query
  alias Roda.Repo
  alias Roda.Organizations.{Organization, OrganizationMembership}

  @doc """
  Gets an organization and the user's membership in it.

  Returns `{:ok, organization, membership}` if the user is a member,
  `{:error, :not_found}` otherwise.
  """
  def get_user_membership(user_id, organization_id) do
    query =
      from m in OrganizationMembership,
        where: m.user_id == ^user_id and m.organization_id == ^organization_id,
        preload: [:organization]

    case Repo.one(query) do
      %OrganizationMembership{organization: org} = membership ->
        {:ok, org, membership}
      nil ->
        {:error, :not_found}
    end
  end

  @doc """
  Lists all organizations for a user.
  """
  def list_organizations_for_user(user_id) do
    query =
      from o in Organization,
        join: m in OrganizationMembership,
        on: m.organization_id == o.id,
        where: m.user_id == ^user_id,
        select: {o, m.role},
        order_by: [desc: o.inserted_at]

    Repo.all(query)
  end

  @doc """
  Adds a user to an organization with a specific role.
  """
  def add_member(organization_id, user_id, role \\ "member") do
    %OrganizationMembership{}
    |> OrganizationMembership.changeset(%{
      organization_id: organization_id,
      user_id: user_id,
      role: role
    })
    |> Repo.insert()
  end

  @doc """
  Updates a member's role in an organization.
  """
  def update_member_role(organization_id, user_id, new_role) do
    query =
      from m in OrganizationMembership,
        where: m.organization_id == ^organization_id and m.user_id == ^user_id

    case Repo.one(query) do
      nil ->
        {:error, :not_found}
      membership ->
        membership
        |> OrganizationMembership.changeset(%{role: new_role})
        |> Repo.update()
    end
  end

  @doc """
  Removes a user from an organization.
  """
  def remove_member(organization_id, user_id) do
    query =
      from m in OrganizationMembership,
        where: m.organization_id == ^organization_id and m.user_id == ^user_id

    case Repo.delete_all(query) do
      {1, _} -> :ok
      {0, _} -> {:error, :not_found}
    end
  end
end
```

## 6. Plug pour charger le contexte organisation

```elixir
# lib/roda_web/plugs/organization_context.ex
defmodule RodaWeb.Plugs.OrganizationContext do
  @moduledoc """
  Plug to load organization context and enforce role-based access control.
  """

  import Plug.Conn
  import Phoenix.Controller

  alias Roda.{Organizations, Accounts}

  @doc """
  Fetches the organization context from the URL params and assigns it to the scope.

  This plug should be used on routes that include an :orga_id parameter.
  """
  def fetch_organization_context(conn, _opts) do
    with %{current_scope: %{user: user}} when not is_nil(user) <- conn.assigns,
         orga_id when not is_nil(orga_id) <- conn.path_params["orga_id"],
         {:ok, org, membership} <- Organizations.get_user_membership(user.id, orga_id) do

      scope = Accounts.Scope.for_user_in_organization(user, org, membership)
      assign(conn, :current_scope, scope)
    else
      _ ->
        conn
        |> put_flash(:error, "Organization not found or you don't have access.")
        |> redirect(to: "/")
        |> halt()
    end
  end

  @doc """
  Requires the user to be an admin in the current organization.
  """
  def require_admin(conn, _opts) do
    if Accounts.Scope.admin?(conn.assigns.current_scope) do
      conn
    else
      conn
      |> put_flash(:error, "You must be an admin to access this page.")
      |> redirect(to: organization_root_path(conn))
      |> halt()
    end
  end

  @doc """
  Requires the user to be at least a manager in the current organization.
  """
  def require_manager(conn, _opts) do
    if Accounts.Scope.manager?(conn.assigns.current_scope) do
      conn
    else
      conn
      |> put_flash(:error, "You don't have permission to access this page.")
      |> redirect(to: organization_root_path(conn))
      |> halt()
    end
  end

  @doc """
  Requires the user to be at least a member in the current organization.
  """
  def require_member(conn, _opts) do
    if Accounts.Scope.member?(conn.assigns.current_scope) do
      conn
    else
      conn
      |> put_flash(:error, "You must be a member to access this page.")
      |> redirect(to: "/")
      |> halt()
    end
  end

  defp organization_root_path(conn) do
    orga_id = conn.assigns.current_scope.organization.id
    "/orgas/#{orga_id}/projects"
  end
end
```

## 7. Utilisation dans le router

```elixir
# lib/roda_web/router.ex
defmodule RodaWeb.Router do
  use RodaWeb, :router

  import RodaWeb.UserAuth
  import RodaWeb.Plugs.OrganizationContext

  # ... autres pipelines

  # Routes avec contexte organisation
  scope "/orgas/:orga_id", RodaWeb do
    pipe_through [:browser, :require_authenticated_user, :fetch_organization_context]

    # Routes accessibles à tous les membres
    live "/projects", Orga.ProjectsLive
    live "/projects/:project_id/testimonies", Orga.TestimoniesLive
    live "/projects/:project_id/questions", Orga.QuestionsLive

    # Routes réservées aux managers et admins
    scope "/" do
      pipe_through :require_manager

      live "/projects/:project_id/testify", Orga.TestifyLive
      live "/projects/:project_id/questions/new", Orga.NewQuestionLive
      live "/projects/:project_id/settings", Orga.ProjectSettingsLive
    end

    # Routes réservées aux admins seulement
    scope "/" do
      pipe_through :require_admin

      live "/settings", Orga.OrganizationSettingsLive
      live "/members", Orga.MembersLive
    end
  end
end
```

## 8. Utilisation dans les LiveViews

```elixir
# lib/roda_web/live/orga/projects_live.ex
defmodule RodaWeb.Orga.ProjectsLive do
  use RodaWeb, :live_view

  alias Roda.{Projects, Accounts}

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    if Accounts.Scope.member?(scope) do
      projects = Projects.list_for_organization(scope.organization.id)

      socket =
        socket
        |> assign(:projects, projects)
        |> assign(:can_edit, Accounts.Scope.manager?(scope))
        |> assign(:is_admin, Accounts.Scope.admin?(scope))

      {:ok, socket}
    else
      {:ok, redirect(socket, to: "/")}
    end
  end

  def render(assigns) do
    ~H"""
    <div>
      <h1>{@current_scope.organization.name}</h1>

      <div class="projects">
        <div :for={project <- @projects} class="card">
          <h2>{project.name}</h2>

          <.link :if={@can_edit} navigate={~p"/orgas/#{@current_scope.organization.id}/projects/#{project.id}/settings"}>
            Settings
          </.link>
        </div>
      </div>

      <.button :if={@is_admin} navigate={~p"/orgas/#{@current_scope.organization.id}/settings"}>
        Organization Settings
      </.button>
    </div>
    """
  end
end
```

## 9. Hook LiveView pour le contexte organisation

```elixir
# lib/roda_web/user_auth.ex (ajouter)

def on_mount(:mount_organization_context, %{"orga_id" => orga_id}, session, socket) do
  socket = mount_current_scope(socket, session)

  case socket.assigns.current_scope do
    %{user: user} when not is_nil(user) ->
      case Organizations.get_user_membership(user.id, orga_id) do
        {:ok, org, membership} ->
          scope = Accounts.Scope.for_user_in_organization(user, org, membership)
          {:cont, assign(socket, :current_scope, scope)}

        {:error, :not_found} ->
          socket =
            socket
            |> Phoenix.LiveView.put_flash(:error, "Organization not found or access denied.")
            |> Phoenix.LiveView.redirect(to: "/")

          {:halt, socket}
      end

    _ ->
      socket =
        socket
        |> Phoenix.LiveView.put_flash(:error, "You must log in to access this page.")
        |> Phoenix.LiveView.redirect(to: ~p"/users/log-in")

      {:halt, socket}
  end
end

def on_mount(:require_admin_in_org, _params, _session, socket) do
  if Accounts.Scope.admin?(socket.assigns.current_scope) do
    {:cont, socket}
  else
    socket =
      socket
      |> Phoenix.LiveView.put_flash(:error, "You must be an admin to access this page.")
      |> Phoenix.LiveView.redirect(to: organization_root_path(socket))

    {:halt, socket}
  end
end

def on_mount(:require_manager_in_org, _params, _session, socket) do
  if Accounts.Scope.manager?(socket.assigns.current_scope) do
    {:cont, socket}
  else
    socket =
      socket
      |> Phoenix.LiveView.put_flash(:error, "You don't have permission to access this page.")
      |> Phoenix.LiveView.redirect(to: organization_root_path(socket))

    {:halt, socket}
  end
end
```

### Utilisation avec live_session

```elixir
# Dans le router
scope "/orgas/:orga_id", RodaWeb do
  pipe_through [:browser, :require_authenticated_user]

  live_session :organization_member,
    on_mount: [{RodaWeb.UserAuth, :mount_organization_context}] do
    live "/projects", Orga.ProjectsLive
    live "/projects/:project_id/testimonies", Orga.TestimoniesLive
  end

  live_session :organization_manager,
    on_mount: [
      {RodaWeb.UserAuth, :mount_organization_context},
      {RodaWeb.UserAuth, :require_manager_in_org}
    ] do
    live "/projects/:project_id/settings", Orga.ProjectSettingsLive
  end

  live_session :organization_admin,
    on_mount: [
      {RodaWeb.UserAuth, :mount_organization_context},
      {RodaWeb.UserAuth, :require_admin_in_org}
    ] do
    live "/settings", Orga.OrganizationSettingsLive
  end
end
```

## 10. Les 3 rôles définis

### `member` (Membre)
- **Accès** : Lecture seule
- **Permissions** :
  - Voir les projets
  - Voir les témoignages
  - Voir les questions et analyses
  - Accéder aux ressources partagées

### `manager` (Gestionnaire)
- **Accès** : Lecture + Modification des contenus
- **Permissions** : Toutes les permissions de `member` plus :
  - Créer et modifier des projets
  - Créer et gérer des questions
  - Créer et gérer des témoignages
  - Uploader des fichiers
  - Lancer des analyses

### `admin` (Administrateur)
- **Accès** : Contrôle total
- **Permissions** : Toutes les permissions de `manager` plus :
  - Modifier les paramètres de l'organisation
  - Gérer les membres (ajouter, supprimer, changer les rôles)
  - Gérer la facturation
  - Configurer les API keys et providers
  - Supprimer l'organisation

## 11. Seeds pour tester

```elixir
# priv/repo/seeds.exs
alias Roda.{Repo, Accounts, Organizations}
alias Roda.Accounts.User
alias Roda.Organizations.{Organization, OrganizationMembership}

# Créer des users
{:ok, admin_user} = Accounts.register_user(%{email: "admin@example.com", password: "password123456"})
{:ok, manager_user} = Accounts.register_user(%{email: "manager@example.com", password: "password123456"})
{:ok, member_user} = Accounts.register_user(%{email: "member@example.com", password: "password123456"})

# Créer une organisation
org = Repo.insert!(%Organization{name: "Test Organization"})

# Ajouter les membres avec leurs rôles
Organizations.add_member(org.id, admin_user.id, "admin")
Organizations.add_member(org.id, manager_user.id, "manager")
Organizations.add_member(org.id, member_user.id, "member")

IO.puts "Seeds created successfully!"
```
