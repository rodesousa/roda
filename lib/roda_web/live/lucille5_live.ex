defmodule RodaWeb.Lucille5Live do
  @moduledoc """
  Lucille v5 - Analysis with Orchestrator pipeline and progress reporting.

  New features vs v4:
  - Uses Orchestrator for 2-turn LLM analysis with tools
  - Real-time progress reporting with rich Markdown
  - Tool results saved in analysis payload

  ## Technical Debt

  - TLDR: Export CSV ne fonctionne pas (bouton masqué) - approche form POST trop lourde pour gros volumes
  - TLDR: Export PDF incomplet - le rapport markdown n'est pas parfaitement rendu (tableaux, listes imbriquées)
  """
  use RodaWeb, :live_view

  alias Roda.{Repo}
  alias Roda.Graph, as: G
  alias Roda.Graph.{Node, MetadataNodes, MetadataEdges}
  alias Roda.Graph.Transaction
  alias Roda.Analysis.Orchestrator

  require Logger

  # ============================================
  # Mount
  # ============================================

  @impl true
  def mount(%{"session_id" => session_id}, _session, socket) do
    %{current_scope: scope} = socket.assigns
    session_node = Repo.get(Node, session_id)

    socket =
      if session_node.type == G.MetadataNodes.Session.type() do
        socket
        |> assign(base_assigns(scope))
        |> assign(:session_id, session_id)
        |> load_session()
        |> load_quotes_for_project()
      else
        push_navigate(socket,
          to: "/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille5"
        )
      end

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
      # Analysis not found, stay on data view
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

  defp base_assigns(scope) do
    %{
      # Grid state
      cols: column_defs(),
      rows: [],
      all_rows: [],
      total: 0,
      filtered_ids: [],
      filtered_count: 0,
      # Map state
      map_view: "department",
      # Active tab: :data, :data_map, :rapport, :prompt, :filter
      active_tab: :data_map,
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
      # Pipeline state - NEW: progress_messages for tool progress
      step: nil,
      step_data: %{},
      progress_messages: [],
      # Analysis state
      pending_analysis: nil,
      selected_analysis: nil,
      analysis: [],
      # Analysis filter: %{analysis_id, tool_index, topic, pole_label, count, ids} or nil
      analysis_filter: nil,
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
    |> assign(:all_rows, rows)
    |> assign(:total, length(rows))
    |> assign(:filtered_count, length(rows))
    |> assign(:analysis_filter, nil)
    |> push_event("update-grid", %{rows: rows})
    |> push_event("map-data", %{entries: rows})
  end

  @doc """
  Returns all quotes for a project by traversing:
  Group (project_id) -> Source (via GroupHasSource) -> Quote (via ExtractedFrom)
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

  # ============================================
  # Events: Export
  # ============================================

  @impl true
  def handle_event("export_csv", _params, socket) do
    rows = socket.assigns.rows

    case RodaWeb.ExportCache.store(rows) do
      {:ok, token} ->
        {:noreply, redirect(socket, external: "/export/csv?token=#{token}")}
    end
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

    {:ok, %{object: reformulation_to_embed}} =
      Roda.LLM.generate_object(provider_chat, prompt, schema)

    themes_to_embedding = [theme] ++ reformulation_to_embed["reformulations"]

    {:ok, reformulation_embeddings} =
      Roda.LLM.embeddings(provider_embedding, themes_to_embedding)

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

      # Filter from all_rows (original dataset) if available, otherwise from rows
      source_rows = Map.get(ass, :all_rows, ass.rows)
      filtered_rows = Enum.filter(source_rows, fn row -> MapSet.member?(ids_set, row["id"]) end)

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
        |> push_event("update-grid", %{rows: filtered_rows})
        |> push_event("map-data", %{entries: filtered_rows})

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

      source_rows = Map.get(ass, :all_rows, ass.rows)
      filtered_rows = Enum.filter(source_rows, fn row -> MapSet.member?(ids_set, row["id"]) end)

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
        |> push_event("update-grid", %{rows: filtered_rows})
        |> push_event("map-data", %{entries: filtered_rows})

      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("remove_analysis_filter", _params, socket) do
    ass = socket.assigns
    rows = ass.all_rows

    socket =
      socket
      |> assign(:analysis_filter, nil)
      |> assign(:filtered_count, length(rows))
      |> push_event("update-grid", %{rows: rows})
      |> push_event("map-data", %{entries: rows})

    {:noreply, socket}
  end

  @impl true
  def handle_event("goto_analysis_from_filter", _params, socket) do
    # Navigate back to the analysis rapport view
    {:noreply, assign(socket, :active_tab, :rapport)}
  end

  # ============================================
  # Events: Analysis generation (NEW - Orchestrator)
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
          run_orchestrator_pipeline(pid, ass.rows, ids, scope, prompt_params, ass.session_id)
        end)

        socket
      end

    {:noreply, socket}
  end

  # ============================================
  # Orchestrator Pipeline (NEW)
  # ============================================

  defp run_orchestrator_pipeline(pid, rows, ids, scope, prompt_params, session_id) do
    %{"prompt" => user_request, "prompt_title" => title} = prompt_params

    # Get providers
    provider_chat = Roda.Providers.get_provider_by_organization(scope.organization)

    provider_embedding =
      Roda.Providers.get_provider_by_organization(scope.organization, "embedding")

    # Get or create session node
    group_node = Repo.get(G.Node, scope.project.id)

    session_node =
      case session_id do
        nil ->
          # No session yet, create one
          #  TODO TO DELETE
          case Transaction.add_session(%{}, group_node, scope.organization.id) do
            {:ok, %{session: session}} -> Repo.get(G.Node, session.id)
            _ -> nil
          end

        id ->
          # Reuse existing session - verify it's actually a session node
          case Repo.get(G.Node, id) do
            %G.Node{type: "session"} = node ->
              node

            _ ->
              # session_id is invalid (wrong type), create a new session
              Logger.warning("Invalid session_id #{id}, creating new session")

              case Transaction.add_session(%{}, group_node, scope.organization.id) do
                {:ok, %{session: session}} -> Repo.get(G.Node, session.id)
                _ -> nil
              end
          end
      end

    # Build quotes for orchestrator
    quotes = Enum.map(rows, fn row -> %{"quote" => row["quote"]} end)

    # Run orchestrator with progress reporting
    case Orchestrator.run_and_save_analysis(
           user_request,
           quotes,
           ids,
           scope.project.id,
           session_node,
           scope,
           provider: provider_chat,
           provider_embedding: provider_embedding,
           progress_pid: pid,
           title: title || "Analyse"
         ) do
      {:ok, %{analysis: analysis_node}} ->
        send(pid, {:orchestrator_complete, analysis_node})

      {:error, reason} ->
        Logger.error("Orchestrator failed: #{inspect(reason)}")
        send(pid, {:orchestrator_error, reason})
    end
  end

  # ============================================
  # Handle info: Progress & Completion (NEW)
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
  def handle_info({:orchestrator_complete, analysis_node}, socket) do
    %{current_scope: scope} = ass = socket.assigns

    # Build final content from analysis
    content = analysis_node.metadata["content"]

    assistant_message = %{
      role: "assistant",
      content: content,
      id: System.unique_integer([:positive])
    }

    analyses = load_analyses_for_session(ass.session_id)

    socket =
      socket
      |> assign(:messages, ass.messages ++ [assistant_message])
      |> assign(:streaming_content, content)
      |> assign(:is_streaming, false)
      |> assign(:step, nil)
      |> assign(:step_data, %{})
      |> assign(:progress_messages, [])
      |> assign(:pending_analysis, nil)
      |> assign(:analysis, analyses)
      |> push_navigate(
        to:
          "/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille5/#{ass.session_id}"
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
  # Helper functions
  # ============================================

  def step_label(:turn1), do: gettext("Detecting themes...")
  def step_label(:tools), do: gettext("Classifying opinions...")
  def step_label(:turn2), do: gettext("Writing analysis...")
  def step_label(:analyzing), do: gettext("Analyzing...")
  def step_label(_), do: ""

  # ============================================
  # Helper functions for analysis data
  # ============================================

  defp get_tool_results(nil), do: []

  defp get_tool_results(analysis) do
    tools =
      G.MetadataNodes.Analysis.get_tools(analysis)
      |> IO.inspect(label: "tools")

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
