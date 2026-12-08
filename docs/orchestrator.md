# Pipeline d'Analyse - Orchestrator

Documentation complète du pipeline d'analyse LLM en 3 phases.

## Vue d'ensemble

L'orchestrateur est un pipeline qui combine **analyse computationnelle** (embeddings, classification vectorielle) et **génération LLM** (rédaction) pour produire des analyses sociologiques rigoureuses.

```
┌──────────────────────────────────────────────────────────────────────────────────────┐
│                         PIPELINE D'ANALYSE (avec saves progressifs)                  │
├──────────────────────────────────────────────────────────────────────────────────────┤
│                                                                                      │
│  ┌─────────────┐     ┌─────────────┐     ┌─────────────┐     ┌─────────────┐        │
│  │   Turn 1    │ ──► │   Tools     │ ──► │   Turn 2    │ ──► │   Turn 3    │        │
│  │  (sync)     │     │   (sync)    │     │   (sync)    │     │   (async)   │        │
│  │  ~3-8s      │     │  ~1-5s      │     │  ~5-15s     │     │  ~10-20s    │        │
│  │             │     │             │     │             │     │             │        │
│  │ Quels tools │     │ Exécution   │     │ Rédaction   │     │ Concepts    │        │
│  │ utiliser ?  │     │ des tools   │     │ du rapport  │     │ à explorer  │        │
│  └──────┬──────┘     └──────┬──────┘     └──────┬──────┘     └─────────────┘        │
│         │                   │                   │                                    │
│         ▼                   ▼                   ▼                                    │
│    ┌─────────┐        ┌─────────┐        ┌─────────┐                                │
│    │ SAVE #1 │        │UPDATE #1│        │UPDATE #2│                                │
│    │ pending │        │analyzing│        │complete │                                │
│    └─────────┘        └─────────┘        └─────────┘                                │
│                                                                                      │
│  ┌─────────────────────────────────────────────────────────────────────┐             │
│  │                         PAYLOAD.TOOLS                               │             │
│  │  ┌─────────────────────────┐  ┌─────────────────────────┐           │             │
│  │  │      methodology        │  │        explore          │           │             │
│  │  │  (Turn 1 + Tools)       │  │       (Turn 3)          │           │             │
│  │  └─────────────────────────┘  └─────────────────────────┘           │             │
│  └─────────────────────────────────────────────────────────────────────┘             │
│                                                                                      │
└──────────────────────────────────────────────────────────────────────────────────────┘
```

### Timing total
- **Synchrone** : 10-30 secondes (Turn 1 + Tools + Turn 2)
- **Async** : Turn 3 s'exécute en background via Oban

---

## Analysis Status

Chaque analyse passe par différents statuts qui permettent de suivre sa progression et de reprendre en cas d'erreur.

| Status | Description | Données disponibles | Transition suivante |
|--------|-------------|---------------------|---------------------|
| `pending` | Turn 1 terminé, Tools pas encore lancés | `themes`, `planned_tools` | → `analyzing` ou `failed_tools` |
| `analyzing` | Tools terminés, Turn 2 pas encore lancé | + `results` | → `complete` ou `failed_writing` |
| `complete` | Tout le pipeline synchrone OK | + `content` | Turn 3 async enqueued |
| `failed_tools` | Erreur pendant l'exécution des Tools | `themes`, `planned_tools` | Retry manuel possible |
| `failed_writing` | Erreur pendant Turn 2 | + `results` | Retry manuel possible |

### Vérification du status avant Turn 3

Turn 3 (async via Oban) vérifie que l'analyse a le status `complete` avant de s'exécuter :

```elixir
# Dans turn3_worker.ex
defp verify_status_complete(%Node{metadata: %{"status" => "complete"}}), do: :ok
defp verify_status_complete(%Node{metadata: %{"status" => status}}) do
  Logger.warning("Turn3Worker: Analysis status is '#{status}', expected 'complete'. Skipping.")
  {:error, :analysis_not_complete}
end
```

---

## Error Handling

### Retry automatique (Oban)

Turn 3 utilise Oban avec retry automatique :

```elixir
use Oban.Worker,
  queue: :default,
  max_attempts: 3,
  unique: [period: 300, fields: [:args], keys: [:analysis_id]]
```

- **max_attempts: 3** : 3 tentatives max avant échec définitif
- **unique: period 300** : Évite les doublons pendant 5 minutes

### Gestion des échecs dans le pipeline synchrone

| Étape | En cas d'erreur | Status résultant |
|-------|-----------------|------------------|
| Turn 1 | Retourne `{:error, reason}` | Pas de sauvegarde |
| Tools | Appelle `mark_as_failed/2` | `failed_tools` |
| Turn 2 | Appelle `mark_as_failed/2` | `failed_writing` |

