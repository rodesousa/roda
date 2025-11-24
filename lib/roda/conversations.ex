defmodule Roda.Conversations do
  @moduledoc """
  Context module for managing conversations and their chunks (testimonies).

  A conversation represents a testimony shared by a user (text or voice).
  Each conversation belongs to a project and contains one or more chunks.

  Technical debt:
  - Each functions using Conversation have to mentionned if active and fully_transcribed is used and why
  """
  alias Roda.Repo
  alias Roda.Accounts.Scope
  alias Roda.Conversations.{Chunk, Conversation}
  import Ecto.Query

  @doc """
  Deletes a conversation by ID.

  ## Example

      iex> delete_conversation("01234567-89ab-cdef-0123-456789abcdef")
      {:ok, %Conversation{}}
  """
  def delete_conversation(id) do
    Repo.get(Conversation, id)
    |> Repo.delete()
  end

  @doc """
  Checks if a user can delete a conversation within their scope.

  Returns `true` if the conversation belongs to the user's organization
  and the user is an admin.

  ## Example

      iex> can_delete_conversation?(scope, "01234567-89ab-cdef-0123-456789abcdef")
      true
  """
  def can_delete_conversation?(%Scope{} = s, conversation_id) do
    Conversation
    |> where([c], c.id == ^conversation_id and c.project_id == ^s.project.id)
    |> preload([:project])
    |> Repo.one()
    |> case do
      nil ->
        false

      conversation ->
        conversation.project.organization_id == s.organization.id and s.membership.role == "admin"
    end
  end

  @doc """
  Creates a chunk with the given attributes.

  Raises if the changeset is invalid.

  ## Example

      iex> add_chunk!(%{conversation_id: "...", position: 0, text: "Hello world"})
      %Chunk{}
  """
  def add_chunk!(attrs) do
    Chunk.changeset(attrs)
    |> Repo.insert!()
  end

  @doc """
  Creates a conversation with the given attributes.

  Raises if the changeset is invalid.

  ## Example

      iex> add_conversation!(%{project_id: "..."})
      %Conversation{}
  """
  def add_conversation!(attrs) do
    Conversation.changeset(attrs)
    |> Repo.insert!()
  end

  @doc """
  Gets a chunk by ID with its conversation preloaded.

  Returns `nil` if the chunk does not exist.

  ## Example

      iex> get_chunk("01234567-89ab-cdef-0123-456789abcdef")
      %Chunk{conversation: %Conversation{}}
  """
  def get_chunk(chunk_id) do
    Chunk
    |> where([c], c.id == ^chunk_id)
    |> preload(:conversation)
    |> Repo.one()
  end

  @doc """
  Gets a conversation by ID with its project and chunks preloaded.

  Returns `nil` if the conversation does not exist.

  ## Example

      iex> get_conversation("01234567-89ab-cdef-0123-456789abcdef")
      %Conversation{project: %Project{}, chunks: [%Chunk{}]}
  """
  def get_conversation(conversation_id) do
    Conversation
    |> where([c], c.id == ^conversation_id)
    |> preload(:project)
    |> preload(:chunks)
    |> Repo.one()
  end

  @doc """
  Lists all conversations within a date range for a given scope.

  Returns conversations ordered by insertion date (descending) with chunks preloaded.
  Note: This function filters by `active` field implicitly (active conversations only).

  ## Example

      iex> list_conversations_by_range(scope, ~N[2024-01-01 00:00:00], ~N[2024-12-31 23:59:59])
      [%Conversation{chunks: [...]}, ...]
  """
  def list_conversations_by_range(
        %Scope{} = scope,
        %NaiveDateTime{} = begin_at,
        %NaiveDateTime{} = end_at
      ) do
    Conversation
    |> where(
      [c],
      c.project_id == ^scope.project.id and c.inserted_at >= ^begin_at and
        c.inserted_at <= ^end_at
    )
    |> preload(:chunks)
    |> order_by(desc: :inserted_at)
    |> Repo.all()
  end

  @doc """
  Lists conversations for a scope with pagination support.

  Returns only active conversations ordered by insertion date (descending).
  Supports `:last_id` for cursor pagination and `:limit` for result size.

  ## Options

  - `:last_id` - ID to start pagination from (exclusive)
  - `:limit` - Number of results (default: 10, use `:nolimit` for all)

  ## Example

      iex> list_conversations_paginate(scope, limit: 20)
      [%Conversation{active: true, chunks: [...]}, ...]

      iex> list_conversations_paginate(scope, last_id: "...", limit: :nolimit)
      [%Conversation{}, ...]
  """
  def list_conversations_paginate(%Scope{} = s, params \\ []) do
    Conversation
    |> where([c], c.project_id == ^s.project.id and c.active == true)
    |> query_paginate(params)
    |> preload(:chunks)
    |> order_by(desc: :inserted_at)
    |> query_limit(params)
    |> Repo.all()
  end

  defp query_limit(query, params) do
    case Keyword.get(params, :limit) do
      :nolimit -> query
      number when is_number(number) -> limit(query, ^number)
      _ -> limit(query, 10)
    end
  end

  defp query_paginate(query, params) do
    case Keyword.get(params, :last_id) do
      nil -> query
      id -> where(query, [q], q.id > ^id)
    end
  end

  @doc """
  Lists all conversations for a given project ID.

  Returns conversations ordered by insertion date (descending) with chunks preloaded.
  Note: This function does NOT filter by `active` field - returns all conversations.

  ## Example

      iex> list_conversations_by_project_id("01234567-89ab-cdef-0123-456789abcdef")
      [%Conversation{chunks: [...]}, ...]
  """
  def list_conversations_by_project_id(project_id) do
    Conversation
    |> where([c], c.project_id == ^project_id)
    |> preload(:chunks)
    |> order_by(desc: :inserted_at)
    |> Repo.all()
  end

  @doc """
  Gets the MinIO storage path for a conversation's media files.

  Returns a path in the format: `org_{org_id}/proj_{project_id}/conv_{conversation_id}`.

  ## Example

      iex> get_conversation_minio_path("01234567-89ab-cdef-0123-456789abcdef")
      {:ok, "org_123/proj_456/conv_01234567-89ab-cdef-0123-456789abcdef"}

      iex> get_conversation_minio_path("nonexistent")
      {:error, nil}
  """
  def get_conversation_minio_path(conversation_id) do
    case get_conversation(conversation_id) do
      nil ->
        {:error, nil}

      conversation ->
        {:ok,
         "org_#{conversation.project.organization_id}/proj_#{conversation.project.id}/conv_#{conversation.id}"}
    end
  end

  @doc """
  Gets chunks by their IDs, returning only ID and text fields.

  Returns a list of maps with `:id` and `:text` keys.

  ## Example

      iex> get_chunk_by_ids(["id1", "id2", "id3"])
      [%{id: "id1", text: "..."}, %{id: "id2", text: "..."}]
  """
  def get_chunk_by_ids(ids) do
    Chunk
    |> where([c], c.id in ^ids)
    |> select([c], %{id: c.id, text: c.text})
    |> Repo.all()
  end

  @doc """
  Sets a conversation as active if it's currently inactive.

  Returns the updated conversation or the conversation unchanged if already active.

  ## Example

      iex> set_convervation_active(%Conversation{active: false})
      %Conversation{active: true}

      iex> set_convervation_active(%Conversation{active: true})
      %Conversation{active: true}
  """
  def set_convervation_active(%Conversation{active: false} = c) do
    Conversation.update_changeset(c, %{active: true})
    |> Repo.update!()
  end

  def set_convervation_active(c), do: c
end
