# Embedding Storage System - Technical Documentation

## Overview

Multi-tenant embedding storage system supporting variable-dimension embeddings across different enterprises. Each enterprise can use different embedding models (384, 1024, 1536 dimensions) with optimized vector similarity search via PostgreSQL + pgvector.

## Architecture

```mermaid
graph TB
    subgraph Application
        ETL[ETL Pipeline<br/>contextual_chunk_pipeline.ex]
        API[Query API<br/>conversations.ex]
    end

    subgraph PostgreSQL
        Chunks[(chunks table)]
        Emb1024[(embeddings_1024<br/>HNSW index)]
        Emb1536[(embeddings_1536<br/>HNSW index)]
    end

    subgraph Memgraph
        Graph[(Knowledge Graph<br/>Entities + Relations)]
    end

    ETL -->|chunk text| Chunks
    ETL -->|embed with model| Emb1024
    ETL -->|embed with model| Emb1536
    ETL -->|extract entities| Graph

    API -->|vector search| Emb1024
    API -->|vector search| Emb1536
    API -->|graph traversal| Graph

    Chunks -->|1:1 relation| Emb1024
    Chunks -->|1:1 relation| Emb1536
```

## Storage Strategy

```mermaid
sequenceDiagram
    participant Pipeline
    participant Chunks
    participant Embeddings1024
    participant Embeddings1536
    participant Memgraph

    Pipeline->>Pipeline: Generate embedding (model-specific)
    Pipeline->>Pipeline: Validate dimensions

    alt 1024 dimensions
        Pipeline->>Chunks: INSERT chunk text
        Pipeline->>Embeddings1024: INSERT embedding + metadata
        Note over Embeddings1024: HNSW index for<br/>cosine similarity
    else 1536 dimensions
        Pipeline->>Chunks: INSERT chunk text
        Pipeline->>Embeddings1536: INSERT embedding + metadata
        Note over Embeddings1536: HNSW index for<br/>cosine similarity
    end

    Pipeline->>Memgraph: Extract entities (no embeddings)
    Note over Memgraph: Graph RAG without<br/>entity embeddings
```

## Why Separate Tables per Dimension?

### The Problem

Multi-tenant SaaS where each enterprise configures their own embedding model:
- **Enterprise A**: Uses `text-embedding-ada-002` (1536 dims)
- **Enterprise B**: Uses `all-MiniLM-L6-v2` (384 dims)
- **Enterprise C**: Uses custom model (1024 dims)

**Initial attempt**: Store all embeddings in one table with variable dimensions.

### ❌ Approach 1: Generic `vector` Type

```sql
-- Tried this first
CREATE TABLE embeddings (
    id UUID PRIMARY KEY,
    embedding vector,  -- Generic, no fixed dimension
    dims INTEGER
);

-- Failed: Cannot create HNSW index
CREATE INDEX ON embeddings USING hnsw (embedding vector_cosine_ops);
-- ERROR: column "embedding" does not have dimensions
```

**Why it failed**: pgvector requires fixed dimensions for index creation. HNSW (Hierarchical Navigable Small World) needs to know the vector space dimensionality at index creation time.

### ❌ Approach 2: Table Partitioning by Dimension

```sql
-- Tried partitioning
CREATE TABLE embeddings (
    id UUID,
    chunk_id UUID,
    embedding vector,
    dims INTEGER,
    PRIMARY KEY (id, dims)  -- Must include partition key
) PARTITION BY LIST (dims);

-- Create partitions with fixed dimensions
CREATE TABLE embeddings_1024 PARTITION OF embeddings
FOR VALUES IN (1024)
ALTER TABLE embeddings_1024 ALTER COLUMN embedding TYPE vector(1024);

-- Failed: Cannot alter inherited column
-- ERROR: cannot alter inherited column "embedding"
```

**Why it failed**: PostgreSQL doesn't allow type changes on partition columns. Also, PRIMARY KEY must include `dims` partition key, breaking Ecto conventions.

### ❌ Approach 3: CHECK Constraints

