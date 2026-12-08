defmodule Roda.Graph.Piste2 do
  @moduledoc """
  CRUD operations for Piste2 nodes.

  A Piste2 is an exploratory hypothesis created during Mode 1 (Explorer).
  It can be tested in Mode 2 and promoted to a Theme in Mode 3.
  """

  alias Roda.Repo
  alias Roda.Graph.{Node, Edge, MetadataNodes, MetadataEdges}
  alias Roda.Accounts.Scope

  import Ecto.Query

  require Logger

  @doc """
  Creates a new Piste2 for a session.

  ## Parameters
    - `session_id`: UUID of the parent session
    - `name`: Name of the Piste2
    - `quote_ids`: List of quote UUIDs to include
    - `scope`: The current user scope

  ## Returns
    `{:ok, %{piste: piste_node, edge: edge}}` or `{:error, reason}`

  ## Example

      iex> Piste2.create("session-uuid", "Sentiment d'abandon", ["q1", "q2"], scope)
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
        Node.node_changeset(nil, MetadataNodes.Piste2,
          metadata: metadata,
          orga_id: scope.organization.id
        )
      end)
      |> Ecto.Multi.insert(:edge, fn %{piste: piste} ->
        Edge.edge_changeset(MetadataEdges.SessionHasPiste2, session_node, piste,
          orga_id: scope.organization.id
        )
      end)
      |> Repo.transact()
    else
      {:error, :session_not_found}
    end
  end

  @doc """
  Updates a Piste2's attributes.

  ## Parameters
    - `piste_id`: UUID of the Piste2 to update
    - `attrs`: Map of attributes to update (name, notes, quote_ids)

  ## Returns
    `{:ok, updated_node}` or `{:error, reason}`

  ## Example

      iex> Piste2.update("piste-uuid", %{name: "New name", notes: "Some observations"})
      {:ok, %Node{}}
  """
  def update(piste_id, attrs) do
    case Repo.get(Node, piste_id) do
      %Node{type: "piste2"} = piste ->
        changeset = Node.node_changeset(piste, MetadataNodes.Piste2, metadata: attrs)
        Repo.update(changeset)

      nil ->
        {:error, :not_found}

      _ ->
        {:error, :not_a_piste}
    end
  end

  @doc """
  Deletes a Piste2 and its edge to the session.

  ## Parameters
    - `piste_id`: UUID of the Piste2 to delete

  ## Returns
    `{:ok, %{piste: deleted_node, edges: deleted_edges}}` or `{:error, reason}`

  ## Example

      iex> Piste2.delete("piste-uuid")
      {:ok, %{piste: %Node{}, edges: [%Edge{}]}}
  """
  def delete(piste_id) do
    case Repo.get(Node, piste_id) do
      %Node{type: "piste2"} = piste ->
        # Find and delete all edges connected to this piste
        edges =
          Edge
          |> where([e], e.target_id == ^piste_id and e.type == ^MetadataEdges.SessionHasPiste2.type())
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
  Lists all Piste2s for a session.

  ## Parameters
    - `session_id`: UUID of the session

  ## Returns
    List of Piste2 nodes ordered by creation date (newest first)

  ## Example

      iex> Piste2.list_for_session("session-uuid")
      [%Node{type: "piste2", metadata: %{...}}, ...]
  """
  def list_for_session(session_id) do
    Node
    |> where([n], n.type == ^MetadataNodes.Piste2.type())
    |> join(:inner, [n], e in Edge,
      on: n.id == e.target_id and e.type == ^MetadataEdges.SessionHasPiste2.type()
    )
    |> where([_, e], e.source_id == ^session_id)
    |> order_by([n], desc: n.inserted_at)
    |> Repo.all()
  end

  @doc """
  Gets a Piste2 by ID.

  ## Parameters
    - `piste_id`: UUID of the Piste2

  ## Returns
    `{:ok, piste_node}` or `{:error, :not_found}`

  ## Example

      iex> Piste2.get("piste-uuid")
      {:ok, %Node{type: "piste2", metadata: %{...}}}
  """
  def get(piste_id) do
    case Repo.get(Node, piste_id) do
      %Node{type: "piste2"} = piste -> {:ok, piste}
      nil -> {:error, :not_found}
      _ -> {:error, :not_a_piste}
    end
  end

  @doc """
  Marks a Piste2 as tested with the test results.

  This transitions the Piste2 from "draft" to "tested" status,
  recording the test results and timestamp.

  ## Parameters
    - `piste_id`: UUID of the Piste2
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
      iex> Piste2.mark_as_tested("piste-uuid", test_results)
      {:ok, %Node{metadata: %{"status" => "tested", ...}}}
  """
  def mark_as_tested(piste_id, test_results) do
    case Repo.get(Node, piste_id) do
      %Node{type: "piste2"} = piste ->
        attrs = %{
          status: "tested",
          test_results: test_results,
          tested_at: DateTime.utc_now()
        }

        changeset = Node.node_changeset(piste, MetadataNodes.Piste2, metadata: attrs)
        Repo.update(changeset)

      nil ->
        {:error, :not_found}

      _ ->
        {:error, :not_a_piste}
    end
  end

  @doc """
  Promotes a tested Piste2 to Theme status.

  This transitions the Piste2 from "tested" to "promoted" status.
  Only Piste2s that have been tested can be promoted.

  ## Parameters
    - `piste_id`: UUID of the Piste2

  ## Returns
    `{:ok, updated_node}` or `{:error, reason}`

  ## Example

      iex> Piste2.promote_to_theme("piste-uuid")
      {:ok, %Node{metadata: %{"status" => "promoted", ...}}}
  """
  def promote_to_theme(piste_id) do
    case Repo.get(Node, piste_id) do
      %Node{type: "piste2", metadata: %{"status" => "tested"}} = piste ->
        attrs = %{status: "promoted"}
        changeset = Node.node_changeset(piste, MetadataNodes.Piste2, metadata: attrs)
        Repo.update(changeset)

      %Node{type: "piste2", metadata: %{"status" => status}} ->
        Logger.warning("Cannot promote Piste2 with status #{status}, must be 'tested' first")
        {:error, :not_tested}

      nil ->
        {:error, :not_found}

      _ ->
        {:error, :not_a_piste}
    end
  end

  @doc """
  Adds quotes to a Piste2.

  ## Parameters
    - `piste_id`: UUID of the Piste2
    - `quote_ids`: List of quote UUIDs to add

  ## Returns
    `{:ok, updated_node}` or `{:error, reason}`

  ## Example

      iex> Piste2.add_quotes("piste-uuid", ["q5", "q6"])
      {:ok, %Node{}}
  """
  def add_quotes(piste_id, new_quote_ids) when is_list(new_quote_ids) do
    case Repo.get(Node, piste_id) do
      %Node{type: "piste2", metadata: metadata} = piste ->
        current_ids = metadata["quote_ids"] || []
        updated_ids = Enum.uniq(current_ids ++ new_quote_ids)

        attrs = %{quote_ids: updated_ids}
        changeset = Node.node_changeset(piste, MetadataNodes.Piste2, metadata: attrs)
        Repo.update(changeset)

      nil ->
        {:error, :not_found}

      _ ->
        {:error, :not_a_piste}
    end
  end

  @doc """
  Removes quotes from a Piste2.

  ## Parameters
    - `piste_id`: UUID of the Piste2
    - `quote_ids`: List of quote UUIDs to remove

  ## Returns
    `{:ok, updated_node}` or `{:error, reason}`

  ## Example

      iex> Piste2.remove_quotes("piste-uuid", ["q1", "q2"])
      {:ok, %Node{}}
  """
  def remove_quotes(piste_id, quote_ids_to_remove) when is_list(quote_ids_to_remove) do
    case Repo.get(Node, piste_id) do
      %Node{type: "piste2", metadata: metadata} = piste ->
        current_ids = metadata["quote_ids"] || []
        updated_ids = current_ids -- quote_ids_to_remove

        attrs = %{quote_ids: updated_ids}
        changeset = Node.node_changeset(piste, MetadataNodes.Piste2, metadata: attrs)
        Repo.update(changeset)

      nil ->
        {:error, :not_found}

      _ ->
        {:error, :not_a_piste}
    end
  end
end
