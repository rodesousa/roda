defmodule Roda.Graph.Piste2Test do
  use Roda.DataCase

  alias Roda.Graph.{Node, Edge, Piste2}
  alias Roda.Graph.MetadataNodes.Session
  alias Roda.Graph.MetadataNodes.Piste2, as: Piste2Meta
  alias Roda.Graph.MetadataEdges.SessionHasPiste2

  # Generate a random UUID for testing "not found" scenarios
  defp random_uuid, do: Uniq.UUID.uuid7()

  setup do
    %{project: project, scope: scope} = Roda.OrganizationFixtures.init_organization()

    # Create a session node for testing
    session_node =
      Node.node_changeset(nil, Session,
        metadata: %{},
        orga_id: scope.organization.id
      )
      |> Roda.Repo.insert!()

    %{
      project: project,
      scope: scope,
      orga_id: scope.organization.id,
      session_node: session_node
    }
  end

  describe "create/4" do
    test "creates a Piste2 with session_id, name, quote_ids, scope", %{
      scope: scope,
      session_node: session_node
    } do
      name = "Sentiment d'abandon"
      quote_ids = ["quote-1", "quote-2", "quote-3"]

      assert {:ok, %{piste: piste, edge: edge}} =
               Piste2.create(session_node.id, name, quote_ids, scope)

      # Reload from DB to get string keys
      reloaded = Roda.Repo.get(Node, piste.id)

      # Verify piste node
      assert reloaded.type == Piste2Meta.type()
      assert reloaded.metadata["name"] == name
      assert reloaded.metadata["status"] == "draft"
      assert reloaded.metadata["quote_ids"] == quote_ids
      assert reloaded.metadata["notes"] == nil
      assert reloaded.metadata["test_results"] == nil
      assert reloaded.orga_id == scope.organization.id

      # Verify edge
      assert edge.type == SessionHasPiste2.type()
      assert edge.source_id == session_node.id
      assert edge.target_id == piste.id
    end

    test "returns error when session not found", %{scope: scope} do
      non_existent_id = random_uuid()

      assert {:error, :session_not_found} =
               Piste2.create(non_existent_id, "Test", [], scope)
    end
  end

  describe "update/2" do
    test "updates name and notes", %{scope: scope, session_node: session_node} do
      {:ok, %{piste: piste}} = Piste2.create(session_node.id, "Original", [], scope)

      assert {:ok, updated} = Piste2.update(piste.id, %{name: "Updated name", notes: "Some notes"})

      # Reload to get string keys
      reloaded = Roda.Repo.get(Node, updated.id)
      assert reloaded.metadata["name"] == "Updated name"
      assert reloaded.metadata["notes"] == "Some notes"
    end

    test "returns error when piste not found" do
      non_existent_id = random_uuid()
      assert {:error, :not_found} = Piste2.update(non_existent_id, %{name: "Test"})
    end
  end

  describe "delete/1" do
    test "deletes the Piste2 and its edges", %{scope: scope, session_node: session_node} do
      {:ok, %{piste: piste}} = Piste2.create(session_node.id, "To delete", [], scope)

      # Count before
      pistes_before = Node.get_all_by_type(Piste2Meta) |> length()
      edges_before = Edge.get_all_by_type(SessionHasPiste2) |> length()

      assert {:ok, result} = Piste2.delete(piste.id)
      assert result.piste.id == piste.id

      # Count after
      pistes_after = Node.get_all_by_type(Piste2Meta) |> length()
      edges_after = Edge.get_all_by_type(SessionHasPiste2) |> length()

      assert pistes_after == pistes_before - 1
      assert edges_after == edges_before - 1
    end

    test "returns error when piste not found" do
      non_existent_id = random_uuid()
      assert {:error, :not_found} = Piste2.delete(non_existent_id)
    end
  end

  describe "list_for_session/1" do
    test "lists Piste2s for a session", %{scope: scope, session_node: session_node} do
      {:ok, %{piste: piste1}} = Piste2.create(session_node.id, "Piste 1", [], scope)
      {:ok, %{piste: piste2}} = Piste2.create(session_node.id, "Piste 2", [], scope)

      pistes = Piste2.list_for_session(session_node.id)

      assert length(pistes) == 2
      ids = Enum.map(pistes, & &1.id)
      assert piste1.id in ids
      assert piste2.id in ids
    end

    test "returns empty list when session has no pistes", %{session_node: session_node} do
      assert Piste2.list_for_session(session_node.id) == []
    end
  end

  describe "get/1" do
    test "retrieves a Piste2 by ID", %{scope: scope, session_node: session_node} do
      {:ok, %{piste: piste}} = Piste2.create(session_node.id, "Test Piste", [], scope)

      assert {:ok, retrieved} = Piste2.get(piste.id)
      assert retrieved.id == piste.id
      assert retrieved.metadata["name"] == "Test Piste"
    end

    test "returns error when piste not found" do
      non_existent_id = random_uuid()
      assert {:error, :not_found} = Piste2.get(non_existent_id)
    end
  end

  describe "mark_as_tested/2" do
    test "changes status from draft to tested with test_results", %{
      scope: scope,
      session_node: session_node
    } do
      {:ok, %{piste: piste}} = Piste2.create(session_node.id, "Test Piste", [], scope)

      # Reload to verify initial state
      initial = Roda.Repo.get(Node, piste.id)
      assert initial.metadata["status"] == "draft"

      test_results = %{
        "exception_ids" => ["q1", "q2"],
        "counter_example_ids" => ["q3", "q4"],
        "geo_dispersion" => 0.72,
        "diversity_score" => 0.65
      }

      assert {:ok, _updated} = Piste2.mark_as_tested(piste.id, test_results)

      # Reload to get string keys
      reloaded = Roda.Repo.get(Node, piste.id)
      assert reloaded.metadata["status"] == "tested"
      assert reloaded.metadata["test_results"] == test_results
      assert reloaded.metadata["tested_at"] != nil
    end

    test "returns error when piste not found" do
      non_existent_id = random_uuid()
      assert {:error, :not_found} = Piste2.mark_as_tested(non_existent_id, %{})
    end
  end

  describe "promote_to_theme/1" do
    test "changes status from tested to promoted", %{scope: scope, session_node: session_node} do
      {:ok, %{piste: piste}} = Piste2.create(session_node.id, "Test Piste", [], scope)

      # First mark as tested
      {:ok, _tested} = Piste2.mark_as_tested(piste.id, %{"score" => 0.8})

      # Verify tested state
      reloaded = Roda.Repo.get(Node, piste.id)
      assert reloaded.metadata["status"] == "tested"

      # Now promote
      assert {:ok, _promoted} = Piste2.promote_to_theme(piste.id)

      # Reload and verify
      final = Roda.Repo.get(Node, piste.id)
      assert final.metadata["status"] == "promoted"
    end

    test "returns error when status is draft (not tested)", %{
      scope: scope,
      session_node: session_node
    } do
      {:ok, %{piste: piste}} = Piste2.create(session_node.id, "Draft Piste", [], scope)

      # Reload to verify draft state
      reloaded = Roda.Repo.get(Node, piste.id)
      assert reloaded.metadata["status"] == "draft"

      assert {:error, :not_tested} = Piste2.promote_to_theme(piste.id)
    end

    test "returns error when piste not found" do
      non_existent_id = random_uuid()
      assert {:error, :not_found} = Piste2.promote_to_theme(non_existent_id)
    end
  end

  describe "add_quotes/2" do
    test "adds quote_ids to existing list", %{scope: scope, session_node: session_node} do
      {:ok, %{piste: piste}} =
        Piste2.create(session_node.id, "Test", ["q1", "q2"], scope)

      assert {:ok, _updated} = Piste2.add_quotes(piste.id, ["q3", "q4"])

      # Reload to get string keys
      reloaded = Roda.Repo.get(Node, piste.id)
      assert reloaded.metadata["quote_ids"] == ["q1", "q2", "q3", "q4"]
    end

    test "does not duplicate quote_ids", %{scope: scope, session_node: session_node} do
      {:ok, %{piste: piste}} =
        Piste2.create(session_node.id, "Test", ["q1", "q2"], scope)

      assert {:ok, _updated} = Piste2.add_quotes(piste.id, ["q2", "q3"])

      # Reload to get string keys
      reloaded = Roda.Repo.get(Node, piste.id)
      assert reloaded.metadata["quote_ids"] == ["q1", "q2", "q3"]
    end

    test "returns error when piste not found" do
      non_existent_id = random_uuid()
      assert {:error, :not_found} = Piste2.add_quotes(non_existent_id, ["q1"])
    end
  end

  describe "remove_quotes/2" do
    test "removes quote_ids from list", %{scope: scope, session_node: session_node} do
      {:ok, %{piste: piste}} =
        Piste2.create(session_node.id, "Test", ["q1", "q2", "q3"], scope)

      assert {:ok, _updated} = Piste2.remove_quotes(piste.id, ["q1", "q2"])

      # Reload to get string keys
      reloaded = Roda.Repo.get(Node, piste.id)
      assert reloaded.metadata["quote_ids"] == ["q3"]
    end

    test "handles removing non-existent quote_ids gracefully", %{
      scope: scope,
      session_node: session_node
    } do
      {:ok, %{piste: piste}} =
        Piste2.create(session_node.id, "Test", ["q1", "q2"], scope)

      assert {:ok, _updated} = Piste2.remove_quotes(piste.id, ["q99"])

      # Reload to get string keys
      reloaded = Roda.Repo.get(Node, piste.id)
      assert reloaded.metadata["quote_ids"] == ["q1", "q2"]
    end

    test "returns error when piste not found" do
      non_existent_id = random_uuid()
      assert {:error, :not_found} = Piste2.remove_quotes(non_existent_id, ["q1"])
    end
  end
end
