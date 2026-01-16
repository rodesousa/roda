defmodule RodaWeb.Lucille6Live do
  @moduledoc """
  Lucille v6 - Cache-based architecture for quote management.

  Key differences from Lucille5:
  - Quotes are stored in Cachex, not in assigns
  - LiveView only stores IDs and filter state
  - Single source of truth eliminates sync issues

  ## Architecture

  ```
  Cachex (:quotes_cache)
    └─ {:temp, socket_id} or {:analysis, analysis_id}
         └─ %{quotes: %{id => data}, all_ids: [...], loaded_at: DateTime}

  Lucille6Live assigns:
    └─ :cache_key → tuple pointing to cache entry
    └─ :visible_ids → IDs currently visible after filters
    └─ :filters → %{themes: [...], geo: %{...} | nil}
  ```

  ## Technical Debt

  (none - resolved in Phase 3)
  """
  use RodaWeb, :live_view

  alias Roda.{Repo, QuotesCache}
  alias Roda.Graph, as: G
  alias Roda.Graph.{Node, MetadataNodes, MetadataEdges, Transaction}
  alias Roda.Analysis.Orchestrator

  require Logger

  # ============================================
  # Mount
  # ============================================

  @impl true
  def mount(%{"session_id" => session_id}, _session, socket) do
    %{current_scope: scope} = socket.assigns

    session_node =
      Repo.get(Node, session_id)
      |> IO.inspect(label: " ")

    socket =
      if session_node && session_node.type == G.MetadataNodes.Session.type() do
        socket
        |> assign(base_assigns(scope, socket.id))
        |> assign(:session_id, session_id)
        |> load_session()
        |> load_quotes_to_cache()
      else
        push_navigate(socket,
          to: "/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille6"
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
      |> load_quotes_to_cache()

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
    analysis = Enum.find(socket.assigns.analysis, &(&1.id == analysis_id))

    if analysis do
      socket
      |> assign(:selected_analysis, analysis)
      |> assign(:active_tab, :rapport)
    else
      socket
      |> assign(:selected_analysis, nil)
      |> assign(:active_tab, :data_map)
    end
  end

  defp apply_params(socket, _params) do
    socket
    |> assign(:selected_analysis, nil)
    |> assign(:active_tab, :data_map)
  end

  # ============================================
  # Base assigns
  # ============================================

  defp base_assigns(scope, socket_id) do
    %{
      # Cache key - starts as temp, promoted to analysis when created
      cache_key: {:temp, socket_id},

      # IDs from cache (not the data itself!)
      all_ids: [],
      visible_ids: [],
      visible_count: 0,

      # Filters
      filters: %{
        themes: [],
        geo: nil
      },

      # Map state
      map_view: "department",

      # UI state
      active_tab: :data_map,
      drawer_open: false,
      active_module: :grid,

      # Modal state
      selected_module: nil,
      selected_template: nil,
      template_prompt: "",

      # Prompt state
      prompt_title: "",
      prompt_form: to_form(%{prompt: ""}),

      # Streaming state
      messages: [],
      streaming_content: "",
      is_streaming: false,

      # Pipeline state
      step: nil,
      step_data: %{},
      progress_messages: [],

      # Analysis state
      pending_analysis: nil,
      selected_analysis: nil,
      analysis: [],
      analysis_filter: nil,

      # Geo filter
      geo_filter: nil,

      # Sessions
      sessions: list_sessions(scope)
    }
  end

  # ============================================
  # Data loading
  # ============================================

  defp load_session(socket) do
    %{current_scope: scope} = ass = socket.assigns

    orga_themes = G.Sources.list_node_by_org(scope, G.MetadataNodes.SessionTheme)
    themes = G.Sources.list_session_themes(ass.session_id)
    analyses = load_analyses_for_session(ass.session_id)

    assign(socket, themes: themes, orga_themes: orga_themes, analysis: analyses)
  end

  defp load_quotes_to_cache(socket) do
    %{current_scope: scope, cache_key: cache_key} = socket.assigns

    quotes = load_quotes_from_db(scope)

    # Store in cache
    case cache_key do
      {:temp, socket_id} ->
        QuotesCache.store_temp(socket_id, quotes)

      {:analysis, analysis_id} ->
        QuotesCache.store_analysis(analysis_id, quotes)
    end

    # Get IDs for assigns
    all_ids = Enum.map(quotes, & &1.id)

    socket
    |> assign(:all_ids, all_ids)
    |> assign(:visible_ids, all_ids)
    |> assign(:visible_count, length(all_ids))
    |> push_rows_to_grid(quotes)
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
    |> join(:inner, [_, _, s], es in G.Edge,
      on: s.id == es.target_id and es.type == ^MetadataEdges.GroupHasSource.type()
    )
    |> join(:inner, [_, _, _, es], g in Node,
      on: g.id == es.source_id and g.type == ^MetadataNodes.Group.type() and g.id == ^project_id
    )
    |> select([q, _, s, _, _], %{
      id: q.id,
      quote: fragment("? ->> 'quote'", q.metadata),
      city: fragment("? -> 'payload' -> 'rapport' ->> 'lieu'", s.metadata),
      department: fragment("? -> 'payload' -> 'rapport' ->> 'departement'", s.metadata),
      region: fragment("? -> 'payload' -> 'rapport' ->> 'region'", s.metadata),
      source: fragment("? ->> 'name'", s.metadata)
    })
    |> limit(5000)
    |> Repo.all()
  end

  # Returns the visible rows from cache based on visible_ids.
  # Currently unused but may be needed for future features
  defp _get_visible_rows(socket) do
    %{cache_key: cache_key, visible_ids: visible_ids} = socket.assigns
    QuotesCache.get_rows(cache_key, visible_ids)
  end

  # ============================================
  # Push data to grid
  # ============================================

  defp push_rows_to_grid(socket, rows) do
    socket
    |> push_event("update-grid", %{rows: rows})
    |> push_event("map-data", %{entries: rows})
  end

  defp column_defs do
    [
      %{field: "id", hide: true},
      %{field: "quote", headerName: "Citation", flex: 3, filter: "agTextColumnFilter"},
      %{field: "city", headerName: "Ville", flex: 1, filter: "agTextColumnFilter"},
      %{field: "department", headerName: "Département", flex: 1, filter: "agTextColumnFilter"},
      %{field: "region", headerName: "Région", flex: 1, filter: "agTextColumnFilter"},
      %{field: "source", headerName: "Source", flex: 1, filter: "agTextColumnFilter"}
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
    |> where([n], fragment("?->>'session_id' = ?", n.metadata, ^session_id))
    |> order_by([n], desc: n.inserted_at)
    |> Repo.all()
  end

  # ============================================
  # Handle events - Grid filtered IDs
  # ============================================

  @impl true
  def handle_event("filtered_ids", %{"ids" => ids, "count" => count}, socket) do
    # Refresh TTL on cache access
    case socket.assigns.cache_key do
      {:temp, socket_id} -> QuotesCache.touch_temp(socket_id)
      _ -> :ok
    end

    socket =
      socket
      |> assign(:visible_ids, ids)
      |> assign(:visible_count, count)

    {:noreply, socket}
  end

  # Tab selection
  def handle_event("tab:select", %{"tab" => tab}, socket) do
    {:noreply, assign(socket, :active_tab, String.to_existing_atom(tab))}
  end

  # ============================================
  # Handle events - Geographic filter (map:select)
  # ============================================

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

  # ============================================
  # Handle events - Theme filter (theme:add)
  # ============================================

  def handle_event("theme:add", %{"prompt" => theme}, socket) do
    theme = String.trim(theme)

    if theme == "" do
      {:noreply, socket}
    else
      %{current_scope: scope, cache_key: cache_key, all_ids: all_ids} = socket.assigns

      # 1. Ensure session exists
      session_id = ensure_session(socket)
      session_node = Repo.get(Node, session_id)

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

      # 4. Intersect with all_ids from cache (important for Lucille6!)
      all_ids_set = MapSet.new(all_ids)
      filtered_ids = Enum.filter(qdrant_ids, &MapSet.member?(all_ids_set, &1))

      # 5. Get rows from cache and push to grid
      rows = QuotesCache.get_rows(cache_key, filtered_ids)

      # Update filters with theme
      current_themes = socket.assigns.filters.themes
      new_filters = %{socket.assigns.filters | themes: [theme_node | current_themes]}

      socket =
        socket
        |> assign(:session_id, session_id)
        |> assign(:themes, [theme_node | socket.assigns.themes])
        |> assign(:filters, new_filters)
        |> assign(:visible_ids, filtered_ids)
        |> assign(:visible_count, length(filtered_ids))
        |> push_event("reset-form", %{})
        |> push_event("close:modal", %{id: "theme-modal"})
        |> push_event("update-grid", %{rows: rows})
        |> push_event("map-data", %{entries: rows})

      {:noreply, socket}
    end
  end

  def handle_event("theme:remove", %{"id" => id}, socket) do
    %{session_id: session_id, themes: themes} = socket.assigns

    case G.Sources.get_one_edge_by_ids(session_id, id) do
      nil ->
        {:noreply, socket}

      edge ->
        Repo.delete(edge)
        updated_themes = Enum.filter(themes, &(&1.id != id))

        # Reload quotes without this theme filter
        socket =
          socket
          |> assign(:themes, updated_themes)
          |> reload_quotes_with_current_filters()

        {:noreply, socket}
    end
  end

  defp ensure_session(socket) do
    %{current_scope: scope} = socket.assigns

    case socket.assigns.session_id do
      nil ->
        group_node = Repo.get(Node, scope.project.id)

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

    Repo.get(Node, created_theme.id)
  end

  defp reload_quotes_with_current_filters(socket) do
    %{current_scope: scope, cache_key: cache_key, all_ids: all_ids, themes: themes} =
      socket.assigns

    if themes == [] do
      # No theme filter, show all quotes
      rows = QuotesCache.get_rows(cache_key, all_ids)

      socket
      |> assign(:visible_ids, all_ids)
      |> assign(:visible_count, length(all_ids))
      |> assign(:filters, %{socket.assigns.filters | themes: []})
      |> push_event("update-grid", %{rows: rows})
      |> push_event("map-data", %{entries: rows})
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

      socket
      |> assign(:visible_ids, filtered_ids)
      |> assign(:visible_count, length(filtered_ids))
      |> assign(:filters, %{socket.assigns.filters | themes: themes})
      |> push_event("update-grid", %{rows: rows})
      |> push_event("map-data", %{entries: rows})
    end
  end

  # ============================================
  # Handle events - Analysis generation
  # ============================================

  def handle_event("generate_analysis", %{"prompt" => prompt} = prompt_params, socket) do
    socket =
      if String.trim(prompt) == "" do
        put_flash(socket, :error, gettext("Veuillez entrer une instruction pour l'analyse"))
      else
        ass = socket.assigns
        %{current_scope: scope, cache_key: cache_key, visible_ids: visible_ids} = ass

        # Get quotes from cache for the visible IDs
        quotes = QuotesCache.get_rows(cache_key, visible_ids)

        socket =
          socket
          |> assign(:streaming_content, "")
          |> assign(:progress_messages, [])
          |> assign(:is_streaming, true)
          |> assign(:step, :turn1)
          |> assign(:active_tab, :rapport)
          |> assign(:pending_analysis, %{
            title: prompt_params["prompt_title"] || gettext("Analyse"),
            type: "text"
          })
          |> push_event("close:modal", %{id: "analysis-modal"})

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
    group_node = Repo.get(Node, scope.project.id)

    session_node =
      case session_id do
        nil ->
          # No session yet, create one
          case Transaction.add_session(%{}, group_node, scope.organization.id) do
            {:ok, %{session: session}} -> Repo.get(Node, session.id)
            _ -> nil
          end

        id ->
          # Reuse existing session - verify it's actually a session node
          case Repo.get(Node, id) do
            %Node{type: "session"} = node ->
              node

            _ ->
              # session_id is invalid, create a new session
              Logger.warning("Invalid session_id #{id}, creating new session")

              case Transaction.add_session(%{}, group_node, scope.organization.id) do
                {:ok, %{session: session}} -> Repo.get(Node, session.id)
                _ -> nil
              end
          end
      end

    # Build quotes format for orchestrator (list of maps with "quote" key)
    quotes_for_orchestrator = Enum.map(quotes, fn row -> %{"quote" => row.quote} end)

    # Run orchestrator with progress reporting
    case Orchestrator.run_and_save_analysis(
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
        # Cache promotion is handled in handle_info when we have access to socket.assigns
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
    %{cache_key: cache_key} = socket.assigns

    # Promote cache from temp to analysis
    case cache_key do
      {:temp, socket_id} ->
        QuotesCache.promote_to_analysis(socket_id, analysis_node.id)

      _ ->
        :ok
    end

    # Reload analyses for this session
    analyses = load_analyses_for_session(session_id)

    # Get the content from the analysis
    content = analysis_node.metadata["content"] || ""

    socket =
      socket
      |> assign(:streaming_content, content)
      |> assign(:is_streaming, false)
      |> assign(:step, nil)
      |> assign(:progress_messages, [])
      |> assign(:pending_analysis, nil)
      |> assign(:analysis, analyses)
      |> assign(:selected_analysis, analysis_node)
      |> assign(:session_id, session_id)
      |> assign(:cache_key, {:analysis, analysis_node.id})

    {:noreply, socket}
  end

  @impl true
  def handle_info({:orchestrator_error, reason}, socket) do
    error_message =
      case reason do
        {:embedding_failed, _} ->
          gettext("Echec de generation des embeddings. Veuillez reessayer.")

        {:context_fit_failed, _} ->
          gettext("Trop de citations a analyser. Veuillez filtrer votre selection.")

        {:turn1_failed, _} ->
          gettext("Echec de l'identification des themes. Veuillez reessayer.")

        {:tools_failed, _} ->
          gettext("Echec de l'execution des outils. Veuillez reessayer.")

        {:turn2_failed, _} ->
          gettext("Echec de la redaction de l'analyse. Veuillez reessayer.")

        _ ->
          gettext("Une erreur s'est produite pendant l'analyse.")
      end

    socket =
      socket
      |> assign(:is_streaming, false)
      |> assign(:streaming_content, "")
      |> assign(:progress_messages, [])
      |> assign(:step, nil)
      |> assign(:pending_analysis, nil)
      |> put_flash(:error, error_message)

    {:noreply, socket}
  end

  # Catch-all for unhandled events during development
  def handle_event(event, params, socket) do
    Logger.warning("Unhandled event: #{event} with params: #{inspect(params)}")
    {:noreply, socket}
  end

  # ============================================
  # Render
  # ============================================

  @impl true
  def render(assigns) do
    ~H"""
    <%!-- Modal for analysis generation --%>
    <.modal id="analysis-modal" size="max-w-4xl">
      <div class="space-y-4">
        <h2 class="text-xl font-bold">{gettext("Lancer une analyse")}</h2>
        <p class="text-base-content/70">
          {gettext("Analysez les %{count} citations visibles avec l'IA.", count: @visible_count)}
        </p>

        <.form :let={f} id="analysis-form" for={@prompt_form} phx-submit="generate_analysis">
          <.input
            field={f["prompt_title"]}
            label={gettext("Titre de l'analyse")}
            placeholder={gettext("Ex: Analyse des opinions sur la fiscalite")}
          />
          <.input
            type="textarea"
            field={f["prompt"]}
            label={gettext("Instructions")}
            placeholder={gettext("Decrivez ce que vous souhaitez analyser...")}
            rows={6}
            class="textarea textarea-bordered w-full min-h-[150px]"
          />

          <div class="flex justify-end gap-2 mt-4">
            <button type="button" class="btn btn-ghost" phx-click={hide_modal("analysis-modal")}>
              {gettext("Annuler")}
            </button>
            <.button class="btn btn-primary" disabled={@visible_count == 0}>
              <.icon name="hero-sparkles" class="w-4 h-4" />
              {gettext("Generer l'analyse")}
            </.button>
          </div>
        </.form>
      </div>
    </.modal>

    <div class="flex flex-col h-screen bg-base-200">
      <.header_bar
        session_id={@session_id}
        sessions={@sessions}
        visible_count={@visible_count}
        all_count={length(@all_ids)}
        scope={@current_scope}
        geo_filter={@geo_filter}
        themes={@themes}
        analysis={@analysis}
        is_streaming={@is_streaming}
      />

      <div class="flex flex-1 overflow-hidden">
        <.sidebar active_tab={@active_tab} session_id={@session_id} is_streaming={@is_streaming} />

        <main class="flex-1 p-4 overflow-auto">
          <.tab_content
            active_tab={@active_tab}
            visible_count={@visible_count}
            map_view={@map_view}
            streaming_content={@streaming_content}
            selected_analysis={@selected_analysis}
            is_streaming={@is_streaming}
            step={@step}
            progress_messages={@progress_messages}
          />
        </main>
      </div>
    </div>
    """
  end

  # ============================================
  # Components
  # ============================================

  defp header_bar(assigns) do
    ~H"""
    <header class="navbar bg-base-100 shadow-lg px-4">
      <div class="flex-1">
        <h1 class="text-xl font-bold">{gettext("Lucille v6")}</h1>
        <span class="badge badge-primary ml-4">
          {gettext("%{count} / %{total} quotes", count: @visible_count, total: @all_count)}
        </span>

        <%!-- Active filters badges --%>
        <div class="flex gap-2 ml-4">
          <.filter_badge :if={@geo_filter} type="geo" filter={@geo_filter} />
          <.filter_badge :for={theme <- @themes} type="theme" filter={theme} />
        </div>
      </div>

      <div class="flex-none gap-2">
        <%!-- Analysis button --%>
        <button
          :if={@session_id && not @is_streaming}
          phx-click={show_modal("analysis-modal")}
          class="btn btn-primary gap-2"
        >
          <.icon name="hero-sparkles" class="w-4 h-4" />
          {gettext("Lancer une analyse")}
        </button>

        <%!-- Analysis count badge --%>
        <div :if={@analysis != []} class="badge badge-secondary gap-1">
          {length(@analysis)} {gettext("analyses")}
        </div>

        <.session_selector session_id={@session_id} sessions={@sessions} scope={@scope} />
      </div>
    </header>
    """
  end

  defp filter_badge(%{type: "geo"} = assigns) do
    ~H"""
    <span class="badge badge-outline gap-1">
      {gettext("Map")}: {@filter.name}
      <button phx-click="geo_filter:remove" class="btn btn-xs btn-ghost btn-circle">
        <span class="text-xs">x</span>
      </button>
    </span>
    """
  end

  defp filter_badge(%{type: "theme"} = assigns) do
    ~H"""
    <span class="badge badge-secondary gap-1">
      {gettext("Theme")}: {@filter.metadata["theme"]}
      <button
        phx-click="theme:remove"
        phx-value-id={@filter.id}
        class="btn btn-xs btn-ghost btn-circle"
      >
        <span class="text-xs">x</span>
      </button>
    </span>
    """
  end

  defp session_selector(assigns) do
    ~H"""
    <div class="dropdown dropdown-end">
      <label tabindex="0" class="btn btn-ghost">
        <span class="text-lg">📂</span>
        <span>{(@session_id && gettext("Session active")) || gettext("Nouvelle session")}</span>
      </label>
      <ul tabindex="0" class="dropdown-content menu bg-base-100 rounded-box w-52 p-2 shadow">
        <li :for={session <- @sessions}>
          <.link patch={
            ~p"/orgas/#{@scope.organization.id}/projects/#{@scope.project.id}/lucille6/#{session.id}"
          }>
            {session.metadata["name"] || session.id}
          </.link>
        </li>
        <li :if={@sessions == []}>
          <span class="text-base-content/50">{gettext("Aucune session")}</span>
        </li>
      </ul>
    </div>
    """
  end

  defp sidebar(assigns) do
    ~H"""
    <aside class="w-16 bg-base-100 border-r border-base-300 flex flex-col items-center py-4 gap-2">
      <button
        phx-click="tab:select"
        phx-value-tab="data_map"
        class={"btn btn-square btn-ghost #{if @active_tab == :data_map, do: "btn-active"}"}
        title={gettext("Donnees et carte")}
      >
        <.icon name="hero-map" class="w-5 h-5" />
      </button>
      <button
        phx-click="tab:select"
        phx-value-tab="rapport"
        class={"btn btn-square btn-ghost #{if @active_tab == :rapport, do: "btn-active"}"}
        title={gettext("Rapport d'analyse")}
      >
        <.icon name="hero-document-text" class="w-5 h-5" />
      </button>

      <div class="divider my-2"></div>

      <%!-- Analysis button in sidebar --%>
      <button
        :if={@session_id && not @is_streaming}
        phx-click={show_modal("analysis-modal")}
        class="btn btn-square btn-primary btn-outline"
        title={gettext("Lancer une analyse")}
      >
        <.icon name="hero-sparkles" class="w-5 h-5" />
      </button>

      <%!-- Loading indicator during streaming --%>
      <div :if={@is_streaming} class="btn btn-square btn-ghost btn-disabled">
        <span class="loading loading-spinner loading-sm"></span>
      </div>
    </aside>
    """
  end

  defp tab_content(assigns) do
    ~H"""
    <div class="h-full">
      <%= case @active_tab do %>
        <% :data_map -> %>
          <div class="grid grid-cols-2 gap-4 h-full">
            <div class="card bg-base-100 shadow">
              <div class="card-body p-2">
                <div
                  id="aggrid-main"
                  phx-hook="AgGridHook"
                  phx-update="ignore"
                  class="ag-theme-alpine h-full min-h-[400px]"
                  data-column-defs={Jason.encode!(column_defs())}
                  data-rows="[]"
                >
                </div>
              </div>
            </div>
            <div class="card bg-base-100 shadow">
              <div class="card-body p-2">
                <div
                  id="france-map"
                  phx-hook="FranceMap"
                  phx-update="ignore"
                  data-view={@map_view}
                  class="h-full min-h-[400px]"
                >
                </div>
              </div>
            </div>
          </div>
        <% :rapport -> %>
          <div class="card bg-base-100 shadow h-full overflow-y-auto">
            <div class="card-body">
              <%= cond do %>
                <% @is_streaming -> %>
                  <%!-- Streaming in progress --%>
                  <div class="space-y-4">
                    <%!-- Step indicator --%>
                    <div class="flex items-center gap-3 p-4 bg-base-200 rounded-lg">
                      <span class="loading loading-spinner loading-md text-primary"></span>
                      <div>
                        <span class="text-lg font-medium">{step_label(@step)}</span>
                        <div class="text-sm opacity-60 mt-1">
                          {step_description(@step)}
                        </div>
                      </div>
                    </div>

                    <%!-- Progress messages from tools --%>
                    <div :if={@progress_messages != []} class="space-y-3">
                      <div
                        :for={{message, idx} <- Enum.with_index(@progress_messages)}
                        class="p-4 bg-base-200 rounded-lg border-l-4 border-primary"
                      >
                        <div
                          id={"progress-message-#{idx}"}
                          phx-hook="MarkdownCitations"
                          data-content={message}
                          data-citation-map="{}"
                          data-modals-html=""
                        >
                        </div>
                      </div>
                    </div>

                    <%!-- Waiting indicator when no progress yet --%>
                    <div :if={@progress_messages == [] and @streaming_content == ""} class="py-8">
                      <div class="flex items-center justify-center gap-3 text-base-content/60">
                        <span class="loading loading-dots loading-lg"></span>
                        <span>{gettext("Preparation de l'analyse...")}</span>
                      </div>
                    </div>
                  </div>
                <% @selected_analysis != nil -> %>
                  <%!-- Display selected analysis --%>
                  <h2 class="card-title mb-4">
                    {@selected_analysis.metadata["title"] || gettext("Analyse")}
                  </h2>
                  <div class="prose max-w-none">
                    <div
                      id={"analysis-content-#{@selected_analysis.id}"}
                      phx-hook="MarkdownCitations"
                      data-content={@selected_analysis.metadata["content"] || ""}
                      data-citation-map="{}"
                      data-modals-html=""
                    >
                    </div>
                  </div>
                <% true -> %>
                  <%!-- Empty state --%>
                  <div class="flex flex-col items-center justify-center h-full text-center py-12">
                    <.icon name="hero-sparkles" class="w-16 h-16 text-base-content/20 mb-4" />
                    <h3 class="text-lg font-medium text-base-content/70 mb-2">
                      {gettext("Aucune analyse selectionnee")}
                    </h3>
                    <p class="text-base-content/50 max-w-md">
                      {gettext(
                        "Selectionnez une analyse existante ou lancez-en une nouvelle pour commencer."
                      )}
                    </p>
                  </div>
              <% end %>
            </div>
          </div>
      <% end %>
    </div>
    """
  end

  # ============================================
  # Helper functions
  # ============================================

  defp step_label(:turn1), do: gettext("Detection des themes...")
  defp step_label(:tools), do: gettext("Classification des opinions...")
  defp step_label(:turn2), do: gettext("Redaction de l'analyse...")
  defp step_label(_), do: gettext("Analyse en cours...")

  defp step_description(:turn1),
    do: gettext("Identification des themes et selection des outils...")

  defp step_description(:tools),
    do: gettext("Classification des temoignages par poles d'opinion...")

  defp step_description(:turn2), do: gettext("Redaction de l'analyse finale...")
  defp step_description(_), do: gettext("Traitement en cours...")
end
