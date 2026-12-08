defmodule RodaWeb.Lucille11Live do
  @moduledoc """
  Lucille v11 - Explorer mode with Piste2 and similar quotes discovery.

  ## Architecture

  Implements Phase 0 of the Lucille Doctrine 2:
  - Find quotes similar to a selected quote (using Similarity2)
  - Create Piste2 (exploratory hypotheses) from selected quotes
  - Basic Piste2 management (list, view, delete)

  ## Key Features

  - Quotes grid with "Find Similar" button on each quote
  - Side panel showing similar quotes
  - Piste2 creation from selected quotes
  - Piste2 sidebar showing all Piste2 for the session

  ## UX Principle (from Lucille Doctrine)

  > Lucille never blocks exploration.
  > Lucille frames the production of stabilized discourse.

  A Piste2 is NOT a result, NOT a validated theme, NOT a truth.
  It's an exploratory hypothesis that must be tested before analysis.

  ## Technical Debt

  - TLDR: This is a copy of Lucille10Live for doctrine2 comparison (D009)
  """

  use RodaWeb, :live_view

  alias Roda.Repo
  alias Roda.Graph, as: G
  alias Roda.Graph.{Node, MetadataNodes, MetadataEdges}
  alias Roda.Analysis.Similarity2
  alias Roda.Analysis.{Exceptions2, CounterExamples2, GeoDispersion2, PisteComparison2}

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
        |> assign(base_assigns(scope))
        |> assign(:session_id, session_id)
        |> load_session_data()
      else
        push_navigate(socket,
          to: ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11"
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
      |> load_sessions_list()

    {:ok, socket}
  end

  # ============================================
  # Handle Params (URL query params)
  # ============================================

  @impl true
  def handle_params(params, _uri, socket) do
    socket =
      if connected?(socket) do
        apply_params(socket, params)
      else
        socket
      end

    {:noreply, socket}
  end

  defp apply_params(socket, %{"piste_id" => piste_id}) do
    piste = Enum.find(socket.assigns.pistes, &(&1.id == piste_id))

    if piste do
      socket
      |> assign(:selected_piste, piste)
      |> assign(:view_mode, :piste_detail)
      |> reset_testing_tools()
    else
      assign(socket, :selected_piste, nil)
    end
  end

  defp apply_params(socket, _params) do
    assign(socket, :selected_piste, nil)
  end

  defp reset_testing_tools(socket) do
    socket
    |> assign(:exceptions_results, [])
    |> assign(:counter_examples_results, [])
    |> assign(:geo_results, nil)
    |> assign(:comparison_results, nil)
    |> assign(:compare_piste_id, nil)
    |> assign(:tools_used, MapSet.new())
  end

  # ============================================
  # Base assigns
  # ============================================

  @per_page 50

  defp base_assigns(_scope) do
    %{
      # Session state
      session_id: nil,
      sessions: [],

      # Quotes grid
      rows: [],
      cols: column_defs(),
      total: 0,

      # Pagination
      page: 1,
      per_page: @per_page,
      total_pages: 1,

      # Similar quotes panel
      similar_quotes: [],
      similar_loading: false,
      selected_quote_id: nil,

      # Pistes
      pistes: [],
      selected_piste: nil,

      # Marked quotes (for Piste creation)
      marked_quote_ids: MapSet.new(),

      # UI state
      view_mode: :grid,
      piste_form: to_form(%{"name" => "", "notes" => ""}),
      show_piste_modal: false,

      # Associate quotes modal
      show_associate_modal: false,
      associate_mode: :create,
      selected_piste_id: nil,
      last_modified_piste_id: nil,

      # Testing tools state (Phase 2)
      exceptions_results: [],
      exceptions_loading: false,
      counter_examples_results: [],
      counter_examples_loading: false,
      geo_results: nil,
      geo_loading: false,
      comparison_results: nil,
      comparison_loading: false,
      compare_piste_id: nil,

      # Tools tracking (for passage draft → tested)
      tools_used: MapSet.new()
    }
  end

  # ============================================
  # Data loading
  # ============================================

  defp load_sessions_list(socket) do
    %{current_scope: scope} = socket.assigns
    sessions = G.Sources.list_node_by_org(scope, G.MetadataNodes.Session)
    assign(socket, :sessions, sessions)
  end

  defp load_session_data(socket) do
    %{current_scope: scope, session_id: session_id} = socket.assigns

    quotes = load_quotes_from_db(scope)
    rows = format_quotes_for_grid(quotes)
    pistes = G.Piste2.list_for_session(session_id)
    total = length(rows)
    total_pages = max(1, ceil(total / @per_page))

    socket
    |> assign(:rows, rows)
    |> assign(:total, total)
    |> assign(:total_pages, total_pages)
    |> assign(:page, 1)
    |> assign(:pistes, pistes)
    |> push_event("update-grid", %{rows: rows})
  end

  defp load_quotes_from_db(_scope) do
    import Ecto.Query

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
      %{field: "quote", headerName: gettext("Citation"), flex: 3, filter: true},
      %{field: "city", headerName: gettext("Ville"), flex: 1, filter: true},
      %{field: "department", headerName: gettext("Departement"), flex: 1, filter: true},
      %{field: "region", headerName: gettext("Region"), flex: 1, filter: true}
    ]
  end

  # ============================================
  # Events: Pagination
  # ============================================

  @impl true
  def handle_event("change_page", %{"page" => page_str}, socket) do
    page = String.to_integer(page_str)
    page = max(1, min(page, socket.assigns.total_pages))
    {:noreply, assign(socket, :page, page)}
  end

  # ============================================
  # Events: Find Similar Quotes
  # ============================================

  @impl true
  def handle_event("quote:find_similar", %{"id" => quote_id}, socket) do
    %{current_scope: scope} = socket.assigns

    socket =
      socket
      |> assign(:similar_loading, true)
      |> assign(:selected_quote_id, quote_id)
      |> assign(:view_mode, :similar)

    # Start async task to find similar quotes
    Task.async(fn ->
      Similarity2.find_similar(quote_id,
        collection: scope.project.id,
        limit: 20,
        score_threshold: 0.4
      )
    end)

    {:noreply, socket}
  end

  @impl true
  def handle_event("close_similar_panel", _params, socket) do
    socket =
      socket
      |> assign(:similar_quotes, [])
      |> assign(:selected_quote_id, nil)
      |> assign(:view_mode, :grid)

    {:noreply, socket}
  end

  # ============================================
  # Events: Quote Marking (for Piste creation)
  # ============================================

  @impl true
  def handle_event("toggle_mark_quote", %{"id" => quote_id}, socket) do
    marked = socket.assigns.marked_quote_ids

    new_marked =
      if MapSet.member?(marked, quote_id) do
        MapSet.delete(marked, quote_id)
      else
        MapSet.put(marked, quote_id)
      end

    {:noreply, assign(socket, :marked_quote_ids, new_marked)}
  end

  @impl true
  def handle_event("mark_similar_quotes", _params, socket) do
    # Add all similar quotes to marked
    similar_ids = Enum.map(socket.assigns.similar_quotes, & &1.id)
    new_marked = Enum.reduce(similar_ids, socket.assigns.marked_quote_ids, &MapSet.put(&2, &1))

    {:noreply, assign(socket, :marked_quote_ids, new_marked)}
  end

  @impl true
  def handle_event("clear_marked_quotes", _params, socket) do
    {:noreply, assign(socket, :marked_quote_ids, MapSet.new())}
  end

  # ============================================
  # Events: Piste CRUD
  # ============================================

  @impl true
  def handle_event("show_piste_modal", _params, socket) do
    {:noreply, assign(socket, :show_piste_modal, true)}
  end

  @impl true
  def handle_event("close_piste_modal", _params, socket) do
    {:noreply, assign(socket, :show_piste_modal, false)}
  end

  @impl true
  def handle_event("create_piste", %{"name" => name, "notes" => _notes}, socket) do
    %{current_scope: scope, session_id: session_id, marked_quote_ids: marked} = socket.assigns

    quote_ids = MapSet.to_list(marked)

    case G.Piste2.create(session_id, name, quote_ids, scope) do
      {:ok, %{piste: piste}} ->
        socket =
          socket
          |> assign(:pistes, [piste | socket.assigns.pistes])
          |> assign(:marked_quote_ids, MapSet.new())
          |> assign(:show_piste_modal, false)
          |> assign(:last_modified_piste_id, piste.id)
          |> put_flash(:info, gettext("Piste creee avec succes"))

        {:noreply, socket}

      {:error, reason} ->
        Logger.error("Failed to create Piste: #{inspect(reason)}")
        {:noreply, put_flash(socket, :error, gettext("Erreur lors de la creation de la Piste"))}
    end
  end

  @impl true
  def handle_event("select_piste", %{"id" => piste_id}, socket) do
    %{current_scope: scope, session_id: session_id} = socket.assigns

    {:noreply,
     push_patch(socket,
       to:
         ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_id}?piste_id=#{piste_id}"
     )}
  end

  @impl true
  def handle_event("delete_piste", %{"id" => piste_id}, socket) do
    case G.Piste2.delete(piste_id) do
      {:ok, _} ->
        pistes = Enum.reject(socket.assigns.pistes, &(&1.id == piste_id))

        socket =
          socket
          |> assign(:pistes, pistes)
          |> assign(:selected_piste, nil)
          |> put_flash(:info, gettext("Piste supprimee"))

        {:noreply, socket}

      {:error, reason} ->
        Logger.error("Failed to delete Piste: #{inspect(reason)}")
        {:noreply, put_flash(socket, :error, gettext("Erreur lors de la suppression"))}
    end
  end

  @impl true
  def handle_event("back_to_grid", _params, socket) do
    %{current_scope: scope, session_id: session_id} = socket.assigns

    {:noreply,
     push_patch(socket,
       to:
         ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_id}"
     )}
  end

  # ============================================
  # Events: Associate quotes to Piste
  # ============================================

  @impl true
  def handle_event("piste:add_to_last", _params, socket) do
    %{marked_quote_ids: marked, last_modified_piste_id: piste_id, pistes: pistes} = socket.assigns
    quote_ids = MapSet.to_list(marked)
    piste = Enum.find(pistes, &(&1.id == piste_id))

    case G.Piste2.add_quotes(piste_id, quote_ids) do
      {:ok, updated_piste} ->
        pistes = Enum.map(pistes, fn p -> if p.id == piste_id, do: updated_piste, else: p end)

        socket =
          socket
          |> assign(:pistes, pistes)
          |> assign(:marked_quote_ids, MapSet.new())
          |> put_flash(
            :info,
            gettext("%{count} quotes ajoutees a %{name}",
              count: length(quote_ids),
              name: piste.metadata["name"]
            )
          )

        {:noreply, socket}

      {:error, reason} ->
        Logger.error("Failed to add quotes to Piste: #{inspect(reason)}")
        {:noreply, put_flash(socket, :error, gettext("Erreur lors de l'ajout des quotes"))}
    end
  end

  @impl true
  def handle_event("piste:open_associate_modal", _params, socket) do
    {:noreply, assign(socket, :show_associate_modal, true)}
  end

  @impl true
  def handle_event("piste:close_associate_modal", _params, socket) do
    socket =
      socket
      |> assign(:show_associate_modal, false)
      |> assign(:associate_mode, :create)
      |> assign(:selected_piste_id, nil)

    {:noreply, socket}
  end

  @impl true
  def handle_event("piste:set_associate_mode", %{"mode" => mode}, socket) do
    mode_atom = if mode == "existing", do: :existing, else: :create
    {:noreply, assign(socket, :associate_mode, mode_atom)}
  end

  @impl true
  def handle_event("piste:select_for_associate", %{"id" => piste_id}, socket) do
    {:noreply, assign(socket, :selected_piste_id, piste_id)}
  end

  @impl true
  def handle_event("piste:confirm_associate", params, socket) do
    %{
      current_scope: scope,
      session_id: session_id,
      marked_quote_ids: marked,
      associate_mode: mode,
      pistes: pistes
    } = socket.assigns

    quote_ids = MapSet.to_list(marked)

    case mode do
      :create ->
        name = params["name"] || ""

        if String.trim(name) == "" do
          {:noreply, put_flash(socket, :error, gettext("Le nom de la Piste est requis"))}
        else
          case G.Piste2.create(session_id, name, quote_ids, scope) do
            {:ok, %{piste: piste}} ->
              socket =
                socket
                |> assign(:pistes, [piste | pistes])
                |> assign(:marked_quote_ids, MapSet.new())
                |> assign(:show_associate_modal, false)
                |> assign(:last_modified_piste_id, piste.id)
                |> put_flash(
                  :info,
                  gettext("Piste creee avec %{count} quotes", count: length(quote_ids))
                )

              {:noreply, socket}

            {:error, reason} ->
              Logger.error("Failed to create Piste: #{inspect(reason)}")

              {:noreply,
               put_flash(socket, :error, gettext("Erreur lors de la creation de la Piste"))}
          end
        end

      :existing ->
        piste_id = socket.assigns.selected_piste_id

        if is_nil(piste_id) do
          {:noreply, put_flash(socket, :error, gettext("Selectionnez une Piste"))}
        else
          piste = Enum.find(pistes, &(&1.id == piste_id))

          case G.Piste2.add_quotes(piste_id, quote_ids) do
            {:ok, updated_piste} ->
              pistes =
                Enum.map(pistes, fn p -> if p.id == piste_id, do: updated_piste, else: p end)

              socket =
                socket
                |> assign(:pistes, pistes)
                |> assign(:marked_quote_ids, MapSet.new())
                |> assign(:show_associate_modal, false)
                |> assign(:selected_piste_id, nil)
                |> assign(:last_modified_piste_id, piste_id)
                |> put_flash(
                  :info,
                  gettext("%{count} quotes ajoutees a %{name}",
                    count: length(quote_ids),
                    name: piste.metadata["name"]
                  )
                )

              {:noreply, socket}

            {:error, reason} ->
              Logger.error("Failed to add quotes to Piste: #{inspect(reason)}")
              {:noreply, put_flash(socket, :error, gettext("Erreur lors de l'ajout des quotes"))}
          end
        end
    end
  end

  # ============================================
  # Events: Phase 2 Testing Tools
  # ============================================

  @impl true
  def handle_event("piste:find_exceptions", _params, socket) do
    %{selected_piste: piste, current_scope: scope} = socket.assigns
    quote_ids = piste.metadata["quote_ids"] || []

    socket = assign(socket, :exceptions_loading, true)

    Task.async(fn ->
      result = Exceptions2.find(quote_ids, collection: scope.project.id, limit: 10)

      case result do
        {:ok, exceptions} -> {:ok, :exceptions, exceptions}
        {:error, _} -> {:ok, :exceptions, []}
      end
    end)

    {:noreply, socket}
  end

  @impl true
  def handle_event("piste:find_counter_examples", _params, socket) do
    %{selected_piste: piste, current_scope: scope} = socket.assigns
    quote_ids = piste.metadata["quote_ids"] || []

    socket = assign(socket, :counter_examples_loading, true)

    Task.async(fn ->
      result = CounterExamples2.find(quote_ids, collection: scope.project.id, limit: 10)

      case result do
        {:ok, counter_examples} -> {:ok, :counter_examples, counter_examples}
        {:error, _} -> {:ok, :counter_examples, []}
      end
    end)

    {:noreply, socket}
  end

  @impl true
  def handle_event("piste:analyze_geo", _params, socket) do
    %{selected_piste: piste, current_scope: scope} = socket.assigns
    quote_ids = piste.metadata["quote_ids"] || []

    socket = assign(socket, :geo_loading, true)

    Task.async(fn ->
      result = GeoDispersion2.analyze(quote_ids, collection: scope.project.id)

      case result do
        {:ok, geo_result} -> {:ok, :geo, geo_result}
        {:error, _} -> {:ok, :geo, nil}
      end
    end)

    {:noreply, socket}
  end

  @impl true
  def handle_event("piste:open_compare", _params, socket) do
    socket =
      socket
      |> assign(:compare_piste_id, "")
      |> put_flash(:info, gettext("Selectionnez une Piste a comparer dans la liste de gauche"))

    {:noreply, socket}
  end

  @impl true
  def handle_event("piste:select_compare_piste", %{"id" => piste_id}, socket) do
    %{selected_piste: current_piste} = socket.assigns

    cond do
      is_nil(current_piste) ->
        {:noreply, put_flash(socket, :error, gettext("Selectionnez d'abord une Piste"))}

      piste_id == current_piste.id ->
        {:noreply, put_flash(socket, :error, gettext("Selectionnez une Piste differente"))}

      true ->
        {:noreply, assign(socket, :compare_piste_id, piste_id)}
    end
  end

  @impl true
  def handle_event("piste:run_compare", _params, socket) do
    %{selected_piste: piste_a, compare_piste_id: piste_b_id, current_scope: scope} =
      socket.assigns

    quote_ids_a = piste_a.metadata["quote_ids"] || []
    piste_b = Enum.find(socket.assigns.pistes, &(&1.id == piste_b_id))
    quote_ids_b = piste_b.metadata["quote_ids"] || []

    socket = assign(socket, :comparison_loading, true)

    Task.async(fn ->
      result =
        PisteComparison2.compare(quote_ids_a, quote_ids_b, collection: scope.project.id)

      case result do
        {:ok, comparison} -> {:ok, :comparison, comparison}
        {:error, _} -> {:ok, :comparison, nil}
      end
    end)

    {:noreply, socket}
  end

  @impl true
  def handle_event("piste:close_tool_results", %{"tool" => tool}, socket) do
    socket =
      case tool do
        "exceptions" ->
          assign(socket, :exceptions_results, [])

        "counter_examples" ->
          assign(socket, :counter_examples_results, [])

        "geo" ->
          assign(socket, :geo_results, nil)

        "comparison" ->
          socket
          |> assign(:comparison_results, nil)
          |> assign(:compare_piste_id, nil)

        _ ->
          socket
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("piste:mark_as_tested", _params, socket) do
    %{selected_piste: piste, pistes: pistes, tools_used: tools} = socket.assigns

    test_results = %{
      "tested_at" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "tools_used" => MapSet.to_list(tools) |> Enum.map(&to_string/1)
    }

    case G.Piste2.mark_as_tested(piste.id, test_results) do
      {:ok, updated_piste} ->
        pistes =
          Enum.map(pistes, fn p ->
            if p.id == piste.id, do: updated_piste, else: p
          end)

        socket
        |> assign(:pistes, pistes)
        |> assign(:selected_piste, updated_piste)
        |> put_flash(:info, gettext("Piste marquee comme testee"))

      {:error, _} ->
        put_flash(socket, :error, gettext("Erreur lors du marquage"))
    end
    |> then(&{:noreply, &1})
  end

  # ============================================
  # Handle async task results
  # ============================================

  @impl true
  def handle_info({ref, {:ok, similar_quotes}}, socket) when is_reference(ref) do
    Process.demonitor(ref, [:flush])

    socket =
      socket
      |> assign(:similar_quotes, similar_quotes)
      |> assign(:similar_loading, false)

    {:noreply, socket}
  end

  @impl true
  def handle_info({ref, {:ok, :exceptions, results}}, socket) when is_reference(ref) do
    Process.demonitor(ref, [:flush])

    socket =
      socket
      |> assign(:exceptions_results, results)
      |> assign(:exceptions_loading, false)
      |> update(:tools_used, &MapSet.put(&1, :exceptions))

    {:noreply, socket}
  end

  @impl true
  def handle_info({ref, {:ok, :counter_examples, results}}, socket) when is_reference(ref) do
    Process.demonitor(ref, [:flush])

    socket =
      socket
      |> assign(:counter_examples_results, results)
      |> assign(:counter_examples_loading, false)
      |> update(:tools_used, &MapSet.put(&1, :counter_examples))

    {:noreply, socket}
  end

  @impl true
  def handle_info({ref, {:ok, :geo, result}}, socket) when is_reference(ref) do
    Process.demonitor(ref, [:flush])

    socket =
      socket
      |> assign(:geo_results, result)
      |> assign(:geo_loading, false)
      |> update(:tools_used, &MapSet.put(&1, :geo))

    {:noreply, socket}
  end

  @impl true
  def handle_info({ref, {:ok, :comparison, result}}, socket) when is_reference(ref) do
    Process.demonitor(ref, [:flush])

    socket =
      socket
      |> assign(:comparison_results, result)
      |> assign(:comparison_loading, false)
      |> update(:tools_used, &MapSet.put(&1, :comparison))

    {:noreply, socket}
  end

  @impl true
  def handle_info({ref, {:error, reason}}, socket) when is_reference(ref) do
    Process.demonitor(ref, [:flush])
    Logger.error("Similarity search failed: #{inspect(reason)}")

    socket =
      socket
      |> assign(:similar_quotes, [])
      |> assign(:similar_loading, false)
      |> put_flash(:error, gettext("Erreur lors de la recherche de similaires"))

    {:noreply, socket}
  end

  @impl true
  def handle_info({:DOWN, _ref, :process, _pid, _reason}, socket) do
    # Task crashed, handle gracefully
    socket =
      socket
      |> assign(:similar_loading, false)
      |> put_flash(:error, gettext("Erreur lors de la recherche"))

    {:noreply, socket}
  end

  # ============================================
  # Helpers for template
  # ============================================

  @doc """
  Returns the status badge class for a Piste.

  ## Example

      iex> piste_status_class("draft")
      "badge-warning"
  """
  def piste_status_class("draft"), do: "badge-warning"
  def piste_status_class("tested"), do: "badge-success"
  def piste_status_class("promoted"), do: "badge-primary"
  def piste_status_class(_), do: "badge-ghost"

  @doc """
  Returns the status label for a Piste.

  ## Example

      iex> piste_status_label("draft")
      "Brouillon"
  """
  def piste_status_label("draft"), do: gettext("Brouillon")
  def piste_status_label("tested"), do: gettext("Testee")
  def piste_status_label("promoted"), do: gettext("Promue")
  def piste_status_label(_), do: gettext("Inconnu")

  @doc """
  Formats a score as a percentage.

  ## Example

      iex> format_score(0.8765)
      "87.7%"
  """
  def format_score(score) when is_float(score) do
    "#{Float.round(score * 100, 1)}%"
  end

  def format_score(_), do: "-"

  @doc """
  Returns the paginated subset of rows for the current page.

  ## Example

      iex> paginated_rows(%{rows: [1,2,3,4,5], page: 1, per_page: 2})
      [1, 2]
  """
  def paginated_rows(assigns) do
    %{rows: rows, page: page, per_page: per_page} = assigns
    offset = (page - 1) * per_page
    Enum.slice(rows, offset, per_page)
  end

  @doc """
  Returns the last modified Piste from assigns.

  ## Example

      iex> last_modified_piste(%{pistes: pistes, last_modified_piste_id: id})
      %Node{...}
  """
  def last_modified_piste(%{pistes: _pistes, last_modified_piste_id: nil}), do: nil

  def last_modified_piste(%{pistes: pistes, last_modified_piste_id: id}) do
    Enum.find(pistes, &(&1.id == id))
  end

  @doc """
  Truncates a name to a maximum length with ellipsis.

  ## Example

      iex> truncate_name("Abandon territorial", 15)
      "Abandon territ..."
  """
  def truncate_name(nil, _max), do: ""
  def truncate_name(name, max) when byte_size(name) <= max, do: name

  def truncate_name(name, max) do
    String.slice(name, 0, max - 3) <> "..."
  end
end
