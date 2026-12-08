defmodule Roda.Graph.Piste do
  @moduledoc """
  CRUD operations for Piste nodes.

  A Piste is an exploratory hypothesis created during Mode 1 (Explorer).
  It can be tested in Mode 2 and promoted to a Theme in Mode 3.
  """

  alias Roda.Repo
  alias Roda.Graph.{Node, Edge, MetadataNodes, MetadataEdges}
  alias Roda.Accounts.Scope

  import Ecto.Query

  require Logger

  @doc """
  Creates a new Piste for a session.

  ## Parameters
    - `session_id`: UUID of the parent session
    - `name`: Name of the Piste
    - `quote_ids`: List of quote UUIDs to include
    - `scope`: The current user scope

  ## Returns
    `{:ok, %{piste: piste_node, edge: edge}}` or `{:error, reason}`

  ## Example

      iex> Piste.create("session-uuid", "Sentiment d'abandon", ["q1", "q2"], scope)
      {:ok, %{piste: %Node{}, edge: %Edge{}}}
  """
  def create(session_id, name, quote_ids, %Scope{} = scope) do
    session_node = Repo.get(Node, session_id)

    if session_node && session_node.type == MetadataNodes.Session.type() do
      metadata = %{
        name: name,
        status: "draft",
        quote_ids: quote_ids,
        notes: nil,
        test_results: nil,
        tested_at: nil
      }

      Ecto.Multi.new()
      |> Ecto.Multi.insert(:piste, fn _ ->
        Node.node_changeset(nil, MetadataNodes.Piste,
          metadata: metadata,
          orga_id: scope.organization.id
        )
      end)
      |> Ecto.Multi.insert(:edge, fn %{piste: piste} ->
        Edge.edge_changeset(MetadataEdges.SessionHasPiste, session_node, piste,
          orga_id: scope.organization.id
        )
      end)
      |> Repo.transact()
    else
      {:error, :session_not_found}
    end
  end

  @doc """
  Updates a Piste's attributes.

  ## Parameters
    - `piste_id`: UUID of the Piste to update
    - `attrs`: Map of attributes to update (name, notes, quote_ids)

  ## Returns
    `{:ok, updated_node}` or `{:error, reason}`

  ## Example

      iex> Piste.update("piste-uuid", %{name: "New name", notes: "Some observations"})
      {:ok, %Node{}}
  """
  def update(piste_id, attrs) do
    case Repo.get(Node, piste_id) do
      %Node{type: "piste"} = piste ->
        changeset = Node.node_changeset(piste, MetadataNodes.Piste, metadata: attrs)
        Repo.update(changeset)

      nil ->
        {:error, :not_found}

      _ ->
        {:error, :not_a_piste}
    end
  end

  @doc """
  Deletes a Piste and its edge to the session.

  ## Parameters
    - `piste_id`: UUID of the Piste to delete

  ## Returns
    `{:ok, %{piste: deleted_node, edges: deleted_edges}}` or `{:error, reason}`

  ## Example

      iex> Piste.delete("piste-uuid")
      {:ok, %{piste: %Node{}, edges: [%Edge{}]}}
  """
  def delete(piste_id) do
    case Repo.get(Node, piste_id) do
      %Node{type: "piste"} = piste ->
        # Find and delete all edges connected to this piste
        edges =
          Edge
          |> where([e], e.target_id == ^piste_id and e.type == ^MetadataEdges.SessionHasPiste.type())
          |> Repo.all()

        Ecto.Multi.new()
        |> Ecto.Multi.delete_all(:edges, fn _ ->
          Edge
          |> where([e], e.target_id == ^piste_id)
        end)
        |> Ecto.Multi.delete(:piste, piste)
        |> Repo.transact()
        |> case do
          {:ok, result} -> {:ok, Map.put(result, :deleted_edges, edges)}
          error -> error
        end

      nil ->
        {:error, :not_found}

      _ ->
        {:error, :not_a_piste}
    end
  end

  @doc """
  Lists all Pistes for a session.

  ## Parameters
    - `session_id`: UUID of the session

  ## Returns
    List of Piste nodes ordered by creation date (newest first)

  ## Example

      iex> Piste.list_for_session("session-uuid")
      [%Node{type: "piste", metadata: %{...}}, ...]
  """
  def list_for_session(session_id) do
    Node
    |> where([n], n.type == ^MetadataNodes.Piste.type())
    |> join(:inner, [n], e in Edge,
      on: n.id == e.target_id and e.type == ^MetadataEdges.SessionHasPiste.type()
    )
    |> where([_, e], e.source_id == ^session_id)
    |> order_by([n], desc: n.inserted_at)
    |> Repo.all()
  end

  @doc """
  Gets a Piste by ID.

  ## Parameters
    - `piste_id`: UUID of the Piste

  ## Returns
    `{:ok, piste_node}` or `{:error, :not_found}`

  ## Example

      iex> Piste.get("piste-uuid")
      {:ok, %Node{type: "piste", metadata: %{...}}}
  """
  def get(piste_id) do
    case Repo.get(Node, piste_id) do
      %Node{type: "piste"} = piste -> {:ok, piste}
      nil -> {:error, :not_found}
      _ -> {:error, :not_a_piste}
    end
  end

  @doc """
  Marks a Piste as tested with the test results.

  This transitions the Piste from "draft" to "tested" status,
  recording the test results and timestamp.

  ## Parameters
    - `piste_id`: UUID of the Piste
    - `test_results`: Map containing test results (exceptions, counter_examples, geo_dispersion, etc.)

  ## Returns
    `{:ok, updated_node}` or `{:error, reason}`

  ## Example

      iex> test_results = %{
      ...>   exception_ids: ["q1", "q2"],
      ...>   counter_example_ids: ["q3", "q4"],
      ...>   geo_dispersion: 0.72,
      ...>   diversity_score: 0.65
      ...> }
      iex> Piste.mark_as_tested("piste-uuid", test_results)
      {:ok, %Node{metadata: %{"status" => "tested", ...}}}
  """
  def mark_as_tested(piste_id, test_results) do
    case Repo.get(Node, piste_id) do
      %Node{type: "piste"} = piste ->
        attrs = %{
          status: "tested",
          test_results: test_results,
          tested_at: DateTime.utc_now()
        }

        changeset = Node.node_changeset(piste, MetadataNodes.Piste, metadata: attrs)
        Repo.update(changeset)

      nil ->
        {:error, :not_found}

      _ ->
        {:error, :not_a_piste}
    end
  end

  @doc """
  Promotes a tested Piste to Theme status.

  This transitions the Piste from "tested" to "promoted" status.
  Only Pistes that have been tested can be promoted.

  ## Parameters
    - `piste_id`: UUID of the Piste

  ## Returns
    `{:ok, updated_node}` or `{:error, reason}`

  ## Example

      iex> Piste.promote_to_theme("piste-uuid")
      {:ok, %Node{metadata: %{"status" => "promoted", ...}}}
  """
  def promote_to_theme(piste_id) do
    case Repo.get(Node, piste_id) do
      %Node{type: "piste", metadata: %{"status" => "tested"}} = piste ->
        attrs = %{status: "promoted"}
        changeset = Node.node_changeset(piste, MetadataNodes.Piste, metadata: attrs)
        Repo.update(changeset)

      %Node{type: "piste", metadata: %{"status" => status}} ->
        Logger.warning("Cannot promote Piste with status #{status}, must be 'tested' first")
        {:error, :not_tested}

      nil ->
        {:error, :not_found}

      _ ->
        {:error, :not_a_piste}
    end
  end

  @doc """
  Adds quotes to a Piste.

  ## Parameters
    - `piste_id`: UUID of the Piste
    - `quote_ids`: List of quote UUIDs to add

  ## Returns
    `{:ok, updated_node}` or `{:error, reason}`

  ## Example

      iex> Piste.add_quotes("piste-uuid", ["q5", "q6"])
      {:ok, %Node{}}
  """
  def add_quotes(piste_id, new_quote_ids) when is_list(new_quote_ids) do
    case Repo.get(Node, piste_id) do
      %Node{type: "piste", metadata: metadata} = piste ->
        current_ids = metadata["quote_ids"] || []
        updated_ids = Enum.uniq(current_ids ++ new_quote_ids)

        attrs = %{quote_ids: updated_ids}
        changeset = Node.node_changeset(piste, MetadataNodes.Piste, metadata: attrs)
        Repo.update(changeset)

      nil ->
        {:error, :not_found}

      _ ->
        {:error, :not_a_piste}
    end
  end

  @doc """
  Removes quotes from a Piste.

  ## Parameters
    - `piste_id`: UUID of the Piste
    - `quote_ids`: List of quote UUIDs to remove

  ## Returns
    `{:ok, updated_node}` or `{:error, reason}`

  ## Example

      iex> Piste.remove_quotes("piste-uuid", ["q1", "q2"])
      {:ok, %Node{}}
  """
  def remove_quotes(piste_id, quote_ids_to_remove) when is_list(quote_ids_to_remove) do
    case Repo.get(Node, piste_id) do
      %Node{type: "piste", metadata: metadata} = piste ->
        current_ids = metadata["quote_ids"] || []
        updated_ids = current_ids -- quote_ids_to_remove

        attrs = %{quote_ids: updated_ids}
        changeset = Node.node_changeset(piste, MetadataNodes.Piste, metadata: attrs)
        Repo.update(changeset)

      nil ->
        {:error, :not_found}

      _ ->
        {:error, :not_a_piste}
    end
  end
end