### Reprendre une analyse en échec

Les analyses en échec conservent leurs données partielles (`themes`, `planned_tools`, potentiellement `results`). Une fonctionnalité de retry peut utiliser ces données pour reprendre au point d'échec plutôt que de tout refaire.

---

## FAQ : Questions d'implémentation

### Flow global

#### Pourquoi 3 turns ?
Chaque turn a un objectif distinct :
- **Turn 1** : Le LLM est bon pour comprendre une demande et choisir des stratégies → il planifie
- **Tools** : Les calculs quantitatifs sont faits par Elixir/Nx → pas d'hallucination sur les chiffres
- **Turn 2** : Le LLM est bon pour rédiger → il synthétise avec des données fiables
- **Turn 3** : Enrichissement optionnel → ne bloque pas la réponse utilisateur

#### Pourquoi Turn 3 est async ?
- L'utilisateur veut voir son analyse rapidement (~20s max)
- Turn 3 est un "bonus" d'exploration, pas le cœur de l'analyse
- Si Turn 3 échoue, l'analyse reste complète et utilisable
- Oban gère les retries automatiquement (max 3 tentatives)

#### Que se passe-t-il si Turn 3 échoue ?
L'analyse est **totalement utilisable**. Seul l'onglet "Explorer" sera vide. L'utilisateur peut cliquer "Réessayer" dans l'UI pour relancer le job.

---

### Turn 1

#### Comment le LLM choisit-il les tools ?
Le prompt Turn 1 contient :
1. La demande utilisateur
2. Un échantillon de 500 quotes (pour voir les données réelles)
3. La description des tools disponibles avec leurs cas d'usage

Le LLM analyse les quotes et décide quels tools apporteraient des métriques utiles pour répondre à la demande.

#### Pourquoi un échantillon de 500 quotes ?
- **Trop peu** (100) : risque de manquer des thèmes minoritaires
- **Trop** (1000+) : dépasse le context window, coût élevé
- **500** : équilibre entre représentativité et coût

Ce nombre est hardcodé dans `Turn1.run/3` : `Enum.take_random(quotes, 500)`

#### Que contient `detected_themes` vs `tool_calls` ?
- **`detected_themes`** : Ce que le LLM a *observé* dans les données (thèmes, mots-clés, estimation de fréquence)
- **`tool_calls`** : Ce que le LLM *demande de calculer* (métriques précises via tools)

Un thème détecté n'implique pas forcément un tool call (si aucun tool n'est pertinent).

#### Comment la règle d'exhaustivité impacte-t-elle le choix des tools ?
Avant : "Maximum 2-3 tool_calls"
Après : "Demande TOUTES les métriques dérivables, hiérarchise par importance"

Le LLM doit maintenant être **exhaustif** plutôt que **minimaliste**. Turn 2 filtrera ce qui est vraiment utile.

---

### Exécution des Tools

#### Comment fonctionne la classification vectorielle ?
1. Chaque pôle/phrase est converti en embedding (vecteur 1536 dimensions)
2. Chaque témoignage a déjà son embedding stocké dans Qdrant
3. Pour chaque témoignage, on calcule la similarité cosinus avec chaque pôle
4. Le témoignage est assigné au pôle le plus similaire (si score > seuil)

```
Témoignage: "Il faut taxer les plus riches" → embedding [0.1, 0.3, ...]
Pôle "redistribution": "Augmenter les impôts" → embedding [0.12, 0.28, ...]
Similarité cosinus: 0.89 → Classifié dans "redistribution"
```

#### Que signifie le seuil 0.45 pour opinion_polarization ?
Un témoignage doit avoir une similarité ≥ 0.45 avec au moins un pôle pour être classifié.
- **< 0.45** : Considéré "hors-sujet" ou "non pertinent pour ce topic"
- **≥ 0.45** : Assigné au pôle le plus similaire

Pourquoi 0.45 ? Valeur empirique testée sur les données du Grand Débat. Plus bas = trop de bruit, plus haut = trop de filtrage.

#### Pourquoi `filtered_count` existe-t-il ?
`filtered_count` = nombre de témoignages qui n'ont pas atteint le seuil minimum.
Permet de savoir si le topic est bien représenté dans le corpus ou si les pôles sont mal définis.

---

### Turn 2

#### Comment le corpus est-il ajusté au context window ?
`Tiktoken.fit_to_context/4` :
1. Compte les tokens du prompt de base
2. Ajoute des quotes par batch de 50
3. S'arrête quand on approche de la limite (128k - 8k de réserve pour la réponse)
4. Log combien de quotes ont été incluses

