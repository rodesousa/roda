defmodule Roda.QuotesCache do
  @moduledoc """
  In-memory cache for quotes using Cachex.

  Provides a single source of truth for quote data during exploration
  and analysis sessions. The LiveView stores only IDs, never the full
  quote data.

  ## Cache Keys

  - `{:temp, socket_id}` - Temporary exploration data (TTL: 1 min)
  - `{:analysis, analysis_id}` - Data linked to an analysis (TTL: 10 min)

  ## Example

      iex> Roda.QuotesCache.store_temp("abc123", quotes)
      :ok

      iex> Roda.QuotesCache.get_temp("abc123")
      {:ok, %{quotes: %{...}, all_ids: [...], loaded_at: ~U[...]}}
  """

  @cache_name :quotes_cache

  # TTL in milliseconds
  @temp_ttl :timer.minutes(1)
  @analysis_ttl :timer.minutes(10)

  # --- Temporary cache (exploration) ---

  @doc """
  Stores quotes in temporary cache for exploration.

  ## Example

      iex> quotes = [%{id: 1, quote: "Hello"}, %{id: 2, quote: "World"}]
      iex> Roda.QuotesCache.store_temp("socket_123", quotes)
      :ok
  """
  @spec store_temp(String.t(), list(map())) :: :ok
  def store_temp(socket_id, quotes) when is_binary(socket_id) and is_list(quotes) do
    key = {:temp, socket_id}
    value = build_cache_value(quotes)

    Cachex.put(@cache_name, key, value, ttl: @temp_ttl)
    :ok
  end

  @doc """
  Retrieves quotes from temporary cache.

  ## Example

      iex> Roda.QuotesCache.get_temp("socket_123")
      {:ok, %{quotes: %{1 => %{...}}, all_ids: [1, 2], loaded_at: ~U[...]}}
  """
  @spec get_temp(String.t()) :: {:ok, map()} | {:error, :not_found}
  def get_temp(socket_id) when is_binary(socket_id) do
    case Cachex.get(@cache_name, {:temp, socket_id}) do
      {:ok, nil} -> {:error, :not_found}
      {:ok, value} -> {:ok, value}
    end
  end

  @doc """
  Refreshes TTL on temporary cache entry.

  ## Example

      iex> Roda.QuotesCache.touch_temp("socket_123")
      :ok
  """
  @spec touch_temp(String.t()) :: :ok
  def touch_temp(socket_id) when is_binary(socket_id) do
    Cachex.touch(@cache_name, {:temp, socket_id})
    :ok
  end

  # --- Analysis cache ---

  @doc """
  Promotes temporary cache to analysis cache.

  Moves data from temp key to analysis key with longer TTL.
  Deletes the temporary entry.

  ## Example

      iex> Roda.QuotesCache.promote_to_analysis("socket_123", "analysis_456")
      :ok
  """
  @spec promote_to_analysis(String.t(), String.t()) :: :ok | {:error, :not_found}
  def promote_to_analysis(socket_id, analysis_id)
      when is_binary(socket_id) and is_binary(analysis_id) do
    case get_temp(socket_id) do
      {:ok, value} ->
        Cachex.put(@cache_name, {:analysis, analysis_id}, value, ttl: @analysis_ttl)
        Cachex.del(@cache_name, {:temp, socket_id})
        :ok

      {:error, :not_found} ->
        {:error, :not_found}
    end
  end

  @doc """
  Stores quotes directly in analysis cache.

  ## Example

      iex> quotes = [%{id: 1, quote: "Hello"}]
      iex> Roda.QuotesCache.store_analysis("analysis_456", quotes)
      :ok
  """
  @spec store_analysis(String.t(), list(map())) :: :ok
  def store_analysis(analysis_id, quotes)
      when is_binary(analysis_id) and is_list(quotes) do
    key = {:analysis, analysis_id}
    value = build_cache_value(quotes)

    Cachex.put(@cache_name, key, value, ttl: @analysis_ttl)
    :ok
  end

  @doc """
  Retrieves quotes from analysis cache.

  ## Example

      iex> Roda.QuotesCache.get_analysis("analysis_456")
      {:ok, %{quotes: %{1 => %{...}}, all_ids: [1], loaded_at: ~U[...]}}
  """
  @spec get_analysis(String.t()) :: {:ok, map()} | {:error, :not_found}
  def get_analysis(analysis_id) when is_binary(analysis_id) do
    case Cachex.get(@cache_name, {:analysis, analysis_id}) do
      {:ok, nil} -> {:error, :not_found}
      {:ok, value} -> {:ok, value}
    end
  end

  # --- Common functions ---

  @doc """
  Retrieves full row data for given IDs from cache.

  Returns a list of quote maps for the given IDs, preserving order.
  Quotes not found in cache are silently skipped.

  ## Example

      iex> Roda.QuotesCache.get_rows({:temp, "socket_123"}, [1, 2, 3])
      [%{id: 1, quote: "Hello"}, %{id: 2, quote: "World"}]
  """
  @spec get_rows(cache_key :: tuple(), ids :: list()) :: list(map())
  def get_rows(cache_key, ids) when is_tuple(cache_key) and is_list(ids) do
    case Cachex.get(@cache_name, cache_key) do
      {:ok, nil} ->
        []

      {:ok, %{quotes: quotes_map}} ->
        ids
        |> Enum.map(&Map.get(quotes_map, &1))
        |> Enum.reject(&is_nil/1)
    end
  end

  @doc """
  Returns all IDs from a cache entry.

  ## Example

      iex> Roda.QuotesCache.get_all_ids({:temp, "socket_123"})
      {:ok, [1, 2, 3]}
  """
  @spec get_all_ids(cache_key :: tuple()) :: {:ok, list()} | {:error, :not_found}
  def get_all_ids(cache_key) when is_tuple(cache_key) do
    case Cachex.get(@cache_name, cache_key) do
      {:ok, nil} -> {:error, :not_found}
      {:ok, %{all_ids: ids}} -> {:ok, ids}
    end
  end

  # --- Private functions ---

  defp build_cache_value(quotes) do
    quotes_map =
      quotes
      |> Enum.map(fn quote -> {quote.id, quote} end)
      |> Map.new()

    all_ids = Enum.map(quotes, & &1.id)

    %{
      quotes: quotes_map,
      all_ids: all_ids,
      loaded_at: DateTime.utc_now()
    }
  end
end
