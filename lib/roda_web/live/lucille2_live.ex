defmodule RodaWeb.Lucille2Live do
  @moduledoc """
  NotebookLM-like interface for civic tech analysis.
  3-column layout: Sources / Discussion / Studio
  """
  use RodaWeb, :live_view

  alias Roda.{LLM, Debat, Repo}
  alias Roda.Graph, as: G
  alias Roda.Graph.{Node, MetadataNodes, MetadataEdges, Sources}

  require Logger

  def chat(), do: Debat.chat()
  def embedding(), do: Debat.embedding()

  @impl true
  def mount(%{"rapport_id" => rapport_id}, _session, socket) do
    %{current_scope: scope} = socket.assigns
    done_sources = Sources.list_done_sources(scope)
    rapports = Sources.list_rapports(scope, :name)

    case load_rapport(rapport_id) do
      {:ok, rapport} ->
        question = rapport.metadata["question"]
        content = rapport.metadata["raw"] || rapport.metadata["payload"]["content"]

        user_message = %{
          role: "user",
          content: question,
          id: System.unique_integer([:positive])
        }

        assistant_message = %{
          role: "assistant",
          content: content,
          id: System.unique_integer([:positive])
        }

        socket =
          socket
          |> assign(
            rapports: rapports,
            # Chat state
            messages: [user_message, assistant_message],
            streaming_content: "",
            is_streaming: false,
            input_value: nil,
            # Pipeline state
            step: nil,
            step_data: %{},
            question: nil,
            rapport_id: rapport_id,
            # Active module for Discussion panel
            active_module: :rapport,
            # Modal state
            selected_module: nil,
            selected_template: nil,
            template_prompt: "",
            # Sources
            done_sources: done_sources,
            # Analysis state
            pending_analysis: nil,
            selected_analysis: nil
          )
          |> assign_analysis()
          |> assign_prompt()

        {:ok, socket}

      {:error, :not_found} ->
        socket =
          socket
          |> push_navigate(
            to: ~p"/orgas/#{scope.organisation}/projects/#{scope.project}/lucille2"
          )

        {:ok, socket}
    end
  end

  @impl true
  def mount(_params, _session, socket) do
    %{current_scope: scope} = socket.assigns

    done_sources = Sources.list_done_sources(scope)

    socket =
      socket
      |> assign(
        # Chat state
        messages: [],
        streaming_content: "",
        is_streaming: false,
        input_value: nil,
        # Pipeline state
        step: nil,
        step_data: %{},
        question: nil,
        rapport_id: nil,
        # Active module for Discussion panel
        active_module: :chat,
        # Modal state
        selected_module: nil,
        selected_template: nil,
        template_prompt: "",
        # Sources
        done_sources: done_sources,
        # Analysis state
        pending_analysis: nil,
        selected_analysis: nil,
        analysis: [],
        rapports: []
      )
      |> assign_prompt()

    {:ok, socket}
  end

  defp assign_prompt(socket) do
    assign(socket,
      prompt_title: "",
      prompt_form: to_form(%{prompt: ""})
    )
  end

  defp assign_analysis(socket) do
    ass = socket.assigns

    analysis =
      case ass.rapport_id do
        nil ->
          []

        rapport_id ->
          Sources.list_analysis(rapport_id)
      end

    assign(socket, analysis: analysis)
  end

  @impl true
  def handle_event(
        "analysis:title:edit",
        %{"analysis_id" => analysis_id, "title" => title},
        socket
      ) do
    socket =
      case Repo.get(G.Node, analysis_id) do
        nil ->
          socket

        analysis ->
          case G.Node.changeset(analysis, G.MetadataNodes.Analysis, metadata: %{title: title}) do
            %{valivad?: true} = changeset -> Repo.update!(changeset)
            _ -> analysis
          end

          socket
      end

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
      |> assign(:active_module, :analysis)

    {:noreply, socket}
  end

  # ============================================
  # Events: Report generation
  # ============================================

  @impl true
  def handle_event(
        "generate_analysis",
        %{"prompt" => prompt} = prompt_params,
        socket
      ) do
    socket =
      if String.trim(prompt) == "" do
        put_flash(socket, :error, gettext("Please enter a prompt"))
      else
        user_message = %{
          role: "user",
          content: prompt,
          id: System.unique_integer([:positive])
        }

        %{current_scope: scope} = ass = socket.assigns

        # Charger le contenu du rapport parent
        {:ok, rapport} = load_rapport(ass.rapport_id)
        rapport_content = rapport.metadata["raw"] || rapport.metadata["payload"]["content"]

        socket =
          socket
          |> assign(messages: [user_message])
          |> assign(:question, prompt)
          |> assign(:is_streaming, true)
          |> assign(step: :analyzing, active_module: :chat)
          |> assign(:selected_template, nil)
          |> assign(:template_prompt, "")
          |> assign(:pending_analysis, %{title: ass.prompt_title, type: ass.selected_module})
          |> push_event("close:modal", %{id: "customize-modal"})

        pid = self()

        Task.start(fn ->
          run_analysis_pipeline(
            pid,
            Repo.get(G.Node, ass.rapport_id),
            ass.selected_module,
            scope,
            prompt_params
          )
        end)

        socket
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("generate_rapport", %{"message" => message}, socket) do
    if String.trim(message) == "" do
      put_flash(socket, :error, gettext("Please enter a prompt"))
    else
      user_message = %{
        role: "user",
        content: message,
        id: System.unique_integer([:positive])
      }

      scope = socket.assigns.current_scope

      socket =
        socket
        |> assign(:messages, socket.assigns.messages ++ [user_message])
        |> assign(:question, message)
        |> assign(:is_streaming, true)
        |> assign(:step, :analyzing)
        |> assign(:input_value, nil)

      pid = self()

      Task.start(fn ->
        run_pipeline(pid, message, scope)
      end)

      {:noreply, socket}
    end
  end

  defp run_analysis_pipeline(pid, %Node{} = rapport_node, analysis_type, scope, prompt_params) do
    %{"prompt" => prompt} = prompt_params
    send(pid, {:step, :analyzing})

    # send(pid, {:step_data, :questions, question})
    # {prompt, schema} = Roda.Prompt.query_reformulation_for_embeddings(question)
    provider_chat = Roda.Providers.get_provider_by_organization(scope.organization)
    # provider_embedding =
    #   Roda.Providers.get_provider_by_organization(scope.organization, "embedding")
    #
    # {:ok, %{object: reformulation_to_embed}} = LLM.generate_object(provider_chat, prompt, schema)
    # send(pid, {:step, :embedding})
    # {:ok, %{object: reformulation_embeddings}} =
    #   LLM.embeddings(provider_embedding, reformulation_to_embed)
    # send(pid, {:step, :searching})
    #
    # ids =
    #   Enum.flat_map(reformulation_embeddings, fn embedding ->
    #     {:ok, %{body: %{"result" => result}}} =
    #       Qdrant.search_points(scope.project.id, %{vector: embedding, limit: 10000})
    #
    #     result
    #   end)
    #   |> Enum.filter(&(&1["score"] > 0.45))
    #   |> Enum.map(& &1["id"])
    #   |> Enum.uniq()

    ids = rapport_node.metadata["ids"]

    quotes =
      Roda.Graph.Themes.get_quote_by_ids(ids)
      |> Enum.map(fn %{quote: quote, region: region} ->
        "\"#{quote}\" (#{region})"
      end)
      |> Enum.join("\n")

    prompt_to_send = """
    #{prompt}

    <data_to_analyse>
    #{quotes}
    </data_to_analyse>
    """

    case LLM.chat_completion_stream(provider_chat, [%{role: "user", content: prompt_to_send}]) do
      stream when is_function(stream) ->
        stream
        |> Enum.each(fn
          {:chunk, text} ->
            send(pid, {:append_chunk, text})

          {:done} ->
            send(pid, {:stream_complete, %{ids: ids, scope: scope, prompt_params: prompt_params}})

          {:error, reason} ->
            send(pid, {:stream_error, reason})
        end)

      {:error, reason} ->
        Logger.error("#{inspect(reason)}")
        send(pid, {:stream_error, reason})
    end
  end

  defp run_pipeline(pid, message_text, scope) do
    send(pid, {:step, :analyzing})

    case search_themes(message_text, scope.organization.id) do
      %{"themes" => themes, "answers" => answers, "questions" => questions_ai} ->
        send(pid, {:step_data, :themes, themes})
        send(pid, {:step_data, :questions, questions_ai})

        # Step 2: Generate embeddings
        send(pid, {:step, :embedding})

        themes_ids = Roda.Graph.Themes.find_in(themes, scope.organization.id)
        project_id = scope.project.id

        qdrant_ids =
          case LLM.embeddings(embedding(), answers) do
            {:ok, embeddings_response} ->
              Enum.flat_map(embeddings_response, fn item ->
                case Qdrant.search_points(project_id, %{vector: item["embedding"], limit: 1000}) do
                  {:ok, %{body: %{"result" => result}}} ->
                    result
                    |> Enum.filter(&(&1["score"] > 0.3))
                    |> Enum.map(& &1["id"])

                  _ ->
                    []
                end
              end)

            {:error, _reason} ->
              []
          end

        # Step 3: Search testimonies
        send(pid, {:step, :searching})

        ids =
          Enum.uniq(themes_ids ++ qdrant_ids)
          |> Enum.take(3500)

        quotes = Roda.Graph.Themes.get_quote_by_ids(ids)
        send(pid, {:step_data, :quotes_count, length(quotes)})

        # Step 4: Generate response with streaming
        send(pid, {:step, :generating})

        prompt = Roda.Prompt.final_prompt_structured(message_text, questions_ai, quotes)
        provider = chat()

        case LLM.chat_completion_stream(provider, [%{role: "user", content: prompt}]) do
          stream when is_function(stream) ->
            stream
            |> Enum.each(fn
              {:chunk, text} -> send(pid, {:append_chunk, text})
              {:done} -> send(pid, {:stream_complete, %{ids: ids, scope: scope}})
              {:error, reason} -> send(pid, {:stream_error, reason})
            end)

          {:error, reason} ->
            Logger.error("#{inspect(reason)}")
            send(pid, {:stream_error, reason})
        end

      _ ->
        send(pid, {:stream_error, :analysis_failed})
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
    updated_content = socket.assigns.streaming_content <> text
    {:noreply, assign(socket, :streaming_content, updated_content)}
  end

  @impl true
  def handle_info({:stream_complete, params}, socket) do
    ass = socket.assigns
    content = ass.streaming_content
    %{prompt_params: prompt_params} = params

    if ass.rapport_id == nil do
      # === CAS RAPPORT ===
      [group_node] = Node.get_all_by_type(MetadataNodes.Group)

      with true <- content != "",
           {:ok, %{rapport: rapport_node}} <-
             Roda.Graph.Transaction.add_rapport(
               %{raw: content, question: ass.question, ids: params.ids},
               group_node,
               params.scope.organization.id
             ) do
        # Transform to JSON in background
        Task.start(fn ->
          transform_to_json(rapport_node, content)
        end)

        socket =
          socket
          |> assign(:streaming_content, "")
          |> assign(:is_streaming, false)
          |> assign(:step, nil)
          |> assign(:step_data, %{})
          |> push_navigate(
            to:
              ~p"/orgas/#{params.scope.organization}/projects/#{params.scope.project}/lucille2/#{rapport_node.id}"
          )

        {:noreply, socket}
      else
        _ ->
          socket =
            socket
            |> assign(:is_streaming, false)
            |> assign(:streaming_content, "")

          {:noreply, socket}
      end
    else
      # === CAS ANALYSIS ===
      with true <- content != "",
           rapport_node <- Repo.get(G.Node, ass.rapport_id),
           {:ok, %{analysis: analysis_node}} <-
             Roda.Graph.Transaction.add_analysis(
               %{
                 content: content,
                 title: prompt_params["prompt_title"],
                 prompt: prompt_params["prompt"],
                 payload: %{},
                 type: "text",
                 ids: params.ids
               },
               rapport_node,
               params.scope
             ) do
        socket =
          socket
          # |> assign(:messages, ass.messages ++ [assistant_message])
          |> assign(:streaming_content, "")
          |> assign(
            is_streaming: false,
            active_module: :analysis,
            selected_analysis: Repo.get(G.Node, analysis_node.id)
          )
          |> assign(:step, nil)
          |> assign(:step_data, %{})
          |> assign(:pending_analysis, nil)
          |> assign_analysis()

        {:noreply, socket}
      else
        _ ->
          socket =
            socket
            |> assign(:is_streaming, false)
            |> assign(:streaming_content, "")

          {:noreply, socket}
      end
    end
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

  defp load_rapport(rapport_id) do
    case Repo.get(Node, rapport_id) do
      nil -> {:error, :not_found}
      %Node{type: "rapport"} = node -> {:ok, node}
      _ -> {:error, :not_found}
    end
  end

  defp transform_to_json(rapport_node, content) do
    provider = chat()
    prompt = transform_prompt(content)
    response = LLM.generate_object(provider, prompt, report_schema())

    case response do
      {:ok, %ReqLLM.Response{object: object}} ->
        Node.node_changeset(rapport_node, MetadataNodes.Rapport, metadata: %{payload: object})
        |> Repo.update!()

        Logger.info("Rapport saved with structured JSON")

      {:error, reason} ->
        Logger.error("Failed to transform to JSON: #{inspect(reason)}, saved raw content")
    end
  end

  defp transform_prompt(content) do
    """
    Transforme ce content en JSON structuré. Ne prends pas en compte la partie conclusion. Extrait les informations suivantes :

    Content:
    #{content}
    """
  end

  defp search_themes(user_question, orga_id) do
    prompt = """
    Tu es un expert en analyse de consultations citoyennes (type Grand Débat National).

    QUESTION UTILISATEUR : "#{user_question}"

    TÂCHE :
    1. **themes** : Identifie 3-10 thèmes pertinents UNIQUEMENT parmi ceux listés ci-dessous.
    2. **questions** :
    - Génère 3-5 reformulations de la question qui capturent différents angles :
      - Une version plus détaillée et explicite
      - Une version avec synonymes et termes connexes
      - Une version qui explicite le contexte implicite
    3. **answers** :
    - Génère 3-5 contributions citoyennes PROBABLES qu'on pourrait trouver dans un rapport de débat public
    - Écris comme un citoyen lambda qui s'exprime en réunion publique
    - Phrases courtes, opinions directes, ton oral
    - Pas d'analyse, pas de langage académique
    - Exemples de style : "Il faudrait que...", "Moi je pense que...", "Le problème c'est que...", "On devrait pouvoir..."


    THÈMES DISPONIBLES :
    #{fetch_top_concepts_and_themes(orga_id)}
    """

    provider = chat()

    schema = %{
      type: "object",
      properties: %{
        themes: %{
          type: "array",
          items: %{type: "string"},
          minItems: 3,
          maxItems: 10
        },
        questions: %{
          type: "array",
          items: %{type: "string"},
          minItems: 1,
          maxItems: 3
        },
        answers: %{
          type: "array",
          items: %{type: "string"},
          minItems: 1,
          maxItems: 3
        }
      },
      required: ["themes", "questions", "answers"],
      additionalProperties: false
    }

    case ReqLLM.generate_object(
           "#{provider.provider_type}:#{provider.model}",
           prompt,
           schema,
           api_key: provider.api_key,
           temperature: 0.2
         ) do
      {:ok, %ReqLLM.Response{object: object}} -> object
      {:error, _reason} -> [user_question]
    end
  end

  defp fetch_top_concepts_and_themes(orga_id) do
    themes =
      Sources.top_values(
        MetadataEdges.IsMainThemeOf,
        "theme",
        orga_id,
        limit: 0
      )

    themes <>
      Sources.top_values(
        MetadataEdges.IsSubthemeOf,
        "theme",
        orga_id,
        limit: 0
      )
  end

  defp report_schema do
    %{
      type: "object",
      properties: %{
        themes: %{
          type: "array",
          items: %{
            type: "object",
            properties: %{
              theme: %{type: "string"},
              description: %{type: "string"}
            },
            required: ["theme", "description"],
            additionalProperties: false
          },
          minItems: 4,
          maxItems: 10
        },
        polarite: %{
          type: "object",
          properties: %{
            consensus: %{
              type: "array",
              items: %{
                type: "object",
                properties: %{
                  titre: %{type: "string"},
                  description: %{type: "string"}
                },
                required: ["titre", "description"],
                additionalProperties: false
              },
              minItems: 1,
              maxItems: 3
            },
            clivages: %{
              type: "array",
              items: %{
                type: "object",
                properties: %{
                  titre: %{type: "string"},
                  description: %{type: "string"}
                },
                required: ["titre", "description"],
                additionalProperties: false
              },
              minItems: 1,
              maxItems: 3
            }
          },
          required: ["consensus", "clivages"],
          additionalProperties: false
        },
        idees_majoritaires: %{
          type: "array",
          items: %{
            type: "object",
            properties: %{
              titre: %{type: "string"},
              description: %{type: "string"},
              frequence: %{type: "string", enum: ["très fréquent", "fréquent", "mentionné"]}
            },
            required: ["titre", "description", "frequence"],
            additionalProperties: false
          },
          minItems: 3,
          maxItems: 6
        }
      },
      required: ["themes", "polarite", "idees_majoritaires"],
      additionalProperties: false
    }
  end

  defp step_label(:analyzing), do: gettext("Analyzing question...")
  defp step_label(:embedding), do: gettext("Semantic search...")
  defp step_label(:searching), do: gettext("Retrieving testimonies...")
  defp step_label(:generating), do: gettext("Generating response...")
  defp step_label(_), do: ""

  # ============================================
  # Render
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
