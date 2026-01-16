defmodule Roda.Graph.Extractions do
  import Ecto.Query

  alias Roda.Repo
  alias Roda.Graph.{Node, Edge}
  alias Roda.Graph.MetadataNodes.{Source, Quote, Theme, Keyword, Location}

  alias Roda.Graph.MetadataEdges.{
    ExtractedFrom,
    IsAKeywordOf,
    IsMainThemeOf,
    IsSubthemeOf,
    SourceIsLocatedAt
  }

  def add_subgraph(contribution, contribution_id, organization_id, source_node) do
    Ecto.Multi.new()
    |> Ecto.Multi.insert(:quote, fn _ ->
      Node.node_changeset(contribution_id, Quote,
        metadata: %{quote: contribution["citation"]},
        orga_id: organization_id
      )
    end)
    |> Ecto.Multi.run(:theme, fn repo, _changes ->
      node = get_node_by_metadata(Theme, "theme", contribution["theme"], organization_id)

      case node do
        nil ->
          Node.node_changeset(nil, Theme,
            metadata: %{theme: contribution["theme"]},
            orga_id: organization_id
          )
          |> repo.insert()

        existing ->
          {:ok, existing}
      end
    end)
    |> Ecto.Multi.run(:subtheme, fn repo, _changes ->
      node = get_node_by_metadata(Theme, "theme", contribution["sous_theme"], organization_id)

      case node do
        nil ->
          Node.node_changeset(nil, Theme,
            metadata: %{theme: contribution["sous_theme"]},
            orga_id: organization_id
          )
          |> repo.insert()

        existing ->
          {:ok, existing}
      end
    end)
    # |> Ecto.Multi.run(:keywords, fn repo, _changes ->
    #   keywords = contribution["mots_cles"] || []
    #
    #   results =
    #     Enum.map(keywords, fn keyword ->
    #       case get_node_by_metadata(Keyword, "keyword", keyword, organization_id) do
    #         nil ->
    #           Node.node_changeset(nil, Keyword,
    #             metadata: %{keyword: keyword},
    #             orga_id: organization_id
    #           )
    #           |> repo.insert()
    #
    #         existing ->
    #           {:ok, existing}
    #       end
    #     end)
    #
    #   errors =
    #     Enum.filter(results, fn
    #       {:ok, _} -> false
    #       {:error, _} -> true
    #     end)
    #
    #   case errors do
    #     [] -> {:ok, Enum.map(results, fn {:ok, node} -> node end)}
    #     [{:error, reason} | _] -> {:error, reason}
    #   end
    # end)
    |> Ecto.Multi.insert(:extracted_from, fn %{quote: quote} ->
      Edge.edge_changeset(ExtractedFrom, quote, source_node, orga_id: organization_id)
    end)
    # |> Ecto.Multi.run(:is_a_keyword_of, fn repo, %{keywords: keywords, quote: quote} ->
    #   results =
    #     Enum.map(keywords, fn keyword ->
    #       Edge.edge_changeset(IsAKeywordOf, keyword, quote, orga_id: organization_id)
    #       |> repo.insert()
    #     end)
    #
    #   errors = Enum.filter(results, &match?({:error, _}, &1))
    #
    #   case errors do
    #     [] -> {:ok, Enum.map(results, fn {:ok, edge} -> edge end)}
    #     [{:error, reason} | _] -> {:error, reason}
    #   end
    # end)
    |> Ecto.Multi.insert(:is_main_theme_of, fn %{quote: quote, theme: theme} ->
      Edge.edge_changeset(IsMainThemeOf, theme, quote, orga_id: organization_id)
    end)
    |> Ecto.Multi.insert(:is_subtheme_of, fn %{quote: quote, subtheme: subtheme} ->
      Edge.edge_changeset(IsSubthemeOf, subtheme, quote, orga_id: organization_id)
    end)
    |> Repo.transaction()
  end

  def get_node_by_metadata(metadata_node, field, value, orga_id) do
    Node
    |> where(
      [n],
      n.type == ^metadata_node.type() and
        fragment("metadata ->> ? = ?", ^field, ^value) and
        n.orga_id == ^orga_id
    )
    |> Repo.one()
  end

  def get_location(city, region, department, orga_id) do
    Node
    |> where(
      [n],
      n.type == ^Location.type() and
        fragment("metadata ->> 'city' = ?", ^city) and
        fragment("metadata ->> 'region' = ?", ^region) and
        fragment("metadata ->> 'department' = ?", ^department) and
        n.orga_id == ^orga_id
    )
    |> Repo.one()
  end
end
