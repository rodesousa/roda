defmodule RodaWeb.LucilleGridLive do
  use RodaWeb, :live_view

  alias Roda.Repo
  alias Roda.Graph.{Node, Themes}

  @impl true
  def mount(%{"rapport_id" => rapport_id}, _session, socket) do
    case load_rapport(rapport_id) do
      {:ok, rapport} ->
        ids = rapport.metadata["ids"] || []
        quotes = Themes.get_quote_by_ids(ids)

        cols = [
          %{field: "quote", headerName: "Citation", flex: 3},
          %{field: "city", headerName: "Ville", flex: 1},
          %{field: "department", headerName: "Département", flex: 1},
          %{field: "region", headerName: "Région", flex: 1}
        ]

        rows =
          Enum.map(quotes, fn q ->
            %{
              "id" => q.id,
              "quote" => q.quote,
              "city" => q.city || "",
              "department" => q.department || "",
              "region" => q.region || ""
            }
          end)

        socket =
          socket
          |> assign(
            rapport_id: rapport_id,
            question: rapport.metadata["question"],
            cols: cols,
            rows: rows,
            total: length(rows),
            filtered_ids: [],
            filtered_count: 0,
            map_view: "department"
          )

        {:ok, socket}

      {:error, :not_found} ->
        socket =
          socket
          |> put_flash(:error, gettext("Rapport not found"))
          |> assign(
            rapport_id: nil,
            question: nil,
            cols: [],
            rows: [],
            total: 0,
            filtered_ids: [],
            filtered_count: 0,
            map_view: "department"
          )

        {:ok, socket}
    end
  end

  @impl true
  def handle_event("toggle_map_view", %{"view" => view}, socket) do
    socket =
      socket
      |> assign(:map_view, view)
      |> push_event("change-map-view", %{view: view, entries: socket.assigns.rows})

    {:noreply, socket}
  end

  @impl true
  def handle_event("request_filtered_ids", _params, socket) do
    {:noreply, push_event(socket, "get_filtered_ids", %{})}
  end

  @impl true
  def handle_event("filtered_ids", %{"ids" => ids, "count" => count}, socket) do
    IO.inspect(ids, label: "Filtered IDs")
    IO.inspect(count, label: "Filtered count")

    socket =
      socket
      |> assign(:filtered_ids, ids)
      |> assign(:filtered_count, count)

    {:noreply, socket}
  end

  defp load_rapport(rapport_id) do
    case Repo.get(Node, rapport_id) do
      nil -> {:error, :not_found}
      %Node{type: "rapport"} = node -> {:ok, node}
      _ -> {:error, :not_found}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <RodaWeb.Layouts.page
      flash={@flash}
      current="orgas"
      scope={@current_scope}
    >
      <RodaWeb.Layouts.page_content>
        <div class="mb-4">
          <a href={~p"/lucille/#{@rapport_id}"} class="btn btn-ghost btn-sm gap-2">
            <.icon name="hero-arrow-left" class="w-4 h-4" />
            {gettext("Retour au rapport")}
          </a>
        </div>

        <div class="mb-4">
          <h1 class="text-2xl font-bold">{gettext("Données du rapport")}</h1>
          <p class="text-base-content/70">{@question}</p>
          <p class="text-sm text-base-content/50 mt-2">
            {gettext("Total")}: {@total} {gettext("témoignages")}
          </p>
        </div>

        <div class="mb-4 flex items-center gap-4">
          <button phx-click="request_filtered_ids" class="btn btn-primary btn-sm">
            {gettext("Récupérer les IDs filtrés")}
          </button>
          <span :if={@filtered_count > 0} class="text-sm text-base-content/70">
            {gettext("Filtrés")}: {@filtered_count} / {@total}
          </span>
        </div>

        <div
          id="aggrid-quotes"
          phx-hook="AgGridHook"
          phx-update="ignore"
          class="ag-theme-alpine"
          style="height: 600px; width: 100%;"
          data-column-defs={Jason.encode!(@cols)}
          data-rows={Jason.encode!(@rows)}
        >
        </div>

        <div class="mb-4">
          <div class="join">
            <button
              phx-click="toggle_map_view"
              phx-value-view="department"
              class={"join-item btn btn-sm #{if @map_view == "department", do: "btn-active", else: ""}"}
            >
              {gettext("Départements")}
            </button>
            <button
              phx-click="toggle_map_view"
              phx-value-view="region"
              class={"join-item btn btn-sm #{if @map_view == "region", do: "btn-active", else: ""}"}
            >
              {gettext("Régions")}
            </button>
          </div>
        </div>

        <div
          id="france-map"
          phx-hook="FranceMap"
          phx-update="ignore"
          data-entries={Jason.encode!(@rows)}
          data-view={@map_view}
          class="relative"
          style="height: 600px; width: 100%;"
        >
        </div>
      </RodaWeb.Layouts.page_content>
    </RodaWeb.Layouts.page>
    """
  end
end
