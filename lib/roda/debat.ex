defmodule Roda.Debat do
  @moduledoc """
  A regler:

  - Il faudrait verifier les fields ds memgraph et qdrant
  - il faudrait rajouter que les mots clés etc, soit sont en singulier ou pluriels
  - Attention à la dedup de Concept, Theme et Lieu
  """
  alias Roda.Repo
  import Ecto.Query
  require Logger

  @batch_size 10
  @collection_name "019a7d23-0786-7bc4-ba87-1383094bafe6"

  alias Roda.LLM.Provider
  alias Roda.{Memgraph, Repo, LLM}
  alias Roda.Graph.{Sources, Node, Edge}
  alias Roda.Graph.{MetadataEdges, MetadataNodes}

  def embedding(), do: Repo.get(Provider, "019aa6af-8d69-74de-b490-8fc40ca1a0af")
  def chat(), do: Repo.get(Provider, "019a53b2-d7a4-7fb1-8e97-d3559bf3c9e4")

  def debat(path \\ "debat.json") do
    File.read!(path)
    |> Jason.decode!()
  end

  def check() do
    Repo.all(Node) |> Enum.reduce(%{}, &Map.put(&2, &1.type, Map.get(&2, &1.type, 0) + 1))
  end

  def clean() do
    Repo.all(Edge)
    |> Enum.filter(&(&1.type not in ["group_has_source"]))
    |> Enum.each(&Repo.delete(&1))

    Repo.all(Node)
    |> Enum.filter(&(&1.type not in ["source", "group"]))
    |> Enum.each(&Repo.delete(&1))

    Node.get_all_by_type(MetadataNodes.Source)
    |> Enum.map(
      &(Node.node_changeset(&1, MetadataNodes.Source, metadata: %{done: false})
        |> Repo.update())
    )
  end

  def pp(source) do
    Logger.info("Starting rapport #{source["Documents"]}...")
    group_node = Repo.get(Roda.Graph.Node, @collection_name)

    with {:supported?, true} <- {:supported?, Sources.is_supported_file?(source["Documents"])},
         source_node <- Sources.find_by_link(source["Documents"]),
         true <- is_nil(source_node) || source_node.metadata["done"] == false,
         {:ok, source_node} <-
           Sources.get_or_generated_payload(source_node, source["Documents"], group_node),
         :ok <- import_rapport(source_node) do
      :ok
    else
      {:supported?, false} ->
        {:error, "not supported #{inspect(source["Documents"])}"}

      false ->
        {:error, "#{source["Documents"]} already imported"}

      {:error, reason} ->
        {:error, reason}

      error ->
        # {:error, error}
        error
    end
  rescue
    e ->
      # Logger.error("Exception in rapport #{debat["Documents"]} #{inspect(e)}")
      {:error, e}
  end

  @doc """
  Traite les rapports en parallèle (10 à la fois)
  """
  def begin_process(read) do
    pending_items =
      read
      |> Enum.take(1000)

    Logger.info("Processing #{length(pending_items)} rapports in parallel (max 10 concurrent)...")

    results =
      pending_items
      |> Task.async_stream(
        fn debat ->
          pp(debat)
        end,
        max_concurrency: 10,
        # 5 minutes par rapport
        timeout: 300_000,
        ordered: false,
        on_timeout: :kill_task
      )
      |> Enum.reduce(%{success: 0, errors: []}, fn
        {:ok, :ok}, acc ->
          %{acc | success: acc.success + 1}

        {:ok, {:error, reason}}, acc ->
          Logger.error("❌ Failed: #{inspect(reason)}")
          %{acc | errors: [reason | acc.errors]}

        {:exit, reason}, acc ->
          Logger.error("⚠️ Task timeout/exit: #{inspect(reason)}")
          %{acc | errors: [{:timeout, reason} | acc.errors]}
      end)

    Logger.info("""
    📊 Processing complete:
    - Success: #{results.success}
    - Errors: #{length(results.errors)}
    """)

    results
  end

  defp import_rapport(%Node{} = source_node) do
    organization_id = "019a53b2-d658-7648-9a60-23968146ccd3"
    project_id = "019a7d23-0786-7bc4-ba87-1383094bafe6"

    rapport = source_node.metadata["payload"]["rapport"]
    contributions = source_node.metadata["payload"]["contributions"]

    Logger.info(
      "Importing rapport: #{rapport["lieu"]} (#{rapport["date"]}) - #{length(contributions)} contributions"
    )

    contributions
    |> Enum.chunk_every(@batch_size)
    |> Enum.each(fn batch ->
      embeddings = embedding(batch)

      Enum.zip(batch, embeddings)
      |> Enum.each(fn {contribution, emb} ->
        save_contribution_transaction(
          source_node,
          contribution,
          emb,
          organization_id,
          project_id
        )
      end)

      :ok
    end)

    #
    # Logger.info("Rapport #{rapport["lieu"]} (#{rapport["date"]}) imported successfully")
    :ok
  end

  def embedding(batch) do
    # Construire les textes contextualisés pour chaque contribution
    contextualized_texts =
      Enum.map(batch, fn contribution ->
        contribution["texte"]
      end)

    case LLM.embeddings(embedding(), contextualized_texts) do
      {:ok, embeddings_response} ->
        Enum.map(embeddings_response, fn item -> item["embedding"] end)

      {:error, reason} ->
        raise "Embedding failed: #{inspect(reason)}"
    end

    # case ReqLLM.embed(
    #        "#{embedding().provider_type}:#{embedding().model}",
    #        contextualized_texts,
    #        api_key: embedding().api_key
    #      ) do
    #   {:ok, embedding} ->
    #     embedding
    #
    #   {:error, _reason} ->
    #     raise "stop"
    # end
  end

  defp save_to_qdrant(
         contribution_id,
         contribution,
         embedding
       ) do
    point =
      %{
        id: contribution_id,
        vector: embedding,
        payload: %{
          quote: contribution["citation"],
          keywords: contribution["mots_cles"],
          subtheme: contribution["sous_theme"],
          theme: contribution["theme"]
        }
      }

    case Qdrant.upsert_point(@collection_name, %{points: [point]}) do
      {:ok, %{status: 200}} ->
        :ok

      _ ->
        Logger.error("Not saved #{contribution_id} !")
        :error
    end
  end

  defp save_contribution_transaction(
         source_node,
         contribution,
         emb,
         organization_id,
         project_id
       ) do
    contribution_id = Uniq.UUID.uuid7()

    with {:ok, :qdrant} <-
           {save_to_qdrant(
              contribution_id,
              contribution,
              emb
            ), :qdrant},
         {{:ok, _}, :subgraph} <-
           {Roda.Graph.Extractions.add_subgraph(
              contribution,
              contribution_id,
              organization_id,
              source_node
            ), :subgraph},
         {{:ok, _}, :db} <- {Sources.source_done(source_node), :db} do
      :ok
    else
      {atom, error} ->
        Logger.debug("Contribution error: contribution: #{atom} error:#{inspect(error)}")
        nil
    end
  end

  defp rollback_qdrant(qdrant_id) do
    Logger.info("Delete qdrant #{qdrant_id}")
    Qdrant.Api.Http.Points.delete_points(@collection_name, %{points: [qdrant_id]})
  end

  @doc """
  Génère des embeddings avec OpenAI via Req (contourne le bug de ReqLLM.embed)
  """
  def generate_embeddings(texts) when is_list(texts) do
    p = embedding()

    Req.new(base_url: "https://api.openai.com/v1")
    |> Req.post(
      url: "/embeddings",
      auth: {:bearer, p.api_key},
      json: %{
        model: p.model,
        input: texts
      }
    )
    |> case do
      {:ok, %{status: 200, body: %{"data" => data}}} ->
        embeddings =
          data
          |> Enum.sort_by(& &1["index"])
          |> Enum.map(& &1["embedding"])

        {:ok, embeddings}

      {:ok, %{status: status, body: body}} ->
        {:error, "OpenAI API error (#{status}): #{inspect(body)}"}

      {:error, reason} ->
        {:error, reason}
    end
  end
end
