defmodule Roda.Graph.Themes do
  alias Roda.Repo
  alias Roda.Graph.{Node, Edge, MetadataNodes, MetadataEdges}
  import Ecto.Query

  def find_in(themes, orga_id) do
    Node
    |> where(
      [n],
      n.type == ^MetadataNodes.Theme.type() and n.orga_id == ^orga_id and
        fragment("? ->> 'theme' = ANY(?)", n.metadata, ^themes)
    )
    |> join(:inner, [n], e in Edge,
      on:
        e.source_id == n.id and
          e.type in [^MetadataEdges.IsMainThemeOf.type(), ^MetadataEdges.IsSubthemeOf.type()]
    )
    |> select([n, e], e.target_id)
    |> Repo.all()
  end

  def get_quote_by_ids(ids) do
    ids = Enum.uniq(ids)

    Node
    |> where([n], n.type == ^MetadataNodes.Quote.type() and n.id in ^ids)
    |> join(:inner, [q], qs in Edge,
      on: q.id == qs.source_id and qs.type == ^MetadataEdges.ExtractedFrom.type()
    )
    |> join(:inner, [_, qs], s in Node,
      on: s.id == qs.target_id and s.type == ^MetadataNodes.Source.type()
    )
    |> select([q, _, s], %{
      id: q.id,
      quote: fragment("? ->> 'quote'", q.metadata),
      city: fragment("? -> 'payload' -> 'rapport' ->> 'lieu'", s.metadata),
      department: fragment("? -> 'payload' -> 'rapport' ->> 'departement'", s.metadata),
      region: fragment("? -> 'payload' -> 'rapport' ->> 'region'", s.metadata)
    })
    |> Repo.all()
  end
end
