defmodule RodaWeb.Lucille9Live do
  @moduledoc """
  Lucille v9 - Focused view on the Methodology tab with pipeline visualization.

  Displays the 4 steps of the analysis pipeline:
  1. Turn 1: Theme identification
  2. Methodological choice (justification + planned tools)
  3. Tools: Vectorial classification (embeddings + histograms)
  4. Turn 2: Report writing

  Data comes from `analysis.metadata["payload"]["tools"]["methodology"]`.
  """
  use RodaWeb, :live_view

  alias Roda.Repo
  alias Roda.Graph, as: G
  alias Roda.Graph.Node

  import Ecto.Query

  require Logger

  # ============================================
  # Mount
  # ============================================

  @impl true
  def mount(%{"session_id" => session_id}, _session, socket) do
    %{current_scope: scope} = socket.assigns

    session_node = Repo.get(Node, session_id)

    socket =
      if session_node && session_node.type == G.MetadataNodes.Session.type() do
        analyses = load_analyses_for_session(session_id)

        socket
        |> assign(base_assigns())
        |> assign(:session_id, session_id)
        |> assign(:analyses, analyses)
      else
        push_navigate(socket,
          to: ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille9"
        )
      end

    {:ok, socket}
  end

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(base_assigns())
      |> assign(:session_id, nil)
      |> assign(:analyses, [])

    {:ok, socket}
  end

  # ============================================
  # Handle Params (URL query params)
  # ============================================

  @impl true
  def handle_params(params, _uri, socket) do
    socket = apply_params(socket, params)
    {:noreply, socket}
  end

  defp apply_params(socket, %{"analysis_id" => analysis_id}) do
    analysis = Enum.find(socket.assigns.analyses, &(&1.id == analysis_id))
    assign(socket, :selected_analysis, analysis)
  end

  defp apply_params(socket, _params) do
    assign(socket, :selected_analysis, nil)
  end

  # ============================================
  # Base assigns
  # ============================================

  defp base_assigns do
    %{
      selected_analysis: nil,
      session_id: nil,
      analyses: [],
      active_tab: :methodo
    }
  end

  # ============================================
  # Data loading
  # ============================================

  defp load_analyses_for_session(nil), do: []

  defp load_analyses_for_session(session_id) do
    Node
    |> where([n], n.type == ^G.MetadataNodes.Analysis.type())
    |> join(:inner, [n], e in G.Edge,
      on: n.id == e.target_id and e.type == ^G.MetadataEdges.SessionHasAnalysis.type()
    )
    |> where([_, e], e.source_id == ^session_id)
    |> order_by([n], desc: n.inserted_at)
    |> Repo.all()
  end

  # ============================================
  # Methodology Helpers
  # ============================================

  @doc """
  Returns the methodology data from the analysis payload.

  ## Example

      iex> get_methodology_data(analysis)
      %{"detected_themes" => [...], "methodological_justification" => "..."}
  """
  def get_methodology_data(nil), do: nil

  def get_methodology_data(analysis) do
    get_in(analysis.metadata, ["payload", "tools", "methodology"])
  end

  @doc """
  Returns the detected themes from Turn 1.

  ## Example

      iex> get_detected_themes(analysis)
      [%{"theme" => "fiscalite", "keywords" => ["impot", "taxe"]}]
  """
  def get_detected_themes(nil), do: []

  def get_detected_themes(analysis) do
    case get_methodology_data(analysis) do
      nil -> []
      methodology -> methodology["detected_themes"] || []
    end
  end

  @doc """
  Returns the methodological justification explaining why tools were chosen.

  ## Example

      iex> get_methodological_justification(analysis)
      "J'ai choisi opinion_polarization car..."
  """
  def get_methodological_justification(nil), do: ""

  def get_methodological_justification(analysis) do
    case get_methodology_data(analysis) do
      nil -> ""
      methodology -> methodology["methodological_justification"] || ""
    end
  end

  @doc """
  Returns the list of planned tools before execution.

  ## Example

      iex> get_planned_tools(analysis)
      [%{"tool" => "opinion_polarization", "topic" => "fiscalite"}]
  """
  def get_planned_tools(nil), do: []

  def get_planned_tools(analysis) do
    case get_methodology_data(analysis) do
      nil -> []
      methodology -> methodology["planned_tools"] || []
    end
  end

  @doc """
  Returns the tool results from the analysis.

  Handles both old structure (tools as array) and new structure (tools.methodology.results).

  ## Example

      iex> get_tool_results(analysis)
      [%{"topic" => "fiscalite", "type" => "opinion_polarization", "poles" => [...]}]
  """
  def get_tool_results(nil), do: []

  def get_tool_results(analysis) do
    tools = G.MetadataNodes.Analysis.get_tools(analysis)

    cond do
      # New structure: tools is a map with methodology.results
      is_map(tools) && is_map(tools["methodology"]) ->
        tools["methodology"]["results"] || []

      # Old structure: tools is an array
      is_list(tools) ->
        tools

      true ->
        []
    end
  end

  @doc """
  Checks if the analysis has methodology data (new format).

  ## Example

      iex> has_methodology?(analysis)
      true
  """
  def has_methodology?(analysis) do
    get_methodology_data(analysis) != nil
  end

  # ============================================
  # Explanatory Texts
  # ============================================

  @doc """
  Returns HTML explanation of how embeddings work for vectorial classification.

  ## Example

      iex> embedding_explanation()
      "<div class=\\"prose\\">...</div>"
  """
  def embedding_explanation do
    """
    <p class="text-sm opacity-80">
      #{gettext("Les poles d'opinion sont transformes en vecteurs (embeddings). La similarite cosinus avec les temoignages deja vectorises permet de classer chacun dans le pole le plus proche.")}
    </p>
    """
  end

  @doc """
  Returns HTML explanation for a specific tool type.

  ## Example

      iex> tool_to_methodology("opinion_polarization")
      "<div class=\\"prose\\">...</div>"
  """
  def tool_to_methodology("opinion_polarization") do
    gettext("Polarisation d'opinions : identifie les differents poles de position sur un sujet.")
  end

  def tool_to_methodology("opinion_distribution") do
    gettext("Distribution pour/contre : classifie les temoignages en trois categories (pour, contre, neutre).")
  end

  def tool_to_methodology(_), do: ""

  # ============================================
  # Pipeline Step Component
  # ============================================

  @doc """
  Renders a pipeline step with consistent styling.

  ## Example

      <.pipeline_step number={1} title="Identification des themes" icon="hero-magnifying-glass">
        <p>Content here</p>
      </.pipeline_step>
  """
  attr :number, :integer, required: true
  attr :title, :string, required: true
  attr :icon, :string, default: "hero-check-circle"
  slot :inner_block, required: true

  def pipeline_step(assigns) do
    ~H"""
    <div class="mb-6">
      <div class="flex items-center gap-3 mb-3">
        <div class="badge badge-primary badge-lg gap-1">
          <.icon name={@icon} class="w-4 h-4" />
          {gettext("Etape")} {@number}
        </div>
        <h3 class="text-lg font-semibold m-0">{@title}</h3>
      </div>
      <div class="pl-4 border-l-2 border-primary/30">
        {render_slot(@inner_block)}
      </div>
    </div>
    """
  end

  # ============================================
  # Histogram Helper
  # ============================================

  @doc """
  Formats tool results for histogram visualization.

  ## Example

      iex> format_histogram_data(%{"poles" => [%{"label" => "pour", "count" => 10}]})
      [%{label: "pour", count: 10}]
  """
  def format_histogram_data(tool) do
    poles = tool["poles"] || tool["opinions"] || []

    Enum.map(poles, fn pole ->
      %{label: pole["label"], count: pole["count"]}
    end)
  end
end
