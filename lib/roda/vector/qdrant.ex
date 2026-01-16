defmodule Roda.Vector.Qdrant do
  alias Roda.Accounts.Scope

  require Logger

  def collection_theme(%Scope{} = s), do: "#{s.project.id}-themes"

  @doc """
  Crée la collection Qdrant "grand_debat" pour les embeddings.

  La collection utilise :
  - Vecteurs de 1536 dimensions (OpenAI text-embedding-3-small)
  - Distance Cosine pour la similarité

  ## Example

      iex> GrandDebat.create_qdrant_collection()
      :ok
  """
  def create_qdrant_collection(%Scope{} = s, vector_length) do
    Logger.info("Creating Qdrant collection: #{s.project}...")

    case Qdrant.create_collection(s.project.id, %{
           vectors: %{size: vector_length, distance: "Cosine"}
         }) do
      {:ok, _} ->
        Logger.info("Qdrant collection '#{s.project}' created successfully")
        :ok

      {:error, %{"status" => %{"error" => "Collection `" <> _}}} ->
        Logger.info("Qdrant collection '#{s.project}' already exists")
        :ok

      {:error, reason} ->
        Logger.error("Failed to create Qdrant collection: #{inspect(reason)}")
        {:error, reason}
    end
  end

  def qdrant_info(%Scope{} = s) do
    Qdrant.collection_info(s.project)
  end

  @doc """
  Searches for similar points filtered by a list of IDs.

  Uses Qdrant's native similarity search with a has_id filter, avoiding
  the need to fetch all embeddings and compute similarity in Elixir.

  ## Parameters
    - `collection`: Collection name (usually project_id)
    - `vector`: The query embedding vector
    - `ids`: List of IDs to restrict the search to
    - `opts`: Options
      - `:limit` - Max results (default: length of ids)
      - `:with_payload` - Include payload (default: true)
      - `:score_threshold` - Min similarity score (default: nil)

  ## Returns
    `{:ok, results}` where results is a list of `%{id, score, payload}`
    `{:error, reason}` on failure

  ## Example

      iex> Roda.Vector.Qdrant.search_by_ids("project-123", embedding, ["id1", "id2", "id3"])
      {:ok, [
        %{id: "id1", score: 0.92, payload: %{"quote" => "..."}},
        %{id: "id2", score: 0.85, payload: %{"quote" => "..."}}
      ]}
  """
  def search_by_ids(collection, vector, ids, opts \\ []) do
    limit = Keyword.get(opts, :limit, length(ids))
    with_payload = Keyword.get(opts, :with_payload, true)
    score_threshold = Keyword.get(opts, :score_threshold)

    body =
      %{
        vector: vector,
        filter: %{must: [%{has_id: ids}]},
        limit: limit,
        with_payload: with_payload,
        with_vector: false
      }
      |> maybe_add_score_threshold(score_threshold)

    case Qdrant.search_points(collection, body) do
      {:ok, %{body: %{"result" => results}}} ->
        formatted =
          Enum.map(results, fn r ->
            %{
              id: r["id"],
              score: r["score"],
              payload: r["payload"]
            }
          end)

        {:ok, formatted}

      {:ok, %{body: body}} ->
        Logger.error("Unexpected Qdrant search response: #{inspect(body)}")
        {:error, :unexpected_response}

      {:error, reason} ->
        Logger.error("Qdrant search_by_ids error: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp maybe_add_score_threshold(body, nil), do: body
  defp maybe_add_score_threshold(body, threshold), do: Map.put(body, :score_threshold, threshold)

  def create_qdrant_theme_collection(%Scope{} = s, vector_length) do
    name = collection_theme(s)
    Logger.info("Creating Qdrant theme collection: #{name}...")

    case Qdrant.create_collection(name, %{
           vectors: %{size: vector_length, distance: "Cosine"}
         }) do
      {:ok, _} ->
        Logger.info("Qdrant collection '#{name}' created successfully")
        :ok

      {:error, %{"status" => %{"error" => "Collection `" <> _}}} ->
        Logger.info("Qdrant collection '#{name}' already exists")
        :ok

      {:error, reason} ->
        Logger.error("Failed to create Qdrant collection: #{inspect(reason)}")
        {:error, reason}
    end
  end
end
