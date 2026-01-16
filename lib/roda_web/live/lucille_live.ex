defmodule RodaWeb.LucilleLive do
  use RodaWeb, :live_view

  alias Roda.{LLM, Debat, Repo}
  alias Roda.Graph.{MetadataEdges, Node, MetadataNodes}

  require Logger

  @impl true
  def mount(%{"rapport_id" => rapport_id}, _session, socket) do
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
            is_streaming: false,
            input_value: nil,
            messages: [user_message, assistant_message],
            streaming_content: "",
            step: nil,
            step_data: %{},
            rapport_id: rapport_id,
            result_object: nil
          )

        {:ok, socket}

      {:error, :not_found} ->
        socket =
          socket
          |> put_flash(:error, gettext("Rapport not found"))
          |> assign(
            is_streaming: false,
            input_value: nil,
            messages: [],
            streaming_content: "",
            step: nil,
            step_data: %{},
            rapport_id: nil,
            result_object: nil
          )

        {:ok, socket}
    end
  end

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(
        is_streaming: false,
        input_value: nil,
        messages: [],
        streaming_content: "",
        step: nil,
        step_data: %{},
        rapport_id: nil,
        result_object: nil
      )

    {:ok, socket}
  end

  defp load_rapport(rapport_id) do
    case Repo.get(Node, rapport_id) do
      nil -> {:error, :not_found}
      %Node{type: "rapport"} = node -> {:ok, node}
      _ -> {:error, :not_found}
    end
  end

  def embedding(), do: Debat.embedding()
  def chat(), do: Debat.chat()

  @impl true
  def handle_event("send_message", %{"message" => message_text}, socket) do
    if String.trim(message_text) == "" do
      {:noreply, socket}
    else
      user_message = %{
        role: "user",
        content: message_text,
        id: System.unique_integer([:positive])
      }

      socket =
        socket
        |> assign(:messages, socket.assigns.messages ++ [user_message])
        |> assign(:question, message_text)
        |> assign(:is_streaming, true)
        |> assign(:step, :analyzing)
        |> assign(:input_value, nil)

      pid = self()

      Task.start(fn ->
        run_pipeline(pid, message_text)
      end)

      {:noreply, socket}
    end
  end

  defp run_pipeline(pid, message_text) do
    # Step 1: Analyze question and extract themes
    send(pid, {:step, :analyzing})

    case search_themes(message_text) do
      %{"themes" => themes, "answers" => answers, "questions" => questions_ai} ->
        send(pid, {:step_data, :themes, themes})
        send(pid, {:step_data, :questions, questions_ai})

        # Step 2: Generate embeddings
        send(pid, {:step, :embedding})

        themes_ids = Roda.Graph.Themes.find_in(themes, "019a53b2-d658-7648-9a60-23968146ccd3")
        project_id = "019a7d23-0786-7bc4-ba87-1383094bafe6"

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
              {:done} -> send(pid, {:stream_complete, ids})
              {:error, reason} -> send(pid, {:generation_error, reason})
            end)

          {:error, reason} ->
            Logger.error("#{inspect(reason)}")
            send(pid, {:generation_error, reason})
        end

      _ ->
        send(pid, {:generation_error, :analysis_failed})
    end
  end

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
  def handle_info({:stream_complete, ids}, socket) do
    ass = socket.assigns
    content = ass.streaming_content
    [group_node] = Node.get_all_by_type(MetadataNodes.Group)

    with true <- content != "",
         {:ok, %{rapport: rapport_node}} <-
           Roda.Graph.Transaction.add_rapport(
             %{raw: content, question: ass.question, ids: ids},
             group_node,
             "019a53b2-d658-7648-9a60-23968146ccd3"
           ) do
      assistant_message = %{
        role: "assistant",
        content: content,
        id: System.unique_integer([:positive])
      }

      # Step 5: Transform to JSON in separate process (fire and forget)
      Task.start(fn ->
        transform_to_json(group_node, rapport_node, content, ass.question, ids)
      end)

      socket =
        socket
        |> assign(:messages, socket.assigns.messages ++ [assistant_message])
        |> assign(:streaming_content, "")
        |> assign(:is_streaming, false)
        |> assign(:step, nil)
        |> assign(:step_data, %{})

      {:noreply, socket}
    else
      _ ->
        {:noreply, assign(socket, :is_streaming, false)}
    end
  end

  def transform_prompt(content) do
    """
    Transforme ce content en JSON structuré. Ne prends pas en compte la partie conclucsion. Extrait les informations suivantes :

    Content:
    #{content}
    """
  end

  defp transform_to_json(group_node, rapport_node, content, question, ids) do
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

  @impl true
  def handle_info({:generation_error, reason}, socket) do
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
      |> put_flash(:error, error_message)

    {:noreply, socket}
  end

  defp compute_stats(quotes) do
    total = length(quotes)

    by_region =
      quotes
      |> Enum.group_by(& &1.region)
      |> Enum.map(fn {region, list} ->
        count = length(list)

        %{
          region: region || "Non renseigné",
          count: count,
          percent: Float.round(count * 100 / max(total, 1), 1)
        }
      end)
      |> Enum.sort_by(& &1.count, :desc)
      |> Enum.take(10)

    by_department =
      quotes
      |> Enum.group_by(& &1.department)
      |> Enum.map(fn {dept, list} ->
        count = length(list)

        %{
          department: dept || "Non renseigné",
          count: count,
          percent: Float.round(count * 100 / max(total, 1), 1)
        }
      end)
      |> Enum.sort_by(& &1.count, :desc)
      |> Enum.take(10)

    by_city =
      quotes
      |> Enum.group_by(& &1.city)
      |> Enum.map(fn {city, list} ->
        count = length(list)

        %{
          city: city || "Non renseigné",
          count: count,
          percent: Float.round(count * 100 / max(total, 1), 1)
        }
      end)
      |> Enum.sort_by(& &1.count, :desc)
      |> Enum.take(10)

    %{
      total: total,
      by_region: by_region,
      by_department: by_department,
      by_city: by_city
    }
  end

  defp format_stats(stats) do
    region_stats =
      stats.by_region
      |> Enum.map(fn %{region: r, count: c, percent: p} -> "- #{r}: #{c} (#{p}%)" end)
      |> Enum.join("\n")

    department_stats =
      stats.by_department
      |> Enum.map(fn %{department: d, count: c, percent: p} -> "- #{d}: #{c} (#{p}%)" end)
      |> Enum.join("\n")

    city_stats =
      stats.by_city
      |> Enum.map(fn %{city: c, count: cnt, percent: p} -> "- #{c}: #{cnt} (#{p}%)" end)
      |> Enum.join("\n")

    """
    ### Total: #{stats.total} témoignages

    ### Par région (top 10):
    #{region_stats}

    ### Par département (top 10):
    #{department_stats}

    ### Par ville (top 10):
    #{city_stats}
    """
  end

  # Fonction qui fait le call LLM pour obtenir la liste des mots-clés
  defp search_themes(user_question) do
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
    #{fetch_top_concepts_and_themes()}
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

    ss =
      ReqLLM.generate_object(
        "#{provider.provider_type}:#{provider.model}",
        prompt,
        schema,
        api_key: provider.api_key,
        temperature: 0.2
      )

    case ss do
      {:ok, %ReqLLM.Response{object: object}} -> object
      {:error, _reason} -> [user_question]
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <RodaWeb.Layouts.page
      flash={@flash}
      current="orgas"
      scope={@current_scope}
    >
      <RodaWeb.Layouts.page_content>
        <!-- Step indicator -->
        <div :if={@step && @step != :done} class="mb-4">
          <div class="flex items-center gap-2 text-sm text-base-content/70">
            <span class="loading loading-spinner loading-sm"></span>
            <span>{step_label(@step)}</span>
            <span :if={@step_data[:themes]} class="badge badge-ghost badge-sm">
              {length(@step_data[:themes])} {gettext("themes")}
            </span>
            <span :if={@step_data[:quotes_count]} class="badge badge-ghost badge-sm">
              {@step_data[:quotes_count]} {gettext("testimonies")}
            </span>
          </div>
        </div>
        
    <!-- Messages area -->
        <div class="overflow-y-auto space-y-4 mb-4" id="messages-container">
          <%= for message <- @messages do %>
            <div class={[
              "chat",
              if(message.role == "user", do: "chat-end", else: "chat-start")
            ]}>
              <div
                id={"message-#{message.id}"}
                class="chat-bubble prose prose-sm max-w-none"
                phx-hook="MarkdownCitations"
                data-content={message.content}
                data-citation-map="{}"
                data-modals-html=""
              >
              </div>
            </div>
          <% end %>
          
    <!-- Streaming Message -->
          <%= if @is_streaming && @streaming_content != "" do %>
            <div class="chat chat-start">
              <div
                id="ia-streaming-content"
                class="chat-bubble prose prose-sm max-w-none"
                phx-hook="MarkdownCitations"
                data-content={@streaming_content}
                data-citation-map="{}"
                data-modals-html=""
                phx-update="ignore"
              >
                <span class="loading loading-dots loading-xs"></span>
              </div>
            </div>
          <% end %>
        </div>
        
    <!-- Input form -->
        <form phx-submit="send_message" class="flex space-x-2 items-center mt-4 mb-4">
          <div class="flex gap-2 flex-1">
            <.input
              type="textarea"
              name="message"
              value={@input_value}
              placeholder={gettext("Type your message...")}
              disabled={@is_streaming}
              class="bg-base-200 w-full textarea rounded-xl"
              cols="10"
            />
          </div>
          <.button
            class="btn btn-primary"
            disabled={@is_streaming}
          >
            <%= if @is_streaming do %>
              <span class="loading loading-spinner"></span>
            <% else %>
              {gettext("Send")}
            <% end %>
          </.button>
        </form>
      </RodaWeb.Layouts.page_content>
    </RodaWeb.Layouts.page>
    """
  end

  defp step_label(:analyzing), do: gettext("Analyzing question...")
  defp step_label(:embedding), do: gettext("Semantic search...")
  defp step_label(:searching), do: gettext("Retrieving testimonies...")
  defp step_label(:generating), do: gettext("Generating response...")
  defp step_label(_), do: ""

  def report_schema do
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

  def fetch_top_concepts_and_themes() do
    themes =
      Roda.Graph.Sources.top_values(
        MetadataEdges.IsMainThemeOf,
        "theme",
        "019a53b2-d658-7648-9a60-23968146ccd3",
        limit: 0
      )

    themes <>
      Roda.Graph.Sources.top_values(
        MetadataEdges.IsSubthemeOf,
        "theme",
        "019a53b2-d658-7648-9a60-23968146ccd3",
        limit: 0
      )
  end
end
