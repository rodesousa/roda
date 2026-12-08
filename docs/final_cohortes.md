# Architecture Orchestrator : Turn 1 → Turn 2 → Turn 3

## Contexte technique

### Stack
- **Backend** : Elixir / Phoenix LiveView
- **Base vectorielle** : Qdrant (localhost:6333)
- **Jobs async** : Oban
- **LLM** : OpenAI (via `Roda.LLM`)
- **Frontend** : TailwindCSS + DaisyUI + D3.js

### Fichiers clés existants

| Fichier | Rôle |
|---------|------|
| `lib/roda/analysis/orchestrator.ex` | Pipeline principal Turn 1 → Turn 2 |
| `lib/roda/analysis/tools/tool.ex` | Behaviour des tools |
| `lib/roda/analysis/tools/opinion_polarization.ex` | Classification multi-pôles |
| `lib/roda/analysis/tools/opinion_distribution.ex` | Classification pour/contre |
| `lib/roda/vector/qdrant.ex` | Wrapper Qdrant avec `search_by_ids/4` |
| `lib/roda/workers/*.ex` | Workers Oban existants |
| `lib/roda_web/live/lucille5_live.ex` | LiveView principal |
| `lib/roda_web/live/lucille5_live.html.heex` | Template |

### Conventions du projet (voir CLAUDE.md)
- Utiliser **DaisyUI** pour les composants UI
- Utiliser **gettext** pour tout texte user-facing
- Utiliser `<.input>` de `core_components.ex` (pas de raw HTML)
- Doc en anglais, commencer par un verbe
- `additionalProperties: false` sur TOUS les objets JSON Schema

---

## Vue d'ensemble

L'orchestrateur est un pipeline d'analyse en 3 étapes qui combine :
- **Analyse computationnelle** (embeddings, classification vectorielle)
- **Génération LLM** (rédaction du rapport)
- **Enrichissement asynchrone** (exploration post-analyse)

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                            PIPELINE D'ANALYSE                               │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  ┌─────────────┐     ┌─────────────┐     ┌─────────────┐     ┌───────────┐ │
│  │   Turn 1    │ ──► │   Tools     │ ──► │   Turn 2    │ ──► │  Turn 3   │ │
│  │  (sync)     │     │   (sync)    │     │   (sync)    │     │  (async)  │ │
│  │             │     │             │     │             │     │           │ │
│  │ Quels tools │     │ Exécution   │     │ Rédaction   │     │ Concepts  │ │
│  │ utiliser ?  │     │ des tools   │     │ du rapport  │     │ à explorer│ │
│  └─────────────┘     └─────────────┘     └─────────────┘     └───────────┘ │
│        │                   │                   │                   │       │
│        ▼                   ▼                   ▼                   ▼       │
│  ┌─────────────────────────────────────────────────────────────────────┐   │
│  │                         PAYLOAD.TOOLS                               │   │
│  │  ┌─────────────────────────┐  ┌─────────────────────────┐           │   │
│  │  │      methodology        │  │        explore          │           │   │
│  │  │  (Turn 1 + Tools)       │  │       (Turn 3)          │           │   │
│  │  └─────────────────────────┘  └─────────────────────────┘           │   │
│  └─────────────────────────────────────────────────────────────────────┘   │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

---

## Turn 1 : Sélection des outils

### Objectif
À partir d'un échantillon de témoignages, identifier les thèmes majeurs et décider quels outils computationnels utiliser.

### Input
- `prompt` : La demande de l'utilisateur
- `quotes` : Échantillon de 500 témoignages (aléatoire)
- `tools` : Description des outils disponibles

### Output
```elixir
%{
  detected_themes: [
    %{theme: "fiscalité", keywords: ["impôt", "taxe", "ISF"], quote_count: 324},
    %{theme: "écologie", keywords: ["climat", "pollution"], quote_count: 274}
  ],
  reasoning: "J'ai identifié deux thèmes majeurs...",
  tool_calls: [
    %{tool: "opinion_polarization", args: %{topic: "fiscalité", poles: [...]}},
    %{tool: "opinion_polarization", args: %{topic: "écologie", poles: [...]}}
  ]
}
```