#### Pourquoi chaque tool a-t-il une fonction `tool_to_prompt` ?
Chaque tool sait comment présenter ses résultats au LLM. Par exemple :
- `OpinionPolarization.tool_to_prompt/2` injecte un bloc markdown avec les pôles et comptages
- `TopicPrevalence.tool_to_prompt/2` injecte le pourcentage de couverture

Cela découple la logique d'affichage de l'orchestrateur.

#### Quelle est la différence entre les citations représentatives et le corpus complet ?
- **Citations représentatives** : 2-3 quotes par pôle/opinion, les plus similaires au centroïde. Servent d'exemples typiques.
- **Corpus complet** : Toutes les quotes (ajustées au context). Le LLM peut citer n'importe laquelle.

---

### Turn 3

#### Comment les "concepts" sont-ils extraits du rapport ?
Le LLM reçoit le rapport généré (Turn 2) et identifie les termes/idées qui mériteraient une exploration quantitative.

Exemple : Si le rapport mentionne "les GAFAM sont souvent cités comme symboles d'évasion fiscale", Turn 3 pourrait proposer d'analyser les opinions sur les GAFAM spécifiquement.

#### Pourquoi limiter à 5 concepts ?
- **UX** : Trop de concepts = interface surchargée
- **Performance** : Chaque concept = 1 tool call = embeddings + classification
- **Pertinence** : Forcer la priorisation évite le bruit

#### Comment le payload `explore` est-il mis à jour après Turn 3 ?
```elixir
# Dans turn3_worker.ex
updated_tools = Map.put(current_tools, "explore", %{
  "concepts" => turn3_result.concepts,
  "results" => tool_results
})
```
Le worker fait un `Repo.update` sur le node Analysis existant.

---

### Payload

#### Quelle est la structure complète du payload ?

```elixir
%{
  content: "# Rapport...",           # Markdown (Turn 2)
  title: "Analyse de...",
  prompt: "Trouve l'idée...",        # Demande utilisateur
  type: "text",
  ids: ["uuid1", "uuid2", ...],      # IDs des quotes analysées
  payload: %{
    tools: %{
      # ══════════════════════════════════════════════════════════════
      # METHODOLOGY : Turn 1 + Exécution des tools (synchrone)
      # ══════════════════════════════════════════════════════════════
      methodology: %{
        detected_themes: [
          %{theme: "fiscalité", keywords: ["impôt", "taxe"], quote_count: 324}
        ],
        methodological_justification: "J'ai choisi opinion_polarization car...",
        # Tool calls planifiés par Turn 1 (sauvegardés AVANT exécution)
        planned_tools: [
          %{tool: "opinion_polarization", args: %{topic: "fiscalité", poles: [...]}}
        ],
        # Résultats des tools (nil jusqu'à ce que Tools soit terminé)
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
      # EXPLORE : Turn 3 (async, rempli par Oban)
      # ══════════════════════════════════════════════════════════════
      explore: %{
        # nil si Turn 3 pas encore exécuté
        concepts: [
          %{
            label: "GAFAM",
            description: "Mentionné comme symbole d'évasion fiscale",
            quote_from_report: "notamment les GAFAM..."
          }
        ],
        results: [
          %{type: "opinion_polarization", topic: "GAFAM", ...}
        ]
      }
    }
  }
}
```

#### Pourquoi stocker les `ids` des quotes classifiées ?
- **Drill-down UI** : Cliquer sur un pôle → afficher les témoignages correspondants dans la grille
- **Vérification** : Permet de vérifier manuellement la classification
- **Réutilisation** : Une future fonctionnalité pourrait re-analyser un sous-ensemble

---

## Turn 1 : Sélection des outils

### Fichier
`lib/roda/analysis/orchestrators/turn1.ex`

### Input
| Paramètre | Type | Description |
|-----------|------|-------------|
| `provider` | LLM.Provider | Provider LLM pour le chat |
| `prompt` | String | Demande utilisateur |
| `quotes` | List | Liste de maps `%{"quote" => "...", "region" => "..."}` |

### Output
```elixir
{:ok, %{
  detected_themes: [%{theme: "...", keywords: [...], quote_count: N}],
  methodological_justification: "...",
  tool_calls: [%{tool: "opinion_polarization", args: %{...}}]
}}
```

### Règles clés du prompt

1. **Exhaustivité** : Demander TOUTES les métriques dérivables sans interprétation
2. **Vocabulaire citoyen** : Les phrases/pôles doivent reprendre les mots des témoignages
3. **Pas d'invention** : Interdit de créer un thème absent des quotes
4. **Prudence** : En cas de doute, demander la métrique et signaler qu'elle peut être écartée

