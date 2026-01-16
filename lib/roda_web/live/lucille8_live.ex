defmodule RodaWeb.Lucille8Live do
  @moduledoc """
  Lucille v8 - Adds clickable tool references to Lucille7.

  ## Architecture

  Same as Lucille7 (cache-based pattern) plus:
  - ContentParser transforms `[text](#tool:X:pole:Y)` links into clickable spans
  - Clicking on a stat in the report filters the data grid

  ## Key Features

  - All features from Lucille7
  - Clickable tool references in analysis reports
  - Tool refs parsed via ContentParser.parse_tool_refs/1
  - Clicking triggers existing apply_analysis_filter event

  ## Technical Debt

  (none)
  """
  use RodaWeb, :live_view

  alias Roda.{Repo, QuotesCache}
  alias Roda.Analysis.ContentParser
  alias Roda.Graph, as: G
  alias Roda.Graph.{Node, MetadataNodes, MetadataEdges}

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
        socket
        |> assign(base_assigns(scope, socket.id))
        |> assign(:session_id, session_id)
        |> load_session()
      else
        push_navigate(socket,
          to: "/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille8"
        )
      end

    {:ok, socket}
  end

  @impl true
  def mount(_params, _session, socket) do
    %{current_scope: scope} = socket.assigns

    socket =
      socket
      |> assign(base_assigns(scope, socket.id))
      |> assign(:session_id, nil)
      |> load_session()

    {:ok, socket}
  end

  # ============================================
  # Handle Params (URL query params)
  # ============================================

  @impl true
  def handle_params(params, _uri, socket) do
    # Only load data when connected (skip on initial static render)
    socket =
      if connected?(socket) do
        apply_params(socket, params)
      else
        socket
      end

    {:noreply, socket}
  end

  defp apply_params(socket, %{"analysis_id" => analysis_id}) do
    analysis = Enum.find(socket.assigns.analysis, &(&1.id == analysis_id))
    socket |> load_and_cache_quotes(analysis)
  end

  defp apply_params(socket, _params) do
    socket |> load_and_cache_quotes(nil)
  end

  defp load_and_cache_quotes(socket, analysis) do
    %{current_scope: scope, cache_key: cache_key} = socket.assigns

    # Load quotes based on context (analysis IDs or all)
    quotes = load_quotes_for_context(scope, analysis)

    # Store in cache
    case cache_key do
      {:temp, socket_id} -> QuotesCache.store_temp(socket_id, quotes)
      {:analysis, analysis_id} -> QuotesCache.store_analysis(analysis_id, quotes)
    end

    # Prepare data for assigns
    all_ids = Enum.map(quotes, & &1.id)
    rows = format_quotes_for_grid(quotes)

    # Determine tab based on analysis presence
    active_tab = if analysis, do: :rapport, else: :data_map

    socket
    |> assign(:selected_analysis, analysis)
    |> assign(:active_tab, active_tab)
    |> assign(:all_ids, all_ids)
    |> assign(:visible_ids, all_ids)
    |> assign(:visible_count, length(all_ids))
    |> assign(:total, length(all_ids))
    |> assign(:filtered_count, length(all_ids))
    |> assign(:rows, rows)
    |> push_event("update-grid", %{rows: rows})
    |> push_event("map-data", %{entries: rows})
  end

  # ============================================
  # Base assigns (cache-based pattern from L6)
  # ============================================

  defp base_assigns(scope, socket_id) do
    %{
      # Cache key - starts as temp, promoted to analysis when created
      cache_key: {:temp, socket_id},

      # IDs from cache (NOT the data itself - cache-based pattern)
      all_ids: [],
      visible_ids: [],
      visible_count: 0,

      # Grid columns
      cols: column_defs(),

      # Legacy rows for template (will be updated via push_event)
      rows: [],

      # Filters
      geo_filter: nil,
      analysis_filter: nil,

      # Map state
      map_view: "department",

      # UI state (from L5)
      active_tab: :data_map,
      drawer_open: false,
      active_module: :grid,

      # Modal state (from L5)
      selected_module: nil,
      selected_template: nil,
      template_prompt: "",
      prompt_title: "",
      prompt_form: to_form(%{prompt: ""}),

      # Streaming state (from L5)
      messages: [],
      streaming_content: "",
      is_streaming: false,
      step: nil,
      step_data: %{},
      progress_messages: [],

      # Analysis state (from L5)
      pending_analysis: nil,
      selected_analysis: nil,
      analysis: [],

      # Sessions & themes (from L5)
      sessions: list_sessions(scope),
      themes: [],
      orga_themes: [],

      # Counts for template (total = all, filtered_count = visible)
      total: 0,
      filtered_count: 0,
      filtered_ids: []
    }
  end

  # ============================================
  # Data loading
  # ============================================

  @doc """
  Loads quotes based on context: from analysis IDs or all project quotes.

  ## Examples

      iex> load_quotes_for_context(scope, nil)
      [%{id: "...", quote: "...", city: "...", department: "...", region: "..."}]

      iex> load_quotes_for_context(scope, %{metadata: %{"ids" => ["id1", "id2"]}})
      [%{id: "id1", ...}, %{id: "id2", ...}]
  """
  defp load_quotes_for_context(scope, nil), do: load_quotes_from_db(scope)

  defp load_quotes_for_context(scope, analysis) do
    import Ecto.Query

    project_id = scope.project.id
    ids = G.MetadataNodes.Analysis.get_ids(analysis)

    Node
    |> where([q], q.type == ^MetadataNodes.Quote.type() and q.id in ^ids)
    |> join(:inner, [q], eq in G.Edge,
      on: q.id == eq.source_id and eq.type == ^MetadataEdges.ExtractedFrom.type()
    )
    |> join(:inner, [_, eq], s in Node,
      on: s.id == eq.target_id and s.type == ^MetadataNodes.Source.type()
    )
    |> select([q, _, s], %{
      id: q.id,
      quote: fragment("? ->> 'quote'", q.metadata),
      city: fragment("? -> 'payload' -> 'rapport' ->> 'lieu'", s.metadata),
      department: fragment("? -> 'payload' -> 'rapport' ->> 'departement'", s.metadata),
      region: fragment("? -> 'payload' -> 'rapport' ->> 'region'", s.metadata)
    })
    |> Repo.all()
  end

  defp load_session(socket) do
    %{current_scope: scope} = ass = socket.assigns

    orga_themes = G.Sources.list_node_by_org(scope, G.MetadataNodes.SessionTheme)
    themes = G.Sources.list_session_themes(ass.session_id)
    analyses = load_analyses_for_session(ass.session_id)

    assign(socket, themes: themes, orga_themes: orga_themes, analysis: analyses)
  end

  defp load_quotes_from_db(scope) do
    import Ecto.Query

    project_id = scope.project.id

    # Traverse: Quote -> ExtractedFrom -> Source -> GroupHasSource -> Group (project)
    Node
    |> where([q], q.type == ^MetadataNodes.Quote.type())
    |> join(:inner, [q], eq in G.Edge,
      on: q.id == eq.source_id and eq.type == ^MetadataEdges.ExtractedFrom.type()
    )
    |> join(:inner, [_, eq], s in Node,
      on: s.id == eq.target_id and s.type == ^MetadataNodes.Source.type()
    )
    |> select([q, _, s], %{
      id: q.id,
      quote: fragment("? ->> 'quote'", q.metadata),
      city: fragment("? -> 'payload' -> 'rapport' ->> 'lieu'", s.metadata),
      department: fragment("? -> 'payload' -> 'rapport' ->> 'departement'", s.metadata),
      region: fragment("? -> 'payload' -> 'rapport' ->> 'region'", s.metadata)
    })
    |> limit(5000)
    |> Repo.all()
  end

  defp search_by_themes(themes, project_id) do
    embeddings =
      Enum.flat_map(themes, fn theme ->
        [theme.metadata["embedding"]] ++ (theme.metadata["subtheme_embedding"] || [])
      end)

    ids =
      embeddings
      |> Enum.flat_map(fn embedding ->
        {:ok, %{body: %{"result" => result}}} =
          Qdrant.search_points(project_id, %{vector: embedding, limit: 10000})

        result
      end)
      |> Enum.filter(&(&1["score"] > 0.45))
      |> Enum.map(& &1["id"])
      |> Enum.uniq()

    G.Themes.get_quote_by_ids(ids)
  end

  # ============================================
  # Format quotes for grid (CRITICAL: String keys for AG-Grid)
  # ============================================

  defp format_quotes_for_grid(quotes) do
    Enum.map(quotes, fn q ->
      %{
        "id" => q.id,
        "quote" => q.quote || "",
        "city" => q.city || "",
        "department" => q.department || "",
        "region" => q.region || ""
      }
    end)
  end

  defp column_defs do
    [
      %{field: "quote", headerName: "Citation", flex: 3, filter: true},
      %{field: "city", headerName: "Ville", flex: 1, filter: true},
      %{field: "department", headerName: "Département", flex: 1, filter: true},
      %{field: "region", headerName: "Région", flex: 1, filter: true}
    ]
  end

  # ============================================
  # Session helpers
  # ============================================

  defp list_sessions(scope) do
    G.Sources.list_node_by_org(scope, G.MetadataNodes.Session)
  end

  defp load_analyses_for_session(nil), do: []

  defp load_analyses_for_session(session_id) do
    import Ecto.Query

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
  # Events: View mode & Drawer
  # ============================================

  @impl true
  def handle_event("change_tab", %{"tab" => tab}, socket) do
    active_tab = String.to_existing_atom(tab)
    {:noreply, assign(socket, :active_tab, active_tab)}
  end

  @impl true
  def handle_event("toggle_drawer", _params, socket) do
    {:noreply, assign(socket, :drawer_open, !socket.assigns.drawer_open)}
  end

  @impl true
  def handle_event("close_drawer", _params, socket) do
    {:noreply, assign(socket, :drawer_open, false)}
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
  def handle_event("switch_module", %{"module" => module}, socket) do
    active_module = String.to_existing_atom(module)
    {:noreply, assign(socket, :active_module, active_module)}
  end

  # ============================================
  # Events: Module & Template selection
  # ============================================

  @impl true
  def handle_event("open_module", %{"module" => module}, socket) do
    socket =
      socket
      |> assign(:selected_module, module)
      |> push_event("open:modal", %{id: "templates-modal"})

    {:noreply, socket}
  end

  @impl true
  def handle_event("select_template", %{"template" => template, "module" => _module}, socket) do
    ass = socket.assigns
    template_key = String.to_existing_atom(template)

    %{title: title, default_prompt: default_prompt} =
      RodaWeb.Lucille.Module.template_prompt(ass.selected_module)[template_key]

    socket =
      socket
      |> assign(
        prompt_title: title,
        prompt_form: to_form(%{"prompt" => default_prompt, "prompt_title" => title})
      )
      |> push_event("close:modal", %{id: "templates-modal"})
      |> push_event("open:modal", %{id: "customize-modal"})

    {:noreply, socket}
  end

  @impl true
  def handle_event("back_to_templates", _params, socket) do
    socket =
      socket
      |> assign(:selected_template, nil)
      |> assign(:template_prompt, "")
      |> push_event("close:modal", %{id: "customize-modal"})
      |> push_event("open:modal", %{id: "templates-modal"})

    {:noreply, socket}
  end

  @impl true
  def handle_event("close_modal", _params, socket) do
    socket =
      socket
      |> assign(:selected_module, nil)
      |> assign(:selected_template, nil)
      |> assign(:template_prompt, "")

    {:noreply, socket}
  end

  # ============================================
  # Events: Theme management (cache-based pattern)
  # ============================================

  @impl true
  def handle_event("theme:add", %{"prompt" => theme}, socket) do
    theme = String.trim(theme)

    if theme == "" do
      {:noreply, socket}
    else
      %{current_scope: scope, cache_key: cache_key, all_ids: all_ids} = socket.assigns

      # 1. Ensure session exists
      session_id = ensure_session(socket)
      session_node = Repo.get(G.Node, session_id)

      # 2. Get or create theme node with embeddings
      theme_node = get_or_create_theme_node(socket, session_node, theme)

      # 3. Qdrant search with embeddings
      embeddings =
        [theme_node.metadata["embedding"]] ++ (theme_node.metadata["subtheme_embedding"] || [])

      qdrant_ids =
        embeddings
        |> Enum.flat_map(fn embedding ->
          {:ok, %{body: %{"result" => result}}} =
            Qdrant.search_points(scope.project.id, %{vector: embedding, limit: 10000})

          result
        end)
        |> Enum.filter(&(&1["score"] > 0.45))
        |> Enum.map(& &1["id"])
        |> Enum.uniq()

      # 4. Intersect with all_ids from cache (cache-based pattern!)
      all_ids_set = MapSet.new(all_ids)
      filtered_ids = Enum.filter(qdrant_ids, &MapSet.member?(all_ids_set, &1))

      # 5. Get rows from cache and push to grid
      rows = QuotesCache.get_rows(cache_key, filtered_ids)

      socket =
        socket
        |> assign(:session_id, session_id)
        |> assign(:themes, [theme_node | socket.assigns.themes])
        |> assign(:visible_ids, filtered_ids)
        |> assign(:visible_count, length(filtered_ids))
        |> assign(:filtered_count, length(filtered_ids))
        |> assign(:rows, format_quotes_for_grid_from_cache(rows))
        |> push_event("reset-form", %{})
        |> push_event("close:modal", %{id: "theme-modal"})
        |> push_event("update-grid", %{rows: format_quotes_for_grid_from_cache(rows)})
        |> push_event("map-data", %{entries: format_quotes_for_grid_from_cache(rows)})

      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("theme:remove", %{"id" => id}, socket) do
    %{session_id: session_id, themes: themes} = socket.assigns

    case G.Sources.get_one_edge_by_ids(session_id, id) do
      nil ->
        {:noreply, socket}

      edge ->
        Repo.delete(edge)
        updated_themes = Enum.filter(themes, &(&1.id != id))

        # Reload quotes with current filters (cache-based pattern)
        socket =
          socket
          |> assign(:themes, updated_themes)
          |> reload_quotes_with_current_filters()

        {:noreply, socket}
    end
  end

  # ============================================
  # Events: Autocomplete
  # ============================================

  @impl true
  def handle_event("autocomplete:search", %{"query" => query}, socket) do
    suggestions = filter_suggestions(String.trim(query), socket.assigns.orga_themes)

    socket =
      socket
      |> push_event("autocomplete:suggestions", %{suggestions: suggestions})

    {:noreply, socket}
  end

  @impl true
  def handle_event("autocomplete:selected", %{"value" => value}, socket) do
    Logger.debug("Autocomplete selected: #{value}")
    {:noreply, socket}
  end

  # ============================================
  # Theme helpers (cache-based pattern from L6)
  # ============================================

  defp ensure_session(socket) do
    %{current_scope: scope} = socket.assigns

    case socket.assigns.session_id do
      nil ->
        group_node = Repo.get(G.Node, scope.project.id)

        {:ok, %{session: session}} =
          G.Transaction.add_session(%{}, group_node, scope.organization.id)

        session.id

      id ->
        id
    end
  end

  defp get_or_create_theme_node(socket, session_node, theme) do
    %{current_scope: scope, orga_themes: orga_themes} = socket.assigns

    # Check if theme already exists in organization
    existing_theme = Enum.find(orga_themes, &(&1.metadata["theme"] == theme))

    if existing_theme do
      # Link existing theme to session
      existing_node = Repo.get(Node, existing_theme.id)
      G.Transaction.add_session_theme(existing_node, session_node, scope)
      existing_node
    else
      # Create new theme with embeddings
      add_theme_filter(socket, session_node, theme)
    end
  end

  defp add_theme_filter(socket, session_node, theme) do
    %{current_scope: scope} = socket.assigns

    provider_embedding =
      Roda.Providers.get_provider_by_organization(scope.organization, "embedding")

    provider_chat = Roda.Providers.get_provider_by_organization(scope.organization)

    {prompt, schema} = Roda.Prompt.query_reformulation_for_embeddings(theme)

    {:ok, %{object: reformulation_to_embed}} =
      Roda.LLM.generate_object(provider_chat, prompt, schema)

    themes_to_embedding = [theme] ++ reformulation_to_embed["reformulations"]

    {:ok, reformulation_embeddings} =
      Roda.LLM.embeddings(provider_embedding, themes_to_embedding)

    reformulation_embeddings = Enum.map(reformulation_embeddings, & &1["embedding"])
    theme_embedding = hd(reformulation_embeddings)
    subthemes = reformulation_to_embed["reformulations"]
    subtheme_embedding = Enum.drop(reformulation_embeddings, 1)

    {:ok, %{theme: created_theme}} =
      G.Transaction.add_session_theme(
        %{
          theme: theme,
          subtheme: subthemes,
          embedding: theme_embedding,
          subtheme_embedding: subtheme_embedding
        },
        session_node,
        scope
      )

    Repo.get(G.Node, created_theme.id)
  end

  defp reload_quotes_with_current_filters(socket) do
    %{current_scope: scope, cache_key: cache_key, all_ids: all_ids, themes: themes} =
      socket.assigns

    if themes == [] do
      # No theme filter, show all quotes
      rows = QuotesCache.get_rows(cache_key, all_ids)
      formatted_rows = format_quotes_for_grid_from_cache(rows)

      socket
      |> assign(:visible_ids, all_ids)
      |> assign(:visible_count, length(all_ids))
      |> assign(:filtered_count, length(all_ids))
      |> assign(:rows, formatted_rows)
      |> push_event("update-grid", %{rows: formatted_rows})
      |> push_event("map-data", %{entries: formatted_rows})
    else
      # Apply theme filters
      embeddings =
        themes
        |> Enum.flat_map(fn t ->
          [t.metadata["embedding"]] ++ (t.metadata["subtheme_embedding"] || [])
        end)

      qdrant_ids =
        embeddings
        |> Enum.flat_map(fn embedding ->
          {:ok, %{body: %{"result" => result}}} =
            Qdrant.search_points(scope.project.id, %{vector: embedding, limit: 10000})

          result
        end)
        |> Enum.filter(&(&1["score"] > 0.45))
        |> Enum.map(& &1["id"])
        |> Enum.uniq()

      all_ids_set = MapSet.new(all_ids)
      filtered_ids = Enum.filter(qdrant_ids, &MapSet.member?(all_ids_set, &1))
      rows = QuotesCache.get_rows(cache_key, filtered_ids)
      formatted_rows = format_quotes_for_grid_from_cache(rows)

      socket
      |> assign(:visible_ids, filtered_ids)
      |> assign(:visible_count, length(filtered_ids))
      |> assign(:filtered_count, length(filtered_ids))
      |> assign(:rows, formatted_rows)
      |> push_event("update-grid", %{rows: formatted_rows})
      |> push_event("map-data", %{entries: formatted_rows})
    end
  end

  defp filter_suggestions("", _), do: []

  defp filter_suggestions(query, themes) do
    themes
    |> Enum.map(fn t ->
      theme = t.metadata["theme"]
      score = String.jaro_distance(query, theme)
      {theme, score}
    end)
    |> Enum.filter(fn {_theme, score} -> score > 0.4 end)
    |> Enum.sort_by(fn {_theme, score} -> score end, :desc)
    |> Enum.take(5)
    |> Enum.map(fn {theme, _score} -> theme end)
  end

  # Format rows from cache (atom keys) to grid format (string keys)
  defp format_quotes_for_grid_from_cache(rows) do
    Enum.map(rows, fn row ->
      %{
        "id" => row.id,
        "quote" => row.quote || "",
        "city" => row.city || "",
        "department" => row.department || "",
        "region" => row.region || ""
      }
    end)
  end

  # ============================================
  # Events: Grid & Map
  # ============================================

  @impl true
  def handle_event("map:select", %{"name" => name, "type" => type}, socket) do
    current = socket.assigns.geo_filter
    field = if type == "region", do: "region", else: "department"

    # Toggle: remove if same, replace otherwise
    {geo_filter, socket} =
      if current && current.name == name && current.type == type do
        {nil, push_event(socket, "grid:clear-filter", %{field: field})}
      else
        {%{name: name, type: type},
         push_event(socket, "grid:set-filter", %{field: field, value: name})}
      end

    {:noreply, assign(socket, :geo_filter, geo_filter)}
  end

  @impl true
  def handle_event("geo_filter:remove", _params, socket) do
    case socket.assigns.geo_filter do
      nil ->
        {:noreply, socket}

      %{type: type} ->
        field = if type == "region", do: "region", else: "department"

        socket =
          socket
          |> assign(:geo_filter, nil)
          |> push_event("grid:clear-filter", %{field: field})

        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("request_filtered_ids", _params, socket) do
    {:noreply, push_event(socket, "get_filtered_ids", %{})}
  end

  @impl true
  def handle_event("filtered_ids", %{"ids" => ids, "count" => count}, socket) do
    # Refresh TTL on cache access (cache-based pattern)
    case socket.assigns.cache_key do
      {:temp, socket_id} -> QuotesCache.touch_temp(socket_id)
      _ -> :ok
    end

    socket =
      socket
      |> assign(:filtered_ids, ids)
      |> assign(:visible_ids, ids)
      |> assign(:filtered_count, count)
      |> assign(:visible_count, count)

    {:noreply, socket}
  end

  # ============================================
  # Events: Analysis filters
  # ============================================

  @impl true
  def handle_event("apply_analysis_filter", params, socket) do
    %{
      "tool_index" => tool_index,
      "pole_index" => pole_index
    } = params

    ass = socket.assigns
    tool_index = String.to_integer(tool_index)
    pole_index = String.to_integer(pole_index)

    tools = get_tool_results(ass.selected_analysis)
    tool = Enum.at(tools, tool_index)
    pole = Enum.at(tool["poles"] || tool["opinions"] || [], pole_index)

    if pole do
      ids = pole["ids"] || []
      ids_set = MapSet.new(ids)

      # Get rows from cache (cache-based pattern)
      %{cache_key: cache_key} = ass
      all_cached_rows = QuotesCache.get_rows(cache_key, ass.all_ids)
      filtered_rows = Enum.filter(all_cached_rows, fn row -> MapSet.member?(ids_set, row.id) end)
      formatted_rows = format_quotes_for_grid_from_cache(filtered_rows)

      analysis_filter = %{
        analysis_id: ass.selected_analysis.id,
        analysis_title: ass.selected_analysis.metadata["title"],
        tool_index: tool_index,
        topic: tool["topic"],
        pole_label: pole["label"],
        count: length(filtered_rows),
        ids: ids
      }

      socket =
        socket
        |> assign(:analysis_filter, analysis_filter)
        |> assign(:active_tab, :data_map)
        |> assign(:filtered_count, length(filtered_rows))
        |> assign(:visible_count, length(filtered_rows))
        |> assign(:rows, formatted_rows)
        |> push_event("update-grid", %{rows: formatted_rows})
        |> push_event("map-data", %{entries: formatted_rows})

      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("apply_explore_filter", params, socket) do
    %{
      "tool_index" => tool_index,
      "pole_index" => pole_index
    } = params

    ass = socket.assigns
    tool_index = String.to_integer(tool_index)
    pole_index = String.to_integer(pole_index)

    explore = get_explore_data(ass.selected_analysis)
    tools = (explore && explore["results"]) || []
    tool = Enum.at(tools, tool_index)
    pole = Enum.at(tool["poles"] || tool["opinions"] || [], pole_index)

    if pole do
      ids = pole["ids"] || []
      ids_set = MapSet.new(ids)

      # Get rows from cache (cache-based pattern)
      %{cache_key: cache_key} = ass
      all_cached_rows = QuotesCache.get_rows(cache_key, ass.all_ids)
      filtered_rows = Enum.filter(all_cached_rows, fn row -> MapSet.member?(ids_set, row.id) end)
      formatted_rows = format_quotes_for_grid_from_cache(filtered_rows)

      analysis_filter = %{
        analysis_id: ass.selected_analysis.id,
        analysis_title: ass.selected_analysis.metadata["title"],
        tool_index: tool_index,
        topic: tool["topic"],
        pole_label: pole["label"],
        count: length(filtered_rows),
        ids: ids,
        source: :explore
      }

      socket =
        socket
        |> assign(:analysis_filter, analysis_filter)
        |> assign(:active_tab, :data_map)
        |> assign(:filtered_count, length(filtered_rows))
        |> assign(:visible_count, length(filtered_rows))
        |> assign(:rows, formatted_rows)
        |> push_event("update-grid", %{rows: formatted_rows})
        |> push_event("map-data", %{entries: formatted_rows})

      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("remove_analysis_filter", _params, socket) do
    %{cache_key: cache_key, all_ids: all_ids} = socket.assigns

    # Get all rows from cache (cache-based pattern)
    rows = QuotesCache.get_rows(cache_key, all_ids)
    formatted_rows = format_quotes_for_grid_from_cache(rows)

    socket =
      socket
      |> assign(:analysis_filter, nil)
      |> assign(:filtered_count, length(rows))
      |> assign(:visible_count, length(rows))
      |> assign(:rows, formatted_rows)
      |> push_event("update-grid", %{rows: formatted_rows})
      |> push_event("map-data", %{entries: formatted_rows})

    {:noreply, socket}
  end

  @impl true
  def handle_event("goto_analysis_from_filter", _params, socket) do
    # Navigate back to the analysis rapport view
    {:noreply, assign(socket, :active_tab, :rapport)}
  end

  # ============================================
  # Events: Analysis generation (Orchestrator)
  # ============================================

  @impl true
  def handle_event("generate_analysis", %{"prompt" => prompt} = prompt_params, socket) do
    socket =
      if String.trim(prompt) == "" do
        put_flash(socket, :error, gettext("Please enter a prompt"))
      else
        ass = socket.assigns
        %{current_scope: scope, cache_key: cache_key, visible_ids: visible_ids} = ass

        # Get quotes from cache for the visible IDs (cache-based pattern)
        quotes = QuotesCache.get_rows(cache_key, visible_ids)

        user_message = %{
          role: "user",
          content: prompt,
          id: System.unique_integer([:positive])
        }

        socket =
          socket
          |> assign(messages: [user_message])
          |> assign(:streaming_content, "")
          |> assign(:progress_messages, [])
          |> assign(:is_streaming, true)
          |> assign(step: :turn1, active_module: :chat)
          |> assign(:selected_template, nil)
          |> assign(:template_prompt, "")
          |> assign(:pending_analysis, %{title: ass.prompt_title, type: ass.selected_module})
          |> assign(:active_tab, :rapport)
          |> push_event("close:modal", %{id: "customize-modal"})

        pid = self()

        Task.start(fn ->
          run_orchestrator_pipeline(
            pid,
            quotes,
            visible_ids,
            scope,
            prompt_params,
            ass.session_id
          )
        end)

        socket
      end

    {:noreply, socket}
  end

  # ============================================
  # Orchestrator Pipeline
  # ============================================

  defp run_orchestrator_pipeline(pid, quotes, ids, scope, prompt_params, session_id) do
    %{"prompt" => user_request} = prompt_params
    title = prompt_params["prompt_title"] || gettext("Analyse")

    # Get providers
    provider_chat = Roda.Providers.get_provider_by_organization(scope.organization)

    provider_embedding =
      Roda.Providers.get_provider_by_organization(scope.organization, "embedding")

    # Get or create session node
    group_node = Repo.get(G.Node, scope.project.id)

    session_node =
      case session_id do
        nil ->
          case G.Transaction.add_session(%{}, group_node, scope.organization.id) do
            {:ok, %{session: session}} -> Repo.get(G.Node, session.id)
            _ -> nil
          end

        id ->
          case Repo.get(G.Node, id) do
            %G.Node{type: "session"} = node ->
              node

            _ ->
              Logger.warning("Invalid session_id #{id}, creating new session")

              case G.Transaction.add_session(%{}, group_node, scope.organization.id) do
                {:ok, %{session: session}} -> Repo.get(G.Node, session.id)
                _ -> nil
              end
          end
      end

    # Build quotes format for orchestrator (list of maps with "quote" key)
    quotes_for_orchestrator = Enum.map(quotes, fn row -> %{"quote" => row.quote} end)

    # Run orchestrator with progress reporting
    case Roda.Analysis.Orchestrator.run_and_save_analysis(
           user_request,
           quotes_for_orchestrator,
           ids,
           scope.project.id,
           session_node,
           scope,
           provider: provider_chat,
           provider_embedding: provider_embedding,
           progress_pid: pid,
           title: title
         ) do
      {:ok, %{analysis: analysis_node}} ->
        send(pid, {:orchestrator_complete, analysis_node, session_node.id})

      {:error, reason} ->
        Logger.error("Orchestrator failed: #{inspect(reason)}")
        send(pid, {:orchestrator_error, reason})
    end
  end

  # ============================================
  # Handle info: Progress & Completion
  # ============================================

  @impl true
  def handle_info({:analysis_progress, :tool_start, %{message: message}}, socket) do
    progress_messages = socket.assigns.progress_messages ++ [message]

    socket =
      socket
      |> assign(:progress_messages, progress_messages)
      |> assign(:streaming_content, Enum.join(progress_messages, "\n\n---\n\n"))
      |> assign(:step, :tools)

    {:noreply, socket}
  end

  @impl true
  def handle_info({:analysis_progress, :tool_complete, %{message: message}}, socket) do
    # Replace last message with complete version
    progress_messages =
      case socket.assigns.progress_messages do
        [] -> [message]
        msgs -> List.replace_at(msgs, -1, message)
      end

    socket =
      socket
      |> assign(:progress_messages, progress_messages)
      |> assign(:streaming_content, Enum.join(progress_messages, "\n\n---\n\n"))

    {:noreply, socket}
  end

  @impl true
  def handle_info({:orchestrator_complete, analysis_node, session_id}, socket) do
    %{current_scope: scope, cache_key: cache_key} = socket.assigns

    # Promote cache from temp to analysis (cache-based pattern)
    case cache_key do
      {:temp, socket_id} ->
        QuotesCache.promote_to_analysis(socket_id, analysis_node.id)

      _ ->
        :ok
    end

    # Build final content from analysis
    content = analysis_node.metadata["content"]

    assistant_message = %{
      role: "assistant",
      content: content,
      id: System.unique_integer([:positive])
    }

    analyses = load_analyses_for_session(session_id)

    socket =
      socket
      |> assign(:messages, socket.assigns.messages ++ [assistant_message])
      |> assign(:streaming_content, content)
      |> assign(:is_streaming, false)
      |> assign(:step, nil)
      |> assign(:step_data, %{})
      |> assign(:progress_messages, [])
      |> assign(:pending_analysis, nil)
      |> assign(:analysis, analyses)
      |> assign(:selected_analysis, analysis_node)
      |> assign(:session_id, session_id)
      |> assign(:cache_key, {:analysis, analysis_node.id})
      |> push_navigate(
        to: "/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille8/#{session_id}"
      )

    {:noreply, socket}
  end

  @impl true
  def handle_info({:orchestrator_error, reason}, socket) do
    error_message =
      case reason do
        {:embedding_failed, _} ->
          gettext("Failed to generate embeddings. Please try again.")

        {:context_fit_failed, _} ->
          gettext("Too many quotes to analyze. Please filter your selection.")

        {:turn1_failed, _} ->
          gettext("Failed to identify themes. Please try again.")

        {:tools_failed, _} ->
          gettext("Failed to execute tools. Please try again.")

        {:turn2_failed, _} ->
          gettext("Failed to write analysis. Please try again.")

        _ ->
          gettext("An error occurred during analysis.")
      end

    socket =
      socket
      |> assign(:is_streaming, false)
      |> assign(:streaming_content, "")
      |> assign(:progress_messages, [])
      |> assign(:step, nil)
      |> assign(:step_data, %{})
      |> assign(:pending_analysis, nil)
      |> put_flash(:error, error_message)

    {:noreply, socket}
  end

  # Legacy handlers (keep for compatibility)
  @impl true
  def handle_info({:step, step}, socket) do
    {:noreply, assign(socket, :step, step)}
  end

  @impl true
  def handle_info({:step_data, key, value}, socket) do
    step_data = Map.put(socket.assigns.step_data, key, value)
    {:noreply, assign(socket, :step_data, step_data)}
  end

  # ============================================
  # Helper functions required by template
  # ============================================

  def step_label(:turn1), do: gettext("Detecting themes...")
  def step_label(:tools), do: gettext("Classifying opinions...")
  def step_label(:turn2), do: gettext("Writing analysis...")
  def step_label(:analyzing), do: gettext("Analyzing...")
  def step_label(_), do: ""

  @doc """
  Parses analysis content to make tool references clickable.

  Transforms markdown links `[text](#tool:X:pole:Y)` into clickable spans
  that trigger the apply_analysis_filter event when clicked.

  ## Example

      iex> parse_content_with_tool_refs("[83.3%](#tool:0:pole:0) are in favor")
      {:safe, "<span phx-click=...>83.3%</span> are in favor"}
  """
  def parse_content_with_tool_refs(nil), do: {:safe, ""}
  def parse_content_with_tool_refs(""), do: {:safe, ""}

  def parse_content_with_tool_refs(content) when is_binary(content) do
    parsed = ContentParser.parse_tool_refs(content)
    {:safe, parsed}
  end

  defp get_tool_results(nil), do: []

  defp get_tool_results(analysis) do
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

  defp get_explore_data(nil), do: nil

  defp get_explore_data(analysis) do
    get_in(analysis.metadata, ["payload", "tools", "explore"])
  end

  defp embedding_explanation do
    """
    <div class="prose">
      <h3>#{gettext("Comment fonctionne l'analyse ?")}</h3>
      <p>
        #{gettext("Les témoignages sont transformés en vecteurs mathématiques (embeddings) qui capturent leur sens sémantique. Cette représentation permet de mesurer la similarité entre les témoignages et les différentes positions identifiées.")}
      </p>
      <p>
        #{gettext("Pour chaque question d'analyse, nous calculons la proximité de chaque témoignage avec les différents pôles d'opinion, puis le classons dans le pôle le plus proche.")}
      </p>
    </div>
    """
  end

  @doc """
  Formats tool results for D3 histogram visualization.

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

  defp tool_to_methodology("opinion_polarization") do
    """
    <div class="prose">
      <h4>#{gettext("Méthode : Polarisation d'opinions")}</h4>
      <p>
        #{gettext("Cette analyse identifie les différents pôles de position sur un sujet. Contrairement à une classification binaire pour/contre, elle détecte les positions distinctes qui émergent des témoignages.")}
      </p>
      <p>
        #{gettext("Chaque témoignage est classé dans le pôle avec lequel il présente la plus forte similarité sémantique (au-dessus d'un seuil de pertinence de 0.45).")}
      </p>
    </div>
    """
  end

  defp tool_to_methodology("opinion_distribution") do
    """
    <div class="prose">
      <h4>#{gettext("Méthode : Distribution pour/contre")}</h4>
      <p>
        #{gettext("Cette analyse classifie les témoignages en trois catégories : pour, contre, et neutre, en fonction de leur similarité avec deux phrases de référence.")}
      </p>
      <p>
        #{gettext("Si la différence de similarité entre 'pour' et 'contre' est inférieure à 0.05, le témoignage est classé comme neutre. Les témoignages avec une similarité maximale inférieure à 0.3 sont considérés hors-sujet.")}
      </p>
    </div>
    """
  end

  defp tool_to_methodology(_), do: ""

  # ============================================
  # Render helpers
  # ============================================

  def module_modal(%{module: "discussion"} = assigns) do
    ~H"""
    <h2 class="text-xl font-bold">{gettext("Discussion")}</h2>
    """
  end

  def module_modal(assigns) do
    ~H"""
    <h2 class="text-xl font-bold">{gettext("Creer un rapport")}</h2>

    <div class="grid grid-cols-2 gap-4">
      <button
        :for={{key, template} <- @templates}
        phx-click="select_template"
        phx-value-module={@module}
        phx-value-template={key}
        class="card bg-base-200 hover:bg-base-300 cursor-pointer p-4 text-left transition-colors"
      >
        <div class="font-medium">{template.title}</div>
        <div class="text-sm opacity-70 mt-1">{template.description}</div>
      </button>
    </div>
    """
  end
end
