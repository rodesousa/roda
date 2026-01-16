defmodule RodaWeb.ExportCache do
  @moduledoc """
  Temporary ETS-based cache for export data.

  Stores filtered rows temporarily for CSV download.
  Entries expire after 5 minutes.
  """
  use GenServer

  @table :export_cache
  @ttl_ms :timer.minutes(5)
  @cleanup_interval :timer.minutes(1)

  # ============================================
  # Client API
  # ============================================

  @doc """
  Starts the ExportCache GenServer.
  """
  def start_link(_opts) do
    GenServer.start_link(__MODULE__, [], name: __MODULE__)
  end

  @doc """
  Stores rows and returns a token for retrieval.

  ## Example

      iex> {:ok, token} = ExportCache.store(rows)
      iex> String.length(token) == 36
      true
  """
  @spec store(list()) :: {:ok, String.t()}
  def store(rows) when is_list(rows) do
    token = Ecto.UUID.generate()
    expires_at = System.monotonic_time(:millisecond) + @ttl_ms

    :ets.insert(@table, {token, rows, expires_at})
    {:ok, token}
  end

  @doc """
  Retrieves and deletes rows by token.

  Returns `{:ok, rows}` if found, `:error` if not found or expired.

  ## Example

      iex> {:ok, token} = ExportCache.store([%{id: 1}])
      iex> {:ok, rows} = ExportCache.pop(token)
      iex> rows
      [%{id: 1}]
  """
  @spec pop(String.t()) :: {:ok, list()} | :error
  def pop(token) do
    case :ets.lookup(@table, token) do
      [{^token, rows, expires_at}] ->
        :ets.delete(@table, token)
        now = System.monotonic_time(:millisecond)

        if now < expires_at do
          {:ok, rows}
        else
          :error
        end

      [] ->
        :error
    end
  end

  # ============================================
  # Server Callbacks
  # ============================================

  @impl true
  def init(_) do
    :ets.new(@table, [:named_table, :public, :set])
    schedule_cleanup()
    {:ok, %{}}
  end

  @impl true
  def handle_info(:cleanup, state) do
    cleanup_expired()
    schedule_cleanup()
    {:noreply, state}
  end

  defp schedule_cleanup do
    Process.send_after(self(), :cleanup, @cleanup_interval)
  end

  defp cleanup_expired do
    now = System.monotonic_time(:millisecond)

    :ets.select_delete(@table, [
      {{:"$1", :"$2", :"$3"}, [{:<, :"$3", now}], [true]}
    ])
  end
end
