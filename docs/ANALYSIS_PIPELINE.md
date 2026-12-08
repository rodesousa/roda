# Pipeline d'Analyse avec LLM Orchestrator

## Concept

Le LLM est utilisé comme **orchestrator** : il ne calcule pas les stats lui-même (hallucinations), il demande les données et on les compute côté Elixir.

## Architecture

```
┌─────────────────────────────────────────────────────────────┐
│  TURN 1 : Planification                                     │
│  Input: prompt user + 500 quotes sample + tools dispo       │
│  Output: tool_calls [{tool, args}]                          │
└─────────────────────────────────────────────────────────────┘
                            │
                            ▼
┌─────────────────────────────────────────────────────────────┐
│  COMPUTE : Elixir exécute les tools                         │
│  - Embed pour_phrase / contre_phrase                        │
│  - Récupère embeddings via Qdrant.get_points                │
│  - Classification avec Nx (cosine similarity)               │
│  - Retourne: {counts, ids, representatives}                 │
└─────────────────────────────────────────────────────────────┘
                            │
                            ▼
┌─────────────────────────────────────────────────────────────┐
│  TURN 2 : Rédaction                                         │
│  Input: résultats + 2 quotes par opinion                    │
│  Output: analyse rédigée avec vrais chiffres                │
└─────────────────────────────────────────────────────────────┘
```

## Modules créés

### 1. `Roda.Analysis.Orchestrator`
**Fichier:** `lib/roda/analysis/orchestrator.ex`

Gère les prompts et appels LLM.

```elixir
# Turn 1 : LLM choisit les tools
{:ok, result} = Orchestrator.run_turn1(provider, prompt, quotes)
# => %{reasoning: "...", tool_calls: [%{tool: "opinion_distribution", args: %{...}}]}

# Turn 2 : LLM rédige avec les résultats
prompt = Orchestrator.turn2_prompt(user_request, results, representative_quotes)
```

### 2. `Roda.Analysis.OpinionClassifier`
**Fichier:** `lib/roda/analysis/opinion_classifier.ex`

Classification par similarité cosinus avec Nx.

```elixir
# Classifie les quotes en pour/contre/neutre
result = OpinionClassifier.classify_batch(quotes_with_embeddings, centroids, topic: "fiscalité")
# => %{
#   topic: "fiscalité",
#   opinions: [
#     %{label: "pour", count: 385, ids: [...], representatives: [...]},
#     %{label: "contre", count: 210, ids: [...], representatives: [...]},
#     %{label: "neutre", count: 105, ids: [...], representatives: [...]}
#   ]
# }
```

**Principe:**
- Embed "favorable à X" → centroid_pour
- Embed "opposé à X" → centroid_contre
- Pour chaque quote: compare similarité aux deux centroids
- Seuil de neutralité: si diff < 0.05 → neutre

### 3. `Roda.Analysis.VectorStore`
**Fichier:** `lib/roda/analysis/vector_store.ex`

Wrapper Qdrant pour récupérer embeddings par IDs.

```elixir
# Récupère embeddings + payload
{:ok, points} = VectorStore.get_points_by_ids(collection, ids)
# => [%{id: "uuid", embedding: [...], quote: "...", region: "..."}]

# Version batchée pour gros volumes
{:ok, points} = VectorStore.get_points_by_ids_batched(collection, ids, batch_size: 100)
```

## Structure de données stockée (Analysis payload)

```javascript
{
  topic: "fiscalité",
  opinions: [
    {
      label: "pour",
      phrase_embedded: "favorable à la fiscalité",
      count: 385,
      ids: ["uuid1", "uuid2", ...],  // Pour drill-down D3
      representatives: [
        {id: "uuid1", quote: "...", region: "IDF"},
        {id: "uuid2", quote: "...", region: "PACA"}
      ]
    },
    // ... contre, neutre
  ]
}
```

## Tools disponibles (pour Turn 1)

### opinion_distribution
Analyse la distribution pour/contre sur un sujet.

**Arguments:**
- `topic`: le sujet analysé (ex: "fiscalité")
- `pour_phrase`: phrase représentant la position favorable (sera embedded)
- `contre_phrase`: phrase représentant la position opposée (sera embedded)

## Flow complet à implémenter

```elixir
def run_analysis(provider, prompt, quotes, all_ids, collection) do
  # 1. Turn 1 - LLM choisit les tools
  {:ok, %{tool_calls: tool_calls}} = Orchestrator.run_turn1(provider, prompt, quotes)

  # 2. Exécute chaque tool
  results = Enum.map(tool_calls, fn tc ->
    case tc.tool do
      "opinion_distribution" ->
        execute_opinion_distribution(provider, tc.args, all_ids, collection)
    end
  end)

  # 3. Turn 2 - LLM rédige
  final_prompt = Orchestrator.turn2_prompt(prompt, results, get_representatives(results))
  {:ok, analysis} = LLM.chat_completion(provider, [%{role: "user", content: final_prompt}])

  {:ok, %{analysis: analysis, data: results}}
end

defp execute_opinion_distribution(provider, args, ids, collection) do
  # Embed les phrases pour/contre
  {:ok, [emb_pour, emb_contre]} = LLM.embeddings(provider_embed, [args.pour_phrase, args.contre_phrase])

  # Récupère tous les embeddings
  {:ok, points} = VectorStore.get_points_by_ids_batched(collection, ids)

  # Classifie
  OpinionClassifier.classify_batch(points, %{pour: emb_pour, contre: emb_contre}, topic: args.topic)
end
```

## Prochaines étapes

1. [ ] Intégrer dans Lucille4Live
2. [ ] Stocker les résultats dans Analysis.payload
3. [ ] Afficher avec D3 (pie chart, drill-down dans grid)
4. [ ] Ajouter d'autres tools (count_by_region, etc.)
