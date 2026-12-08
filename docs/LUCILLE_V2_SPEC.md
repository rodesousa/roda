# Lucille V2 - Spécification

## Vue d'ensemble

Lucille V2 est une interface NotebookLM-like pour l'analyse de consultations citoyennes. Elle combine les fonctionnalités de `lucille_live.ex` (chat RAG) et `lucille_grid_live.ex` (visualisation données) dans une interface unifiée à 3 colonnes.

---

## Architecture Graph PostgreSQL

### Concept

Le système utilise PostgreSQL comme base de données graph avec deux tables principales : `nodes` et `edges`. Cette approche permet de bénéficier de la robustesse de PostgreSQL tout en modélisant des relations graph.

### Schéma Node (`lib/roda/graph/node.ex`)

```elixir
schema "nodes" do
  field :type, :string           # Type du node (ex: "theme", "quote", "rapport")
  field :metadata, :map          # Données spécifiques au type, contrôlées par Ecto
  has_many :source_edges, Edge   # Edges sortants
  has_many :target_edges, Edge   # Edges entrants
  belongs_to :orga, Organization
  timestamps()
end
```

### Schéma Edge (`lib/roda/graph/edge.ex`)

```elixir
schema "edges" do
  field :type, :string           # Type de relation (ex: "is_main_theme_of")
  field :metadata, :map          # Données spécifiques à la relation
  belongs_to :source, Node       # Node source
  belongs_to :target, Node       # Node cible
  belongs_to :orga, Organization
  timestamps()
end
```

---

## Système de Métadonnées Contrôlées

### Principe

Le champ `metadata` (map JSON) est validé par des schémas Ecto embedded. Chaque type de node/edge a son propre module de validation dans :
- `lib/roda/graph/metadata_nodes/` - Schémas pour les nodes
- `lib/roda/graph/metadata_edges/` - Schémas pour les edges

### Exemple : MetadataNode Theme

```elixir
# lib/roda/graph/metadata_nodes/theme.ex
defmodule Roda.Graph.MetadataNodes.Theme do
  use Ecto.Schema
  import Ecto.Changeset

  def type(), do: "theme"  # Identifiant du type

  @primary_key false
  embedded_schema do
    field :theme, :string
  end

  def changeset(%__MODULE__{} = source, attrs) do
    source
    |> cast(attrs, [:theme])
    |> validate_required([:theme])
  end
end
```

### Exemple : MetadataEdge IsMainThemeOf

```elixir
# lib/roda/graph/metadata_edges/is_main_theme_of.ex
defmodule Roda.Graph.MetadataEdges.IsMainThemeOf do
  def source(), do: MetadataNodes.Theme    # Contrainte: source doit être Theme
  def target(), do: MetadataNodes.Quote    # Contrainte: target doit être Quote
  def type(), do: "is_main_theme_of"
end
```

### Types de Nodes existants

| Module | Type | Champs metadata |
|--------|------|-----------------|
| `Theme` | `"theme"` | `theme: string` |
| `Quote` | `"quote"` | `quote: string` |
| `Rapport` | `"rapport"` | `question: string, payload: map, ids: [string]` |
| `Source` | `"source"` | ... |
| `Location` | `"location"` | ... |
| `Group` | `"group"` | ... |
| `Keyword` | `"keyword"` | ... |

### Types d'Edges existants

| Module | Type | Source → Target |
|--------|------|-----------------|
| `IsMainThemeOf` | `"is_main_theme_of"` | Theme → Quote |
| `IsSubthemeOf` | `"is_subtheme_of"` | Theme → Theme |
| `IsAKeywordOf` | `"is_a_keyword_of"` | Keyword → Quote |
| `ExtractedFrom` | `"extracted_from"` | Quote → Source |
| `GroupHasRapport` | `"group_has_rapport"` | Group → Rapport |
| `GroupHasSource` | `"group_has_source"` | Group → Source |
| `SourceIsLocatedAt` | `"source_is_located_at"` | Source → Location |

---

## Lucille V2 - Interface NotebookLM-like

### Layout 3 colonnes

```
┌─────────────────┬────────────────────────────┬──────────────────┐
│                 │                            │                  │
│    SOURCES      │       DISCUSSION           │     STUDIO       │
│    (gauche)     │        (centre)            │     (droite)     │
│                 │                            │                  │
│  □ Source 1     │  [Chat RAG avec citations] │  📄 Rapports     │
│  □ Source 2     │                            │  📊 Données      │
│  □ Source 3     │                            │  🗺️ Carte        │
│                 │                            │  📈 Stats        │
│  ─────────────  │                            │                  │
│  Filtres:       │                            │  ─────────────   │
│  • Région       │  ┌─────────────────────┐   │  Rapports générés│
│  • Département  │  │ Input message...    │   │  • Rapport #1    │
│  • Thème        │  └─────────────────────┘   │  • Rapport #2    │
│                 │                            │                  │
└─────────────────┴────────────────────────────┴──────────────────┘
```

