defmodule RodaWeb.Lucille.Component.AnalysisComponent do
  @moduledoc """
  Displays an Analysis node content as rendered Markdown.

  ## Example

      <.live_component
        module={RodaWeb.Lucille.Component.AnalysisComponent}
        id="analysis-view"
        analysis={@selected_analysis}
      />
  """
  use RodaWeb, :live_component

  alias Roda.Repo
  alias Roda.Graph, as: G

  @impl true
  def update(%{analysis: analysis} = assigns, socket) do
    content = analysis.metadata["content"] || ""
    title = analysis.metadata["title"] || ""

    socket =
      socket
      |> assign(assigns)
      |> assign(
        content: content,
        title: title,
        analysis_id: analysis.id,
        analysis_edit_title_form: %{"title" => ""}
      )

    {:ok, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex-1 flex flex-col overflow-hidden">
      <.modal id="analysis-edit-modal">
        <div class="space-y-4">
          <h2 class="text-xl font-bold">{gettext("Edit")}</h2>

          <.form
            :let={f}
            id="group-form"
            for={@analysis_edit_title_form}
            phx-submit="analysis:title:edit"
            class="space-y-4"
          >
            <.input
              field={f[:title]}
              label={gettext("Title")}
              required={true}
            />

            <.button class="btn btn-primary">
              {gettext("Edit")}
            </.button>
          </.form>
        </div>
      </.modal>

      <div class="p-4 border-b border-base-300">
        <div class="flex gap-2 items-center">
          <div
            phx-click="analysis:title:modal:open"
            phx-value-analysis_id={@analysis_id}
            phx-target={@myself}
          >
            <.icon name="hero-pencil" />
          </div>
          <h3 class="font-semibold">{@title}</h3>
        </div>
      </div>

      <div class="flex-1 overflow-y-auto p-4">
        <div
          id={"analysis-content-#{@id}"}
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

  @impl true
  def handle_event(
        "analysis:title:modal:open",
        %{"analysis_id" => analysis_id},
        socket
      ) do
    socket =
      case Repo.get(G.Node, analysis_id) do
        nil ->
          socket

        analysis ->
          socket
          |> assign(analysis_edit_title_form: %{"title" => analysis.metadata["title"]})
          |> push_event("open:modal", %{id: "analysis-edit-modal"})
      end

    {:noreply, socket}
  end
end
