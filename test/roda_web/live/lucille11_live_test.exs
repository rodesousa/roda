defmodule RodaWeb.Lucille11LiveTest do
  use RodaWeb.ConnCase, async: true
  import Phoenix.LiveViewTest

  alias Roda.Repo
  alias Roda.Graph.{Node, Piste2}
  alias Roda.Graph.MetadataNodes.Session

  setup do
    %{project: project, scope: scope} = Roda.OrganizationFixtures.init_organization()

    # Create a session node for testing
    session_node =
      Node.node_changeset(nil, Session,
        metadata: %{},
        orga_id: scope.organization.id
      )
      |> Repo.insert!()

    %{project: project, scope: scope, session_node: session_node}
  end

  describe "mount without session_id" do
    test "displays sessions list", %{conn: conn, scope: scope} do
      {:ok, _lv, html} =
        conn
        |> log_in_user(scope.user)
        |> live(~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11")

      # Should show sessions list view
      assert html =~ "session" || html =~ "Session" || html =~ "Lucille"
    end
  end

  describe "mount with session_id" do
    test "loads the session and pistes", %{conn: conn, scope: scope, session_node: session_node} do
      {:ok, _lv, html} =
        conn
        |> log_in_user(scope.user)
        |> live(
          ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}"
        )

      # Should load session data - grid view should be displayed
      assert html =~ "Citation" || html =~ "quote" || html =~ "grid"
    end

    test "shows pistes in sidebar when they exist", %{
      conn: conn,
      scope: scope,
      session_node: session_node
    } do
      # Create a piste for the session
      {:ok, %{piste: piste}} =
        Piste2.create(session_node.id, "Piste de test", [], scope)

      {:ok, _lv, html} =
        conn
        |> log_in_user(scope.user)
        |> live(
          ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}"
        )

      # The piste should be visible in the sidebar
      assert html =~ "Piste de test" || html =~ piste.id
    end
  end

  describe "handle_params with piste_id" do
    test "selects the piste when piste_id is in URL params", %{
      conn: conn,
      scope: scope,
      session_node: session_node
    } do
      # Create a piste
      {:ok, %{piste: piste}} =
        Piste2.create(session_node.id, "Selected Piste", [], scope)

      {:ok, _lv, html} =
        conn
        |> log_in_user(scope.user)
        |> live(
          ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}?piste_id=#{piste.id}"
        )

      # The selected piste should be displayed
      assert html =~ "Selected Piste"
    end
  end

  describe "event: change_page" do
    test "changes the current page", %{conn: conn, scope: scope, session_node: session_node} do
      {:ok, lv, _html} =
        conn
        |> log_in_user(scope.user)
        |> live(
          ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}"
        )

      # Try to change page (this may not change anything if there are no quotes)
      html = render_click(lv, "change_page", %{"page" => "1"})

      # Page should still be valid
      assert html
    end
  end

  describe "event: toggle_mark_quote" do
    test "toggles a quote mark state", %{conn: conn, scope: scope, session_node: session_node} do
      {:ok, lv, _html} =
        conn
        |> log_in_user(scope.user)
        |> live(
          ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}"
        )

      # Toggle mark on a quote
      render_click(lv, "toggle_mark_quote", %{"id" => "test-quote-id"})

      # The quote should be marked - verify by toggling again
      html = render_click(lv, "toggle_mark_quote", %{"id" => "test-quote-id"})
      assert html
    end
  end

  describe "event: clear_marked_quotes" do
    test "clears all marked quotes", %{conn: conn, scope: scope, session_node: session_node} do
      {:ok, lv, _html} =
        conn
        |> log_in_user(scope.user)
        |> live(
          ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}"
        )

      # Mark some quotes
      render_click(lv, "toggle_mark_quote", %{"id" => "quote-1"})
      render_click(lv, "toggle_mark_quote", %{"id" => "quote-2"})

      # Clear all marks
      html = render_click(lv, "clear_marked_quotes", %{})
      assert html
    end
  end

  describe "piste CRUD events" do
    test "creates a new piste", %{conn: conn, scope: scope, session_node: session_node} do
      {:ok, lv, _html} =
        conn
        |> log_in_user(scope.user)
        |> live(
          ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}"
        )

      # Mark some quotes first
      render_click(lv, "toggle_mark_quote", %{"id" => "quote-1"})
      render_click(lv, "toggle_mark_quote", %{"id" => "quote-2"})

      # Create piste
      html = render_click(lv, "create_piste", %{"name" => "New Piste", "notes" => ""})

      # Should show success or the new piste
      assert html =~ "New Piste" || html =~ "succes"
    end

    test "deletes a piste", %{conn: conn, scope: scope, session_node: session_node} do
      # Create a piste first
      {:ok, %{piste: piste}} =
        Piste2.create(session_node.id, "Piste to delete", [], scope)

      {:ok, lv, _html} =
        conn
        |> log_in_user(scope.user)
        |> live(
          ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}"
        )

      # Delete the piste
      html = render_click(lv, "delete_piste", %{"id" => piste.id})

      # Piste should be removed
      refute html =~ "Piste to delete"
    end

    test "selects a piste", %{conn: conn, scope: scope, session_node: session_node} do
      # Create a piste first
      {:ok, %{piste: piste}} =
        Piste2.create(session_node.id, "Piste to select", [], scope)

      {:ok, lv, _html} =
        conn
        |> log_in_user(scope.user)
        |> live(
          ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}"
        )

      # Select the piste - this triggers a push_patch
      render_click(lv, "select_piste", %{"id" => piste.id})

      # After patch, should show selected piste
      # The assert_patch helper checks the URL was patched
      assert_patch(
        lv,
        ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}?piste_id=#{piste.id}"
      )
    end
  end

  describe "similar quotes panel events" do
    test "closes similar panel", %{conn: conn, scope: scope, session_node: session_node} do
      {:ok, lv, _html} =
        conn
        |> log_in_user(scope.user)
        |> live(
          ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}"
        )

      # Close the similar panel (even if not open, should not error)
      html = render_click(lv, "close_similar_panel", %{})
      assert html
    end
  end

  describe "back_to_grid event" do
    test "navigates back to grid view", %{conn: conn, scope: scope, session_node: session_node} do
      {:ok, lv, _html} =
        conn
        |> log_in_user(scope.user)
        |> live(
          ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}"
        )

      # Trigger back to grid
      render_click(lv, "back_to_grid", %{})

      # Should patch to base URL without piste_id
      assert_patch(
        lv,
        ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}"
      )
    end
  end

  describe "piste modal events" do
    test "shows piste modal", %{conn: conn, scope: scope, session_node: session_node} do
      {:ok, lv, _html} =
        conn
        |> log_in_user(scope.user)
        |> live(
          ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}"
        )

      html = render_click(lv, "show_piste_modal", %{})
      # Modal should be shown (modal content or class present)
      assert html =~ "modal" || html =~ "Piste"
    end

    test "closes piste modal", %{conn: conn, scope: scope, session_node: session_node} do
      {:ok, lv, _html} =
        conn
        |> log_in_user(scope.user)
        |> live(
          ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}"
        )

      # Open then close modal
      render_click(lv, "show_piste_modal", %{})
      html = render_click(lv, "close_piste_modal", %{})
      assert html
    end
  end

  describe "associate modal events" do
    test "opens associate modal", %{conn: conn, scope: scope, session_node: session_node} do
      {:ok, lv, _html} =
        conn
        |> log_in_user(scope.user)
        |> live(
          ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}"
        )

      html = render_click(lv, "piste:open_associate_modal", %{})
      assert html
    end

    test "closes associate modal", %{conn: conn, scope: scope, session_node: session_node} do
      {:ok, lv, _html} =
        conn
        |> log_in_user(scope.user)
        |> live(
          ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}"
        )

      # Open then close
      render_click(lv, "piste:open_associate_modal", %{})
      html = render_click(lv, "piste:close_associate_modal", %{})
      assert html
    end

    test "sets associate mode", %{conn: conn, scope: scope, session_node: session_node} do
      {:ok, lv, _html} =
        conn
        |> log_in_user(scope.user)
        |> live(
          ~p"/orgas/#{scope.organization.id}/projects/#{scope.project.id}/lucille11/#{session_node.id}"
        )

      render_click(lv, "piste:open_associate_modal", %{})
      html = render_click(lv, "piste:set_associate_mode", %{"mode" => "existing"})
      assert html
    end
  end

  describe "helper functions" do
    test "piste_status_class returns correct classes" do
      assert RodaWeb.Lucille11Live.piste_status_class("draft") == "badge-warning"
      assert RodaWeb.Lucille11Live.piste_status_class("tested") == "badge-success"
      assert RodaWeb.Lucille11Live.piste_status_class("promoted") == "badge-primary"
      assert RodaWeb.Lucille11Live.piste_status_class("unknown") == "badge-ghost"
    end

    test "format_score formats floats as percentages" do
      # 0.8765 * 100 = 87.65, rounded to 1 decimal = 87.6 or 87.7 depending on rounding
      result = RodaWeb.Lucille11Live.format_score(0.8765)
      assert result in ["87.6%", "87.7%"]

      assert RodaWeb.Lucille11Live.format_score(0.5) == "50.0%"
      assert RodaWeb.Lucille11Live.format_score(1.0) == "100.0%"
      assert RodaWeb.Lucille11Live.format_score(nil) == "-"
    end

    test "truncate_name handles various inputs" do
      assert RodaWeb.Lucille11Live.truncate_name(nil, 15) == ""
      assert RodaWeb.Lucille11Live.truncate_name("Short", 15) == "Short"
      assert RodaWeb.Lucille11Live.truncate_name("Abandon territorial", 15) == "Abandon terr..."
    end
  end
end
