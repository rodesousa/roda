# Lucille v2 - NotebookLM pour la Civic Tech

## Contexte

Lucille v1 génère des rapports "pauvres" à partir des données du Grand Débat :
- Pas de chiffres (tout est vague : "une majorité", "certains")
- Pas de hiérarchie (on ne sait pas ce qui est massif vs marginal)
- Pas de nuances géographiques (tout est mélangé)
- Citations décoratives (n'apportent pas de valeur)
- Trop générique (on pourrait dire ça de n'importe quelle consultation)

## Vision

Créer un **espace de travail interactif** inspiré de NotebookLM, où un agent LLM orchestre des tools pour construire des rapports riches, quantifiés et géolocalisés.

### Interface 3 panneaux (style NotebookLM)

```
┌─────────────────────────────────────────────────────────────────┐
│                        LUCILLE v2                               │
├──────────────┬─────────────────────────┬───────────────────────┤
│   SOURCES    │      DISCUSSION         │       STUDIO          │
│              │                         │                       │
│ ☑ Grand      │  ┌─────────────────┐    │  Résumé audio    ✏   │
│   Débat      │  │ Synthèse auto   │    │  Résumé vidéo    ✏   │
│   National   │  │ générée des     │    │  Carte mentale   ✏   │
│              │  │ sources...      │    │  Rapports        ✏   │
│ + Ajouter    │  └─────────────────┘    │  Quiz            ✏   │
│   sources    │                         │  Infographie         │
│              │  [Résumé] [Audio]       │  Présentation        │
│ Filtres:     │  [Carte mentale]        │                      │
│ ☑ Source 1   │                         │  ─────────────────   │
│ ☑ Source 2   │  Questions suggérées:   │  📄 Notes sauvées    │
│              │  ┌─────────────────┐    │  - Analyse vote...   │
│              │  │ Question 1 ?    │    │  - Comparatif...     │
│              │  └─────────────────┘    │                      │
│              │  ┌─────────────────┐    │  [+ Ajouter note]    │
│              │  │ Question 2 ?    │    │                      │
│              │  └─────────────────┘    │                      │
│              │                         │                      │
│              │  ________________________│                      │
│              │  |Commencez à écrire... │                      │
│              │  |______________________|                      │
└──────────────┴─────────────────────────┴───────────────────────┘
```

### Modal "Créer un rapport" (style NotebookLM)

Quand l'utilisateur clique sur "Rapports" dans le Studio, une modal s'ouvre avec des templates :

```
┌─────────────────────────────────────────────────────────────────┐
│  📄 Créer un rapport                                        ✕   │
├─────────────────────────────────────────────────────────────────┤
│                                                                 │
│  Format                                                         │
│  ┌─────────────┐ ┌─────────────┐ ┌─────────────┐ ┌───────────┐ │
│  │ Créer le    │ │ Synthèse    │ │ Panorama    │ │ Rapport   │ │
│  │ vôtre    ✏  │ │ exécutive ✏ │ │ géo      ✏  │ │ comparatif│ │
│  │             │ │             │ │             │ │        ✏  │ │
│  │ Rapports    │ │ Pour déci-  │ │ Carte des   │ │ Comparer  │ │
│  │ personnali- │ │ deurs: les  │ │ opinions    │ │ régions   │ │
│  │ sés...      │ │ points clés │ │ par région  │ │ ou thèmes │ │
│  └─────────────┘ └─────────────┘ └─────────────┘ └───────────┘ │
│                                                                 │
│  ✨ Format suggéré                                              │
│  ┌─────────────┐ ┌─────────────┐ ┌─────────────┐ ┌───────────┐ │
│  │ Analyse     │ │ Fiche       │ │ Brief       │ │ Deep      │ │
│  │ thématique✏ │ │ propositions│ │ tensions ✏  │ │ dive   ✏  │ │
│  │             │ │          ✏  │ │             │ │           │ │
│  │ Deep dive   │ │ Top N idées │ │ Points de   │ │ Analyse   │ │
│  │ sur un      │ │ citoyennes  │ │ friction et │ │ complète  │ │
│  │ thème       │ │ classées    │ │ consensus   │ │ d'un sujet│ │
│  └─────────────┘ └─────────────┘ └─────────────┘ └───────────┘ │
│                                                                 │
└─────────────────────────────────────────────────────────────────┘
```

### Templates de rapports Civic Tech

| Template | Description | Audience | Contenu généré |
|----------|-------------|----------|----------------|
| **Créer le vôtre** | Rapport personnalisé | Tous | Structure/style/ton définis par l'utilisateur |
| **Synthèse exécutive** | Les points clés en 1 page | Décideurs pressés | Stats clés, top 3 idées, conclusion actionnable |
| **Analyse thématique** | Deep dive sur un thème | Analystes | Sous-thèmes, arguments, citations, nuances |
| **Panorama géographique** | Carte des opinions | Élus locaux | Distribution par région, spécificités locales |
| **Rapport comparatif** | Comparer régions ou thèmes | Chercheurs | Tableaux comparatifs, écarts, convergences |
| **Fiche propositions** | Top N idées citoyennes | Communication | Liste classée, % support, citations phares |
| **Brief tensions/consensus** | Points de friction et accord | Médiateurs | Ce qui divise vs ce qui rassemble |
| **Deep dive** | Analyse exhaustive | Experts | Tout : quanti, quali, géo, historique |

### Fonctionnalités clés (inspirées NotebookLM)

1. **Synthèse automatique** : Dès qu'on sélectionne des sources, génération d'un résumé
2. **Questions suggérées** : L'agent propose des questions pertinentes à explorer
3. **"Enregistrer dans une note"** : Sauvegarder un extrait de la discussion
4. **Actions rapides** : Boutons pour générer résumé, audio, carte mentale
5. **Édition des templates** : Crayon (✏) pour personnaliser chaque format

## Architecture

### Data Layer

```
┌─────────────────────────────────────────────────────────┐
│                      GRAPH (existant)                   │
│                                                         │
│   (Quote)──[:HAS_THEME]──>(Theme)                      │
│      │                                                  │
│      └──[:LOCATED_IN]──>(Location)                     │
│                            │                            │
│                     city / department / region          │
└─────────────────────────────────────────────────────────┘
                            │
                            ▼
┌─────────────────────────────────────────────────────────┐
│              ANALYTICS LAYER (nouveau)                  │
│                                                         │
│   Option A: DuckDB (fichier local, rapide)             │
│   Option B: Postgres materialized views                 │
│                                                         │
│   Tables/Views:                                         │
│   - quotes_stats (count par theme/region)              │
│   - propositions_ranking (fréquence, similaires)       │
│   - geographic_distribution                             │
└─────────────────────────────────────────────────────────┘
```

### Agent Tools

#### Tools atomiques (exploration de données)

| Tool | Description | Paramètres | Retour |
|------|-------------|------------|--------|
| `count_quotes` | Compte les propositions | `theme?`, `region?`, `department?`, `city?` | `{count: int, filters: map}` |
| `top_propositions` | Propositions les plus fréquentes | `theme`, `limit`, `region?` | `[{text, count, percentage}]` |
| `geographic_distribution` | Répartition géographique | `theme`, `level` (region/dept/city) | `[{location, count, percentage}]` |
| `compare_regions` | Compare plusieurs régions | `theme`, `regions[]` | `[{region, count, top_ideas}]` |
| `get_sample_quotes` | Échantillon de citations | `theme`, `limit`, `region?`, `random?` | `[{quote, location}]` |
| `search_quotes` | Recherche sémantique | `query`, `limit`, `region?` | `[{quote, score, location}]` |
| `get_themes_hierarchy` | Arbre des thèmes | `parent_theme?` | `[{theme, count, children}]` |

#### Tools de génération (blocs de rapport)

| Tool | Description | Paramètres | Retour |
|------|-------------|------------|--------|
| `generate_executive_summary` | Résumé exécutif | `theme`, `max_words` | `{markdown, stats_used}` |
| `generate_theme_analysis` | Analyse complète d'un thème | `theme`, `with_geo`, `with_quotes` | `{markdown, sections[]}` |
| `generate_geographic_section` | Section cartographique | `theme`, `level` | `{markdown, map_data}` |
| `generate_consensus_tensions` | Consensus et tensions | `theme` | `{consensus[], tensions[], quotes[]}` |
| `generate_top_ideas_block` | Bloc "idées phares" | `theme`, `limit` | `{markdown, ideas[]}` |

### Exemple de flow agent

```
User: "Que pensent les citoyens bretons du vote ?"

Agent thinking:
1. Je dois d'abord quantifier → count_quotes(theme: "vote", region: "Bretagne")
2. Identifier les idées principales → top_propositions(theme: "vote", limit: 10, region: "Bretagne")
3. Comparer avec le national → compare_regions(theme: "vote", regions: ["Bretagne", "France"])
4. Récupérer des citations → get_sample_quotes(theme: "vote", limit: 5, region: "Bretagne")
5. Générer la synthèse → generate_theme_analysis(theme: "vote", with_geo: true)

Response:
"En Bretagne, **2,340 propositions** concernent le vote (4.2% du total national).

**Top 3 des idées bretonnes :**
1. RIC - Référendum d'Initiative Citoyenne (34%, +8% vs national)
2. Vote obligatoire (18%, -2% vs national)
3. Reconnaissance du vote blanc (15%, =national)

**Spécificité bretonne:** Le RIC est surreprésenté de 8 points par rapport
à la moyenne nationale, ce qui suggère une demande forte de démocratie directe.

**Citations représentatives:**
- "Il faut instaurer le RIC pour que les citoyens puissent s'exprimer entre les élections"
  (Rennes, #4521)
- ..."
```

## Stack technique

### Backend

```elixir
# Nouveau module: Roda.Lucille.Agent
defmodule Roda.Lucille.Agent do
  @tools [
    Roda.Lucille.Tools.CountQuotes,
    Roda.Lucille.Tools.TopPropositions,
    Roda.Lucille.Tools.GeographicDistribution,
    # ...
  ]

  def run(user_question, context) do
    # 1. LLM décide quels tools utiliser
    # 2. Exécution des tools
    # 3. LLM synthétise les résultats
    # 4. Retourne le markdown + les données structurées
  end
end

# Exemple de tool
defmodule Roda.Lucille.Tools.CountQuotes do
  @behaviour Roda.Lucille.Tool

  def schema do
    %{
      name: "count_quotes",
      description: "Count quotes/propositions with optional filters",
      parameters: %{
        type: "object",
        properties: %{
          theme: %{type: "string", description: "Filter by theme"},
          region: %{type: "string", description: "Filter by region"},
          department: %{type: "string", description: "Filter by department"}
        }
      }
    }
  end

  def execute(%{theme: theme, region: region}) do
    # Query DuckDB ou Postgres
    {:ok, %{count: 2340, filters: %{theme: theme, region: region}}}
  end
end
```

### Analytics Layer (DuckDB)

```sql
-- quotes_analytics.sql
CREATE TABLE quotes_flat AS
SELECT
  q.id,
  q.text,
  t.name as theme,
  l.city,
  l.department,
  l.region
FROM quotes q
JOIN themes t ON q.theme_id = t.id
JOIN locations l ON q.location_id = l.id;

-- Vue pour stats par région/thème
CREATE VIEW quotes_stats AS
SELECT
  theme,
  region,
  COUNT(*) as count,
  COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (PARTITION BY theme) as percentage
FROM quotes_flat
GROUP BY theme, region;

-- Vue pour top propositions (nécessite clustering préalable)
CREATE VIEW propositions_ranking AS
SELECT
  theme,
  region,
  cluster_label as proposition,
  COUNT(*) as count,
  ARRAY_AGG(text ORDER BY RANDOM() LIMIT 3) as sample_quotes
FROM quotes_clustered
GROUP BY theme, region, cluster_label
ORDER BY count DESC;
```

### Frontend (LiveView)

```elixir
defmodule RodaWeb.LucilleV2Live do
  use RodaWeb, :live_view

  def mount(_params, _session, socket) do
    socket = assign(socket,
      # Sources panel
      sources: [],
      filters: %{region: nil, theme: nil},

      # Discussion panel
      messages: [],
      agent_status: nil,  # :thinking, :executing_tool, :generating
      current_tool: nil,

      # Studio panel
      report_blocks: [],
      available_blocks: [:executive_summary, :theme_analysis, :geographic, :top_ideas]
    )
    {:ok, socket}
  end

  def render(assigns) do
    ~H"""
    <div class="flex h-screen">
      <!-- Sources Panel -->
      <div class="w-64 border-r p-4">
        <.sources_panel sources={@sources} filters={@filters} />
      </div>

      <!-- Discussion Panel -->
      <div class="flex-1 flex flex-col">
        <.chat_panel
          messages={@messages}
          agent_status={@agent_status}
          current_tool={@current_tool}
        />
      </div>

      <!-- Studio Panel -->
      <div class="w-80 border-l p-4">
        <.studio_panel
          blocks={@report_blocks}
          available={@available_blocks}
        />
      </div>
    </div>
    """
  end
end
```

## Plan d'implémentation

### Phase 1 : Analytics Layer (1-2 semaines)

1. **Créer la couche analytique**
   - [ ] Décider DuckDB vs Postgres materialized views
   - [ ] Créer les tables/vues pour les stats
   - [ ] Script de sync depuis le graph

2. **Tester les requêtes**
   - [ ] `count_quotes` avec filtres
   - [ ] `top_propositions` (nécessite clustering des quotes similaires)
   - [ ] `geographic_distribution`

### Phase 2 : Agent Tools (1-2 semaines)

3. **Implémenter les tools atomiques**
   - [ ] `CountQuotes`
   - [ ] `TopPropositions`
   - [ ] `GeographicDistribution`
   - [ ] `GetSampleQuotes`
   - [ ] `CompareRegions`

4. **Créer l'agent orchestrateur**
   - [ ] Module `Roda.Lucille.Agent`
   - [ ] Intégration avec ReqLLM pour tool calling
   - [ ] Gestion du contexte et de l'historique

### Phase 3 : UI NotebookLM-like (2 semaines)

5. **Refaire le LiveView**
   - [ ] Layout 3 colonnes
   - [ ] Sources panel avec filtres
   - [ ] Discussion panel avec statut agent
   - [ ] Studio panel avec blocs de rapport

6. **Interactivité**
   - [ ] Affichage des tools en cours d'exécution
   - [ ] Ajout de blocs au rapport depuis le Studio
   - [ ] Export du rapport (Markdown/PDF)

### Phase 4 : Tools de génération (1 semaine)

7. **Implémenter les tools de génération**
   - [ ] `GenerateExecutiveSummary`
   - [ ] `GenerateThemeAnalysis`
   - [ ] `GenerateGeographicSection`

## Questions ouvertes

1. **Clustering des propositions** : Pour identifier les "top propositions", il faut regrouper les quotes similaires. Utiliser embeddings + clustering (HDBSCAN) ? Ou demander au LLM de catégoriser ?

2. **Granularité géographique** : Jusqu'à quel niveau descendre ? Région / Département / Ville ?

3. **Persistance des rapports** : Sauvegarder les rapports générés ? Permettre de les éditer manuellement ?

4. **Multi-sources** : Pour l'instant c'est Grand Débat only. Prévoir l'architecture pour d'autres consultations ?