```sql
-- Tried CHECK constraint
CREATE TABLE embeddings_1024 (
    id UUID PRIMARY KEY,
    embedding vector,
    dims INTEGER CHECK (dims = 1024 AND vector_dims(embedding) = 1024)
);

-- Still fails on index creation
CREATE INDEX ON embeddings_1024 USING hnsw (embedding vector_cosine_ops);
-- ERROR: column "embedding" does not have dimensions
```

**Why it failed**: CHECK constraints are runtime validations. Index creation happens at DDL time and needs compile-time dimension info.

### ✅ Final Solution: Separate Tables

```elixir
# Migration: priv/repo/migrations/20251008145150_add_embedding_schema.exs
defmodule Roda.Repo.Migrations.AddEmbeddingSchema do
  use Ecto.Migration

  def up do
    execute "CREATE EXTENSION IF NOT EXISTS vector"

    # Table 1: 1024 dimensions
    create table(:embeddings_1024, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :chunk_id, references(:chunks, type: :uuid, on_delete: :delete_all), null: false
      add :model, :string, null: false
      add :dims, :integer, null: false
      add :embedding, :vector, size: 1024  # ← Fixed dimension
      timestamps(type: :utc_datetime)
    end

    create index("embeddings_1024", ["embedding vector_cosine_ops"], using: :hnsw)
    create index(:embeddings_1024, [:chunk_id])

    # Table 2: 1536 dimensions
    create table(:embeddings_1536, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :chunk_id, references(:chunks, type: :uuid, on_delete: :delete_all), null: false
      add :model, :string, null: false
      add :dims, :integer, null: false
      add :embedding, :vector, size: 1536  # ← Fixed dimension
      timestamps(type: :utc_datetime)
    end

    create index("embeddings_1536", ["embedding vector_cosine_ops"], using: :hnsw)
    create index(:embeddings_1536, [:chunk_id])
  end

  def down do
    drop table(:embeddings_1536)
    drop table(:embeddings_1024)
  end
end
```

**Benefits:**
- ✅ Each table has fixed `vector(N)` type
- ✅ HNSW indexes work perfectly
- ✅ Standard Ecto schemas (simple PRIMARY KEY)
- ✅ Type safety at database level
- ✅ Optimal query performance per dimension

## Critical pgvector Limitations Discovered

### 1. Maximum 2000 Dimensions for Indexes

```elixir
# ❌ This fails
create table(:embeddings_3072, primary_key: false) do
  add :embedding, :vector, size: 3072
end

create index("embeddings_3072", ["embedding vector_cosine_ops"], using: :hnsw)
# ERROR: column cannot have more than 2000 dimensions for hnsw index
```

**Impact**: Cannot use `text-embedding-3-large` (3072 dims) with pgvector indexes.

**Solution**: Use `text-embedding-3-small` (1536 dims) instead.

### 2. IVFFlat Has Same Limit

```elixir
# Tried IVFFlat as alternative
create index("embeddings_3072", ["embedding vector_cosine_ops"], using: :ivfflat)
# ERROR: column cannot have more than 2000 dimensions for ivfflat index
```

**Conclusion**: 2000 dimensions is a hard pgvector limit, not HNSW-specific.

### 3. Partitioning Incompatible with Variable Dimensions

As shown above, PostgreSQL table partitioning cannot handle variable `vector(N)` types across partitions.

### 4. Generic `vector` Type Breaks Indexes

Without fixed dimensions, vector indexes cannot be created. This is fundamental to HNSW/IVFFlat algorithms.

## Why PostgreSQL + pgvector vs Dedicated Vector DB?

### Advantages of pgvector

1. **Single Database**: No need for Qdrant/Pinecone/Weaviate
2. **ACID Transactions**: Embedding + metadata in same transaction
3. **Foreign Keys**: Referential integrity with `chunks` table
4. **Mature Ecosystem**: PostgreSQL's 30+ years of production stability
5. **Cost**: No additional infrastructure or SaaS pricing

### Disadvantages of pgvector

1. **Performance**: Slower than specialized vector DBs (Qdrant ~5-10ms, pgvector ~30-100ms)
2. **Scale Limitations**: Not optimized for billions of vectors
3. **2000 Dimension Limit**: Cannot use latest large embedding models
4. **Index Build Time**: HNSW index creation is slow on large datasets

