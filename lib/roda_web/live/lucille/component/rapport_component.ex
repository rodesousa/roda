defmodule RodaWeb.Lucille2.RapportComponent do
  @moduledoc """
  LiveComponent to display the raw markdown content of a rapport.
  """
  use RodaWeb, :live_component

  alias Roda.Repo
  alias Roda.Graph.Node

  @impl true
  def update(%{rapport_id: rapport_id} = assigns, socket) do
    case load_rapport(rapport_id) do
      {:ok, rapport} ->
        content = rapport.metadata["raw"] || rapport.metadata["payload"]["content"] || ""
        question = rapport.metadata["question"] || ""

        socket =
          socket
          |> assign(assigns)
          |> assign(
            rapport: rapport,
            content: content,
            question: question,
            error: nil
          )

        {:ok, socket}

      {:error, :not_found} ->
        socket =
          socket
          |> assign(assigns)
          |> assign(
            rapport: nil,
            content: "",
            question: "",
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

  @impl true
  def render(assigns) do
    ~H"""
    <div class="h-full flex flex-col">
      <div :if={@error} class="alert alert-error">
        <span>{@error}</span>
      </div>

      <div :if={@rapport} class="flex-1 overflow-y-auto p-4">
        <div
          id={"rapport-content-#{@id}"}
          class="prose prose-sm max-w-none"
          phx-hook="MarkdownCitations"
          data-content={@content}
          data-citation-map="{}"
          data-modals-html=""
        >
        </div>
      </div>
    </div>
    """
  end
end