### Durée estimée
3-8 secondes (appel LLM)

---

## Exécution des Tools

### Objectif
Calculer les métriques quantitatives sur l'ensemble des témoignages.

### Outils disponibles

#### `opinion_polarization`
Classifie les témoignages en plusieurs pôles d'opinion sur un sujet.

**Input** :
```elixir
%{
  topic: "fiscalité",
  poles: [
    %{label: "redistribution", phrase: "Augmenter les impôts des plus riches"},
    %{label: "anti-fraude", phrase: "Lutter contre l'évasion fiscale"}
  ]
}
```

**Output** :
```elixir
%{
  topic: "fiscalité",
  total_analyzed: 324,
  filtered_count: 45,
  poles: [
    %{label: "redistribution", count: 120, ids: [...], representatives: [...]},
    %{label: "anti-fraude", count: 159, ids: [...], representatives: [...]}
  ]
}
```

#### `opinion_distribution`
Classification binaire pour/contre sur un sujet.

**Input** :
```elixir
%{
  topic: "ISF",
  pour_phrase: "Rétablir l'ISF pour plus de justice fiscale",
  contre_phrase: "L'ISF fait fuir les capitaux"
}
```

**Output** :
```elixir
%{
  topic: "ISF",
  total_analyzed: 150,
  filtered_count: 20,
  opinions: [
    %{label: "pour", count: 95, ids: [...], representatives: [...]},
    %{label: "contre", count: 35, ids: [...], representatives: [...]},
    %{label: "neutre", count: 20, ids: [...], representatives: [...]}
  ]
}
```

### Durée estimée
0.5-2 secondes par tool (parallélisé)

---

## Turn 2 : Rédaction du rapport

### Objectif
Rédiger une analyse sociologique en s'appuyant sur les métriques calculées.

### Input
- `prompt` : Demande utilisateur
- `tool_results` : Résultats formatés des tools
- `quotes` : Corpus complet (ajusté au context window)

### Output
Le rapport en markdown, stocké dans `analysis.metadata.content`.

### Durée estimée
5-15 secondes (appel LLM)

---

## Turn 3 : Enrichissement pour exploration (Async)

### Objectif
Extraire les concepts clés du rapport pour permettre une exploration interactive.

