defmodule RodaWeb.Lucille4Live do
  @moduledoc """
  Lucille v4 - Simplified 2-column layout with drawer for analyses.
  - Left: Studio panel with filters
  - Center: Tabs (Data / Data+Map / Map)
  - Right: Drawer for analyses (overlay)
  """
  use RodaWeb, :live_view

  alias Roda.{LLM, Repo}
  alias Roda.Graph, as: G
  alias Roda.Graph.{Node, MetadataNodes, MetadataEdges}
  alias Roda.Graph.Transaction

  require Logger

  # ============================================
  # Mount
  # ============================================

  @impl true
  def mount(%{"session_id" => session_id}, _session, socket) do
    %{current_scope: scope} = socket.assigns

    socket =
      socket
      |> assign(base_assigns(scope))
      |> assign(:session_id, session_id)
      |> load_session()
      |> load_quotes_for_project()

    {:ok, socket}
  end

  @impl true
  def mount(_params, _session, socket) do
    %{current_scope: scope} = socket.assigns

    socket =
      socket
      |> assign(base_assigns(scope))
      |> assign(:session_id, nil)
      |> load_session()
      |> load_quotes_for_project()

    {:ok, socket}
  end

  defp base_assigns(scope) do
    %{
      # Grid state
      cols: column_defs(),
      rows: [],
      total: 0,
      filtered_ids: [],
      filtered_count: 0,
      # Map state
      map_view: "department",
      # View mode: :data, :data_map, :map
      view_mode: :data_map,
      # Drawer state
      drawer_open: false,
      # Active module for center panel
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
      # Analysis state
      pending_analysis: nil,
      selected_analysis: nil,
      analysis: [],
      # Geo filter (single region/department from map click)
      geo_filter: nil,
      # Sessions
      sessions: list_sessions(scope)
    }
  end

  defp load_session(socket) do
    %{current_scope: scope} = ass = socket.assigns
    orga_themes = G.Sources.list_node_by_org(scope, G.MetadataNodes.SessionTheme)
    themes = G.Sources.list_session_themes(ass.session_id)
    analyses = load_analyses_for_session(ass.session_id)
    assign(socket, themes: themes, orga_themes: orga_themes, analysis: analyses)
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

  defp list_sessions(_scope) do
    []
  end

  defp search_by_theme([], project_id) do
    get_quotes_by_project(project_id)
  end

  defp search_by_theme(themes, project_id) do
    Enum.flat_map(themes, fn theme ->
      [theme.metadata["embedding"]] ++ theme.metadata["subtheme_embedding"]
    end)
    |> Enum.flat_map(fn embedding ->
      {:ok, %{body: %{"result" => result}}} =
        Qdrant.search_points(project_id, %{vector: embedding, limit: 10000})

      result
    end)
    |> Enum.filter(&(&1["score"] > 0.45))
    |> Enum.map(& &1["id"])
    |> Enum.uniq()
    |> G.Themes.get_quote_by_ids()
  end

  # ============================================
  # Load quotes for project
  # ============================================

  defp load_quotes_for_project(socket) do
    %{current_scope: scope} = ass = socket.assigns
    project_id = scope.project.id

    quotes = search_by_theme(ass.themes, project_id)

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

    socket
    |> assign(:rows, rows)
    |> assign(:total, length(rows))
    |> assign(:filtered_count, length(rows))
    |> push_event("update-grid", %{rows: rows})
    |> push_event("map-data", %{entries: rows})
  end

  @doc """
  Returns all quotes for a project by traversing:
  Group (project_id) → Source (via GroupHasSource) → Quote (via ExtractedFrom)
  """
  def get_quotes_by_project(project_id) do
    import Ecto.Query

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
      region: fragment("? -> 'payload' -> 'rapport' ->> 'region'", s.metadata)
    })
    |> limit(5000)
    |> Repo.all()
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
  # Events: View mode & Drawer
  # ============================================

  @impl true
  def handle_event("change_view_mode", %{"mode" => mode}, socket) do
    view_mode = String.to_existing_atom(mode)
    {:noreply, assign(socket, :view_mode, view_mode)}
  end

  @impl true
  def handle_event("toggle_drawer", _params, socket) do
    {:noreply, assign(socket, :drawer_open, !socket.assigns.drawer_open)}
  end

  @impl true
  def handle_event("close_drawer", _params, socket) do
    {:noreply, assign(socket, :drawer_open, false)}
  end

  # ============================================
  # Events: Theme management
  # ============================================

  @impl true
  def handle_event("theme:add", %{"prompt" => theme}, socket) do
    theme = String.trim(theme)
    %{current_scope: scope} = ass = socket.assigns
    group_node = Repo.get(G.Node, scope.project.id)

    session_id =
      case ass.session_id do
        nil ->
          {:ok, %{session: session}} =
            Transaction.add_session(%{}, group_node, scope.organization.id)

          session.id

        id ->
          id
      end

    session_node = Repo.get(G.Node, session_id)

    theme_node =
      Enum.find(ass.orga_themes, &(&1.metadata["theme"] == theme))
      |> then(fn
        nil ->
          add_filter(socket, session_node, theme)

        theme ->
          theme = Repo.get(Node, theme.id)
          theme |> G.Transaction.add_session_theme(session_node, scope)
          theme
      end)

    embbedings = [theme_node.metadata["embedding"]] ++ theme_node.metadata["subtheme_embedding"]

    ids =
      Enum.flat_map(embbedings, fn embedding ->
        {:ok, %{body: %{"result" => result}}} =
          Qdrant.search_points(scope.project.id, %{vector: embedding, limit: 10000})

        result
      end)
      |> Enum.filter(&(&1["score"] > 0.45))
      |> Enum.map(& &1["id"])
      |> Enum.uniq()

    rows =
      G.Themes.get_quote_by_ids(ids)
      |> Enum.map(fn q ->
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
      |> assign(session_id: session_id, themes: [theme_node] ++ ass.themes)
      |> assign(:rows, rows)
      |> assign(:filtered_count, length(rows))
      |> push_event("reset-form", %{})
      |> push_event("close:modal", %{id: "theme-modal"})
      |> push_event("update-grid", %{rows: rows})
      |> push_event("map-data", %{entries: rows})

    {:noreply, socket}
  end

  def add_filter(socket, session_node, theme) do
    %{current_scope: scope} = socket.assigns

    provider_embedding =
      Roda.Providers.get_provider_by_organization(scope.organization, "embedding")

    provider_chat = Roda.Providers.get_provider_by_organization(scope.organization)

    {prompt, schema} = Roda.Prompt.query_reformulation_for_embeddings(theme)
    {:ok, %{object: reformulation_to_embed}} = LLM.generate_object(provider_chat, prompt, schema)
    themes_to_embedding = [theme] ++ reformulation_to_embed["reformulations"]

    {:ok, reformulation_embeddings} =
      LLM.embeddings(provider_embedding, themes_to_embedding)

    reformulation_embeddings = Enum.map(reformulation_embeddings, & &1["embedding"])
    theme_embedding = hd(reformulation_embeddings)
    subthemes = reformulation_to_embed["reformulations"]
    subtheme_embedding = Enum.drop(reformulation_embeddings, 1)

    {:ok, %{theme: theme}} =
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

    Repo.get(G.Node, theme.id)
  end

  @impl true
  def handle_event("theme:remove", %{"id" => id}, socket) do
    ass = socket.assigns

    socket =
      case G.Sources.get_one_edge_by_ids(ass.session_id, id) do
        nil ->
          socket

        edge ->
          Repo.delete(edge)

          themes = Enum.filter(ass.themes, &(&1.id != id))

          socket
          |> assign(themes: themes)
          |> load_quotes_for_project()
      end

    {:noreply, socket}
  end

  # ============================================
  # Events: Autocomplete
  # ============================================

  @impl true
  def handle_event("autocomplete:search", %{"query" => query}, socket) do
    ass = socket.assigns
    suggestions = filter_suggestions(String.trim(query), ass.orga_themes)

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

  # ============================================
  # Events: Grid & Map
  # ============================================

  @impl true
  def handle_event("toggle_map_view", %{"view" => view}, socket) do
    socket =
      socket
      |> assign(:map_view, view)
      |> push_event("change-map-view", %{view: view, entries: socket.assigns.rows})

    {:noreply, socket}
  end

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
    socket =
      socket
      |> assign(:filtered_ids, ids)
      |> assign(:filtered_count, count)

    {:noreply, socket}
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

  @impl true
  def handle_event("switch_module", %{"module" => module}, socket) do
    active_module = String.to_existing_atom(module)
    {:noreply, assign(socket, :active_module, active_module)}
  end

  @impl true
  def handle_event("select_analysis", %{"id" => id}, socket) do
    analysis = Enum.find(socket.assigns.analysis, &(&1.id == id))

    socket =
      socket
      |> assign(:selected_analysis, analysis)
      |> assign(:view_mode, :analysis)

    {:noreply, socket}
  end

  @impl true
  def handle_event("back_to_data", _params, socket) do
    {:noreply, assign(socket, :view_mode, :data_map)}
  end

  # ============================================
  # Events: Analysis generation
  # ============================================

  @impl true
  def handle_event("generate_analysis", %{"prompt" => prompt} = prompt_params, socket) do
    socket =
      if String.trim(prompt) == "" do
        put_flash(socket, :error, gettext("Please enter a prompt"))
      else
        ass = socket.assigns
        %{current_scope: scope} = ass

        ids =
          if ass.filtered_ids != [] do
            ass.filtered_ids
          else
            Enum.map(ass.rows, & &1["id"])
          end

        user_message = %{
          role: "user",
          content: prompt,
          id: System.unique_integer([:positive])
        }

        socket =
          socket
          |> assign(messages: [user_message])
          |> assign(:streaming_content, "")
          |> assign(:is_streaming, true)
          |> assign(step: :analyzing, active_module: :chat)
          |> assign(:selected_template, nil)
          |> assign(:template_prompt, "")
          |> assign(:pending_analysis, %{title: ass.prompt_title, type: ass.selected_module})
          |> assign(:view_mode, :analysis)
          |> push_event("close:modal", %{id: "customize-modal"})

        pid = self()

        Task.start(fn ->
          run_analysis_pipeline(pid, ids, ass.selected_module, scope, prompt_params)
        end)

        socket
      end

    {:noreply, socket}
  end

  defp run_analysis_pipeline(pid, ids, _analysis_type, scope, prompt_params) do
    %{"prompt" => prompt} = prompt_params
    send(pid, {:step, :analyzing})

    provider_chat = Roda.Providers.get_provider_by_organization(scope.organization)

    raw_quotes =
      G.Themes.get_quote_by_ids(ids)
      |> Enum.map(fn %{quote: quote, region: region} ->
        "\"#{quote}\" (#{region})"
      end)

    # Build prompt with quotes that fit in context
    builder_fn = fn quotes_list ->
      quotes_text = Enum.join(quotes_list, "\n")

      """
      #{prompt}

      <data_to_analyse>
      #{quotes_text}
      </data_to_analyse>
      """
    end

    case LLM.Tiktoken.fit_to_context(raw_quotes, builder_fn, reserve: 10_000) do
      {:ok, prompt_to_send, count} ->
        Logger.info("Analysis using #{count}/#{length(raw_quotes)} quotes")

        case ReqLLM.Generation.stream_text(
               "#{provider_chat.provider_type}:#{provider_chat.model}",
               prompt_to_send,
               api_key: provider_chat.api_key
             ) do
          {:ok, response} ->
            response
            |> ReqLLM.StreamResponse.tokens()
            |> Enum.each(fn chunk ->
              send(pid, {:append_chunk, chunk})
            end)

            send(pid, {:stream_complete, %{ids: ids, scope: scope, prompt_params: prompt_params}})

          {:error, reason} ->
            Logger.error("ReqLLM stream error: #{inspect(reason)}")
            send(pid, {:stream_error, reason})
        end

      {:error, reason} ->
        Logger.error("Cannot fit quotes in context: #{inspect(reason)}")
        send(pid, {:stream_error, :context_too_large})
    end
  end

  # ============================================
  # Handle info: Streaming & Pipeline steps
  # ============================================

  @impl true
  def handle_info({:step, step}, socket) do
    {:noreply, assign(socket, :step, step)}
  end

  @impl true
  def handle_info({:step_data, key, value}, socket) do
    step_data = Map.put(socket.assigns.step_data, key, value)
    {:noreply, assign(socket, :step_data, step_data)}
  end

  @impl true
  def handle_info({:append_chunk, text}, socket) do
    Logger.debug("Received chunk: #{String.length(text)} chars")
    updated_content = socket.assigns.streaming_content <> text
    {:noreply, assign(socket, :streaming_content, updated_content)}
  end

  @impl true
  def handle_info({:stream_complete, params}, socket) do
    Logger.debug("stream complete begin")
    %{current_scope: scope} = ass = socket.assigns
    content = ass.streaming_content
    %{prompt_params: prompt_params} = params

    session_node =
      Repo.get(
        G.Node,
        ass.session_id
      )

    G.Transaction.add_analysis_session(
      %{
        content: content,
        title: prompt_params["prompt_title"],
        prompt: prompt_params["prompt"],
        payload: %{},
        type: "text",
        ids: params.ids
      },
      session_node,
      scope
    )

    %{prompt_params: _prompt_params} = params

    assistant_message = %{
      role: "assistant",
      content: content,
      id: System.unique_integer([:positive])
    }

    analyses = load_analyses_for_session(ass.session_id)

    socket =
      socket
      |> assign(:messages, ass.messages ++ [assistant_message])
      |> assign(:streaming_content, "")
      |> assign(:is_streaming, false)
      |> assign(:step, nil)
      |> assign(:step_data, %{})
      |> assign(:pending_analysis, nil)
      |> assign(:analysis, analyses)

    {:noreply, socket}
  end

  @impl true
  def handle_info({:stream_error, reason}, socket) do
    error_message =
      case reason do
        :rate_limit_exceeded ->
          gettext("Too many requests. Please wait a few seconds and try again.")

        :bad_api_key ->
          gettext(
            "Authentication error with the AI provider. Please check your API configuration."
          )

        :server_error ->
          gettext("The AI service is temporarily unavailable. Please try again later.")

        :analysis_failed ->
          gettext("Failed to analyze the question. Please try again.")

        {:http_error, _status} ->
          gettext("HTTP error: Unable to connect to the AI service.")

        _ ->
          gettext("An error occurred")
      end

    socket =
      socket
      |> assign(:is_streaming, false)
      |> assign(:streaming_content, "")
      |> assign(:step, nil)
      |> assign(:step_data, %{})
      |> assign(:pending_analysis, nil)
      |> put_flash(:error, error_message)

    {:noreply, socket}
  end

  # ============================================
  # Helper functions
  # ============================================

  def step_label(:analyzing), do: gettext("Analyzing question...")
  def step_label(:embedding), do: gettext("Semantic search...")
  def step_label(:searching), do: gettext("Retrieving testimonies...")
  def step_label(:generating), do: gettext("Generating response...")
  def step_label(_), do: ""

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
    <h2 class="text-xl font-bold">{gettext("Créer un rapport")}</h2>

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
