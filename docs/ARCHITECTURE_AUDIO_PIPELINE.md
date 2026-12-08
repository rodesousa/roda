# Architecture Audio Processing Pipeline

## Vue d'ensemble

Pipeline ETL pour traiter l'audio de manière asynchrone avec 4 étapes:
1. Transcription (API externe Whisper)
2. Sauvegarde de la transcription
3. Génération d'embeddings (API OpenAI/Azure)
4. Extraction d'entités (LLM + Memgraph)

## Décisions architecturales

### 1. Structure de contexte: `Roda.AudioProcessing`

**Rationale:**
- `AudioProcessing` est plus spécifique que `ETL` ou `Processing`
- Suit les conventions Phoenix (domain-driven design)
- Sépare clairement le traitement audio des autres contextes (`Conversations`, `Accounts`)

### 2. Pattern: Chained Oban Workers

**Choix:** Plusieurs workers Oban chaînés (TranscribeWorker → SaveTranscriptionWorker → EmbeddingWorker → EntityExtractionWorker)

**Rationale:**
- **Observabilité**: Chaque étape est visible dans Oban UI
- **Retry granulaire**: Retry strategy différente par étape (API externe vs DB)
- **Scalabilité**: Queues différentes = scaling indépendant
- **Debuggabilité**: Logs et telemetry par étape
- **Résilience**: Si une étape échoue, les autres ne sont pas affectées

**Alternative rejetée:** Un seul worker monolithique
- Difficile à debugger
- Retry all-or-nothing
- Pas de scaling granulaire

**Alternative rejetée:** Oban.Pro.Workflow
- Overkill pour un pipeline linéaire simple
- Nécessite Oban Pro
- Plus complexe à maintenir

### 3. Structure de fichiers proposée

```
lib/roda/
├── audio_processing/
│   ├── audio_processing.ex              # Context API (facade)
│   ├── pipeline.ex                      # Pipeline orchestrator
│   ├── workers/
│   │   ├── transcribe_worker.ex         # Etape 1: Transcription
│   │   ├── save_transcription_worker.ex # Etape 2: Sauvegarde
│   │   ├── embedding_worker.ex          # Etape 3: Embeddings
│   │   └── entity_extraction_worker.ex  # Etape 4: Extraction
│   ├── services/
│   │   ├── transcription_service.ex     # Logique métier transcription
│   │   ├── embedding_service.ex         # Logique métier embeddings
│   │   └── entity_service.ex            # Logique métier entities
│   └── schemas/
│       └── audio_job.ex                 # Schema pour tracking jobs
```

### 4. Gestion des erreurs et retry

#### Strategy par type d'étape:

**API externes (Transcription, Embedding):**
- Max attempts: 5
- Backoff: exponential (15s, 1m, 5m, 15m, 1h)
- Circuit breaker: Via telemetry monitoring
- Timeout: 5 minutes

**Database operations (Save):**
- Max attempts: 3
- Backoff: linear (10s, 30s, 1m)
- Timeout: 30 secondes

**Entity extraction (LLM + Memgraph):**
- Max attempts: 5
- Backoff: exponential
- Fallback: Save partial results
- Timeout: 2 minutes

#### Dead Letter Queue:
- Après max attempts, job va dans queue `:failed`
- Alerte Telemetry pour monitoring
- Possibilité de retry manuel via Oban UI

## Configuration Oban recommandée

```elixir
# config/config.exs
config :roda, Oban,
  engine: Oban.Engines.Basic,
  notifier: Oban.Notifiers.Postgres,
  queues: [
    transcription: [limit: 5, paused: false],    # API externe - limite
    database: [limit: 20, paused: false],         # DB ops - rapide
    embedding: [limit: 3, paused: false],         # API externe - coûteux
    entity_extraction: [limit: 10, paused: false] # LLM + graph
  ],
  repo: Roda.Repo
```

**Rationale queues:**
- `transcription`: Limité à 5 pour éviter rate limiting API Whisper
- `database`: 20 concurrent pour throughput élevé
- `embedding`: 3 car coûteux en tokens/argent
- `entity_extraction`: 10 car processing intensif

## Flow de données

