# defmodule Roda.Workers.EntityExtractionWorker do
#   @moduledoc """
#   Extracts entities from conversation chunks and stores them in Memgraph with 4-level deduplication.
#
#   ## 4-Level Deduplication Strategy
#
#   1. **Level 1**: Hash-based pre-filter (~1ms, 0% false positives)
#      - Exact string match using normalized hash
#
#   2. **Level 2**: Vector search semantic similarity (~30-100ms, ~5% false positives)
#      - Finds semantically similar entities using embeddings
#      - Example: "IBM" ≈ "International Business Machines"
#
#   3. **Level 3**: Metadata boost (+10% precision)
#      - Uses context from source chunk to improve matching
#
#   4. **Level 4**: LLM-assisted decision (gray zone 0.85-0.92)
#      - Uses LLM to make final decision on borderline cases
#
#   ## Job Arguments
#
#   - `organization_id` - Organization UUID
#   - `conversation_id` - Conversation UUID
#   - `chunk_id` - Chunk UUID to extract entities from
#   - `chunk_text` - Text content of the chunk
#   """
#   use Oban.Worker,
#     queue: :entity_extraction,
#     max_attempts: 3
#
#   alias Roda.{Repo, Organization, LLM}
#   alias Roda.Organization.Organization
#   alias Roda.Conversations.Chunk
#   alias Roda.LLM.Provider
#   require Logger
#
#   defp entity_extraction_prompt(input_text) do
#     """
#     <role>
#     You are a Knowledge Graph Specialist responsible for extracting entities from input text.
#     </role>
#
#     <instructions>
#     - Identify clearly defined entities in the text
#     - Extract for each entity:
#       * `entity_name`: Title case. Use CONSISTENT naming (e.g., always "IBM" not "IBM Corporation" in one place and "IBM" in another)
#       * `entity_type`: One of [PERSON, ORGANIZATION, LOCATION, EVENT, CONCEPT, TECHNOLOGY, PRODUCT, OTHER]
#       * `entity_description`: Concise description based ONLY on the input text
#
#     - **Output Format:** Each entity on ONE line, 4 fields separated by pipe `|`:
#       ```
#       entity|entity_name|entity_type|entity_description
#       ```
#     </instructions>
#
#     <critical_rules>
#     🚨 FOLLOW THESE RULES EXACTLY - DO NOT DEVIATE:
#
#     1. Extract ONLY the entity name AS WRITTEN in the text
#        - Text says "Macron" → Extract "Macron" (NOT "Emmanuel Macron")
#        - Text says "IBM" → Extract "IBM" (NOT "International Business Machines")
#
#     2. Do NOT add information from your knowledge
#        - Do NOT expand names, add first names, last names, or titles not in the text
#        - Do NOT use your world knowledge to "complete" names
#
#     3. Entity types MUST be one of:
#        [PERSON, ORGANIZATION, LOCATION, EVENT, CONCEPT, TECHNOLOGY, PRODUCT, OTHER]
#
#     4. Output format (one entity per line, pipe-separated):
#        entity|Name|Type|Description
#
#     5. Output PLAIN TEXT only (no markdown, no backticks, no code blocks).
#
#     6. Output language MUST match the input text language:
#      - French text → French descriptions
#      - English text → English descriptions
#      - Keep entity names in their original language (proper nouns)
#     </critical_rules>
#
#     <examples>
#     Example 1:
#     Input: "Sarah presented the new AI algorithm at the conference. The machine learning approach reduces errors by 40%."
#     Output:
#     entity|Sarah|PERSON|Sarah is a person who presented an AI algorithm at a conference
#     entity|AI algorithm|TECHNOLOGY|AI algorithm is a new technology presented by Sarah
#     entity|Machine learning approach|CONCEPT|Machine learning approach is a method that reduces errors by 40%
#     entity|Conference|EVENT|Conference is an event where Sarah presented the AI algorithm
#
#     Example 2:
#     Input: "Macron n'a pas évoqué la dissolution lors de son rendez-vous mardi avec Yaël Braun-Pivet. «Ce qui est sûr c'est que ça ne résoudra rien», est convaincue la présidente de l'Assemblée nationale. «Il ne faut pas déstabiliser nos institutions, soyons lucides, soyons responsables, gardons nos nerfs.»"
#
#     Output:
#     entity|Macron|PERSON|Macron est une personnalité politique qui a rencontré Yaël Braun-Pivet
#     entity|Yaël Braun-Pivet|PERSON|Yaël Braun-Pivet est la présidente de l'Assemblée nationale qui pense que la dissolution ne résoudra rien
#     entity|Assemblée nationale|ORGANIZATION|Assemblée nationale est l'institution législative dont Yaël Braun-Pivet est la présidente
#     entity|Dissolution|CONCEPT|Dissolution est une mesure politique que Macron n'a pas évoquée et que Yaël Braun-Pivet pense inefficace
#     entity|Stabilité institutionnelle|CONCEPT|Stabilité institutionnelle est une préoccupation exprimée par Yaël Braun-Pivet qui met en garde contre la déstabilisation des institutions
#
#     </examples>
#
#     <text>
#     #{input_text}
#     </text>
#     """
#   end
#
#   @impl Oban.Worker
#   def perform(%Oban.Job{
#         args: %{
#           "organization_id" => org_id,
#           # "conversation_id" => conv_id,
#           "chunk_id" => chunk_id
#         }
#       }) do
#     Logger.info("Extracting entities from chunk #{chunk_id}")
#
#     with {:ok, chunk} <- get_chunk(chunk_id),
#          {:ok, organization} <- get_organization(org_id),
#          {:ok, provider} <- get_provider(organization),
#          {:ok, entities} <- extract_entities(provider, chunk.text) do
#       # {:ok, _} <-
#       #   store_entities_with_deduplication(
#       #     organization,
#       #     entities,
#       #     chunk_id,
#       #     chunk_text,
#       #     provider
#       #   ) do
#       Logger.info("Successfully extracted #{length(entities)} entities from chunk #{chunk_id}")
#
#       entities
#       |> IO.inspect(label: "OUI")
#
#       :ok
#     else
#       {:error, reason} = error ->
#         Logger.error("Failed to extract entities: #{inspect(reason)}")
#         error
#     end
#   end
#
#   defp get_chunk(chunk_id) do
#     case Repo.get(Chunk, chunk_id) do
#       nil -> {:error, :chunk_not_found}
#       chunk -> {:ok, chunk}
#     end
#   end
#
#   defp get_organization(org_id) do
#     case Repo.get(Organization, org_id) do
#       nil -> {:error, :organization_not_found}
#       org -> {:ok, org}
#     end
#   end
#
#   defp get_provider(%Organization{} = organization) do
#     case Roda.Providers.get_provider_by_organization_id(organization) do
#       nil -> {:error, :provider_not_found}
#       provider -> {:ok, provider}
#     end
#   end
#
#   defp extract_entities(%Provider{} = provider, text) do
#     prompt = entity_extraction_prompt(text)
#
#     case LLM.chat_completion(provider, prompt) do
#       nil ->
#         {:error, :extraction_failed}
#
#       response ->
#         response
#         |> IO.inspect(label: " RESPONSE")
#
#         entities = parse_entities(response)
#         {:ok, entities}
#     end
#   end
#
#   defp parse_entities(response) do
#     response
#     |> String.replace("```", "")
#     |> String.split("\n", trim: true)
#     |> Enum.filter(&String.starts_with?(&1, "entity|"))
#     |> Enum.map(&parse_entity_line/1)
#     |> Enum.filter(&(&1 != nil))
#     |> IO.inspect(label: " after parse")
#   end
#
#   defp parse_entity_line(line) do
#     case String.split(line, "|", trim: true) do
#       ["entity", name, type, description] ->
#         %{
#           name: String.trim(name),
#           type: String.trim(type),
#           description: String.trim(description)
#         }
#
#       _ ->
#         nil
#     end
#   end
#
#   # defp store_entities_with_deduplication(
#   #        organization,
#   #        conv_id,
#   #        chunk_id,
#   #        chunk_text,
#   #        entities,
#   #        llm_provider
#   #      ) do
#   #   Enum.each(entities, fn entity ->
#   #     # Level 1: Hash-based pre-filter
#   #     entity_hash = compute_entity_hash(entity.name, entity.type)
#   #
#   #     case find_by_hash(organization.id, entity_hash) do
#   #       {:ok, existing_entity_id} ->
#   #         Logger.debug("Level 1 match (hash): #{entity.name} -> #{existing_entity_id}")
#   #         link_entity_to_chunk(existing_entity_id, chunk_id)
#   #
#   #       {:not_found} ->
#   #         # Level 2: Vector search
#   #         case find_by_vector_search(organization, entity) do
#   #           {:ok, candidates} when length(candidates) > 0 ->
#   #             # Level 3: Metadata boost
#   #             scored_candidates = apply_metadata_boost(candidates, entity, chunk_text)
#   #
#   #             # Level 4: LLM-assisted decision for gray zone
#   #             case find_best_match(scored_candidates, entity, chunk_text, llm_provider) do
#   #               {:merge, existing_entity_id} ->
#   #                 Logger.debug("Level 2-4 match: #{entity.name} -> #{existing_entity_id}")
#   #                 merge_entity(existing_entity_id, entity)
#   #                 link_entity_to_chunk(existing_entity_id, chunk_id)
#   #
#   #               {:create} ->
#   #                 Logger.debug("Creating new entity: #{entity.name}")
#   #                 create_new_entity(organization.id, conv_id, chunk_id, entity, entity_hash)
#   #             end
#   #
#   #           {:ok, []} ->
#   #             # No similar entities found, create new
#   #             Logger.debug("No matches found, creating new entity: #{entity.name}")
#   #             create_new_entity(organization.id, conv_id, chunk_id, entity, entity_hash)
#   #
#   #           {:error, reason} ->
#   #             Logger.error("Vector search failed: #{inspect(reason)}")
#   #             # Fallback: create new entity
#   #             create_new_entity(organization.id, conv_id, chunk_id, entity, entity_hash)
#   #         end
#   #     end
#   #   end)
#   #
#   #   {:ok, :done}
#   # end
#
#   # Level 1: Hash-based deduplication (~1ms)
#   defp compute_entity_hash(name, type) do
#     normalized = "#{String.downcase(String.trim(name))}_#{String.downcase(type)}"
#     :crypto.hash(:sha256, normalized) |> Base.encode16(case: :lower)
#   end
#
#   defp find_by_hash(org_id, entity_hash) do
#     query = """
#     MATCH (e:Entity {organization_id: $org_id, entity_hash: $entity_hash})
#     RETURN e.id AS entity_id
#     LIMIT 1
#     """
#
#     case Bolt.Sips.query(Bolt.Sips.conn(), query, %{org_id: org_id, entity_hash: entity_hash}) do
#       {:ok, %Bolt.Sips.Response{results: [%{"entity_id" => id}]}} ->
#         {:ok, id}
#
#       _ ->
#         {:not_found}
#     end
#   end
#
#   # Level 2: Vector search (~30-100ms, ~5% false positives)
#   defp find_by_vector_search(organization, entity) do
#     # Search for similar entities using Memgraph vector search
#     # Include context from chunks where entity was mentioned
#     query = """
#     CALL vector_search.search('entity_embeddings', $embedding, 10)
#     YIELD node, similarity
#     WHERE node.organization_id = $org_id
#       AND node.type = $entity_type
#       AND similarity > 0.75
#     WITH node, similarity
#     OPTIONAL MATCH (node)-[:MENTIONED_IN]->(c:Chunk)
#     WITH node, similarity, collect(c.text)[0..2] AS context_samples
#     RETURN node.id AS entity_id,
#            node.name AS name,
#            node.type AS type,
#            node.description AS description,
#            context_samples,
#            similarity
#     ORDER BY similarity DESC
#     """
#
#     params = %{
#       org_id: organization.id,
#       embedding: entity.embedding,
#       entity_type: entity.type
#     }
#
#     case Bolt.Sips.query(Bolt.Sips.conn(), query, params) do
#       {:ok, %Bolt.Sips.Response{results: results}} ->
#         candidates =
#           Enum.map(results, fn result ->
#             %{
#               entity_id: result["entity_id"],
#               name: result["name"],
#               type: result["type"],
#               description: result["description"],
#               context_samples: result["context_samples"] || [],
#               similarity: result["similarity"]
#             }
#           end)
#
#         {:ok, candidates}
#
#       {:error, reason} ->
#         {:error, reason}
#     end
#   end
#
#   # Level 3: Metadata boost (+10% precision) with conflict detection
#   defp apply_metadata_boost(candidates, entity, chunk_text) do
#     Enum.map(candidates, fn candidate ->
#       # Boost score if entity appears in similar context
#       context_boost =
#         if String.contains?(chunk_text, candidate.name) do
#           0.05
#         else
#           0.0
#         end
#
#       # Boost if descriptions are similar
#       description_similarity = String.jaro_distance(entity.description, candidate.description)
#
#       description_boost =
#         if description_similarity > 0.7 do
#           0.05
#         else
#           0.0
#         end
#
#       # PENALTY: Detect conflicting contexts for partial names
#       # If new entity is a partial name of candidate (or vice versa)
#       # AND descriptions are very different, this suggests different entities
#       name_penalty =
#         if is_partial_name_match?(entity.name, candidate.name) and description_similarity < 0.3 do
#           # Strong penalty for likely different entities with similar names
#           -0.15
#         else
#           0.0
#         end
#
#       boosted_similarity = candidate.similarity + context_boost + description_boost + name_penalty
#       Map.put(candidate, :boosted_similarity, boosted_similarity)
#     end)
#     |> Enum.sort_by(& &1.boosted_similarity, :desc)
#   end
#
#   defp is_partial_name_match?(name1, name2) do
#     n1_lower = String.downcase(name1)
#     n2_lower = String.downcase(name2)
#
#     # Check if one name is contained in the other (but not equal)
#     n1_lower != n2_lower and
#       (String.contains?(n1_lower, n2_lower) or String.contains?(n2_lower, n1_lower))
#   end
#
#   # Level 4: LLM-assisted decision (gray zone 0.85-0.92)
#   defp find_best_match(candidates, entity, chunk_text, llm_provider) do
#     [best | _rest] = candidates
#
#     cond do
#       # High confidence match
#       best.boosted_similarity >= 0.92 ->
#         {:merge, best.entity_id}
#
#       # Low confidence, create new
#       best.boosted_similarity < 0.85 ->
#         {:create}
#
#       # Gray zone: ask LLM
#       true ->
#         case ask_llm_for_dedup_decision(llm_provider, entity, best, chunk_text) do
#           :same -> {:merge, best.entity_id}
#           :different -> {:create}
#         end
#     end
#   end
#
#   defp ask_llm_for_dedup_decision(provider, entity1, entity2, context) do
#     # Build context from historical mentions
#     entity2_context =
#       entity2.context_samples
#       |> Enum.take(2)
#       |> Enum.join(" ... ")
#       |> String.slice(0..500)
#
#     entity2_context_text =
#       if String.length(entity2_context) > 0 do
#         entity2_context
#       else
#         "No historical context available"
#       end
#
#     prompt =
#       @dedup_prompt
#       |> String.replace("{entity1_name}", entity1.name)
#       |> String.replace("{entity1_type}", entity1.type)
#       |> String.replace("{entity1_description}", entity1.description)
#       |> String.replace("{entity1_context}", context)
#       |> String.replace("{entity2_name}", entity2.name)
#       |> String.replace("{entity2_type}", entity2.type)
#       |> String.replace("{entity2_description}", entity2.description)
#       |> String.replace("{entity2_context}", entity2_context_text)
#
#     case LLM.chat_completion(provider, prompt) do
#       nil ->
#         :different
#
#       response ->
#         if String.contains?(String.upcase(response), "YES") do
#           :same
#         else
#           :different
#         end
#     end
#   end
#
#   defp create_new_entity(org_id, conv_id, chunk_id, entity, entity_hash) do
#     entity_id = Uniq.UUID.uuid7()
#
#     query = """
#     CREATE (e:Entity {
#       id: $id,
#       organization_id: $org_id,
#       conversation_id: $conv_id,
#       name: $name,
#       type: $type,
#       description: $description,
#       entity_hash: $entity_hash,
#       embedding: $embedding,
#       created_at: datetime(),
#       updated_at: datetime()
#     })
#     WITH e
#     MATCH (c:Chunk {id: $chunk_id})
#     CREATE (e)-[:MENTIONED_IN]->(c)
#     RETURN e.id
#     """
#
#     params = %{
#       id: entity_id,
#       org_id: org_id,
#       conv_id: conv_id,
#       name: entity.name,
#       type: entity.type,
#       description: entity.description,
#       entity_hash: entity_hash,
#       embedding: entity.embedding,
#       chunk_id: chunk_id
#     }
#
#     case Bolt.Sips.query(Bolt.Sips.conn(), query, params) do
#       {:ok, _} -> {:ok, entity_id}
#       {:error, reason} -> {:error, reason}
#     end
#   end
#
#   defp merge_entity(existing_entity_id, new_entity) do
#     # Update entity with merged information (append description, update timestamp)
#     query = """
#     MATCH (e:Entity {id: $entity_id})
#     SET e.description = e.description + ' | ' + $new_description,
#         e.updated_at = datetime()
#     RETURN e.id
#     """
#
#     params = %{
#       entity_id: existing_entity_id,
#       new_description: new_entity.description
#     }
#
#     Bolt.Sips.query(Bolt.Sips.conn(), query, params)
#   end
#
#   defp link_entity_to_chunk(entity_id, chunk_id) do
#     query = """
#     MATCH (e:Entity {id: $entity_id})
#     MATCH (c:Chunk {id: $chunk_id})
#     MERGE (e)-[:MENTIONED_IN]->(c)
#     """
#
#     params = %{entity_id: entity_id, chunk_id: chunk_id}
#     Bolt.Sips.query(Bolt.Sips.conn(), query, params)
#   end
# end
