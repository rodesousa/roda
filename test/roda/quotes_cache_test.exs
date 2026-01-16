defmodule Roda.QuotesCacheTest do
  use ExUnit.Case, async: true

  alias Roda.QuotesCache

  @sample_quotes [
    %{id: "q1", quote: "First quote", city: "Paris", region: "IDF"},
    %{id: "q2", quote: "Second quote", city: "Lyon", region: "ARA"},
    %{id: "q3", quote: "Third quote", city: "Marseille", region: "PACA"}
  ]

  describe "store_temp/2 and get_temp/1" do
    test "stores and retrieves quotes" do
      socket_id = "test_socket_#{System.unique_integer()}"

      assert :ok = QuotesCache.store_temp(socket_id, @sample_quotes)
      assert {:ok, data} = QuotesCache.get_temp(socket_id)

      assert Map.has_key?(data, :quotes)
      assert Map.has_key?(data, :all_ids)
      assert Map.has_key?(data, :loaded_at)

      assert data.all_ids == ["q1", "q2", "q3"]
      assert data.quotes["q1"].quote == "First quote"
    end

    test "returns error for non-existent key" do
      assert {:error, :not_found} = QuotesCache.get_temp("non_existent_socket")
    end
  end

  describe "touch_temp/1" do
    test "refreshes TTL without error" do
      socket_id = "test_socket_touch_#{System.unique_integer()}"
      QuotesCache.store_temp(socket_id, @sample_quotes)

      assert :ok = QuotesCache.touch_temp(socket_id)
      assert {:ok, _} = QuotesCache.get_temp(socket_id)
    end
  end

  describe "store_analysis/2 and get_analysis/1" do
    test "stores and retrieves analysis quotes" do
      analysis_id = "analysis_#{System.unique_integer()}"

      assert :ok = QuotesCache.store_analysis(analysis_id, @sample_quotes)
      assert {:ok, data} = QuotesCache.get_analysis(analysis_id)

      assert data.all_ids == ["q1", "q2", "q3"]
    end

    test "returns error for non-existent analysis" do
      assert {:error, :not_found} = QuotesCache.get_analysis("non_existent_analysis")
    end
  end

  describe "promote_to_analysis/2" do
    test "moves data from temp to analysis cache" do
      socket_id = "test_socket_promote_#{System.unique_integer()}"
      analysis_id = "analysis_promote_#{System.unique_integer()}"

      QuotesCache.store_temp(socket_id, @sample_quotes)

      assert :ok = QuotesCache.promote_to_analysis(socket_id, analysis_id)

      # Temp cache should be empty
      assert {:error, :not_found} = QuotesCache.get_temp(socket_id)

      # Analysis cache should have the data
      assert {:ok, data} = QuotesCache.get_analysis(analysis_id)
      assert data.all_ids == ["q1", "q2", "q3"]
    end

    test "returns error when temp cache doesn't exist" do
      assert {:error, :not_found} =
               QuotesCache.promote_to_analysis("non_existent", "some_analysis")
    end
  end

  describe "get_rows/2" do
    test "retrieves rows by IDs from temp cache" do
      socket_id = "test_socket_rows_#{System.unique_integer()}"
      QuotesCache.store_temp(socket_id, @sample_quotes)

      rows = QuotesCache.get_rows({:temp, socket_id}, ["q1", "q3"])

      assert length(rows) == 2
      assert Enum.at(rows, 0).id == "q1"
      assert Enum.at(rows, 1).id == "q3"
    end

    test "retrieves rows by IDs from analysis cache" do
      analysis_id = "analysis_rows_#{System.unique_integer()}"
      QuotesCache.store_analysis(analysis_id, @sample_quotes)

      rows = QuotesCache.get_rows({:analysis, analysis_id}, ["q2"])

      assert length(rows) == 1
      assert Enum.at(rows, 0).city == "Lyon"
    end

    test "skips non-existent IDs" do
      socket_id = "test_socket_skip_#{System.unique_integer()}"
      QuotesCache.store_temp(socket_id, @sample_quotes)

      rows = QuotesCache.get_rows({:temp, socket_id}, ["q1", "non_existent", "q2"])

      assert length(rows) == 2
    end

    test "returns empty list for non-existent cache key" do
      rows = QuotesCache.get_rows({:temp, "non_existent"}, ["q1"])

      assert rows == []
    end
  end

  describe "get_all_ids/1" do
    test "returns all IDs from cache" do
      socket_id = "test_socket_ids_#{System.unique_integer()}"
      QuotesCache.store_temp(socket_id, @sample_quotes)

      assert {:ok, ids} = QuotesCache.get_all_ids({:temp, socket_id})
      assert ids == ["q1", "q2", "q3"]
    end

    test "returns error for non-existent key" do
      assert {:error, :not_found} = QuotesCache.get_all_ids({:temp, "non_existent"})
    end
  end
end