```
┌─────────────┐
│ User Upload │
│   (MinIO)   │
└──────┬──────┘
       │
       v
┌──────────────────────┐
│ TranscribeWorker     │  Queue: :transcription
│ - Download from MinIO│  Retry: 5x, exponential
│ - Call Whisper API   │  Timeout: 5min
└──────┬───────────────┘
       │
       v
┌──────────────────────────┐
│ SaveTranscriptionWorker  │  Queue: :database
│ - Create Conversation    │  Retry: 3x, linear
│ - Create Chunks          │  Timeout: 30s
└──────┬───────────────────┘
       │
       v
┌──────────────────────┐
│ EmbeddingWorker      │  Queue: :embedding
│ - Call OpenAI API    │  Retry: 5x, exponential
│ - Save to pgvector   │  Timeout: 5min
└──────┬───────────────┘
       │
       v
┌──────────────────────────┐
│ EntityExtractionWorker   │  Queue: :entity_extraction
│ - Extract entities (LLM) │  Retry: 5x, exponential
│ - Save to Memgraph       │  Timeout: 2min
└──────────────────────────┘
```

## Telemetry et monitoring

### Events à émettre:

```elixir
# Dans chaque worker
:telemetry.execute(
  [:roda, :audio_processing, :transcribe, :start],
  %{system_time: System.system_time()},
  %{audio_id: audio_id}
)

:telemetry.execute(
  [:roda, :audio_processing, :transcribe, :stop],
  %{duration: duration},
  %{audio_id: audio_id, status: :success}
)

:telemetry.execute(
  [:roda, :audio_processing, :transcribe, :exception],
  %{duration: duration},
  %{audio_id: audio_id, error: error}
)
```

### Metrics à tracker:
- Durée par étape
- Taux de succès/échec
- Coût API (tokens)
- Taille des fichiers audio
- Nombre de chunks générés
- Latence end-to-end

## Patterns Elixir recommandés

### 1. Railway Oriented Programming

```elixir
def process_audio(audio_id) do
  with {:ok, audio_file} <- fetch_from_minio(audio_id),
       {:ok, transcription} <- call_whisper_api(audio_file),
       {:ok, conversation} <- save_transcription(transcription),
       {:ok, embedding} <- generate_embedding(conversation),
       {:ok, entities} <- extract_entities(embedding) do
    {:ok, entities}
  else
    {:error, :minio_unavailable} = error ->
      Logger.error("MinIO unavailable for audio #{audio_id}")
      error

    {:error, :api_error, reason} = error ->
      Logger.error("API error: #{inspect(reason)}")
      error

    error ->
      Logger.error("Unexpected error: #{inspect(error)}")
      {:error, :unknown_error}
  end
end
```

### 2. Pattern matching pour gestion d'erreur

```elixir
defmodule TranscribeWorker do
  def perform(%Oban.Job{args: %{"audio_id" => audio_id}}) do
    case TranscriptionService.transcribe(audio_id) do
      {:ok, result} ->
        # Chain next worker
        %{transcription: result, audio_id: audio_id}
        |> SaveTranscriptionWorker.new()
        |> Oban.insert()

      {:error, :rate_limit_exceeded} ->
        {:snooze, 60}  # Retry in 60s

      {:error, :invalid_audio_format} ->
        {:discard, "Invalid audio format"}  # Don't retry

      {:error, reason} ->
        Logger.warning("Transcription failed: #{inspect(reason)}")
        {:error, reason}  # Will retry
    end
  end
end
```

### 3. Idempotency avec unique jobs

```elixir
defmodule TranscribeWorker do
  use Oban.Worker,
    queue: :transcription,
    max_attempts: 5,
    unique: [
      period: {10, :minutes},
      keys: [:audio_id],
      states: [:available, :scheduled, :executing]
    ]

  # ...
end
```

### 4. Circuit breaker pattern (optionnel)

```elixir
defmodule CircuitBreaker do
  use GenServer

  def call_with_breaker(service, func) do
    case get_state(service) do
      :open ->
        {:error, :circuit_breaker_open}

      :half_open ->
        try_call(service, func)

      :closed ->
        try_call(service, func)
    end
  end

  # Implementation...
end
```

## Testing strategy

### 1. Test workers avec Oban.Testing

```elixir
defmodule TranscribeWorkerTest do
  use Roda.DataCase, async: true
  use Oban.Testing, repo: Roda.Repo

  test "enqueues transcription job" do
    audio_id = "test-audio-123"

    assert {:ok, %Oban.Job{}} =
      AudioProcessing.start_pipeline(audio_id)

    assert_enqueued worker: TranscribeWorker,
                    args: %{audio_id: audio_id}
  end

  test "chains to next worker on success" do
    audio_id = "test-audio-123"

    perform_job(TranscribeWorker, %{audio_id: audio_id})

    assert_enqueued worker: SaveTranscriptionWorker
  end
end
```

