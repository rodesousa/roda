defmodule Roda.Graph.ExtractionsTest do
  use Roda.DataCase

  alias Roda.Graph.{Node, Edge, Extractions}
  alias Roda.Graph.MetadataNodes.{Quote, Theme, Keyword}
  alias Roda.Graph.MetadataEdges.{ExtractedFrom, IsAKeywordOf, IsMainThemeOf, IsSubthemeOf}
  alias Roda.Graph.Sources

  setup do
    %{project: project, scope: scope} = Roda.OrganizationFixtures.init_organization()

    # Create a source node for testing
    {:ok, group_node} = Sources.create_group(scope)
    {:ok, %{source: source_node}} = Sources.create_or_update_source(nil, %{}, group_node)

    %{
      project: project,
      scope: scope,
      orga_id: scope.organization.id,
      group_node: group_node,
      source_node: source_node
    }
  end

  describe "add_subgraph/5" do
    test "creates quote, theme, keywords nodes and edges", %{
      orga_id: orga_id,
      source_node: source_node,
      project: project
    } do
      contribution = %{
        "citation" => "Il faut reduire les impots",
        "theme" => "Fiscalite",
        "sous_theme" => "Impots locaux",
        "mots_cles" => ["impots", "taxes", "budget"]
      }

      # Count before
      quotes_before = Node.get_all_by_type(Quote) |> length()
      themes_before = Node.get_all_by_type(Theme) |> length()
      keywords_before = Node.get_all_by_type(Keyword) |> length()
      extracted_from_before = Edge.get_all_by_type(ExtractedFrom) |> length()
      is_keyword_of_before = Edge.get_all_by_type(IsAKeywordOf) |> length()
      is_main_theme_of_before = Edge.get_all_by_type(IsMainThemeOf) |> length()
      is_subtheme_of_before = Edge.get_all_by_type(IsSubthemeOf) |> length()

      # Execute
      contribution_id = Uniq.UUID.uuid7()

      assert {:ok, _result} =
               Extractions.add_subgraph(
                 contribution,
                 contribution_id,
                 orga_id,
                 source_node
               )

      # Count after
      quotes_after = Node.get_all_by_type(Quote) |> length()
      themes_after = Node.get_all_by_type(Theme) |> length()
      keywords_after = Node.get_all_by_type(Keyword) |> length()
      extracted_from_after = Edge.get_all_by_type(ExtractedFrom) |> length()
      is_keyword_of_after = Edge.get_all_by_type(IsAKeywordOf) |> length()
      is_main_theme_of_after = Edge.get_all_by_type(IsMainThemeOf) |> length()
      is_subtheme_of_after = Edge.get_all_by_type(IsSubthemeOf) |> length()

      # Assertions counts
      assert quotes_after == quotes_before + 1
      # theme + sous_theme
      assert themes_after == themes_before + 2
      assert keywords_after == keywords_before + 3
      assert extracted_from_after == extracted_from_before + 1
      assert is_keyword_of_after == is_keyword_of_before + 3
      assert is_main_theme_of_after == is_main_theme_of_before + 1
      assert is_subtheme_of_after == is_subtheme_of_before + 1

      # Verify theme values
      themes = Node.get_all_by_type(Theme)
      theme_values = Enum.map(themes, & &1.metadata["theme"]) |> Enum.sort()
      assert theme_values == ["Fiscalite", "Impots locaux"]

      # Verify quote value
      [quote_node] =
        Node.get_all_by_type(Quote)

      assert quote_node.metadata["quote"] == "Il faut reduire les impots"

      # Verify keywords values
      keywords = Node.get_all_by_type(Keyword)
      keyword_values = Enum.map(keywords, & &1.metadata["keyword"]) |> Enum.sort()
      assert keyword_values == ["budget", "impots", "taxes"]

      # Verify IsMainThemeOf edge links correct theme to quote
      [is_main_theme_edge] = Edge.get_all_by_type(IsMainThemeOf)
      theme_node = Roda.Repo.get(Node, is_main_theme_edge.source_id)
      assert theme_node.metadata["theme"] == "Fiscalite"
      assert is_main_theme_edge.target_id == quote_node.id

      # Verify IsSubthemeOf edge links correct subtheme to quote
      [is_subtheme_edge] = Edge.get_all_by_type(IsSubthemeOf)
      subtheme_node = Roda.Repo.get(Node, is_subtheme_edge.source_id)
      assert subtheme_node.metadata["theme"] == "Impots locaux"
      assert is_subtheme_edge.target_id == quote_node.id
    end

    test "reuses existing theme instead of creating duplicate", %{
      orga_id: orga_id,
      source_node: source_node,
      project: project
    } do
      contribution_1 = %{
        "citation" => "Il faut reduire les impots",
        "theme" => "Fiscalite",
        "sous_theme" => "Impots locaux",
        "mots_cles" => ["impots"]
      }

      contribution_2 = %{
        "citation" => "Les taxes sont trop elevees",
        "theme" => "Fiscalite",
        "sous_theme" => "TVA",
        "mots_cles" => ["taxes"]
      }

      # Count themes before
      themes_before = Node.get_all_by_type(Theme) |> length()
      is_main_theme_of_before = Edge.get_all_by_type(IsMainThemeOf) |> length()
      is_subtheme_of_before = Edge.get_all_by_type(IsSubthemeOf) |> length()

      assert themes_before == 0
      assert is_main_theme_of_before == 0
      assert is_subtheme_of_before == 0

      # First insertion
      contribution_id_1 = Uniq.UUID.uuid7()

      assert {:ok, _} =
               Extractions.add_subgraph(
                 contribution_1,
                 contribution_id_1,
                 orga_id,
                 source_node
               )

      themes_after_first = Node.get_all_by_type(Theme) |> length()
      is_main_theme_of_after_first = Edge.get_all_by_type(IsMainThemeOf) |> length()
      is_subtheme_of_after_first = Edge.get_all_by_type(IsSubthemeOf) |> length()

      # theme "Fiscalite" + sous_theme "Impots locaux"
      assert themes_after_first == 2
      assert is_main_theme_of_after_first == 1
      assert is_subtheme_of_after_first == 1

      # Second insertion with same theme
      contribution_id_2 = Uniq.UUID.uuid7()

      assert {:ok, _} =
               Extractions.add_subgraph(
                 contribution_2,
                 contribution_id_2,
                 orga_id,
                 source_node
               )

      themes_after_second = Node.get_all_by_type(Theme) |> length()
      is_main_theme_of_after_second = Edge.get_all_by_type(IsMainThemeOf) |> length()
      is_subtheme_of_after_second = Edge.get_all_by_type(IsSubthemeOf) |> length()

      # Still only 3 themes: "Fiscalite" (reused) + "Impots locaux" + "TVA"
      assert themes_after_second == 3
      # But 2 edges IsMainThemeOf (one per quote)
      assert is_main_theme_of_after_second == 2
      # And 2 edges IsSubthemeOf (one per quote)
      assert is_subtheme_of_after_second == 2

      # Verify theme values
      themes = Node.get_all_by_type(Theme)
      theme_values = Enum.map(themes, & &1.metadata["theme"]) |> Enum.sort()
      assert theme_values == ["Fiscalite", "Impots locaux", "TVA"]

      # Verify there is only ONE "Fiscalite" theme node
      fiscalite_themes = Enum.filter(themes, &(&1.metadata["theme"] == "Fiscalite"))
      assert length(fiscalite_themes) == 1

      # Verify quote values
      quotes = Node.get_all_by_type(Quote)
      quote_values = Enum.map(quotes, & &1.metadata["quote"]) |> Enum.sort()
      assert quote_values == ["Il faut reduire les impots", "Les taxes sont trop elevees"]

      # Verify IsMainThemeOf edges all point to "Fiscalite"
      is_main_theme_edges = Edge.get_all_by_type(IsMainThemeOf)

      Enum.each(is_main_theme_edges, fn edge ->
        theme_node = Roda.Repo.get(Node, edge.source_id)
        assert theme_node.metadata["theme"] == "Fiscalite"
      end)

      # Verify IsSubthemeOf edges point to correct subthemes
      is_subtheme_edges = Edge.get_all_by_type(IsSubthemeOf)
      subtheme_values =
        Enum.map(is_subtheme_edges, fn edge ->
          node = Roda.Repo.get(Node, edge.source_id)
          node.metadata["theme"]
        end)
        |> Enum.sort()

      assert subtheme_values == ["Impots locaux", "TVA"]
    end
  end
end