### When to Use pgvector

✅ **Good fit:**
- < 10M vectors
- ≤ 1536 dimensions (ada-002, text-embedding-3-small)
- Need transactional consistency
- Already using PostgreSQL
- Budget-conscious

❌ **Not recommended:**
- > 50M vectors
- Requires < 10ms p95 latency
- Need > 2000 dimensions
- Scale-out horizontal sharding needed

## Graph RAG without Entity Embeddings

### The Memgraph Limitation

Memgraph's vector search feature is **very new** (< 6 months old):

```cypher
-- Memgraph vector search (NEW feature)
CREATE VECTOR INDEX entity_vector
ON :Entity(embedding)
WITH CONFIG {
    'dimension': 1536,
    'capacity': 100000,
    'metric': 'cos'
};

CALL vector_search.search("entity_vector", 5, $embedding)
YIELD node, similarity
RETURN node;
```

**Concerns:**
1. **Maturity**: Feature is brand new, limited production testing
2. **Post-filtering Issues**: Filtering by `user_id` after vector search is inefficient
3. **Performance**: Unknown behavior at scale (100K+ entities)
4. **Documentation**: Limited examples and best practices

### Our Decision: Chunks-Only RAG

Instead of embedding entities, we embed **chunks** (text segments) in PostgreSQL:

```
Query: "What did Marie say about the project?"
         ↓
    1. Vector search in embeddings_1536
         ↓ (returns top-k chunks)
    2. Extract entities from retrieved chunks
         ↓
    3. Graph traversal in Memgraph
       MATCH (entity:Entity {name: "Marie"})-[*1..2]-(related)
         ↓
    4. Contextualize with LLM
```

**Benefits:**
- ✅ Mature pgvector for vector search
- ✅ Stable Memgraph for graph traversal
- ✅ Avoid immature vector search in Memgraph
- ✅ Chunks are the source of truth (have full text context)

**Trade-offs:**
- ❌ Cannot do "find entities similar to X" directly
- ❌ Two-step process (chunks → entities)
- ⚠️ Potential missed entities if chunks not retrieved

### Memgraph's Role

Memgraph handles **graph relationships only**:

```cypher
-- Store entities extracted from chunks (NO embeddings)
CREATE (e:Entity {
    id: "entity-123",
    name: "Marie Dupont",
    type: "PERSON",
    normalized_name: "marie_dupont",
    name_hash: "abc123",
    description: "Project Manager",
    user_id: "user-789",
    project_id: "proj-001",
    mentions: 3,
    // ❌ NO embedding field
    created: timestamp()
})

-- Store relations
CREATE (e1:Entity {name: "Marie"})-[:WORKS_ON]->(e2:Entity {name: "Project Alpha"})
```

**Why this works:**
1. **Graph traversal is mature**: Memgraph's core strength
2. **Relationship queries are fast**: `-[*1..2]-` with depth limit
3. **Post-filtering works**: Filter by `user_id` on graph nodes
4. **Entity deduplication**: Hash-based pre-filtering + metadata boost

## Vector Search Flow

```mermaid
sequenceDiagram
    participant User
    participant API
    participant PG as PostgreSQL
    participant MG as Memgraph
    participant LLM

    User->>API: Query: "Marie's projects"

    API->>API: Generate query embedding (1536 dims)
    API->>PG: Vector search in embeddings_1536
    Note over PG: HNSW index<br/>cosine similarity

    PG-->>API: Top 20 chunks (with text)

    API->>MG: Extract entities from chunks
    Note over MG: MATCH (e:Entity)<br/>WHERE e.name IN [...]

    MG-->>API: Entity nodes + relations

    API->>MG: Graph traversal (depth=2)
    Note over MG: MATCH (e)-[*1..2]-(related)<br/>WHERE e.user_id = ...

    MG-->>API: Related entities + paths

    API->>LLM: Contextualize (chunks + graph)
    LLM-->>API: Final answer

    API-->>User: Response with context
```

## Production Configuration

### PostgreSQL Settings