### 2. Mock APIs externes

```elixir
# test/support/mocks.ex
Mox.defmock(MockWhisperAPI, for: AudioProcessing.WhisperBehaviour)

# Dans les tests
expect(MockWhisperAPI, :transcribe, fn _audio ->
  {:ok, %{text: "Test transcription", segments: []}}
end)
```

## Évolutivité future

### 1. Ajout d'étapes
Créer un nouveau worker et l'insérer dans la chaîne:

```elixir
# Nouveau worker pour summarization
defmodule SummarizationWorker do
  use Oban.Worker, queue: :nlp

  def perform(%{args: %{"conversation_id" => id}}) do
    # Logic...

    # Chain to next step
    %{conversation_id: id}
    |> EntityExtractionWorker.new()
    |> Oban.insert()
  end
end
```

### 2. Fan-out pattern (parallel processing)

```elixir
# Dans SaveTranscriptionWorker
def perform(%{args: args}) do
  conversation = save_conversation(args)

  # Fan-out: Start embedding AND entity extraction in parallel
  [
    EmbeddingWorker.new(%{conversation_id: conversation.id}),
    EntityExtractionWorker.new(%{conversation_id: conversation.id})
  ]
  |> Oban.insert_all()

  {:ok, conversation}
end
```

### 3. Priority queues

```elixir
# Premium users get priority
%{audio_id: audio_id}
|> TranscribeWorker.new(priority: 0)  # 0 = highest
|> Oban.insert()
```

## Sécurité et limites

### 1. Rate limiting
```elixir
defmodule RateLimiter do
  def check_rate_limit(user_id) do
    key = "audio_processing:#{user_id}"

    case Cachex.incr(:rate_limit_cache, key) do
      {:ok, 1} ->
        Cachex.expire(:rate_limit_cache, key, :timer.hours(1))
        :ok

      {:ok, count} when count <= 10 ->
        :ok

      {:ok, _count} ->
        {:error, :rate_limit_exceeded}
    end
  end
end
```

### 2. Timeout protection
```elixir
defmodule TranscriptionService do
  def transcribe_with_timeout(audio_path) do
    Task.async(fn -> call_whisper_api(audio_path) end)
    |> Task.await(:timer.minutes(5))
  rescue
    e in [Task.TimeoutError] ->
      Logger.error("Transcription timeout: #{inspect(e)}")
      {:error, :timeout}
  end
end
```

### 3. File cleanup
```elixir
defmodule TranscribeWorker do
  def perform(%{args: args}) do
    temp_file = download_audio(args)

    try do
      transcribe_audio(temp_file)
    after
      File.rm(temp_file)  # Cleanup
    end
  end
end
```

## Monitoring dashboard

Utiliser LiveView pour dashboard en temps réel:

```elixir
defmodule RodaWeb.AudioProcessingLive do
  use RodaWeb, :live_view

  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Roda.PubSub, "audio_processing")
    end

    {:ok, assign(socket, jobs: load_active_jobs())}
  end

  def handle_info({:job_update, job}, socket) do
    {:noreply, update(socket, :jobs, &update_job(&1, job))}
  end
end
```

## Coûts et optimisations

### 1. Batching embeddings
```elixir
# Au lieu d'un embedding par chunk
defmodule EmbeddingWorker do
  def perform(%{args: %{"conversation_id" => id}}) do
    chunks = load_chunks(id)

    # Batch API call (max 100 chunks)
    chunks
    |> Enum.chunk_every(100)
    |> Enum.each(&generate_embeddings_batch/1)
  end
end
```

### 2. Caching
```elixir
# Cache embeddings pour textes identiques
defmodule EmbeddingService do
  def get_embedding(text) do
    cache_key = :crypto.hash(:sha256, text) |> Base.encode16()

    case Cachex.get(:embedding_cache, cache_key) do
      {:ok, nil} ->
        embedding = call_api(text)
        Cachex.put(:embedding_cache, cache_key, embedding)
        embedding

      {:ok, embedding} ->
        embedding
    end
  end
end
```

## Conclusion

Cette architecture offre:
- **Résilience**: Retry granulaire, circuit breakers
- **Observabilité**: Telemetry, logs, Oban UI
- **Scalabilité**: Queues indépendantes, fan-out possible
- **Maintenabilité**: Séparation claire, tests faciles
- **Performance**: Batching, caching, timeouts
- **Production-ready**: Error handling, monitoring, cleanup
