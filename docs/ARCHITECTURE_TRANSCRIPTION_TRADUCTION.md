# Documentation Système de Capture Vocale, Transcription et Traduction

## Architecture Générale

### Stack Technique Actuelle
- **Frontend**: React + TypeScript (MediaRecorder API)
- **Backend**: Python + FastAPI
- **Stockage**: S3/MinIO (compatible S3)
- **Base de données**: PostgreSQL (via Directus)
- **Queue de jobs**: Redis + Dramatiq
- **Services de transcription**: RunPod Whisper, AssemblyAI, LiteLLM/Whisper, Custom Dembrane

---

## 1. CAPTURE DE LA VOIX (Frontend)

### Composant: `useChunkedAudioRecorder` Hook
**Fichier**: `frontend/src/components/participant/hooks/useChunkedAudioRecorder.ts`

#### Fonctionnement
1. Demande la permission micro via `navigator.mediaDevices.getUserMedia()`
2. Crée un `MediaRecorder` avec le stream audio
3. Configure l'enregistrement par chunks temporels (30 secondes par défaut)
4. Chaque chunk est automatiquement envoyé via callback `onChunk`

#### Configuration
```javascript
{
  timeslice: 30000,           // 30 secondes par chunk
  mimeType: "audio/webm",     // Format préféré (fallback: audio/wav, video/mp4)
  deviceId: string,           // ID du micro sélectionné (optionnel)
}
```

#### Formats supportés
- `audio/webm` (prioritaire)
- `audio/wav`
- `video/mp4`

Le système choisit automatiquement le premier format supporté par le navigateur.

#### Cycle de vie
1. **Start**: Création du MediaRecorder et début d'enregistrement
2. **Chunk Ready**: Toutes les 30s, un événement `ondataavailable` est déclenché
3. **Callback**: Le Blob audio est envoyé via `onChunk(blob)`
4. **Restart**: Un nouveau MediaRecorder démarre automatiquement
5. **Stop**: Arrêt complet et libération des ressources

---

## 2. UPLOAD VERS MINIO/S3

### Endpoint: `/participant/conversations/{conversation_id}/upload-chunk`
**Fichier**: `server/dembrane/api/participant.py`

#### Request
- **Méthode**: POST
- **Content-Type**: `multipart/form-data`
- **Paramètres**:
  - `chunk`: File (audio blob)
  - `timestamp`: DateTime (ISO format)
  - `source`: String (ex: "PORTAL_AUDIO")
  - `run_finish_hook`: Boolean