### Tools disponibles

| Tool | Usage | Arguments clés |
|------|-------|----------------|
| `opinion_polarization` | Positions multiples et nuancées | `topic`, `poles` (3-4 pôles) |
| `opinion_distribution` | Classification binaire pour/contre | `topic`, `pour_phrase`, `contre_phrase` |
| `topic_prevalence` | Comptage de témoignages sur un thème | `topic`, `topic_phrase` |
| `normative_frame_detection` | Valeurs/principes mobilisés | `topic`, `frames` |
| `territorial_variation` | Variations par région | `topic`, `topic_phrase` |
| `confidence_and_coverage` | Validation méthodologique | `topics`, `topic_phrases` |

---

## Exécution des Tools

### Fichier
`lib/roda/analysis/orchestrators/tools.ex`

### Fonctionnement
```elixir
# Exécution parallèle avec Task.async_stream
Tools.execute_parallel(tool_calls, provider_embedding, ids, collection)
```

Chaque tool :
1. Embed les phrases (pôles, pour/contre, etc.)
2. Récupère les embeddings des quotes via Qdrant
3. Classifie par similarité cosinus (Nx)
4. Retourne comptages + IDs + citations représentatives

### Seuils
| Tool | Seuil | Signification |
|------|-------|---------------|
| `opinion_polarization` | 0.45 | Similarité min pour être classifié |
| `opinion_distribution` | 0.30 | Plus permissif (binaire) |

---

## Turn 2 : Rédaction du rapport

### Fichier
`lib/roda/analysis/orchestrators/turn2.ex`

### Input
| Paramètre | Type | Description |
|-----------|------|-------------|
| `provider` | LLM.Provider | Provider LLM pour le chat |
| `prompt` | String | Prompt construit par `build_prompt/3` |

### Construction du prompt
```elixir
Turn2.build_prompt(user_request, quotes, tool_results)
```

1. Insère la demande utilisateur
2. Chaque tool injecte ses métriques via `tool_to_prompt/2`
3. `Tiktoken.fit_to_context/4` ajuste le corpus au context window
4. Retourne le prompt final

### Output
```elixir
{:ok, %{content: "# Analyse sociologique...\n\n..."}}
```

---

## Turn 3 : Exploration (Async)

### Fichier
`lib/roda/workers/turn3_worker.ex`

### Déclenchement
```elixir
# Dans orchestrator.ex après sauvegarde
Turn3Worker.new(%{
  "analysis_id" => analysis.id,
  "scope" => %{"organization_id" => org.id, "collection" => project.id}
}) |> Oban.insert()
```

### États Oban
| État | Signification | UI |
|------|---------------|-----|
| `scheduled` | En attente | "En préparation..." |
| `executing` | En cours | "Génération..." + spinner |
| `completed` | Terminé | Afficher filtres + histogrammes |
| `retryable` | Erreur, va réessayer | "Réessaye..." |
| `discarded` | Échec définitif | Bouton "Réessayer" |

### Limite
- Maximum **5 concepts** extraits du rapport
- Chaque concept doit être explicitement mentionné dans le rapport

---

## Points d'entrée du code

### Fichiers clés

| Fichier | Responsabilité |
|---------|----------------|
| `lib/roda/analysis/orchestrator.ex` | Entry point, `run_analysis/5`, `run_and_save_analysis/7` |
| `lib/roda/analysis/orchestrators/turn1.ex` | Prompt + schema Turn 1 |
| `lib/roda/analysis/orchestrators/turn2.ex` | `build_prompt/3`, `run/2` |
| `lib/roda/analysis/orchestrators/tools.ex` | `execute_parallel/5` |
| `lib/roda/workers/turn3_worker.ex` | Job Oban pour exploration |

### Fonctions publiques principales

```elixir
# Analyse complète (synchrone Turn 1 + Tools + Turn 2)
Orchestrator.run_analysis(user_request, quotes, ids, collection, opts)

# Analyse + sauvegarde + enqueue Turn 3
Orchestrator.run_and_save_analysis(user_request, quotes, ids, collection, session_node, scope, opts)

# Turn 1 seul (pour tests)
Turn1.run(provider, prompt, quotes)

# Turn 2 seul (pour tests)
Turn2.build_prompt(user_request, quotes, tool_results)
Turn2.run(provider, prompt)
```

---

## Voir aussi

- `docs/ANALYSIS_PIPELINE.md` - Vue technique originale
- `docs/final_cohortes.md` - Spécifications détaillées (UI, tâches)