### Panneau Sources (gauche)

**Fonctionnalités :**
- Liste des sources disponibles (datasets, consultations)
- Sélection multiple de sources à interroger
- Filtres avancés :
  - Par région/département/ville
  - Par thème/sous-thème
  - Par période
- Compteur de témoignages sélectionnés

### Panneau Discussion (centre)

**Fonctionnalités :**
- Chat RAG avec le corpus sélectionné
- Pipeline d'analyse :
  1. Analyse de la question → extraction thèmes
  2. Recherche sémantique (embeddings Qdrant)
  3. Recherche par thèmes (graph PostgreSQL)
  4. Génération de réponse avec citations
- Affichage du streaming en temps réel
- Citations cliquables vers les témoignages sources
- Indicateurs de progression (étapes du pipeline)

### Panneau Studio (droite)

**Modules de génération :**

| Module | Description |
|--------|-------------|
| **Rapports** | Templates de rapports (synthèse exécutive, analyse thématique) |
| **Données** | AG Grid avec les témoignages (filtrable, exportable) |
| **Carte** | Visualisation géographique (départements/régions) |
| **Stats** | Statistiques et graphiques |

**Rapports générés :**
- Liste des rapports créés durant la session
- Accès rapide pour consultation/export

---

## Flux de données

### Création d'un rapport

```
┌─────────────┐     ┌─────────────┐     ┌─────────────┐
│   Question  │────▶│  Pipeline   │────▶│   Rapport   │
│ utilisateur │     │    RAG      │     │    Node     │
└─────────────┘     └─────────────┘     └─────────────┘
                           │
                           ▼
                    ┌─────────────┐
                    │  Edge:      │
                    │  group_has_ │
                    │  rapport    │
                    └─────────────┘
```

### Pipeline RAG (de lucille_live.ex)

1. **Analyse question** → LLM extrait thèmes + génère reformulations
2. **Recherche hybride** :
   - Qdrant (embeddings) → IDs de quotes
   - Graph PostgreSQL (thèmes) → IDs de quotes
3. **Calcul stats** → Répartition géographique
4. **Génération** → LLM streaming avec prompt structuré
5. **Sauvegarde** → Node rapport + Edge vers groupe

---

## Implémentation technique

### État du socket LiveView

```elixir
assign(socket,
  # Sources
  sources: [],              # Sources disponibles
  selected_sources: [],     # Sources sélectionnées
  filters: %{},             # Filtres actifs

  # Discussion
  messages: [],             # Historique chat
  streaming_content: "",    # Contenu en cours de génération
  is_streaming: false,      # Flag streaming actif
  step: nil,                # Étape pipeline (:analyzing, :embedding, :searching, :generating)
  step_data: %{},           # Données intermédiaires (thèmes trouvés, nb quotes, etc.)

  # Studio
  selected_module: nil,     # Module actif (:reports, :data, :map, :stats)
  generated_reports: [],    # Rapports générés

  # Modals
  selected_template: nil,   # Template de rapport sélectionné
  template_prompt: ""       # Prompt personnalisé
)
```

### Événements LiveView

| Événement | Description |
|-----------|-------------|
| `select_source` | Toggle sélection d'une source |
| `apply_filters` | Appliquer filtres sur sources |
| `send_message` | Envoyer message chat |
| `open_module` | Ouvrir module studio |
| `select_template` | Choisir template rapport |
| `generate_report` | Lancer génération rapport |
| `view_report_data` | Voir données d'un rapport (grid/map) |

---

## Migration depuis versions actuelles

### De lucille_live.ex
- Pipeline RAG complet → intégré au panneau Discussion
- Génération rapport → intégré au panneau Studio

### De lucille_grid_live.ex
- AG Grid → module "Données" du Studio
- Carte France → module "Carte" du Studio

### De lucille2_live.ex (actuel)
- Structure 3 colonnes → à conserver
- Templates rapport → à enrichir
- Chat basique → à remplacer par pipeline RAG complet

---

## Prochaines étapes

1. [ ] Fusionner le pipeline RAG de `lucille_live.ex` dans `lucille2_live.ex`
2. [ ] Ajouter le module "Données" (AG Grid) dans le Studio
3. [ ] Ajouter le module "Carte" (France Map) dans le Studio
4. [ ] Implémenter le panneau Sources avec filtres
5. [ ] Lier les rapports générés au graph (Edge group_has_rapport)
6. [ ] Citations cliquables avec modal témoignage