#### Process Backend
1. **Réception**: FastAPI reçoit l'`UploadFile`
2. **Génération UUID**: Création d'un ID unique pour le chunk
3. **Nom du fichier**: `conversation/{conversation_id}/chunks/{chunk_id}-{filename}`
4. **Upload S3**: Via boto3, sauvegarde en mode **privé** (pas d'accès public)
5. **Configuration S3**:
   - Bucket: Défini par `STORAGE_S3_BUCKET`
   - Endpoint: MinIO ou S3 (défini par `STORAGE_S3_ENDPOINT`)
   - ACL: `private` (nécessite signed URLs pour accès)

#### Code Python clé
```python
# server/dembrane/s3.py
def save_to_s3_from_file_like(file_obj, file_name, public=False):
    s3_client.upload_fileobj(
        Fileobj=file_obj.file,
        Bucket=STORAGE_S3_BUCKET,
        Key=file_name,
        ExtraArgs={"ACL": "public-read" if public else "private"}
    )
    return f"{STORAGE_S3_ENDPOINT}/{STORAGE_S3_BUCKET}/{file_name}"
```

### Signed URLs
Pour accéder aux fichiers privés, le système génère des URLs signées temporaires:
```python
def get_signed_url(file_name, expires_in_seconds=3600):
    return s3_client.generate_presigned_url(
        'get_object',
        Params={'Bucket': STORAGE_S3_BUCKET, 'Key': file_name},
        ExpiresIn=expires_in_seconds
    )
```

---

## 3. SAUVEGARDE EN BASE DE DONNÉES

### 🔑 Point Important: DEUX Tables Séparées

Le système utilise **2 tables** avec une relation **1-to-Many**:

```
conversations (1)  ←──┐
                      │
                      │ 1-to-Many
                      │
                      └──→ conversation_chunks (N)
```

---

### Table 1: `conversations` (Métadonnées globales)

**1 ligne par conversation complète**

#### Champs principaux
```sql
CREATE TABLE conversations (
    id UUID PRIMARY KEY,                    -- ID unique de la conversation
    project_id UUID,                        -- Référence au projet
    participant_name VARCHAR(255),          -- Nom du participant
    participant_email VARCHAR(255),         -- Email du participant
    source VARCHAR(50),                     -- PORTAL_AUDIO, UPLOAD, etc.

    -- État de la conversation
    is_finished BOOLEAN DEFAULT FALSE,      -- Participant a arrêté l'enregistrement?
    is_all_chunks_transcribed BOOLEAN,      -- Tous les chunks sont transcrits?

    -- Résultats finaux (générés après tous les chunks)
    merged_audio_path VARCHAR(500),         -- Fichier audio complet (merge de tous chunks)
    merged_transcript TEXT,                 -- Transcription complète (concat de tous chunks)
    summary TEXT,                           -- Résumé généré par IA
    duration FLOAT,                         -- Durée totale en secondes

    created_at TIMESTAMP DEFAULT NOW(),
    updated_at TIMESTAMP DEFAULT NOW()
);
```

**Quand créée**: Au **début** de l'enregistrement (avant même le premier chunk)

**Quand mise à jour**:
- `is_finished = true` → Quand participant arrête l'enregistrement
- `is_all_chunks_transcribed = true` → Quand tous les chunks sont transcrits
- `merged_audio_path`, `merged_transcript`, `summary` → À la fin du traitement

---

### Table 2: `conversation_chunks` (Détails par segment de 30s)

**N lignes par conversation (1 chunk = 30 secondes d'audio)**

#### Champs principaux
```sql
CREATE TABLE conversation_chunks (
    id UUID PRIMARY KEY,                         -- ID unique du chunk
    conversation_id UUID NOT NULL,               -- FOREIGN KEY → conversations.id

    -- Fichier audio
    path VARCHAR(500) NOT NULL,                  -- URL S3/MinIO du fichier audio
    timestamp TIMESTAMP NOT NULL,                -- Moment d'enregistrement du chunk
    source VARCHAR(50) NOT NULL,                 -- PORTAL_AUDIO, UPLOAD, etc.

    -- Transcription (NULL au départ, rempli après traitement)
    transcript TEXT,                             -- Texte final (traduit si applicable)
    raw_transcript TEXT,                         -- Texte original (si traduit, sinon NULL)

    -- Détection de langue
    detected_language VARCHAR(10),               -- Code ISO: "fr", "en", "es", etc.
    detected_language_confidence FLOAT,          -- Score 0.0 à 1.0
    desired_language VARCHAR(10),                -- Langue du projet (pour traduction)

    -- Qualité et métadonnées
    hallucination_score FLOAT,                   -- Score de qualité 0-1
    hallucination_reason TEXT,                   -- Raison si mauvaise qualité
    diarization JSONB,                           -- Données de diarisation (segments, timestamps)

    -- Gestion des jobs de transcription
    runpod_job_status_link VARCHAR(500),         -- Lien status job RunPod
    runpod_request_count INT DEFAULT 0,          -- Nombre de tentatives

    -- Erreurs
    error TEXT,                                  -- Message d'erreur éventuel
    translation_error BOOLEAN DEFAULT FALSE,     -- Erreur lors de la traduction

    created_at TIMESTAMP DEFAULT NOW(),
    updated_at TIMESTAMP DEFAULT NOW(),

    FOREIGN KEY (conversation_id) REFERENCES conversations(id) ON DELETE CASCADE
);

-- Index pour optimiser les requêtes
CREATE INDEX idx_conversation_chunks_conversation_id ON conversation_chunks(conversation_id);
CREATE INDEX idx_conversation_chunks_timestamp ON conversation_chunks(timestamp);
```

**Quand créée**: **Toutes les 30 secondes** pendant l'enregistrement

**Quand mise à jour**: Après transcription (update `transcript`, `detected_language`, etc.)

---

### Relation Entre les Tables

```
┌─────────────────────────────────────────────────────┐
│             Table: conversations                    │
│                  (1 ligne)                          │
├─────────────────────────────────────────────────────┤
│ id: conv-abc123                                     │
│ project_id: proj-001                                │
│ participant_name: "Jean Dupont"                     │
│ is_finished: true                                   │
│ duration: 120.0                                     │
│ merged_transcript: "Bonjour je m'appelle..."        │
└─────────────────────────────────────────────────────┘
                      │
                      │ Foreign Key (conversation_id)
                      │
        ┌─────────────┼─────────────┬──────────────┐
        │             │             │              │
        ▼             ▼             ▼              ▼
┌──────────────┬──────────────┬──────────────┬──────────────┐
│   Chunk 1    │   Chunk 2    │   Chunk 3    │   Chunk 4    │
│  (N lignes)  │              │              │              │
├──────────────┼──────────────┼──────────────┼──────────────┤
│ id: chunk-1  │ id: chunk-2  │ id: chunk-3  │ id: chunk-4  │
│ conv_id: abc │ conv_id: abc │ conv_id: abc │ conv_id: abc │
│ path: .../1  │ path: .../2  │ path: .../3  │ path: .../4  │
│ time: 10:00  │ time: 10:00  │ time: 10:01  │ time: 10:01  │
│   :00        │   :30        │   :00        │   :30        │
│ transcript:  │ transcript:  │ transcript:  │ transcript:  │
│ "Bonjour..." │ "Jean et..." │ "question.." │ "compte..."  │
└──────────────┴──────────────┴──────────────┴──────────────┘
                    Table: conversation_chunks
```

---

### Exemple Concret: Conversation de 2 Minutes

#### Étape 1: Participant démarre l'enregistrement

**Table `conversations`** (1 INSERT)
```sql
INSERT INTO conversations (id, project_id, participant_name, is_finished)
VALUES ('conv-abc123', 'proj-001', 'Jean Dupont', false);
```

**Résultat:**
```
┌─────────────┬────────────┬──────────────────┬─────────────┬──────────┐
│ id          │ project_id │ participant_name │ is_finished │ duration │
├─────────────┼────────────┼──────────────────┼─────────────┼──────────┤
│ conv-abc123 │ proj-001   │ Jean Dupont      │ FALSE       │ NULL     │
└─────────────┴────────────┴──────────────────┴─────────────┴──────────┘
```

---

#### Étape 2: Toutes les 30 secondes (4 chunks pour 2 minutes)

**Table `conversation_chunks`** (4 INSERT)
```sql
-- Chunk 1 (0-30s)
INSERT INTO conversation_chunks (id, conversation_id, path, timestamp, source)
VALUES ('chunk-1', 'conv-abc123', 'https://minio/.../chunk-1.webm', '2025-10-03 10:00:00', 'PORTAL_AUDIO');

-- Chunk 2 (30-60s)
INSERT INTO conversation_chunks (id, conversation_id, path, timestamp, source)
VALUES ('chunk-2', 'conv-abc123', 'https://minio/.../chunk-2.webm', '2025-10-03 10:00:30', 'PORTAL_AUDIO');

-- Chunk 3 (60-90s)
INSERT INTO conversation_chunks (id, conversation_id, path, timestamp, source)
VALUES ('chunk-3', 'conv-abc123', 'https://minio/.../chunk-3.webm', '2025-10-03 10:01:00', 'PORTAL_AUDIO');

-- Chunk 4 (90-120s)
INSERT INTO conversation_chunks (id, conversation_id, path, timestamp, source)
VALUES ('chunk-4', 'conv-abc123', 'https://minio/.../chunk-4.webm', '2025-10-03 10:01:30', 'PORTAL_AUDIO');
```

**Résultat:**
```
┌──────────┬─────────────┬──────────────────────────────┬───────────────────┬──────────────┐
│ id       │ conv_id     │ path                         │ timestamp         │ transcript   │
├──────────┼─────────────┼──────────────────────────────┼───────────────────┼──────────────┤
│ chunk-1  │ conv-abc123 │ .../chunk-1.webm             │ 10:00:00          │ NULL         │
│ chunk-2  │ conv-abc123 │ .../chunk-2.webm             │ 10:00:30          │ NULL         │
│ chunk-3  │ conv-abc123 │ .../chunk-3.webm             │ 10:01:00          │ NULL         │
│ chunk-4  │ conv-abc123 │ .../chunk-4.webm             │ 10:01:30          │ NULL         │
└──────────┴─────────────┴──────────────────────────────┴───────────────────┴──────────────┘
```

**Note**: `transcript` est NULL car la transcription n'est pas encore faite.

---

#### Étape 3: Transcriptions arrivent (asynchrone, quelques secondes après)

**Table `conversation_chunks`** (4 UPDATE)
```sql
-- Update chunk 1 après transcription
UPDATE conversation_chunks
SET
    transcript = 'Bonjour, je m''appelle Jean.',
    detected_language = 'fr',
    desired_language = 'fr',
    detected_language_confidence = 0.98
WHERE id = 'chunk-1';

-- Update chunk 2
UPDATE conversation_chunks
SET transcript = 'J''ai une question sur mon compte.'
WHERE id = 'chunk-2';

-- Update chunk 3
UPDATE conversation_chunks
SET transcript = 'Pouvez-vous m''aider avec cela?'
WHERE id = 'chunk-3';

-- Update chunk 4
UPDATE conversation_chunks
SET transcript = 'Merci beaucoup pour votre aide.'
WHERE id = 'chunk-4';
```

**Résultat:**
```
┌──────────┬─────────────┬──────────────────────────────┬──────────────────────────────────┐
│ id       │ conv_id     │ timestamp         │ transcript                           │
├──────────┼─────────────┼───────────────────┼──────────────────────────────────────┤
│ chunk-1  │ conv-abc123 │ 10:00:00          │ "Bonjour, je m'appelle Jean."        │
│ chunk-2  │ conv-abc123 │ 10:00:30          │ "J'ai une question sur mon compte."  │
│ chunk-3  │ conv-abc123 │ 10:01:00          │ "Pouvez-vous m'aider avec cela?"     │
│ chunk-4  │ conv-abc123 │ 10:01:30          │ "Merci beaucoup pour votre aide."    │
└──────────┴─────────────┴───────────────────┴──────────────────────────────────────┘
```

---

#### Étape 4: Participant arrête l'enregistrement

**Table `conversations`** (1 UPDATE)
```sql
UPDATE conversations
SET is_finished = true
WHERE id = 'conv-abc123';
```

---

#### Étape 5: Tous les chunks sont transcrits → Finalisation

**Table `conversations`** (1 UPDATE - fusion des résultats)
```sql
UPDATE conversations
SET
    is_all_chunks_transcribed = true,
    merged_transcript = 'Bonjour, je m''appelle Jean. J''ai une question sur mon compte. Pouvez-vous m''aider avec cela? Merci beaucoup pour votre aide.',
    duration = 120.0
WHERE id = 'conv-abc123';
```

**Résultat final:**
```
┌─────────────┬──────────────────┬─────────────┬─────────────────────────┬──────────┐
│ id          │ participant_name │ is_finished │ is_all_chunks_...       │ duration │
├─────────────┼──────────────────┼─────────────┼─────────────────────────┼──────────┤
│ conv-abc123 │ Jean Dupont      │ TRUE        │ TRUE                    │ 120.0    │
└─────────────┴──────────────────┴─────────────┴─────────────────────────┴──────────┘

merged_transcript: "Bonjour, je m'appelle Jean. J'ai une question sur mon
                    compte. Pouvez-vous m'aider avec cela? Merci beaucoup
                    pour votre aide."
```

---

### Requêtes SQL Typiques

#### Récupérer tous les chunks d'une conversation (ordonnés par temps)
```sql
SELECT id, path, timestamp, transcript
FROM conversation_chunks
WHERE conversation_id = 'conv-abc123'
ORDER BY timestamp ASC;
```

#### Récupérer la transcription complète (concaténation)
```sql
SELECT
    c.participant_name,
    c.duration,
    STRING_AGG(ch.transcript, E'\n' ORDER BY ch.timestamp) as full_transcript
FROM conversations c
JOIN conversation_chunks ch ON c.id = ch.conversation_id
WHERE c.id = 'conv-abc123'
  AND ch.transcript IS NOT NULL
GROUP BY c.id, c.participant_name, c.duration;
```

#### Compter les chunks par statut
```sql
SELECT
    conversation_id,
    COUNT(*) as total_chunks,
    COUNT(transcript) as transcribed_chunks,
    COUNT(error) as error_chunks,
    COUNT(*) - COUNT(transcript) - COUNT(error) as pending_chunks
FROM conversation_chunks
WHERE conversation_id = 'conv-abc123'
GROUP BY conversation_id;
```

---

### Pourquoi 2 Tables?

| Aspect | `conversations` | `conversation_chunks` |
|--------|----------------|----------------------|
| **Granularité** | Vue globale | Vue détaillée (par 30s) |
| **Nombre de lignes** | 1 par conversation | N par conversation |
| **Création** | Début de l'enregistrement | Toutes les 30 secondes |
| **Données** | Métadonnées, résumé final | Audio brut, transcription segment |
| **Mise à jour** | Début et fin | Pendant + après transcription |
| **Utilisation** | Dashboard, liste conversations | Affichage détaillé, debug |

**Avantages**:
- ✅ Séparation des responsabilités (global vs détails)
- ✅ Requêtes optimisées (index sur `conversation_id`)
- ✅ Cascade delete (supprimer conversation → supprime chunks automatiquement)
- ✅ Historique complet (chaque segment audio conservé)
- ✅ Reprise sur erreur (retry un chunk sans toucher aux autres)

---

## 4. TRANSCRIPTION

### Job Asynchrone: `task_process_conversation_chunk`
**Fichier**: `server/dembrane/tasks.py`

#### Workflow
1. **Split Audio**: Découpage du chunk en segments plus petits (via `split_audio_chunk`)
2. **Transcription**: Envoi à un service de transcription
3. **Update DB**: Sauvegarde des résultats

### Providers de Transcription

#### Option 1: RunPod (Asynchrone - Recommandé)
**Fichier**: `server/dembrane/transcribe.py` → `queue_transcribe_audio_runpod()`

- **Mode**: Asynchrone avec webhook
- **URL Job**: `RUNPOD_WHISPER_BASE_URL/run`
- **Webhook**: `{API_BASE_URL}/stateless/webhook/transcribe`
- **Payload envoyé**:
  ```json
  {
    "input": {
      "audio": "https://signed-url...",
      "language": "en",  // optionnel, pour hint
      "hotwords": "Dembrane, Claude, etc",  // mots-clés du projet
      "conversation_chunk_id": "uuid"
    },
    "webhook": "https://api.example.com/stateless/webhook/transcribe"
  }
  ```
- **Réponse webhook** (reçue plus tard):
  ```json
  {
    "status": "COMPLETED",
    "output": {
      "conversation_chunk_id": "uuid",
      "joined_text": "Original transcription text...",
      "translation_text": "Translated text...",  // si traduction effectuée
      "detected_language": "fr",
      "detected_language_confidence": 0.98,
      "language": "en",  // desired_language
      "hallucination_score": 0.2,
      "translation_error": false,
      "segments": [...]  // diarization data
    }
  }
  ```

#### Option 2: AssemblyAI (Synchrone avec Polling)
**Fichier**: `server/dembrane/transcribe.py` → `transcribe_audio_assemblyai()`

- **Endpoint**: `https://api.assemblyai.com/v2/transcript`
- **Détection langue**: Automatique
- **Langues supportées**: nl, fr, es, de, it, pt, en
- **Polling**: Requête GET toutes les 3s jusqu'à status "completed"
- **Payload**:
  ```json
  {
    "audio_url": "https://signed-url...",
    "speech_model": "universal",
    "language_detection": true,
    "language_detection_options": {
      "expected_languages": ["nl", "fr", "es", "de", "it", "pt", "en"],
      "fallback_language": "en"
    },
    "keyterms_prompt": ["keyword1", "keyword2"]  // hotwords
  }
  ```
- **Réponse**:
  ```json
  {
    "text": "Transcription text...",
    "status": "completed",
    "words": [...]  // diarization
  }
  ```

**Note**: AssemblyAI fait seulement la transcription, PAS la traduction.

#### Option 3: LiteLLM/Whisper (Synchrone)
**Fichier**: `server/dembrane/transcribe.py` → `transcribe_audio_litellm()`

- Utilise OpenAI Whisper via LiteLLM proxy
- Mode synchrone bloquant
- Retourne uniquement le texte transcrit
- Pas de détection de langue ni traduction

#### Option 4: Dembrane-25-09 (Custom Workflow)
**Fichier**: `server/dembrane/transcribe.py` → `transcribe_audio_dembrane_25_09()`

- Combinaison: AssemblyAI + Gemini 2.5 Flash
- Workflow:
  1. Transcription via AssemblyAI
  2. Correction via Gemini (pour corriger mots-clés et segments manquants)
  3. Utilise l'audio ET le texte pour améliorer la qualité
- Retourne transcription corrigée + note explicative

---

## 5. DÉTECTION DE LANGUE

### Via AssemblyAI
- Détection automatique activée via `language_detection: true`
- Retourne:
  - `detected_language`: Code ISO 639-1 (ex: "fr", "en", "nl")
  - `detected_language_confidence`: Score de confiance (0.0 à 1.0)
- Langues supportées: nl, fr, es, de, it, pt, en

### Via RunPod
- Le worker RunPod Whisper détecte automatiquement la langue
- Même format de retour qu'AssemblyAI

### Sauvegarde
Les valeurs sont sauvegardées dans `conversation_chunk`:
- `detected_language`
- `detected_language_confidence`

---

## 6. TRADUCTION

### 🔑 Point Clé: La traduction se fait PENDANT la transcription, pas après!

### Logique de Traduction

#### Déclenchement
La traduction est effectuée si:
- `detected_language` ≠ `desired_language` (langue du projet)

#### Source de `desired_language`
```python
# Dans transcribe_conversation_chunk()
conversation = fetch_conversation(chunk["conversation_id"])
language = conversation["project_id"]["language"]  # ex: "en"
```

La langue est définie au niveau du **Projet**, pas de la conversation.

### Implémentation RunPod (Recommandé)

#### Worker RunPod
Le worker RunPod effectue automatiquement la traduction:
1. Transcrit l'audio dans la langue détectée → `joined_text`
2. Compare `detected_language` vs `language` (desired)
3. Si différent: traduit vers `language` → `translation_text`
4. Retourne les deux versions

#### Réponse Webhook
```json
{
  "output": {
    "detected_language": "fr",           // Langue détectée
    "language": "en",                     // Langue désirée (du projet)
    "joined_text": "Bonjour le monde",   // Transcription originale
    "translation_text": "Hello world",   // Traduction
    "translation_error": false
  }
}
```

#### Logique de Sauvegarde
**Fichier**: `server/dembrane/runpod.py` → `load_runpod_transcription_response()`

```python
joined_text = output.get("joined_text", "")
translation_text = output.get("translation_text")

# Transcript final = traduction si existe, sinon original
transcript = translation_text if translation_text else joined_text

# Raw transcript = original si traduit, sinon NULL
if translation_text is None or translation_text == joined_text:
    raw_transcript = None
else:
    raw_transcript = joined_text

conversation_service.update_chunk(
    chunk_id=chunk["id"],
    transcript=transcript,              # Texte final (traduit)
    raw_transcript=raw_transcript,      # Texte original (si traduit)
    detected_language=detected_language,
    desired_language=desired_language
)
```

### Cas d'Usage

#### Cas 1: Participant parle anglais, projet en anglais
```
detected_language: "en"
desired_language: "en"
→ Pas de traduction
→ transcript: "Hello world"
→ raw_transcript: NULL
```

#### Cas 2: Participant parle français, projet en anglais
```
detected_language: "fr"
desired_language: "en"
→ Traduction effectuée
→ transcript: "Hello world" (traduction)
→ raw_transcript: "Bonjour le monde" (original)
```

#### Cas 3: Participant parle espagnol, projet en français
```
detected_language: "es"
desired_language: "fr"
→ Traduction effectuée
→ transcript: "Bonjour le monde" (traduction)
→ raw_transcript: "Hola mundo" (original)
```

---

## 7. AFFICHAGE FRONTEND

### Récupération des Transcriptions

#### Endpoint: `/api/conversation/{conversation_id}/transcript`
**Fichier**: `server/dembrane/api/conversation.py`

Retourne la concaténation de tous les `transcript` des chunks (déjà traduits):
```python
def get_conversation_transcript(conversation_id):
    chunks = directus.get_items("conversation_chunk", {
        "query": {
            "filter": {"conversation_id": {"_eq": conversation_id}},
            "fields": ["transcript"],
            "sort": "timestamp"
        }
    })
    return "\n".join([chunk["transcript"] for chunk in chunks if chunk["transcript"]])
```

### Affichage Par Chunk
**Composant**: `ConversationChunkAudioTranscript.tsx`

Chaque chunk affiche:
- `transcript`: Texte traduit (ou original si pas de traduction)
- Possibilité d'afficher `raw_transcript` si besoin (via toggle UI)

### Qui Fait la Traduction?
**Réponse**: Le worker de transcription (RunPod, ou autre service)

**Pas le frontend!** Le frontend reçoit toujours:
- `transcript`: Texte dans la langue du projet
- `raw_transcript`: Texte original (si différent)

---

## 8. SAUVEGARDE DES TRADUCTIONS

### Persistance
Les traductions sont **toujours sauvegardées** en base de données:

```sql
-- Dans conversation_chunk
transcript: "Hello world"           -- Traduction (ou original si pas de traduction)
raw_transcript: "Bonjour le monde"  -- Original (NULL si pas de traduction)
```

### Pas de Table Séparée
Il n'y a **pas** de table `translations` pour les transcriptions. Tout est dans `conversation_chunk`.

**Note**: Il existe une table `translations` dans Directus, mais c'est pour les traductions d'interface (UI), pas pour les transcriptions audio.

---

## 9. WORKFLOW COMPLET - Résumé

### Diagramme de Flux

```
1. Frontend (MediaRecorder)
   → Enregistre audio par chunks de 30s

2. Frontend (FormData Upload)
   → POST /participant/conversations/{id}/upload-chunk

3. Backend (FastAPI)
   → Sauvegarde fichier dans S3/MinIO (privé)
   → Crée conversation_chunk en DB (transcript=NULL)
   → Trigger job Dramatiq: task_process_conversation_chunk

4. Job Asynchrone (Dramatiq)
   → Split audio en segments
   → Envoie à service de transcription (ex: RunPod)

5. Service de Transcription (RunPod/AssemblyAI)
   → Transcrit l'audio
   → Détecte la langue
   → Compare avec langue du projet
   → SI différent: Traduit automatiquement
   → Retourne: joined_text + translation_text + detected_language

6. Webhook Callback (Async) ou Résultat Direct (Sync)
   → POST /stateless/webhook/transcribe (RunPod)
   → Reçoit les résultats de transcription/traduction

7. Backend (runpod.py)
   → Parse la réponse
   → Détermine transcript final (traduction si existe)
   → Update conversation_chunk:
      * transcript = translation_text || joined_text
      * raw_transcript = joined_text (si traduit) || NULL
      * detected_language
      * detected_language_confidence
      * desired_language

8. Vérification Complétude
   → Compte chunks traités vs total
   → SI tous traités ET conversation.is_finished:
      * Trigger task_finish_conversation_hook

9. Finalisation (task_finish_conversation_hook)
   → Merge tous les audio chunks
   → Génère résumé de la conversation
   → Run ETL pipeline (si activé)
   → Marque conversation.is_all_chunks_transcribed = true

10. Frontend (Polling ou WebSocket)
    → Récupère les chunks mis à jour
    → Affiche transcript (déjà traduit)
    → Option: affiche raw_transcript (original)
```

### Temps Estimés
- Upload chunk: < 1s
- Transcription (RunPod): 5-30s (dépend de la durée)
- Traduction: Incluse dans la transcription
- Total par chunk: ~10-40s

---

## 10. CONFIGURATION POUR ELIXIR/PHOENIX

### Services Externes Requis
1. **S3/MinIO**: Stockage fichiers audio
2. **PostgreSQL**: Base de données
3. **Redis**: Queue de jobs (optionnel, peut utiliser Oban)
4. **Service Transcription**: RunPod/AssemblyAI/Whisper

### Variables d'Environnement

```bash
# Stockage S3
STORAGE_S3_ENDPOINT=https://s3.amazonaws.com
STORAGE_S3_BUCKET=my-bucket
STORAGE_S3_REGION=us-east-1
STORAGE_S3_KEY=AKIAIOSFODNN7EXAMPLE
STORAGE_S3_SECRET=wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY

# Base de données
DATABASE_URL=postgresql://user:pass@localhost/dbname

# Redis (pour jobs asynchrones)
REDIS_URL=redis://localhost:6379

# RunPod API
RUNPOD_WHISPER_API_KEY=your-key
RUNPOD_WHISPER_BASE_URL=https://api.runpod.ai/v2/xxx
RUNPOD_WHISPER_PRIORITY_BASE_URL=https://api.runpod.ai/v2/xxx-priority

# AssemblyAI API (alternatif)
ASSEMBLYAI_API_KEY=your-key
ASSEMBLYAI_BASE_URL=https://api.assemblyai.com

# Configuration
API_BASE_URL=https://your-api.com
TRANSCRIPTION_PROVIDER=Runpod  # ou AssemblyAI, LiteLLM, Dembrane-25-09
```

### Schéma Base de Données (PostgreSQL)

#### Table: conversations
```sql
CREATE TABLE conversations (
    id UUID PRIMARY KEY,
    project_id UUID NOT NULL REFERENCES projects(id),
    participant_name VARCHAR(255),
    participant_email VARCHAR(255),
    source VARCHAR(50),
    is_finished BOOLEAN DEFAULT FALSE,
    is_all_chunks_transcribed BOOLEAN DEFAULT FALSE,
    merged_audio_path VARCHAR(500),
    merged_transcript TEXT,
    summary TEXT,
    duration FLOAT,
    created_at TIMESTAMP DEFAULT NOW(),
    updated_at TIMESTAMP DEFAULT NOW()
);
```

#### Table: conversation_chunks
```sql
CREATE TABLE conversation_chunks (
    id UUID PRIMARY KEY,
    conversation_id UUID NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
    path VARCHAR(500) NOT NULL,  -- URL S3
    timestamp TIMESTAMP NOT NULL,
    source VARCHAR(50) NOT NULL,

    -- Transcription fields
    transcript TEXT,                     -- Texte final (traduit si applicable)
    raw_transcript TEXT,                 -- Texte original (si traduit)

    -- Language detection
    detected_language VARCHAR(10),       -- Code ISO (ex: "fr", "en")
    detected_language_confidence FLOAT,  -- Score 0-1
    desired_language VARCHAR(10),        -- Langue du projet

    -- Quality metrics
    hallucination_score FLOAT,
    hallucination_reason TEXT,

    -- Job tracking (RunPod)
    runpod_job_status_link VARCHAR(500),
    runpod_request_count INT DEFAULT 0,

    -- Metadata
    diarization JSONB,                   -- Données de diarisation
    error TEXT,
    translation_error BOOLEAN DEFAULT FALSE,

    created_at TIMESTAMP DEFAULT NOW(),
    updated_at TIMESTAMP DEFAULT NOW()
);

CREATE INDEX idx_conversation_chunks_conversation_id ON conversation_chunks(conversation_id);
CREATE INDEX idx_conversation_chunks_timestamp ON conversation_chunks(timestamp);
```

#### Table: projects
```sql
CREATE TABLE projects (
    id UUID PRIMARY KEY,
    name VARCHAR(255) NOT NULL,
    language VARCHAR(10) DEFAULT 'en',  -- Langue par défaut pour traductions
    is_conversation_allowed BOOLEAN DEFAULT TRUE,
    default_conversation_transcript_prompt TEXT,  -- Hotwords/context pour transcription
    created_at TIMESTAMP DEFAULT NOW(),
    updated_at TIMESTAMP DEFAULT NOW()
);
```

### Packages Elixir Recommandés

```elixir
# mix.exs
defp deps do
  [
    # HTTP Server
    {:phoenix, "~> 1.7"},
    {:plug_cowboy, "~> 2.7"},

    # Database
    {:ecto_sql, "~> 3.11"},
    {:postgrex, "~> 0.17"},

    # S3/MinIO
    {:ex_aws, "~> 2.5"},
    {:ex_aws_s3, "~> 2.5"},
    {:sweet_xml, "~> 0.7"},  # pour parsing réponses XML
    {:hackney, "~> 1.20"},   # client HTTP pour ExAws

    # Jobs asynchrones
    {:oban, "~> 2.17"},  # Alternative à Dramatiq/Redis

    # HTTP Client
    {:req, "~> 0.4"},  # Pour appels API externes
    {:finch, "~> 0.18"},  # HTTP client pool

    # JSON
    {:jason, "~> 1.4"},

    # Monitoring/Logging
    {:telemetry, "~> 1.2"},
    {:telemetry_metrics, "~> 0.6"},
    {:telemetry_poller, "~> 1.0"}
  ]
end
```

### Modules Elixir à Créer

#### 1. Storage Module (S3/MinIO)
```elixir
defmodule MyApp.Storage do
  @moduledoc """
  Interface pour stockage S3/MinIO
  """

  def upload_chunk(conversation_id, chunk_id, file_binary, filename) do
    key = "conversation/#{conversation_id}/chunks/#{chunk_id}-#{filename}"

    ExAws.S3.put_object(bucket(), key, file_binary, acl: :private)
    |> ExAws.request()
    |> case do
      {:ok, _} -> {:ok, build_url(key)}
      {:error, reason} -> {:error, reason}
    end
  end

  def get_signed_url(key, expires_in_seconds \\ 3600) do
    ExAws.S3.presigned_url(config(), :get, bucket(), key, expires_in: expires_in_seconds)
  end

  defp bucket, do: Application.get_env(:my_app, :s3_bucket)
  defp build_url(key), do: "#{endpoint()}/#{bucket()}/#{key}"
  defp endpoint, do: Application.get_env(:my_app, :s3_endpoint)
  defp config, do: %{region: Application.get_env(:my_app, :s3_region)}
end
```

#### 2. Transcription Client
```elixir
defmodule MyApp.Transcription.RunPod do
  @moduledoc """
  Client pour API RunPod Whisper
  """

  def queue_transcription(audio_url, opts \\ []) do
    payload = %{
      input: %{
        audio: audio_url,
        language: opts[:language],
        hotwords: opts[:hotwords],
        conversation_chunk_id: opts[:chunk_id]
      },
      webhook: webhook_url()
    }

    Req.post!(
      "#{base_url()}/run",
      json: payload,
      headers: [
        {"authorization", "Bearer #{api_key()}"},
        {"content-type", "application/json"}
      ]
    )
    |> case do
      %{status: 200, body: %{"id" => job_id}} ->
        {:ok, job_id, status_link(job_id)}
      error ->
        {:error, error}
    end
  end

  defp webhook_url do
    "#{Application.get_env(:my_app, :api_base_url)}/webhooks/transcribe"
  end

  defp status_link(job_id), do: "#{base_url()}/status/#{job_id}"
  defp base_url, do: Application.get_env(:my_app, :runpod_whisper_url)
  defp api_key, do: Application.get_env(:my_app, :runpod_api_key)
end
```

#### 3. Webhook Controller
```elixir
defmodule MyAppWeb.WebhookController do
  use MyAppWeb, :controller
  alias MyApp.Conversations

  def transcribe(conn, params) do
    case params do
      %{"status" => "COMPLETED", "output" => output} ->
        handle_transcription_completed(output)
        send_resp(conn, 200, "OK")

      %{"status" => "FAILED", "output" => output} ->
        handle_transcription_failed(output)
        send_resp(conn, 200, "OK")

      _ ->
        send_resp(conn, 200, "OK")
    end
  end

  defp handle_transcription_completed(output) do
    chunk_id = output["conversation_chunk_id"]

    # Déterminer le transcript final (traduction ou original)
    transcript = output["translation_text"] || output["joined_text"]

    # Raw transcript si traduction existe
    raw_transcript =
      if output["translation_text"] && output["translation_text"] != output["joined_text"] do
        output["joined_text"]
      else
        nil
      end

    Conversations.update_chunk(chunk_id, %{
      transcript: transcript,
      raw_transcript: raw_transcript,
      detected_language: output["detected_language"],
      detected_language_confidence: output["detected_language_confidence"],
      desired_language: output["language"],
      hallucination_score: output["hallucination_score"],
      hallucination_reason: output["hallucination_reason"],
      diarization: output["segments"],
      error: nil,
      runpod_job_status_link: nil
    })

    # Vérifier si tous les chunks sont traités
    check_conversation_completion(chunk_id)
  end

  defp check_conversation_completion(chunk_id) do
    # Logique pour vérifier si conversation complète
    # Si oui: trigger finalisation (merge audio, summary, etc.)
  end
end
```

#### 4. Job Worker (Oban)
```elixir
defmodule MyApp.Workers.ProcessChunk do
  use Oban.Worker, queue: :transcription, max_attempts: 3
  alias MyApp.{Conversations, Storage, Transcription}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"chunk_id" => chunk_id}}) do
    chunk = Conversations.get_chunk!(chunk_id)
    conversation = Conversations.get!(chunk.conversation_id)
    project = Projects.get!(conversation.project_id)

    # 1. Obtenir signed URL pour l'audio
    signed_url = Storage.get_signed_url(chunk.path, expires_in_seconds: 3 * 24 * 60 * 60)

    # 2. Lancer transcription
    {:ok, job_id, status_link} = Transcription.RunPod.queue_transcription(
      signed_url,
      language: project.language,  # desired_language
      hotwords: extract_hotwords(project),
      chunk_id: chunk.id
    )

    # 3. Sauvegarder status link
    Conversations.update_chunk(chunk.id, %{
      runpod_job_status_link: status_link,
      runpod_request_count: chunk.runpod_request_count + 1
    })

    :ok
  end

  defp extract_hotwords(project) do
    case project.default_conversation_transcript_prompt do
      nil -> []
      prompt -> String.split(prompt, ",") |> Enum.map(&String.trim/1)
    end
  end
end
```

#### 5. Context (Business Logic)
```elixir
defmodule MyApp.Conversations do
  import Ecto.Query
  alias MyApp.Repo
  alias MyApp.Conversations.{Conversation, Chunk}

  def create_chunk(conversation_id, attrs) do
    %Chunk{}
    |> Chunk.changeset(Map.put(attrs, :conversation_id, conversation_id))
    |> Repo.insert()
    |> case do
      {:ok, chunk} ->
        # Enqueue job de transcription
        %{chunk_id: chunk.id}
        |> MyApp.Workers.ProcessChunk.new()
        |> Oban.insert()

        {:ok, chunk}

      error -> error
    end
  end

  def update_chunk(chunk_id, attrs) do
    Repo.get!(Chunk, chunk_id)
    |> Chunk.changeset(attrs)
    |> Repo.update()
  end

  def get_transcript(conversation_id) do
    from(c in Chunk,
      where: c.conversation_id == ^conversation_id,
      where: not is_nil(c.transcript),
      order_by: [asc: c.timestamp],
      select: c.transcript
    )
    |> Repo.all()
    |> Enum.join("\n")
  end

  def chunks_completion_status(conversation_id) do
    query = from(c in Chunk,
      where: c.conversation_id == ^conversation_id,
      select: %{
        total: count(c.id),
        with_transcript: sum(fragment("CASE WHEN ? IS NOT NULL THEN 1 ELSE 0 END", c.transcript)),
        with_error: sum(fragment("CASE WHEN ? IS NOT NULL THEN 1 ELSE 0 END", c.error))
      }
    )

    result = Repo.one(query)

    %{
      total: result.total,
      processed: result.with_transcript + result.with_error,
      ok: result.with_transcript,
      error: result.with_error,
      pending: result.total - (result.with_transcript + result.with_error)
    }
  end
end
```

### Routes Phoenix

```elixir
# router.ex
scope "/participant", MyAppWeb do
  pipe_through :api

  post "/conversations/:conversation_id/upload-chunk", ParticipantController, :upload_chunk
end

scope "/webhooks", MyAppWeb do
  pipe_through :api

  post "/transcribe", WebhookController, :transcribe
end

scope "/api/conversations", MyAppWeb do
  pipe_through [:api, :authenticated]

  get "/:id/transcript", ConversationController, :get_transcript
  get "/:id/chunks", ConversationController, :list_chunks
end
```

### Controller pour Upload

```elixir
defmodule MyAppWeb.ParticipantController do
  use MyAppWeb, :controller
  alias MyApp.{Conversations, Storage}

  def upload_chunk(conn, %{
    "conversation_id" => conversation_id,
    "chunk" => chunk_upload,
    "timestamp" => timestamp,
    "source" => source
  }) do
    with {:ok, conversation} <- Conversations.get(conversation_id),
         true <- conversation.is_finished == false,
         {:ok, file_binary} <- File.read(chunk_upload.path),
         chunk_id <- Ecto.UUID.generate(),
         {:ok, s3_url} <- Storage.upload_chunk(
           conversation_id,
           chunk_id,
           file_binary,
           chunk_upload.filename
         ),
         {:ok, chunk} <- Conversations.create_chunk(conversation_id, %{
           id: chunk_id,
           path: s3_url,
           timestamp: timestamp,
           source: source
         }) do

      json(conn, %{
        id: chunk.id,
        conversation_id: chunk.conversation_id,
        timestamp: chunk.timestamp
      })
    else
      {:error, :not_found} ->
        conn |> put_status(404) |> json(%{error: "Conversation not found"})

      false ->
        conn |> put_status(403) |> json(%{error: "Conversation is finished"})

      error ->
        conn |> put_status(500) |> json(%{error: "Upload failed"})
    end
  end
end
```

---

## 11. DIFFÉRENCES CLÉS AVEC PYTHON

### Job Queue
- **Python**: Dramatiq + Redis
- **Elixir**: Oban (natif Postgres, pas besoin de Redis)

### Async/HTTP
- **Python**: requests (sync) + aiohttp (async)
- **Elixir**: Req ou Finch (async natif via BEAM)

### Storage
- **Python**: boto3
- **Elixir**: ex_aws + ex_aws_s3

### Audio Processing
- **Python**: pydub, ffmpeg-python
- **Elixir**: FFmpex ou ports vers ffmpeg CLI

---

## 12. POINTS D'ATTENTION POUR L'IMPLÉMENTATION

### Sécurité
1. **Signed URLs**: TOUJOURS générer des signed URLs pour les fichiers audio privés
2. **Validation**: Vérifier que l'upload vient bien d'un participant autorisé
3. **Rate Limiting**: Limiter les uploads pour éviter abus
4. **File Size**: Limite recommandée 100MB par chunk

### Performance
1. **Chunking**: Garder les chunks de 30s pour équilibre upload/processing
2. **Concurrency**: Utiliser Oban avec plusieurs workers pour paralléliser
3. **Timeouts**: Prévoir timeouts longs pour transcription (jusqu'à 10 min)
4. **Retry Logic**: Implémenter retry avec backoff exponentiel

### Monitoring
1. **Logging**: Logger tous les stages du workflow
2. **Metrics**: Tracker temps de transcription, taux d'erreur, langues détectées
3. **Alertes**: Alerter si taux d'erreur > 5%, ou si job bloqué > 5 min

### Cas d'Erreur
1. **Audio corrompu**: Gérer erreur de split/conversion audio
2. **Transcription failed**: Retry avec backoff, puis marquer error après 3 tentatives
3. **Webhook timeout**: Polling de backup pour vérifier status RunPod
4. **Translation failed**: Utiliser joined_text si translation_text est NULL

---

## 13. RÉSUMÉ QUESTIONS INITIALES

### Q: Comment ils capturent la voix?
**R**: Via MediaRecorder API (navigateur) en chunks de 30 secondes

### Q: Enregistrer dans MinIO?
**R**: Oui, upload via FormData → Backend → boto3/S3 → MinIO (fichiers privés)

### Q: Retranscrire la voix?
**R**: Services externes (RunPod Whisper, AssemblyAI, etc.) via API

### Q: Découvrir la langue?
**R**: Détection automatique par le service de transcription (ex: AssemblyAI)

### Q: Sauvegarder texte retranscrit?
**R**: Table `conversation_chunk`, champs `transcript` et `raw_transcript`

### Q: Quelle langue pour la transcription?
**R**: TOUJOURS dans la langue du projet (`project.language`)
- Si langue détectée ≠ langue projet → Traduction automatique
- `transcript` = texte traduit (ou original si même langue)
- `raw_transcript` = texte original (si traduit)

### Q: Qui traduit à l'affichage?
**R**: PERSONNE! La traduction est faite PENDANT la transcription par le worker
- Frontend reçoit déjà le texte traduit dans `transcript`
- Peut optionnellement afficher `raw_transcript` pour voir l'original

### Q: Les traductions sont sauvegardées?
**R**: OUI, toujours en DB dans `conversation_chunk.transcript` et `raw_transcript`

---

**Fichiers sources de référence**:
- Frontend: `frontend/src/components/participant/hooks/useChunkedAudioRecorder.ts`
- Backend API: `server/dembrane/api/participant.py`
- Stockage: `server/dembrane/s3.py`
- Transcription: `server/dembrane/transcribe.py`
- Jobs: `server/dembrane/tasks.py`
- Webhook: `server/dembrane/api/stateless.py`
- RunPod Handler: `server/dembrane/runpod.py`
- DB Service: `server/dembrane/service/conversation.py`
