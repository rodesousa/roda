defmodule Roda.Graph.Sources do
  @moduledoc """
  Handles source document processing and structured extraction for citizen contributions.
  """

  @doc """
  Returns the JSON schema for structured extraction of citizen contributions.

  ## Example

      iex> Roda.Graph.Sources.contribution_schema()
      %{type: "object", properties: %{...}}
  """

  require Logger
  alias Roda.Repo
  alias Roda.Graph, as: G
  alias Roda.Graph.MetadataNodes.{Source}
  alias Roda.LLM.Provider
  import Ecto.Query
  alias Roda.Accounts.Scope

  def get_or_generated_payload(source, link, %G.Node{} = group_node) do
    if source && source.metadata["payload"] not in [nil, %{}] do
      {:ok, source}
    else
      ext = Path.extname(link)

      graph_data = %{
        themes: top_values(G.MetadataEdges.IsMainThemeOf, "theme", group_node.orga_id, limit: 30),
        subthemes:
          top_values(G.MetadataEdges.IsSubthemeOf, "theme", group_node.orga_id, limit: 30)
      }

      with {:ok, filename} <- write_temporary_file(link, ext),
           source_content when is_binary(source_content) <- read(filename),
           Logger.info("Generate structured rapport #{link}"),
           # payload <- %{},
           payload when is_map(payload) <-
             generate_strucutred_payload(source_content, graph_data),
           {:ok, %{source: source}} <-
             create_or_update_source(
               source,
               %{
                 payload: payload,
                 link: link
               },
               group_node
             ) do
        {:ok, Repo.get(G.Node, source.id)}
      else
        error -> {:error, "#{inspect(error)}"}
      end
    end
  end

  def create_group(%Scope{} = s) do
    G.Node.node_changeset(s.project.id, G.Group, %{
      metadata: %{},
      orga_id: s.organization.id
    })
    |> Repo.insert()
  end

  def get_group(group_id) do
    G.Node
    |> where([n], n.type == ^G.Group.type() and n.id == ^group_id)
    |> Repo.one()
  end

  def embedding(), do: Repo.get(Provider, "019aa6af-8d69-74de-b490-8fc40ca1a0af")
  def chat(), do: Repo.get(Provider, "019a53b2-d7a4-7fb1-8e97-d3559bf3c9e4")

  def find_by_link(link) do
    G.Node
    |> where(
      [n],
      n.type == ^Source.type() and
        fragment("metadata ->> 'link' = ?", ^link)
    )
    |> Repo.one()
  end

  def is_supported_file?(filename) when is_bitstring(filename) do
    ext = Path.extname(filename)
    ext in [".pdf", ".docx"]
  end

  def is_supported_file?(_) do
    false
  end

  def create_or_update_source(nil, metadata, %G.Node{} = group_node) do
    Ecto.Multi.new()
    |> Ecto.Multi.insert(:source, fn _ ->
      G.Node.node_changeset(nil, Source, metadata: metadata, orga_id: group_node.orga_id)
    end)
    |> Ecto.Multi.insert(:edge, fn %{source: source} ->
      G.MetadataEdges.GroupHasSource.edge_changeset(
        group_node,
        source,
        orga_id: group_node.orga_id
      )
    end)
    |> Repo.transaction()
  end

  def create_or_update_source(node, metadata, _g) do
    Ecto.Multi.new()
    |> Ecto.Multi.update(:source, fn _ ->
      G.Node.node_changeset(node, Source, metadata: metadata)
    end)
    |> Repo.transaction()
  end

  def write_temporary_file(link, ext) when ext in [".pdf", ".docx"] do
    case Req.get(link) do
      {:ok, response} ->
        temp_path = "#{System.tmp_dir!()}/#{:rand.uniform(100_000)}#{ext}"
        File.write!(temp_path, response.body)
        {:ok, temp_path}

      _ ->
        :cannot_download
    end
  end

  def read(filename) do
    case Path.extname(filename) do
      ".pdf" ->
        try do
          # Timeout de 2 minutes pour les gros PDFs
          case GenServer.call(PdfExtractor, {:extract_text, [filename, []]}, 120_000) do
            {:ok, r} ->
              Enum.reduce(r, "", fn {_k, v}, acc ->
                """
                #{acc} \n
                #{v}
                """
              end)

            {:error, reason} ->
              {:error, "PDF extraction error: #{inspect(reason)}"}
          end
        catch
          :exit, {:timeout, _} ->
            {:error, "PDF extraction timeout (>2min)"}

          :exit, reason ->
            {:error, "PDF extraction failed: #{inspect(reason)}"}
        end

      ".docx" ->
        case Docxelixir.read_paragraphs(~c"#{filename}") do
          {:error, e} -> {:docx_problem, e}
          r -> Enum.join(r, "\n")
        end

      ext ->
        {:error, "#{ext} are not supported"}
    end
  end

  def generate_strucutred_payload(content, graph_data) do
    prompt = """
    #{prompt_to_extract_structured_info(graph_data)}

    <content>
    #{content}
    </content>
    """

    ReqLLM.generate_object!(
      "#{chat().provider_type}:#{chat().model}",
      prompt,
      payload_schema(),
      api_key: chat().api_key,
      receive_timeout: 120_000
    )
  end

  def prompt_to_extract_structured_info(%{
        themes: themes,
        subthemes: subthemes
      }) do
    """
    # Extraction de Contributions Citoyennes

    Tu es un expert en analyse de consultations citoyennes. Ta mission : extraire TOUTES les contributions d'un rapport de manière exhaustive et structurée.

    ## 🎯 Objectif

    Identifier et extraire EXACTEMENT chaque prise de parole citoyenne, même brève, sans exception. Chaque idée exprimée = une contribution distincte.

    ## 🏷️ Identification des Thèmes, sous thèmes et mots clés

    Identifie le thème principal de chaque contribution de manière précise et cohérente:

    - **Sois spécifique** : Préfère "Transition écologique" à "Environnement", "Justice fiscale" à "Impôts"
    - **Un seul thème** par contribution (le plus représentatif)
    - **Cohérence terminologique** : Réutilise les mêmes termes pour des sujets identiques (ex: toujours "Transition écologique", pas "Écologie" puis "Environnement")
    - **Nouveaux thèmes acceptés** : Crée un thème clair et précis si nécessaire
    - **Sous-thème** : Catégorie spécifique (ex: "Vote et élections", "Fiscalité locale", "Transport ferroviaire")
    - **Mots-clés** : 3 à 5 termes significatifs (substantifs, verbes d'action, noms propres)
    - Toujours préférer le PLURIEL ! (jeune -> jeunes, impôt -> impôts)

    ### Exemples de thèmes courants

    Voici les thèmes et sous thèmes les plus représentatif, prends en priorité ceux la si ils CORRESPONDENT avec les citations, sinon déduit les.:

    Themes:
    #{themes}

    Sous themes:
    #{subthemes}

    Sinon voici des thèmes à titre d'exemple qui m'intéresse:

    **Politique** : Démocratie et citoyenneté, Institutions, Vie politique, Représentation, Décentralisation

    **Économie** : Fiscalité, Emploi, Pouvoir d'achat, Économie locale, Agriculture

    **Environnement** : Transition écologique, Climat, Énergie, Mobilité durable, Biodiversité

    **Social** : Services publics, Santé, Éducation, Logement, Justice sociale

    **Territoire** : Aménagement du territoire, Zones rurales, Transports, Numérique

    **Sécurité** : Sécurité publique, Justice, Immigration

    ## 📝 Processus d'Extraction

    ### Étape 1 : Lecture Complète
    Lis le rapport en entier pour saisir le contexte, le ton, et la structure avant d'extraire.

    ### Étape 2 : Métadonnées du Rapport
    Identifie :
    - **Lieu** : Ville exacte (pas d'abréviation)
    - **Département** : Nom complet
    - **Région** : Nom officiel de la région administrative
    - **Date** : Format YYYY-MM-DD (déduis si nécessaire)
    - **Participants** : Nombre exact ou `null` si absent
    - **Contexte** : Type de consultation en 1 phrase max (ex: "Réunion publique du Grand Débat National")

    ### Étape 3 : Extraction des Contributions
    - citation
    - theme
    - sous_theme
    - mots_cles

    ## ✅ Critères de Qualité

    **À FAIRE** :
    - Écrire TOUTES les contributions mêmes si elles se repetent
    - Extraire même les contributions d'une seule phrase
    - Distinguer chaque contribution (1 idée = 1 contribution)
    - Utiliser des mots-clés informatifs (pas "le", "de", "pour")

    **À ÉVITER** :
    - Fusionner plusieurs contributions distinctes
    - Inventer des informations absentes
    - Créer de nouveaux thèmes hors ontologie
    - Omettre des contributions courtes ou peu détaillées

    ## 📊 Exemple Concret

    Voici un exemple complet illustrant le format attendu :

    ```json
    {
    "rapport": {
    "lieu": "Ermont",
    "departement": "Val d'Oise",
    "region": "Île-de-France",
    "date": "2019-02-17",
    "participants": 30,
    "contexte": "Grand Débat National - Réunion citoyenne locale"
    },
    "contributions": [
    {
      "citation": "Instaurer le droit de vote des étrangers aux élections locales",
      "theme": "Démocratie et citoyenneté",
      "sous_theme": "Droit de vote",
      "mots_cles": ["vote", "étrangers", "élections locales", "citoyenneté"]
    },
    {
      "citation": "Réfléchir à une dose de proportionnelle modérée pour améliorer la représentativité",
      "theme": "Démocratie et citoyenneté",
      "sous_theme": "Mode de scrutin",
      "mots_cles": ["proportionnelle", "représentativité", "scrutin", "élections"]
    },
    {
      "citation": "Le RN divise le pays avec son discours identitaire",
      "theme": "Démocratie et citoyenneté",
      "sous_theme": "Partis politiques",
      "mots_cles": ["RN", "division", "identitaire", "extrême droite"]
    },
    {
      "citation": "Pourquoi les impôts augmentent sans amélioration des services publics ?",
      "theme": "Fiscalité",
      "sous_theme": "Services publics",
      "mots_cles": ["impôts", "services publics", "augmentation", "qualité"]
    }
    ]
    }
    ```
    """
  end

  def payload_schema() do
    %{
      type: "object",
      properties: %{
        rapport: %{
          type: "object",
          properties: %{
            lieu: %{type: "string"},
            departement: %{type: "string"},
            region: %{type: "string"},
            date: %{type: "string"},
            participants: %{type: ["integer", "null"]},
            contexte: %{type: "string"}
          },
          required: ["lieu", "departement", "region", "date", "participants", "contexte"],
          additionalProperties: false
        },
        contributions: %{
          type: "array",
          items: %{
            type: "object",
            properties: %{
              citation: %{type: "string"},
              theme: %{type: "string"},
              sous_theme: %{type: "string"},
              mots_cles: %{
                type: "array",
                items: %{type: "string"},
                minItems: 3,
                maxItems: 5
              }
            },
            required: ["citation", "theme", "sous_theme", "mots_cles"],
            additionalProperties: false
          },
          minItems: 1
        }
      },
      required: ["rapport", "contributions"],
      additionalProperties: false
    }
  end

  def source_done(%G.Node{} = source_node) do
    G.Node.node_changeset(source_node, Source, metadata: %{done: true})
    |> Repo.update()
  end

  @doc """
  Lists all sources with done: true for a given group.

  Returns a list of maps with source info and location extracted from payload.

  ## Example

      iex> Roda.Graph.Sources.list_done_sources("group-uuid")
      [%{id: "...", link: "...", city: "Paris", department: "Paris", region: "Île-de-France", contributions_count: 42}]
  """
  def list_done_sources(%Scope{} = s) do
    G.Node
    |> where(
      [n],
      n.type == ^G.MetadataNodes.Source.type() and
        fragment("(? -> 'done')::boolean = true", n.metadata)
    )
    |> join(:inner, [n], gs in G.Edge,
      on:
        gs.target_id == n.id and gs.source_id == ^s.project.id and
          gs.type == ^G.MetadataEdges.GroupHasSource.type()
    )
    |> select([n], %{
      city: fragment("? -> 'payload' -> 'rapport' ->> 'lieu'", n.metadata),
      department: fragment("? -> 'payload' -> 'rapport' ->> 'departement'", n.metadata),
      region: fragment("? -> 'payload' -> 'rapport' ->> 'region'", n.metadata)
    })
    |> Repo.all()
  end

  def list_rapports(%Scope{} = s, params \\ :metadata) do
    select_by_params = fn request ->
      case params do
        :metadata ->
          select(request, [_, n], n.metadata)

        :name ->
          select(request, [_, n], %{id: n.id, name: fragment("(? -> 'question')", n.metadata)})
      end
    end

    G.Edge
    |> where(
      [gr],
      gr.type == ^G.MetadataEdges.GroupHasRapport.type() and gr.source_id == ^s.project.id
    )
    |> join(:inner, [gr], n in G.Node,
      on: n.type == ^G.MetadataNodes.Rapport.type() and n.id == gr.target_id
    )
    |> select_by_params.()
    |> Repo.all()
  end

  @doc """
  Returns the top N most frequent values for a metadata field.

  ## Example

      iex> Roda.Graph.Sources.top_values("is_main_theme_of", "theme", orga_id, limit: 10)
      "Fiscalité, Environnement, Démocratie"
  """
  def top_values(metadata_edge, field, orga_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 10)
    offset = Keyword.get(opts, :offset, 0)

    query = """
    SELECT n.metadata ->> $1 as value, COUNT(e.id) as cnt
    FROM nodes n
    JOIN edges e ON e.source_id = n.id
    WHERE e.type = $2 AND e.orga_id = $3::text::uuid
    GROUP BY n.metadata ->> $1
    ORDER BY cnt DESC
    """

    result =
      if limit == 0 do
        Repo.query(query, [field, metadata_edge.type(), orga_id])
      else
        query =
          """
          #{query}
          LIMIT $4 OFFSET $5
          """

        Repo.query(query, [field, metadata_edge.type(), orga_id, limit, offset])
      end

    case result do
      {:ok, %{rows: rows}} ->
        rows
        |> Enum.map(fn [value, _count] -> value end)
        |> Enum.join(", ")

      _ ->
        ""
    end
  end

  def list_analysis(rapport_id) do
    G.Edge
    |> where([ra], ra.source_id == ^rapport_id and ra.type == ^G.MetadataEdges.HasAnalysis.type())
    |> join(:inner, [ra], a in G.Node,
      on: ra.target_id == a.id and a.type == ^G.MetadataNodes.Analysis.type()
    )
    |> select([_, a], a)
    |> Repo.all()
  end

  def list_session_themes(nil), do: []

  def list_session_themes(session_id) do
    G.Edge
    |> where(
      [st],
      st.type == ^G.MetadataEdges.SessionHasTheme.type() and st.source_id == ^session_id
    )
    |> join(:inner, [st], t in G.Node,
      on: t.type == ^G.MetadataNodes.SessionTheme.type() and t.id == st.target_id
    )
    |> select([_, t], t)
    |> Repo.all()
  end

  def get_one_edge_by_ids(source_id, target_id) do
    G.Edge
    |> where([e], e.source_id == ^source_id and e.target_id == ^target_id)
    |> Repo.one()
  end

  def list_node_by_org(%Scope{} = s, metadata_node) when is_atom(metadata_node) do
    G.Node
    |> where([n], n.orga_id == ^s.organization.id and n.type == ^metadata_node.type())
    |> select([n], %{metadata:  n.metadata,
      id: n.id})
    |> Repo.all()
  end
end