### Déclenchement
- **Quand** : Après la transaction (insertion de l'analyse)
- **Comment** : Oban Job (`Turn3Worker`)
- **Où** : `lib/roda/workers/orchestrator/turn3_worker.ex`

### Input
```elixir
%{
  analysis_id: "uuid",
  prompt: "...",           # Prompt original (sans les quotes)
  report: "...",           # Rapport généré (Turn 2)
  tools_description: "..." # Description des tools disponibles
}
```

### Prompt Turn 3

```
# Rôle

Tu es un assistant spécialisé dans l'exploration de données textuelles.
Tu aides les utilisateurs à approfondir leur compréhension d'un rapport d'analyse.

# Contexte

Un rapport d'analyse a été généré à partir de témoignages citoyens.
L'utilisateur souhaite maintenant explorer les données de manière interactive.

## Demande initiale de l'utilisateur
{prompt}

## Rapport généré
{report}

# Ta mission

Identifie les **concepts clés** mentionnés dans le rapport qui mériteraient
une exploration approfondie. Pour chaque concept, propose une analyse
quantitative via les outils disponibles.

# Outils disponibles
{tools_description}

# Contraintes

- Maximum 5 concepts
- Chaque concept doit être explicitement mentionné dans le rapport
- Les tool_calls doivent permettre de quantifier ce concept dans les données
- Privilégie les concepts qui apporteront un éclairage nouveau (pas de redondance avec l'analyse existante)
```

### JSON Schema (Turn 3)

```json
{
  "type": "object",
  "additionalProperties": false,
  "properties": {
    "concepts": {
      "type": "array",
      "description": "Concepts clés extraits du rapport pour exploration",
      "items": {
        "type": "object",
        "additionalProperties": false,
        "properties": {
          "label": {
            "type": "string",
            "description": "Nom court du concept (ex: 'GAFAM', 'classes moyennes')"
          },
          "description": {
            "type": "string",
            "description": "Pourquoi ce concept est intéressant à explorer"
          },
          "quote_from_report": {
            "type": "string",
            "description": "Citation du rapport mentionnant ce concept"
          }
        },
        "required": ["label", "description", "quote_from_report"]
      }
    },
    "tool_calls": {
      "type": "array",
      "description": "Analyses suggérées pour explorer ces concepts",
      "items": {
        "type": "object",
        "additionalProperties": false,
        "properties": {
          "tool": {
            "type": "string",
            "enum": ["opinion_polarization", "opinion_distribution"]
          },
          "args": {
            "type": "object",
            "additionalProperties": false,
            "properties": {
              "topic": {"type": "string"},
              "poles": {
                "type": "array",
                "items": {
                  "type": "object",
                  "additionalProperties": false,
                  "properties": {
                    "label": {"type": "string"},
                    "phrase": {"type": "string"}
                  },
                  "required": ["label", "phrase"]
                }
              },
              "pour_phrase": {"type": "string"},
              "contre_phrase": {"type": "string"}
            },
            "required": ["topic", "poles", "pour_phrase", "contre_phrase"]
          }
        },
        "required": ["tool", "args"]
      }
    }
  },
  "required": ["concepts", "tool_calls"]
}
```

### Output
Stocké dans `analysis.payload.tools.explore` après UPDATE.

### États du Job (visible dans l'UI)

| État | Affichage UI |
|------|--------------|
| `scheduled` / `available` | "Analyse d'exploration en préparation..." |
| `executing` | "Génération des filtres d'exploration en cours..." |
| `completed` | Afficher les filtres + histogrammes |
| `retryable` / `discarded` | Bouton "Réessayer l'exploration" |

### Durée estimée
5-15 secondes (LLM) + 1-3 secondes par tool

---

## Schéma du Payload

```elixir
# analysis.metadata
%{
  content: "# Rapport...",           # Le rapport markdown (Turn 2)
  title: "Analyse de l'idée...",
  prompt: "Trouve l'idée...",        # Prompt original
  type: "text",
  ids: ["uuid1", "uuid2", ...],      # IDs des quotes analysées
  payload: %{
    tools: %{
      # ══════════════════════════════════════════════════════════════
      # METHODOLOGY : Résultats du Turn 1 + Exécution des tools
      # ══════════════════════════════════════════════════════════════
      methodology: %{
        # Output brut du Turn 1
        detected_themes: [
          %{theme: "fiscalité", keywords: ["impôt", "taxe"], quote_count: 324}
        ],
        reasoning: "J'ai identifié le thème fiscalité car...",

        # Résultats de l'exécution des tools
        results: [
          %{
            type: "opinion_polarization",
            topic: "fiscalité",
            total_analyzed: 324,
            filtered_count: 45,
            poles: [
              %{
                label: "redistribution",
                phrase: "Augmenter les impôts des plus riches",
                count: 120,
                ids: ["uuid1", "uuid2", ...],
                representatives: [
                  %{id: "uuid1", quote: "Il faut taxer...", region: "IDF"}
                ]
              }
            ]
          }
        ]
      },

      # ══════════════════════════════════════════════════════════════
      # EXPLORE : Résultats du Turn 3 (rempli async par Oban)
      # ══════════════════════════════════════════════════════════════
      explore: %{
        # nil si Turn 3 pas encore exécuté ou en cours
        concepts: [
          %{
            label: "GAFAM",
            description: "Mentionné comme symbole d'évasion fiscale",
            quote_from_report: "notamment les GAFAM, évitent de contribuer..."
          }
        ],

        # Résultats des tools du Turn 3
        results: [
          %{
            type: "opinion_polarization",
            topic: "GAFAM",
            total_analyzed: 89,
            poles: [...]
          }
        ]
      }
    }
  }
}
```

---

## Onglet Méthodo (Frontend)

### Structure de l'affichage

```
┌─────────────────────────────────────────────────────────────────────────────┐
│  📖 COMPRENDRE L'ANALYSE                                                    │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  ## Comment fonctionne l'analyse                                            │
│                                                                             │
│  ### Représentation mathématique des idées                                  │
│                                                                             │
│  Pour analyser les témoignages, nous utilisons une technique appelée        │
│  **embedding** : chaque phrase est convertie en une représentation          │
│  mathématique (un vecteur de nombres) qui capture son **sens**.             │
│                                                                             │
│  Cette représentation permet de mesurer la **proximité sémantique** entre   │
│  deux phrases. Par exemple, "taxer les riches" et "imposer les grandes      │
│  fortunes" auront des représentations proches, même si les mots sont        │
│  différents.                                                                │
│                                                                             │
│  ### Recherche par similarité                                               │
│                                                                             │
│  Une fois les témoignages convertis, nous pouvons :                         │
│  1. Définir des "pôles" d'opinion (phrases représentatives)                 │
│  2. Calculer la distance entre chaque témoignage et ces pôles               │
│  3. Classer automatiquement chaque témoignage selon le pôle le plus proche  │
│                                                                             │
│  > **Note** : La qualité de l'analyse dépend du modèle utilisé et de la     │
│  > pertinence des pôles définis par le système.                             │
│                                                                             │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  ═══════════════════════════════════════════════════════════════════════    │
│  📊 FISCALITÉ (324 témoignages)                                             │
│  ═══════════════════════════════════════════════════════════════════════    │
│                                                                             │
│  ### Classification par pôles d'opinion                                     │
│                                                                             │
│  Cet outil identifie les différentes **positions** exprimées sur un sujet.  │
│                                                                             │
│  **Fonctionnement** :                                                       │
│  1. Chaque pôle est converti en embedding                                   │
│  2. Similarité cosinus calculée entre chaque témoignage et chaque pôle      │
│  3. Attribution au pôle le plus similaire                                   │
│                                                                             │
│  **Seuils** : Score ≥ 0.45 → classifié | Score < 0.45 → hors-sujet          │
│                                                                             │
│  ┌─────────────────────────────────────────────────────────────────────┐    │
│  │  🏷️ Filtres (cliquables)                                           │    │
│  │                                                                     │    │
│  │  [répartition équitable  65] [lutte contre l'évasion  227]          │    │
│  │  [rétablissement de l'ISF  30] [transparence fiscale  2]            │    │
│  └─────────────────────────────────────────────────────────────────────┘    │
│                                                                             │
│  ┌─────────────────────────────────────────────────────────────────────┐    │
│  │  📊 Histogramme D3                                                  │    │
│  │                                                                     │    │
│  │  lutte contre l'évasion  ████████████████████████████  227          │    │
│  │  répartition équitable   ████████                       65          │    │
│  │  rétablissement ISF      ████                           30          │    │
│  │  transparence fiscale    █                               2          │    │
│  └─────────────────────────────────────────────────────────────────────┘    │
│                                                                             │
│  ═══════════════════════════════════════════════════════════════════════    │
│  📊 ÉCOLOGIE (274 témoignages)                                              │
│  ═══════════════════════════════════════════════════════════════════════    │
│                                                                             │
│  [... même structure ...]                                                   │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

---

## Onglet Explorer (Frontend)

### Structure de l'affichage

```
┌─────────────────────────────────────────────────────────────────────────────┐
│  🔍 EXPLORER LES DONNÉES                                                    │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  ┌─────────────────────────────────────────────────────────────────────┐    │
│  │  État: En cours de génération...                                    │    │
│  │  ████████████░░░░░░░░  60%                                          │    │
│  └─────────────────────────────────────────────────────────────────────┘    │
│                                                                             │
│  OU (si terminé)                                                            │
│                                                                             │
│  Ces filtres ont été générés automatiquement à partir des concepts clés     │
│  mentionnés dans le rapport. Cliquez pour voir les témoignages.             │
│                                                                             │
│  ═══════════════════════════════════════════════════════════════════════    │
│  💡 GAFAM                                                                   │
│  ═══════════════════════════════════════════════════════════════════════    │
│                                                                             │
│  > "notamment les GAFAM, évitent de contribuer équitablement..."            │
│                                                                             │
│  Mentionné comme symbole d'évasion fiscale dans le rapport.                 │
│                                                                             │
│  [taxation des GAFAM  45] [régulation numérique  23] [souveraineté  12]     │
│                                                                             │
│  📊 [Histogramme D3]                                                        │
│                                                                             │
│  ═══════════════════════════════════════════════════════════════════════    │
│  💡 Classes moyennes                                                        │
│  ═══════════════════════════════════════════════════════════════════════    │
│                                                                             │
│  [... même structure ...]                                                   │
│                                                                             │
│  OU (si erreur)                                                             │
│                                                                             │
│  ┌─────────────────────────────────────────────────────────────────────┐    │
│  │  ⚠️ L'exploration n'a pas pu être générée.                          │    │
│  │                                                                     │    │
│  │  [🔄 Réessayer]                                                     │    │
│  └─────────────────────────────────────────────────────────────────────┘    │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

---

## Tâches d'implémentation

### Tâche 1 : Documentation `orchestrator.ex`
- [ ] Ajouter `@moduledoc` complet avec diagramme ASCII
- [ ] Documenter le schéma du payload
- [ ] Expliquer Turn 1 → Turn 2 → Turn 3

### Tâche 2 : Fonctions méthodologie dans `Tool`
- [ ] Ajouter `embedding_explanation/0` (fonction commune)
- [ ] Ajouter `@callback tool_to_methodology/0`

### Tâche 3 : Implémenter `tool_to_methodology/0`
- [ ] `OpinionPolarization.tool_to_methodology/0`
- [ ] `OpinionDistribution.tool_to_methodology/0`

### Tâche 4 : Refactorer le payload
- [ ] Modifier `run_and_save_analysis/7` pour structurer `payload.tools.methodology`
- [ ] Ajouter `payload.tools.explore: nil` par défaut

### Tâche 5 : Créer le Turn 3 Worker
- [ ] Créer `lib/roda/workers/orchestrator/turn3_worker.ex`
- [ ] Implémenter `perform/1`
- [ ] Appeler LLM avec prompt Turn 3
- [ ] Exécuter les tools suggérés
- [ ] UPDATE `analysis.payload.tools.explore`

### Tâche 6 : Intégrer le Turn 3 dans le pipeline
- [ ] Après `Transaction.add_analysis_session`, enqueue le job
- [ ] Passer `analysis_id` au job

### Tâche 7 : Onglet Méthodo (Frontend)
- [ ] Renommer l'onglet "Filtrer les données" → "Méthodo"
- [ ] Afficher `Tool.embedding_explanation/0`
- [ ] Pour chaque tool : description + filtres + histogramme D3

### Tâche 8 : Hook D3 pour histogramme
- [ ] Créer `assets/js/hooks/histogram.ts`
- [ ] Intégrer dans le LiveView

### Tâche 9 : Onglet Explorer (Frontend)
- [ ] Créer nouvel onglet "Explorer"
- [ ] Afficher état du job Oban
- [ ] Si terminé : concepts + filtres + D3
- [ ] Si erreur : bouton retry

### Tâche 10 : Query Oban Job status
- [ ] Fonction pour récupérer le job par `analysis_id`
- [ ] Intégrer dans `load_analyses_for_session/1`

---

## Fichiers impactés

```
lib/roda/analysis/
├── orchestrator.ex              # Tâche 1, 4, 6
├── tools/
│   ├── tool.ex                  # Tâche 2
│   ├── opinion_polarization.ex  # Tâche 3
│   └── opinion_distribution.ex  # Tâche 3

lib/roda/workers/
└── orchestrator/
    └── turn3_worker.ex          # Tâche 5 (nouveau)

lib/roda_web/live/
├── lucille5_live.ex             # Tâche 7, 9, 10
└── lucille5_live.html.heex      # Tâche 7, 9

assets/js/hooks/
└── histogram.ts                 # Tâche 8 (nouveau)
```

---

## Code existant (référence)

### Structure actuelle du payload (AVANT)

```elixir
# Dans orchestrator.ex - run_and_save_analysis/7
attrs = %{
  content: result.content,
  title: opts[:title] || "Analyse",
  prompt: user_request,
  type: "text",
  ids: ids,
  payload: %{
    tools: Enum.map(result.tool_results, fn {_mod, data} -> data end)
  }
}
```

### Signature de search_by_ids (créée aujourd'hui)

```elixir
# lib/roda/vector/qdrant.ex
@doc """
Searches for similar points filtered by a list of IDs.
Uses Qdrant's native similarity search with a has_id filter.
"""
def search_by_ids(collection, vector, ids, opts \\ [])
# opts: :limit, :with_payload, :score_threshold
# Returns: {:ok, [%{id, score, payload}, ...]}
```

### Exemple de Worker Oban existant

```elixir
# lib/roda/workers/embedding_worker.ex
defmodule Roda.Workers.EmbeddingWorker do
  use Oban.Worker, queue: :default, max_attempts: 3

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"quote_id" => quote_id, "project_id" => project_id}}) do
    # ... logique
    :ok
  end
end
```

### Fonctions LLM disponibles

```elixir
# Génération structurée (JSON)
LLM.generate_object(provider, prompt, json_schema)
# Returns: {:ok, %{object: %{...}}}

# Chat simple
LLM.chat(provider, prompt)
# Returns: "string response"

# Embeddings
LLM.embeddings(provider, texts)
# Returns: {:ok, [%{"embedding" => [...]}, ...]}
```

### Comment enqueue un job Oban

```elixir
%{analysis_id: analysis_id, some_data: "..."}
|> Roda.Workers.SomeWorker.new()
|> Oban.insert()
```

### Comment UPDATE un node existant

```elixir
alias Roda.Graph.Node
alias Roda.Repo

node = Repo.get(Node, analysis_id)
changeset = Node.changeset(node, %{metadata: updated_metadata})
Repo.update(changeset)
```

---

## Squelettes de code par tâche

### Tâche 2 : Ajouter dans tool.ex

```elixir
# À ajouter dans le module Roda.Analysis.Tools.Tool

@doc """
Returns a pedagogical explanation of embeddings and vector search.
Written for non-technical users.
"""
def embedding_explanation do
  """
  ## Comment fonctionne l'analyse

  ### Représentation mathématique des idées
  ...
  """
end

@doc """
Returns a markdown explanation of how this specific tool works.
Uses technical vocabulary (embeddings, cosine similarity) since
the general explanation is shown first.
"""
@callback tool_to_methodology() :: String.t()
```

### Tâche 5 : Squelette du Turn3Worker

```elixir
defmodule Roda.Workers.Orchestrator.Turn3Worker do
  @moduledoc """
  Async worker for Turn 3: Extract exploration concepts from report.

  Triggered after analysis is saved. Updates analysis.payload.tools.explore.
  """

  use Oban.Worker,
    queue: :analysis,
    max_attempts: 3,
    unique: [period: 300, fields: [:args], keys: [:analysis_id]]

  alias Roda.{Repo, LLM}
  alias Roda.Graph.Node
  alias Roda.Analysis.Tools.{OpinionPolarization, OpinionDistribution}

  require Logger

  @tools [OpinionPolarization, OpinionDistribution]

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"analysis_id" => analysis_id, "scope" => scope}}) do
    with {:ok, analysis} <- get_analysis(analysis_id),
         {:ok, turn3_result} <- run_turn3(analysis),
         {:ok, tool_results} <- execute_tools(turn3_result.tool_calls, scope),
         {:ok, _} <- update_analysis(analysis, turn3_result, tool_results) do
      :ok
    else
      {:error, reason} ->
        Logger.error("Turn3Worker failed: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp get_analysis(id) do
    case Repo.get(Node, id) do
      nil -> {:error, :not_found}
      node -> {:ok, node}
    end
  end

  defp run_turn3(analysis) do
    prompt = build_turn3_prompt(analysis)
    provider = get_provider(analysis)

    case LLM.generate_object(provider, prompt, turn3_schema()) do
      {:ok, %{object: result}} -> {:ok, normalize_result(result)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp execute_tools(tool_calls, scope) do
    # Similar to orchestrator.execute_tools_parallel
    # ...
  end

  defp update_analysis(analysis, turn3_result, tool_results) do
    current_payload = analysis.metadata["payload"] || %{}
    current_tools = current_payload["tools"] || %{}

    updated_tools = Map.put(current_tools, "explore", %{
      "concepts" => turn3_result.concepts,
      "results" => tool_results
    })

    updated_payload = Map.put(current_payload, "tools", updated_tools)
    updated_metadata = Map.put(analysis.metadata, "payload", updated_payload)

    analysis
    |> Node.changeset(%{metadata: updated_metadata})
    |> Repo.update()
  end

  defp turn3_schema do
    # JSON Schema from doc above
  end

  defp build_turn3_prompt(analysis) do
    # Build prompt with analysis.metadata["prompt"], analysis.metadata["content"], etc.
  end
end
```

### Tâche 8 : Squelette du Hook D3

```typescript
// assets/js/hooks/histogram.ts
import * as d3 from "d3";

export const HistogramHook = {
  mounted() {
    this.renderChart();
  },

  updated() {
    this.renderChart();
  },

  renderChart() {
    const container = this.el;
    const data = JSON.parse(container.dataset.values || "[]");
    // data = [{label: "redistribution", count: 120}, ...]

    // Clear previous
    d3.select(container).selectAll("*").remove();

    const width = container.clientWidth;
    const height = data.length * 40;
    const margin = { top: 10, right: 60, bottom: 10, left: 150 };

    const svg = d3.select(container)
      .append("svg")
      .attr("width", width)
      .attr("height", height);

    const xScale = d3.scaleLinear()
      .domain([0, d3.max(data, d => d.count)])
      .range([margin.left, width - margin.right]);

    const yScale = d3.scaleBand()
      .domain(data.map(d => d.label))
      .range([margin.top, height - margin.bottom])
      .padding(0.2);

    // Bars
    svg.selectAll("rect")
      .data(data)
      .join("rect")
      .attr("x", margin.left)
      .attr("y", d => yScale(d.label))
      .attr("width", d => xScale(d.count) - margin.left)
      .attr("height", yScale.bandwidth())
      .attr("fill", "#6366f1");

    // Labels
    svg.selectAll(".label")
      .data(data)
      .join("text")
      .attr("class", "label")
      .attr("x", margin.left - 10)
      .attr("y", d => yScale(d.label) + yScale.bandwidth() / 2)
      .attr("dy", "0.35em")
      .attr("text-anchor", "end")
      .text(d => d.label);

    // Counts
    svg.selectAll(".count")
      .data(data)
      .join("text")
      .attr("class", "count")
      .attr("x", d => xScale(d.count) + 5)
      .attr("y", d => yScale(d.label) + yScale.bandwidth() / 2)
      .attr("dy", "0.35em")
      .text(d => d.count);
  }
};
```

### Usage du Hook dans le template

```heex
<div
  id={"histogram-#{tool.topic}"}
  phx-hook="HistogramHook"
  data-values={Jason.encode!(Enum.map(tool.poles, &%{label: &1.label, count: &1.count}))}
  class="w-full h-48"
></div>
```

---

## Estimations

| Tâche | Effort |
|-------|--------|
| Tâche 1 : Doc orchestrator | 30 min |
| Tâche 2 : Fonctions Tool | 15 min |
| Tâche 3 : tool_to_methodology | 20 min |
| Tâche 4 : Refactor payload | 45 min |
| Tâche 5 : Turn 3 Worker | 1h30 |
| Tâche 6 : Intégration pipeline | 30 min |
| Tâche 7 : Onglet Méthodo | 1h |
| Tâche 8 : Hook D3 | 1h |
| Tâche 9 : Onglet Explorer | 1h |
| Tâche 10 : Query Oban | 30 min |
| **Total** | **~8h** |
