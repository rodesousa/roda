defmodule Roda.Graph.Transaction do
  alias Roda.Repo
  alias Roda.Graph, as: G
  alias Roda.Graph.{MetadataNodes, MetadataEdges, Node, Edge}
  alias Roda.Accounts.Scope

  def add_session(metadata, group_node, orga_id) do
    Ecto.Multi.new()
    |> Ecto.Multi.insert(:session, fn _ ->
      Node.node_changeset(nil, MetadataNodes.Session,
        metadata: metadata,
        orga_id: orga_id
      )
    end)
    |> Ecto.Multi.insert(:edge, fn %{session: session} ->
      Edge.edge_changeset(MetadataEdges.GroupHasSession, group_node, session, orga_id: orga_id)
    end)
    |> Repo.transact()
  end

  def add_rapport(metadata, group_node, orga_id) do
    Ecto.Multi.new()
    |> Ecto.Multi.insert(:rapport, fn _ ->
      Node.node_changeset(nil, MetadataNodes.Rapport,
        metadata: metadata,
        orga_id: orga_id
      )
    end)
    |> Ecto.Multi.insert(:edge, fn %{rapport: rapport} ->
      Edge.edge_changeset(MetadataEdges.GroupHasRapport, group_node, rapport, orga_id: orga_id)
    end)
    |> Repo.transact()
  end

  def add_analysis(metadata, rapport_node, %Scope{} = scope) do
    Ecto.Multi.new()
    |> Ecto.Multi.insert(:analysis, fn _ ->
      Node.node_changeset(nil, MetadataNodes.Analysis,
        metadata: metadata,
        orga_id: scope.organization.id
      )
    end)
    |> Ecto.Multi.insert(:edge, fn %{analysis: analysis} ->
      Edge.edge_changeset(MetadataEdges.HasAnalysis, rapport_node, analysis,
        orga_id: scope.organization.id
      )
    end)
    |> Repo.transact()
  end

  def add_session_theme(%G.Node{} = theme_node, %G.Node{} = session_node, %Scope{} = scope) do
    Ecto.Multi.new()
    |> Ecto.Multi.insert(:edge, fn _ ->
      Edge.edge_changeset(G.MetadataEdges.SessionHasTheme, session_node, theme_node,
        orga_id: scope.organization.id
      )
    end)
    |> Repo.transact()
  end

  def add_session_theme(metadata, %G.Node{} = session_node, %Scope{} = scope) do
    # G.Node.node_changeset(nil, G.MetadataNodes.SessionTheme, metadata: %{theme: prompt, embedding: reformulation_embeddings |> hd |> Map.get("embedding")}, orga_id: 1)
    Ecto.Multi.new()
    |> Ecto.Multi.insert(:theme, fn _ ->
      Node.node_changeset(nil, G.MetadataNodes.SessionTheme,
        metadata: metadata,
        orga_id: scope.organization.id
      )
    end)
    |> Ecto.Multi.insert(:edge, fn %{theme: theme} ->
      Edge.edge_changeset(G.MetadataEdges.SessionHasTheme, session_node, theme,
        orga_id: scope.organization.id
      )
    end)
    |> Repo.transact()
  end

  def add_analysis_session(metadata, session_node, %Scope{} = scope) do
    Ecto.Multi.new()
    |> Ecto.Multi.insert(:analysis, fn _ ->
      Node.node_changeset(nil, MetadataNodes.Analysis,
        metadata: metadata,
        orga_id: scope.organization.id
      )
    end)
    |> Ecto.Multi.insert(:edge, fn %{analysis: analysis} ->
      Edge.edge_changeset(G.MetadataEdges.SessionHasAnalysis, session_node, analysis,
        orga_id: scope.organization.id
      )
    end)
    |> Repo.transact()
  end
end
