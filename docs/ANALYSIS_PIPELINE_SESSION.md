# Session Résumé - Pipeline d'Analyse LLM Orchestrator

## Ce qui a été fait

### 1. Architecture Tools créée

```
lib/roda/analysis/
├── orchestrator.ex              # Turn 1, Turn 2, dispatch
├── tools/
│   ├── tool.ex                  # Behaviour commun
│   ├── opinion_distribution.ex  # Classification pour/contre (binaire)
│   └── opinion_polarization.ex  # Classification par pôles (nuancé) ✨ NOUVEAU
├── opinion_classifier.ex        # Classification Nx (pour opinion_distribution)
└── vector_store.ex              # Wrapper Qdrant
```

### 2. Changement conceptuel majeur

**Avant** : Classification binaire pour/contre
- Réducteur, ne capture pas la nuance
- Problème : "contre la fiscalité" ≠ opposé de "pour la redistribution"

**Après** : Classification par pôles (polarisation)
- 3-4 positions distinctes qui ne sont pas opposées
- Ex fiscalité : "redistribution" vs "réduction dépenses" vs "anti-fraude"
- Plus fidèle à la réalité sociologique

### 3. Flow du pipeline

```
Turn 1 (LLM)
    │
    │ Input: prompt user + 500 quotes sample + tools disponibles
    │ Output: detected_themes + tool_calls avec poles
    ▼
Execute Tools (Elixir/Nx)
    │
    │ - Embed chaque phrase-pôle → centroids
    │ - Récupère embeddings quotes via Qdrant
    │ - Classifie par similarité cosinus (seuil 0.45)
    ▼
Turn 2 (LLM)
    │
    │ Input: résultats chiffrés + citations représentatives
    │ Output: analyse rédigée avec vrais chiffres
    ▼
Stockage payload + Affichage D3
```

### 4. Derniers résultats de test (Turn 1)

```elixir
detected_themes: [
  %{theme: "démocratie participative", keywords: ["représentation", "jeunes", "élections"]},
  %{theme: "fiscalité", keywords: ["évasion fiscale", "dépenses publiques", "redistribution"]}
]

tool_calls: [
  %{
    tool: "opinion_polarization",
    args: %{
      topic: "démocratie participative",
      poles: [
        %{label: "représentation des jeunes", phrase: "..."},
        %{label: "transparence des élus", phrase: "..."},
        %{label: "participation citoyenne", phrase: "..."}
      ]
    }
  },
  %{
    tool: "opinion_polarization",
    args: %{
      topic: "fiscalité",
      poles: [
        %{label: "lutte contre l'évasion fiscale", phrase: "..."},
        %{label: "réduction des dépenses publiques", phrase: "..."},
        %{label: "redistribution des richesses", phrase: "..."}
      ]
    }
  }
]
```

## Prochaines étapes

1. [ ] **Tester execute_tools** avec opinion_polarization
2. [ ] **Connecter Turn 2** pour générer l'analyse rédigée
3. [ ] **Intégrer dans Lucille4Live** (remplacer le pipeline actuel)
4. [ ] **Stocker le payload** dans Analysis.payload pour D3
5. [ ] **Affichage D3** (pie chart par pôle, drill-down dans grid)

## Code Livebook pour reprendre

```elixir
# Setup
alias Roda.Analysis.Orchestrator
alias Roda.Graph.Themes, as: G

# Provider
provider = Roda.Providers.get_provider_by_organization(orga)
p_embedding = Roda.Debat.embedding()

# IDs et collection
project_id = "ton-project-id"
ids = [...] # UUIDs des quotes

# Préparer quotes pour Turn 1
quotes =
  ids
  |> G.get_quote_by_ids()
  |> Enum.map(fn q -> %{"quote" => q.quote, "region" => q.region || ""} end)

# Prompt
prompt = """
# rôle
tu es un sociologue spécialisé dans l'analyse des controverses.

# intention
produire une analyse de la polarisation des opinions :
- identifier les lignes de fracture
- comprendre les différentes sensibilités
"""

# Turn 1
{:ok, result} = Orchestrator.run_turn1(provider, prompt, quotes)

# Execute tools
results = Orchestrator.execute_tools(result.tool_calls, p_embedding, ids, project_id)

# Extract representatives pour Turn 2
representatives = Orchestrator.extract_representatives(results)

# Turn 2 (à tester)
# turn2_prompt = Orchestrator.turn2_prompt(prompt, results, representatives)
```

## Points d'attention

### OpenAI Strict Mode
- `additionalProperties: false` sur TOUS les objets
- TOUS les champs dans `required` (pas d'optionnels)
- Voir `CLAUDE.md` section "LLM JSON Schema Standards"

### Seuil de pertinence
- `opinion_polarization` : 0.45 (quote doit avoir sim > 0.45 avec au moins un pôle)
- `opinion_distribution` : 0.30 (plus permissif car binaire)

### Format des quotes pour run_turn1
```elixir
# CORRECT
%{"quote" => "Le texte", "region" => "Île-de-France"}

# INCORRECT (ne fonctionne pas)
%{quote: "Le texte", region: "..."}  # atom keys
"Le texte"  # juste string
```
