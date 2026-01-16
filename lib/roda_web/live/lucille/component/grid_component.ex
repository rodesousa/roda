defmodule RodaWeb.Lucille2.GridComponent do
  @moduledoc """
  LiveComponent to display testimonies in an AG Grid with filtering and map visualization.
  """
  use RodaWeb, :live_component

  alias Roda.Repo
  alias Roda.Graph.{Node, Themes}

  @impl true
  def update(%{rapport_id: rapport_id} = assigns, socket) do
    case load_rapport(rapport_id) do
      {:ok, rapport} ->
        ids = rapport.metadata["ids"] || []
        quotes = Themes.get_quote_by_ids(ids)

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
          |> assign(assigns)
          |> assign(
            rapport: rapport,
            question: rapport.metadata["question"] || "",
            cols: column_defs(),
            rows: rows,
            total: length(rows),
            filtered_ids: [],
            filtered_count: 0,
            map_view: "department",
            error: nil
          )

        {:ok, socket}

      {:error, :not_found} ->
        socket =
          socket
          |> assign(assigns)
          |> assign(
            rapport: nil,
            question: "",
            cols: [],
            rows: [],
            total: 0,
            filtered_ids: [],
            filtered_count: 0,
            map_view: "department",
            error: gettext("Rapport not found")
          )

        {:ok, socket}
    end
  end

  defp load_rapport(nil), do: {:error, :not_found}

  defp load_rapport(rapport_id) do
    case Repo.get(Node, rapport_id) do
      nil -> {:error, :not_found}
      %Node{type: "rapport"} = node -> {:ok, node}
      _ -> {:error, :not_found}
    end
  end

  defp column_defs do
    [
      %{field: "quote", headerName: "Citation", flex: 3, filter: true},
      %{field: "city", headerName: "Ville", flex: 1, filter: true},
      %{field: "department", headerName: "Département", flex: 1, filter: true},
      %{field: "region", headerName: "Région", flex: 1, filter: true}
    ]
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
    socket =
      socket
      |> assign(:filtered_ids, ids)
      |> assign(:filtered_count, count)

    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="h-full flex flex-col">
      <div :if={@error} class="alert alert-error m-4">
        <span>{@error}</span>
      </div>

      <div :if={@rapport} class="flex-1 flex flex-col overflow-hidden">
        <!-- Header -->
        <div class="p-4 border-b border-base-300">
          <p class="text-sm text-base-content/70">{@question}</p>
          <div class="flex items-center gap-4 mt-2">
            <span class="text-sm">
              {gettext("Total")}: {@total} {gettext("testimonies")}
            </span>
            <button
              phx-click="request_filtered_ids"
              phx-target={@myself}
              class="btn btn-primary btn-xs"
            >
              {gettext("Get filtered IDs")}
            </button>
            <span :if={@filtered_count > 0} class="text-sm text-base-content/70">
              {gettext("Filtered")}: {@filtered_count} / {@total}
            </span>
          </div>
        </div>

        <!-- AG Grid -->
        <div class="flex-1 p-4" style="min-height: 400px;">
          <div
            id={"aggrid-#{@id}"}
            phx-hook="AgGridHook"
            phx-update="ignore"
            class="ag-theme-alpine h-full w-full"
            data-column-defs={Jason.encode!(@cols)}
            data-rows={Jason.encode!(@rows)}
          >
          </div>
        </div>

        <!-- Map toggle -->
        <div class="p-4 border-t border-base-300">
          <div class="join mb-4">
            <button
              phx-click="toggle_map_view"
              phx-value-view="department"
              phx-target={@myself}
              class={"join-item btn btn-sm #{if @map_view == "department", do: "btn-active", else: ""}"}
            >
              {gettext("Departments")}
            </button>
            <button
              phx-click="toggle_map_view"
              phx-value-view="region"
              phx-target={@myself}
              class={"join-item btn btn-sm #{if @map_view == "region", do: "btn-active", else: ""}"}
            >
              {gettext("Regions")}
            </button>
          </div>

          <!-- France Map -->
          <div
            id={"france-map-#{@id}"}
            phx-hook="FranceMap"
            phx-update="ignore"
            data-entries={Jason.encode!(@rows)}
            data-view={@map_view}
            class="relative"
            style="height: 400px; width: 100%;"
          >
          </div>
        </div>
      </div>
    </div>
    """
  end
end