```elixir
# config/prod.exs
config :roda, Roda.Repo,
  adapter: Ecto.Adapters.Postgres,
  types: Roda.PostgrexTypes,  # ← pgvector types
  pool_size: 20,
  queue_target: 5000,
  queue_interval: 10000

# lib/roda/postgres_types.ex
Postgrex.Types.define(
  Roda.PostgrexTypes,
  Pgvector.extensions() ++ Ecto.Adapters.Postgres.extensions(),
  []
)
```

### HNSW Index Parameters

```sql
-- Optimized for recall vs speed trade-off
CREATE INDEX ON embeddings_1536
USING hnsw (embedding vector_cosine_ops)
WITH (m = 16, ef_construction = 64);

-- m: Number of connections (higher = better recall, slower build)
-- ef_construction: Search depth during build (higher = better quality)
```

**Default values** (what we use):
- `m = 16`: Good balance for most use cases
- `ef_construction = 64`: Standard quality

**Tuning guide**:
- Increase `m` if recall < 95%
- Increase `ef_construction` if index quality is poor
- Decrease both if index build time is too long

## Migration from Other Embedding Models

If you need to change embedding models:

```bash
# Example: Migrating from ada-002 (1536) to custom model (1024)

# 1. Create new table (already exists)
mix ecto.migrate

# 2. Re-generate embeddings for all chunks
mix memgraph.regenerate_embeddings \
  --model="custom-model-1024" \
  --target-table="embeddings_1024" \
  --batch-size=100

# 3. Update application config
# config/prod.exs
config :roda, :embedding_model, "custom-model-1024"
config :roda, :embedding_dims, 1024
config :roda, :embedding_table, "embeddings_1024"

# 4. Deploy with canary strategy
./deploy/canary.sh

# 5. After validation, drop old table
mix ecto.rollback --step=1  # If migration needed
```

## Monitoring

### Key Metrics

```elixir
# Vector search latency
Metrics.track(:vector_search_duration, duration_ms, table: "embeddings_1536")

# Alert if p95 > 200ms
histogram_quantile(0.95, vector_search_duration_ms{table="embeddings_1536"}) > 200
```

### Health Checks

```elixir
defmodule Roda.HealthCheck do
  def vector_search_health do
    # Test query
    start = System.monotonic_time(:millisecond)

    Repo.query!("""
      SELECT id FROM embeddings_1536
      ORDER BY embedding <=> $1
      LIMIT 5
    """, [test_embedding()])

    duration = System.monotonic_time(:millisecond) - start

    cond do
      duration > 500 -> {:error, "Vector search too slow: #{duration}ms"}
      duration > 200 -> {:warning, "Vector search degraded: #{duration}ms"}
      true -> {:ok, "Vector search healthy: #{duration}ms"}
    end
  end
end
```

## Limitations and Future Work

### Current Limitations

1. **No 3072-dim support**: pgvector 2000-dim limit
2. **No entity embeddings**: Memgraph vector search too new
3. **Two-step retrieval**: Chunks → entities (not direct entity search)
4. **Table proliferation**: Need new table for each dimension

### Future Improvements

1. **Consider Qdrant/Pinecone** if:
   - Need < 10ms p95 latency
   - Scale > 10M vectors
   - Need > 2000 dimensions

2. **Re-evaluate Memgraph vector search** in 6-12 months:
   - Monitor feature maturity
   - Test post-filtering performance
   - Benchmark at scale

3. **Hybrid approach**:
   - Keep chunks in pgvector (text context)
   - Move entity embeddings to Qdrant (fast entity search)
   - Keep Memgraph for graph traversal

## Conclusion

Our embedding storage strategy balances **pragmatism** and **production-readiness**:

✅ **What works:**
- Separate tables per dimension (simple, type-safe)
- pgvector for chunk embeddings (mature, transactional)
- Memgraph for graph-only (proven core feature)
- Chunks-first RAG (reliable retrieval)

⚠️ **What to watch:**
- pgvector performance at scale (monitor p95 latency)
- Memgraph vector search maturity (re-evaluate in 6 months)
- Table management (consider abstraction if > 5 dimensions)

🔮 **Future evolution:**
- Migrate to dedicated vector DB if scale demands it
- Add entity embeddings when Memgraph vector search matures
- Consider hybrid storage for different use cases
