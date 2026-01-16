defmodule Roda.Workers.Turn3Worker do
  @moduledoc """
  Handles Turn 3 of the analysis pipeline - extracting exploration concepts from the generated report.

  This worker runs asynchronously after an analysis has been created (Turn 2 completed).
  It analyzes the generated report to identify key concepts worth exploring, then executes
  tools to generate interactive filters for the UI.

  ## Technical Debt

  - TLDR: Consider adding telemetry events for monitoring Turn 3 execution time
  - TLDR: May need rate limiting if many analyses are created simultaneously
  """

  use Oban.Worker,
    queue: :default,
    max_attempts: 3,
    unique: [period: 300, fields: [:args], keys: [:analysis_id]]

  alias Roda.{Repo, LLM, Providers}
  alias Roda.Graph.{Node, MetadataNodes}
  alias Roda.Organizations.Organization
  alias Roda.Analysis.Orchestrator

  require Logger

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"analysis_id" => analysis_id, "scope" => scope_data}}) do
    Logger.info("Turn3Worker: Starting for analysis #{analysis_id}")

    with {:ok, analysis_node} <- get_analysis_node(analysis_id),
         :ok <- verify_status_complete(analysis_node),
         {:ok, organization} <- get_organization(scope_data["organization_id"]),
         {:ok, provider_chat} <- get_provider(organization, "chat"),
         {:ok, provider_embedding} <- get_provider(organization, "embedding"),
         {:ok, turn3_prompt} <- build_turn3_prompt(analysis_node),
         {:ok, turn3_result} <- run_turn3(provider_chat, turn3_prompt),
         {:ok, tool_results} <-
           execute_turn3_tools(
             turn3_result,
             provider_embedding,
             analysis_node,
             scope_data["collection"]
           ),
         {:ok, _updated_node} <-
           update_analysis_with_explore_data(analysis_node, turn3_result, tool_results) do
      Logger.info("Turn3Worker: Successfully completed for analysis #{analysis_id}")
      :ok
    else
      {:error, reason} = error ->
        Logger.error("Turn3Worker: Failed for analysis #{analysis_id}: #{inspect(reason)}")
        error
    end
  end

  # Gets the analysis node from the database.
  defp get_analysis_node(analysis_id) do
    case Repo.get(Node, analysis_id) do
      nil ->
        {:error, :analysis_not_found}

      %Node{type: "analysis"} = node ->
        {:ok, node}

      _other ->
        {:error, :invalid_node_type}
    end
  end

  # Verifies the analysis has status "complete" before running Turn 3.
  # Turn 3 should only run on fully completed analyses.
  defp verify_status_complete(%Node{metadata: %{"status" => "complete"}}), do: :ok

  defp verify_status_complete(%Node{metadata: %{"status" => status}}) do
    Logger.warning("Turn3Worker: Analysis status is '#{status}', expected 'complete'. Skipping.")
    {:error, :analysis_not_complete}
  end

  defp verify_status_complete(_), do: {:error, :missing_status}

  # Gets the organization from the database.
  defp get_organization(org_id) do
    case Repo.get(Organization, org_id) do
      nil -> {:error, :organization_not_found}
      org -> {:ok, org}
    end
  end

  # Gets a provider by organization and type.
  defp get_provider(%Organization{} = organization, provider_type) do
    case Providers.get_provider_by_organization(organization, provider_type) do
      nil -> {:error, {:provider_not_found, provider_type}}
      provider -> {:ok, provider}
    end
  end

  # Builds the Turn 3 prompt from the analysis node metadata.
  # Extracts the original user prompt and generated report content from the analysis node.
  defp build_turn3_prompt(%Node{metadata: metadata}) do
    user_prompt = metadata["prompt"] || ""
    report_content = metadata["content"] || ""

    if user_prompt == "" or report_content == "" do
      {:error, :missing_prompt_or_content}
    else
      prompt = """
      # Rôle

      Tu es un assistant spécialisé dans l'exploration de données textuelles.
      Tu aides les utilisateurs à approfondir leur compréhension d'un rapport d'analyse.

      # Contexte

      Un rapport d'analyse a été généré à partir de témoignages citoyens.
      L'utilisateur souhaite maintenant explorer les données de manière interactive.

      ## Demande initiale de l'utilisateur
      #{user_prompt}

      ## Rapport généré
      #{report_content}

      # Ta mission

      Identifie les **concepts clés** mentionnés dans le rapport qui mériteraient
      une exploration approfondie. Pour chaque concept, propose une analyse
      quantitative via les outils disponibles.

      # Outils disponibles
      #{tools_description()}

      # Contraintes

      - Maximum 5 concepts
      - Chaque concept doit être explicitement mentionné dans le rapport
      - Les tool_calls doivent permettre de quantifier ce concept dans les données
      - Privilégie les concepts qui apporteront un éclairage nouveau (pas de redondance avec l'analyse existante)
      """

      {:ok, prompt}
    end
  end

  # Returns the description of available tools for Turn 3.
  defp tools_description do
    Orchestrator.available_tools()
    |> Enum.map(& &1.description())
    |> Enum.join("\n\n")
  end

  # Runs Turn 3 LLM call to extract exploration concepts and tool calls.
  defp run_turn3(provider, prompt) do
    case LLM.generate_object(provider, prompt, turn3_schema()) do
      {:ok, %{object: result}} ->
        {:ok, normalize_turn3_result(result)}

      {:error, reason} ->
        {:error, {:llm_error, reason}}
    end
  end

  # Returns the JSON schema for Turn 3 structured output.
  defp turn3_schema do
    %{
      type: "object",
      additionalProperties: false,
      properties: %{
        concepts: %{
          type: "array",
          description: "Concepts clés extraits du rapport pour exploration",
          items: %{
            type: "object",
            additionalProperties: false,
            properties: %{
              label: %{
                type: "string",
                description: "Nom court du concept (ex: 'GAFAM', 'classes moyennes')"
              },
              description: %{
                type: "string",
                description: "Pourquoi ce concept est intéressant à explorer"
              },
              quote_from_report: %{
                type: "string",
                description: "Citation du rapport mentionnant ce concept"
              }
            },
            required: ["label", "description", "quote_from_report"]
          }
        },
        tool_calls: %{
          type: "array",
          description:
            "Analyses suggérées pour explorer ces concepts. Utilise opinion_polarization pour des sujets avec 3+ positions distinctes, opinion_distribution pour des sujets binaires (pour/contre).",
          items: %{
            type: "object",
            additionalProperties: false,
            properties: %{
              tool: %{
                type: "string",
                enum: ["opinion_polarization", "opinion_distribution"],
                description:
                  "opinion_polarization pour multi-pôles (ex: 3 courants politiques), opinion_distribution pour binaire (pour/contre)"
              },
              args: %{
                type: "object",
                additionalProperties: false,
                description:
                  "IMPORTANT: Remplis TOUS les champs. Pour opinion_polarization: remplis poles, laisse pour_phrase/contre_phrase vides. Pour opinion_distribution: remplis pour_phrase/contre_phrase, laisse poles vide [].",
                properties: %{
                  topic: %{
                    type: "string",
                    description: "Le sujet analysé (ex: 'fiscalité', 'transition écologique')"
                  },
                  poles: %{
                    type: "array",
                    description:
                      "Pour opinion_polarization: 3-5 pôles avec label et phrase. Pour opinion_distribution: laisser [] vide.",
                    items: %{
                      type: "object",
                      additionalProperties: false,
                      properties: %{
                        label: %{type: "string", description: "Nom court du pôle"},
                        phrase: %{type: "string", description: "Phrase représentative de ce pôle"}
                      },
                      required: ["label", "phrase"]
                    }
                  },
                  pour_phrase: %{
                    type: "string",
                    description:
                      "Pour opinion_distribution: phrase représentant la position 'pour'. Pour opinion_polarization: laisser vide ''."
                  },
                  contre_phrase: %{
                    type: "string",
                    description:
                      "Pour opinion_distribution: phrase représentant la position 'contre'. Pour opinion_polarization: laisser vide ''."
                  }
                },
                required: ["topic", "poles", "pour_phrase", "contre_phrase"]
              }
            },
            required: ["tool", "args"]
          }
        }
      },
      required: ["concepts", "tool_calls"]
    }
  end

  # Normalizes the Turn 3 result from the LLM into Elixir-friendly format.
  defp normalize_turn3_result(result) do
    %{
      concepts: result["concepts"] || [],
      tool_calls:
        Enum.map(result["tool_calls"] || [], fn tc ->
          %{
            tool: tc["tool"],
            args: normalize_tool_args(tc["tool"], tc["args"])
          }
        end)
    }
  end

  # Normalizes tool arguments based on the tool type.
  defp normalize_tool_args("opinion_polarization", args) do
    %{
      topic: args["topic"],
      poles:
        Enum.map(args["poles"] || [], fn p ->
          %{label: p["label"], phrase: p["phrase"]}
        end)
    }
  end

  defp normalize_tool_args("opinion_distribution", args) do
    %{
      topic: args["topic"],
      pour_phrase: args["pour_phrase"],
      contre_phrase: args["contre_phrase"]
    }
  end

  defp normalize_tool_args(_tool, args), do: args

  # Executes the Turn 3 tool calls in parallel.
  # Uses the orchestrator's execute_tools_parallel to run the suggested explorations.
  defp execute_turn3_tools(
         %{tool_calls: tool_calls},
         provider_embedding,
         analysis_node,
         collection
       ) do
    ids = analysis_node.metadata["ids"] || []

    if Enum.empty?(ids) do
      Logger.warning("Turn3Worker: No IDs found in analysis metadata, skipping tool execution")
      {:ok, []}
    else
      # Execute tools in parallel using orchestrator's method
      tool_results =
        Orchestrator.execute_tools_parallel(tool_calls, provider_embedding, ids, collection)

      # Convert to saveable format
      results =
        Enum.map(tool_results, fn {tool_mod, result} ->
          case result do
            {:ok, data} -> tool_mod.tool_to_save(data)
            {:error, _} -> nil
          end
        end)
        |> Enum.reject(&is_nil/1)

      {:ok, results}
    end
  end

  # Updates the analysis node with Turn 3 exploration data.
  # Merges the explore data into the existing payload.tools structure.
  defp update_analysis_with_explore_data(analysis_node, turn3_result, tool_results) do
    current_metadata = analysis_node.metadata
    current_payload = current_metadata["payload"] || %{}
    current_tools = current_payload["tools"] || %{}

    # Build the explore section
    explore_data = %{
      "concepts" => turn3_result.concepts,
      "results" => tool_results
    }

    # Merge into existing tools
    updated_tools = Map.put(current_tools, "explore", explore_data)
    updated_payload = Map.put(current_payload, "tools", updated_tools)
    updated_metadata = Map.put(current_metadata, "payload", updated_payload)

    # Update the node
    changeset =
      Node.node_changeset(analysis_node, MetadataNodes.Analysis, metadata: updated_metadata)

    case Repo.update(changeset) do
      {:ok, node} ->
        Logger.info("Turn3Worker: Updated analysis #{analysis_node.id} with explore data")
        {:ok, node}

      {:error, changeset} ->
        Logger.error("Turn3Worker: Failed to update analysis: #{inspect(changeset.errors)}")
        {:error, :update_failed}
    end
  end
end
