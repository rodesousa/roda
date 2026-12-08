# Architecture : Questions Collectives & KPI Collectifs

## 🎯 Vision Produit

### Concept
Les **Questions Collectives** inversent la logique traditionnelle des questionnaires : au lieu d'imposer des questions descendantes, nous analysons les témoignages collectifs pour en extraire les réponses. Cette approche permet de capturer la réalité collective sans biais de perception individuelle.

### Inspiration : Cohortes
Sur Cohortes, chaque participant peut poser une question. Toutes les semaines, la question est envoyée au LLM avec TOUS les témoignages de la semaine, générant une réponse collective qui évolue dans le temps. C'est un **"KPI collectif vivant"** qui reflète la réalité terrain plutôt que des perceptions isolées.

### Différence avec questionnaires classiques
- **Questionnaire classique** : Question → Réponses individuelles → Agrégation statistique
- **Questions collectives** : Témoignages collectifs → Question → Réponse synthétique LLM

### Cas d'usage
**User story exemple** : *"En tant que DRH, je veux savoir si nos formations sur l'IA ont réduit les craintes des salariés au fil des semaines, sans avoir à leur demander explicitement chaque semaine."*

---

## 🏗️ Architecture de Données

### Principe fondamental
**Les 4 métriques système SONT des questions**. Il n'y a aucune différence technique entre :
- "Quelles sont les difficultés de l'équipe ?" (métrique système)
- "Comment l'IA affecte-t-elle l'autonomie ?" (question custom)

Les deux utilisent la même logique : prendre les témoignages → envoyer au LLM → stocker la réponse → suivre l'évolution.

### Tables

#### `collective_questions`
```elixir
create table(:collective_questions, primary_key: false) do
  add :id, :uuid, primary_key: true
  add :question_text, :text, null: false
  # Ex: "Quelles sont les principales difficultés rencontrées cette semaine ?"

  add :project_id, references(:projects, type: :uuid, on_delete: :delete_all), null: false
  add :created_by_user_id, references(:users, type: :uuid, on_delete: :nilify_all)
  # NULL pour questions système (créées automatiquement)

  add :is_system, :boolean, default: false, null: false
  # true = une des 4 métriques système
  # false = question ajoutée par un utilisateur

  add :display_category, :string
  # "difficulties", "successes", "objectives", "improvements"
  # NULL pour questions custom

  add :display_order, :integer
  # Pour ordonner les questions système (1, 2, 3, 4)

  add :icon, :string
  # Emoji pour l'affichage : "🔴", "🟢", "🟠", "🔵"

  add :is_active, :boolean, default: true, null: false
  # Permet de désactiver une question sans la supprimer

  add :frequency, :string, default: "weekly"
  # "weekly", "biweekly", "monthly"
  # Pour V2 : permettre des analyses à différentes fréquences

  timestamps(type: :utc_datetime)
end

create index(:collective_questions, [:project_id])
create index(:collective_questions, [:project_id, :is_system])
create index(:collective_questions, [:is_active])
```

#### `question_analyses`
```elixir
create table(:question_analyses, primary_key: false) do
  add :id, :uuid, primary_key: true
  add :collective_question_id, references(:collective_questions, type: :uuid, on_delete: :delete_all), null: false

  add :period_start, :date, null: false
  add :period_end, :date, null: false
  # Période analysée (ex: 10 mars - 16 mars 2025)

  add :response_text, :text, null: false
  # La réponse générée par le LLM

  add :conversations_analyzed_count, :integer, default: 0
  # Nombre de témoignages analysés pour cette période

  add :embedding, :vector, dimensions: 1536
  # Embedding de la réponse pour calculer la distance sémantique
  # Permet de détecter les changements de tendance

  add :forked_from_id, references(:question_analyses, type: :uuid, on_delete: :nilify_all)
  # Si cette analyse est un fork d'une autre (pour comparaison)

  add :analyzed_by_user_id, references(:users, type: :uuid, on_delete: :nilify_all)
  # NULL = analyse automatique hebdomadaire
  # UUID = analyse manuelle lancée par un utilisateur

  add :status, :string, default: "completed"
  # "pending", "processing", "completed", "failed"

  timestamps(type: :utc_datetime)
end

create index(:question_analyses, [:collective_question_id])
create index(:question_analyses, [:period_start, :period_end])
create index(:question_analyses, [:collective_question_id, :period_start])
# Index composite pour récupérer rapidement l'historique d'une question
```

#### `analysis_annotations`
```elixir
create table(:analysis_annotations, primary_key: false) do
  add :id, :uuid, primary_key: true
  add :question_analysis_id, references(:question_analyses, type: :uuid, on_delete: :delete_all), null: false

  add :annotation_text, :text, null: false
  # Ex: "Ce pic de difficultés correspond au lancement du nouveau CRM"

  add :created_by_user_id, references(:users, type: :uuid, on_delete: :delete_all), null: false
  # Qui a créé l'annotation

  add :annotation_type, :string, default: "context"
  # "context", "decision", "action", "insight"
  # Pour catégoriser les annotations

  timestamps(type: :utc_datetime)
end

create index(:analysis_annotations, [:question_analysis_id])
create index(:analysis_annotations, [:created_by_user_id])
```

### Contraintes et validations

```elixir
# Questions système ne peuvent pas être supprimées
defmodule Roda.CollectiveQuestion do
  def changeset(question, attrs) do
    question
    |> cast(attrs, [:question_text, :is_active, ...])
    |> validate_cannot_delete_system_question()
  end

  defp validate_cannot_delete_system_question(changeset) do
    if get_field(changeset, :is_system) && get_change(changeset, :is_active) == false do
      add_error(changeset, :is_active, "Cannot deactivate system questions")
    else
      changeset
    end
  end
end
```

---

## 🤖 Worker Oban : Analyse Hebdomadaire

### `CollectiveQuestionWorker`

```elixir
defmodule Roda.Workers.CollectiveQuestionWorker do
  @moduledoc """
  Analyse hebdomadaire de toutes les questions collectives actives.

  Exécuté chaque lundi à 9h00 via Oban.Plugins.Cron.
  Pour chaque question active d'un projet, récupère tous les témoignages
  de la semaine écoulée et génère une réponse via LLM.
  """

  use Oban.Worker,
    queue: :collective_questions,
    max_attempts: 3

  alias Roda.{Repo, LLM, Conversations, Embeddings}
  alias Roda.CollectiveQuestion
  alias Roda.QuestionAnalysis
  require Logger

  @impl true
  def perform(%Oban.Job{args: %{"question_id" => question_id}}) do
    Logger.info("Starting collective question analysis for question #{question_id}")

    with {:ok, question} <- get_question(question_id),
         {:ok, period} <- calculate_period(),
         {:ok, conversations} <- get_conversations(question, period),
         {:ok, provider} <- get_llm_provider(question.project.organization_id),
         {:ok, response} <- analyze_with_llm(provider, question, conversations),
         {:ok, embedding} <- generate_embedding(response),
         {:ok, _analysis} <- store_analysis(question, period, response, embedding, length(conversations)) do
      Logger.info("Successfully completed analysis for question #{question_id}")
      :ok
    else
      {:error, reason} ->
        Logger.error("Failed to analyze question #{question_id}: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp get_question(question_id) do
    case Repo.get(CollectiveQuestion, question_id) do
      nil -> {:error, :question_not_found}
      question ->
        question = Repo.preload(question, [project: :organization])
        {:ok, question}
    end
  end

  defp calculate_period do
    # Période = semaine dernière (lundi → dimanche)
    today = Date.utc_today()
    last_monday = Date.add(today, -7 - Date.day_of_week(today, :monday) + 1)
    last_sunday = Date.add(last_monday, 6)

    {:ok, {last_monday, last_sunday}}
  end

  defp get_conversations(question, {period_start, period_end}) do
    conversations =
      Conversations.Conversation
      |> where([c], c.project_id == ^question.project_id)
      |> where([c], c.inserted_at >= ^period_start)
      |> where([c], c.inserted_at <= ^period_end)
      |> where([c], c.fully_transcribed == true)
      |> preload(:chunks)
      |> Repo.all()

    {:ok, conversations}
  end

  defp get_llm_provider(organization_id) do
    case Roda.LLM.get_active_chat_provider(organization_id) do
      nil -> {:error, :no_active_provider}
      provider -> {:ok, provider}
    end
  end

  defp analyze_with_llm(provider, question, conversations) do
    # Construire le texte des témoignages
    testimonies_text =
      conversations
      |> Enum.map(fn conv ->
        chunks_text =
          conv.chunks
          |> Enum.sort_by(& &1.position)
          |> Enum.map(& &1.text)
          |> Enum.join("\n")

        """
        ---
        Témoignage du #{conv.inserted_at}:
        #{chunks_text}
        """
      end)
      |> Enum.join("\n\n")

    # Prompt
    prompt = build_prompt(question.question_text, testimonies_text, length(conversations))

    # Appel LLM
    case Roda.LLM.chat_completion(provider, prompt) do
      {:ok, response} -> {:ok, response}
      {:error, reason} -> {:error, reason}
    end
  end

  defp build_prompt(question_text, testimonies_text, count) do
    """
    <role>
    Tu es un assistant spécialisé dans l'analyse de témoignages collectifs au sein d'organisations.
    Ton rôle est de synthétiser les signaux faibles et tendances émergentes.
    </role>

    <question_collective>
    #{question_text}
    </question_collective>

    <temoignages>
    #{count} témoignages de la semaine :

    #{testimonies_text}
    </temoignages>

    <instructions>
    Réponds à la question collective en te basant UNIQUEMENT sur ces témoignages.

    - Synthétise les signaux faibles et patterns récurrents
    - Identifie les tendances émergentes
    - Reste factuel et ancré dans les témoignages (cite des extraits si pertinent)
    - Ton ton est bienveillant mais honnête
    - Structure ta réponse de façon claire et concise
    - Limite ta réponse à 300 mots maximum

    Si les témoignages ne permettent pas de répondre à la question, indique-le clairement.
    </instructions>
    """
  end

  defp generate_embedding(response_text) do
    # Utiliser le même provider embedding que pour les conversations
    case Roda.Embeddings.generate_embedding(response_text) do
      {:ok, embedding} -> {:ok, embedding}
      {:error, reason} -> {:error, reason}
    end
  end

  defp store_analysis(question, {period_start, period_end}, response_text, embedding, conv_count) do
    %QuestionAnalysis{}
    |> QuestionAnalysis.changeset(%{
      collective_question_id: question.id,
      period_start: period_start,
      period_end: period_end,
      response_text: response_text,
      conversations_analyzed_count: conv_count,
      embedding: embedding,
      status: "completed"
    })
    |> Repo.insert()
  end
end
```

### Configuration Oban (Cron)

```elixir
# config/config.exs
config :roda, Oban,
  repo: Roda.Repo,
  plugins: [
    {Oban.Plugins.Cron,
      crontab: [
        # Chaque lundi à 9h00 : analyser toutes les questions actives
        {"0 9 * * 1", Roda.Workers.CollectiveQuestionWorker,
          args: %{},
          max_attempts: 3
        }
      ]
    }
  ],
  queues: [
    collective_questions: 10,
    # ...
  ]
```

### Enqueue manuel (pour tests ou relance)

```elixir
# Analyser une question spécifique maintenant
%{question_id: question_id}
|> Roda.Workers.CollectiveQuestionWorker.new()
|> Oban.insert!()

# Analyser toutes les questions actives d'un projet
project
|> Repo.preload(:collective_questions)
|> Map.get(:collective_questions)
|> Enum.filter(& &1.is_active)
|> Enum.each(fn question ->
  %{question_id: question.id}
  |> Roda.Workers.CollectiveQuestionWorker.new()
  |> Oban.insert!()
end)
```

---

## 📊 Calcul des Tendances

### Distance sémantique entre analyses

```elixir
defmodule Roda.CollectiveQuestions.TrendAnalyzer do
  @moduledoc """
  Calcule les tendances d'évolution entre analyses successives.
  """

  alias Pgvector.Similarity

  @doc """
  Calcule la tendance d'une question entre deux périodes.

  Retourne :
  - :improving (↗️) : Distance > seuil = changement significatif positif
  - :declining (↘️) : Distance > seuil = changement significatif négatif
  - :stable (→) : Distance < seuil = pas de changement majeur
  """
  def calculate_trend(current_analysis, previous_analysis) do
    distance = Similarity.cosine_distance(
      current_analysis.embedding,
      previous_analysis.embedding
    )

    threshold = 0.15 # À calibrer selon les données

    cond do
      distance < threshold -> :stable
      is_positive_change?(current_analysis, previous_analysis) -> :improving
      true -> :declining
    end
  end

  defp is_positive_change?(current, previous) do
    # Pour les difficultés : moins de mentions négatives = amélioration
    # Pour les réussites : plus de mentions positives = amélioration
    # Nécessite une analyse de sentiment ou comptage de mots-clés

    # Version simple : utiliser un prompt LLM pour comparer
    prompt = """
    Voici deux réponses successives à la même question :

    Réponse précédente :
    #{previous.response_text}

    Réponse actuelle :
    #{current.response_text}

    La situation s'est-elle améliorée, dégradée, ou est-elle stable ?
    Réponds uniquement par : AMÉLIORATION, DÉGRADATION, ou STABLE
    """

    # Appel LLM (simplifié ici)
    # {:ok, response} = LLM.chat_completion(provider, prompt)
    # response == "AMÉLIORATION"

    # Pour MVP : on assume que distance > seuil = changement
    true
  end

  @doc """
  Génère un insight automatique sur l'évolution.
  """
  def generate_insight(question, analyses) do
    # Prendre les 8 dernières semaines
    recent_analyses = Enum.take(analyses, 8)

    prompt = """
    Tu es un analyste de données RH.

    Question : #{question.question_text}

    Voici les réponses des 8 dernières semaines (de la plus ancienne à la plus récente) :

    #{Enum.map_join(recent_analyses, "\n\n", fn a ->
      "Semaine du #{a.period_start} : #{a.response_text}"
    end)}

    Génère UN SEUL insight synthétique (maximum 50 mots) qui résume l'évolution observée.

    Exemples :
    - "La polarisation des rôles s'est intensifiée depuis début février (+40% de mentions)"
    - "Les craintes sur l'emploi ont disparu après les formations lancées mi-janvier"
    - "Situation stable : les difficultés de communication persistent"

    Sois factuel et ancre-toi dans les données temporelles.
    """

    # Appel LLM
    {:ok, insight} = Roda.LLM.chat_completion(provider, prompt)
    insight
  end
end
```

---

## 🎨 Interface Utilisateur (Produit)

### Niveau 1 : Tableau de bord "Synthèse"

**Route** : `/projects/:project_id/synthesis`

**Objectif** : Vue d'ensemble rapide des 4 métriques système (5 secondes)

**Layout** : Grille 2x2

```
┌─────────────────────────────────────────────────┐
│ Synthèse                   [Mars 2025 ▼]        │
├────────────────────┬────────────────────────────┤
│ 🔴 Difficultés  ↗️  │ 🟢 Réussites  ↘️           │
│                    │                            │
│ Polarisation des   │ L'IA est maintenant        │
│ rôles dans les     │ acceptée avec des gains    │
│ équipes de         │ de productivité et une     │
│ développement.     │ amélioration de la         │
│ Opacité des        │ satisfaction au travail.   │
│ recommandations... │                            │
│                    │                            │
│ [Voir l'évolution →] │ [Voir l'évolution →]     │
├────────────────────┼────────────────────────────┤
│ 🟠 Objectifs  →    │ 🔵 Améliorations  ↗️        │
│                    │                            │
│ Anticiper          │ Encourager la rotation     │
│ l'évolution des    │ des rôles, renforcer les   │
│ métiers et des     │ méthodes d'explicabilité   │
│ compétences        │ de l'IA, créer des         │
│ nécessaires...     │ commissions...             │
│                    │                            │
│ [Voir l'évolution →] │ [Voir l'évolution →]     │
└────────────────────┴────────────────────────────┘
```

**Éléments clés** :
- **Indicateur de tendance** : ↗️ ↘️ → (calculé via distance sémantique)
- **Dernière réponse** : Texte tronqué (150 mots max)
- **Lien "Voir l'évolution"** : Vers la timeline complète

**Filtres** :
- **Sélecteur de période** : "Mars 2025", "Février 2025", etc.
- Changement de période → recharge les 4 réponses de cette période

### Niveau 2 : Timeline d'une question

**Route** : `/projects/:project_id/questions/:question_id`

**Objectif** : Vue détaillée de l'évolution (30s - 2min)

```
┌─────────────────────────────────────────────────┐
│ ← Synthèse                                      │
├─────────────────────────────────────────────────┤
│ 🔴 Quelles sont les difficultés ?               │
│                                                 │
│  📊 Tendance sur 3 mois                  [••••] │
│  ┌─────────────────────────────────────┐       │
│  │  •                                  │       │
│  │     •        •                      │       │
│  │        •  •     •    •              │       │
│  │                    •    •  •    ↗️   │       │
│  └─────────────────────────────────────┘       │
│   Jan    Fév    Mars                           │
│                                                 │
│  💡 Insight automatique                         │
│  "La polarisation des rôles s'est intensifiée   │
│   depuis début février (+40% de mentions)"      │
│                                                 │
│  [Filtres : Tout 2025 ▼] [Comparer les périodes]│
│                                                 │
├─────────────────────────────────────────────────┤
│  📅 Semaine du 17-23 mars 2025          DERNIER │
│  ✍️ 2 annotations                               │
│                                                 │
│  Polarisation des rôles dans les équipes de    │
│  développement. Risque de division entre       │
│  'architectes' et 'opérateurs'. Opacité des    │
│  recommandations de l'IA...                     │
│                                                 │
│  📊 15 témoignages analysés                     │
│  [+ Ajouter une annotation]                     │
│                                                 │
│  ┌─ Annotations ────────────────────────────┐  │
│  │ 🟡 Anna D. (RH) - Il y a 2 jours         │  │
│  │ "Ce pic correspond au lancement du CRM"  │  │
│  │                                           │  │
│  │ 🔵 Marc L. (Dev) - Il y a 3 jours        │  │
│  │ "Contexte : formation IA annulée"        │  │
│  └───────────────────────────────────────────┘  │
│                                                 │
├─────────────────────────────────────────────────┤
│  📅 Semaine du 10-16 mars 2025                  │
│  ✍️ 0 annotation                                │
│                                                 │
│  Fracture numérique entre experts et           │
│  utilisateurs basiques de l'IA. Difficultés    │
│  à expliquer certaines recommandations...      │
│                                                 │
│  📊 12 témoignages analysés                     │
│  [+ Ajouter une annotation]                     │
│                                                 │
├─────────────────────────────────────────────────┤
│  📅 Semaine du 3-9 mars 2025                    │
│  ...                                            │
│                                                 │
│  [Charger 4 semaines précédentes]               │
└─────────────────────────────────────────────────┘
```

**Éléments clés** :
1. **Graphique d'évolution** : Chaque point = distance sémantique entre analyses successives
2. **Insight automatique** : Généré par LLM, résume l'évolution en 1 phrase
3. **Timeline scrollable** : Réponses chronologiques, plus récentes en haut
4. **Badge "DERNIER"** : Marque la réponse la plus récente
5. **Annotations** : Contexte ajouté par les utilisateurs
6. **Compteur témoignages** : Transparence sur la quantité de données

**Interactions** :
- **Scroll infini** : Charge automatiquement les semaines précédentes
- **Clic sur point du graphique** : Scroll vers cette semaine
- **Ajouter annotation** : Modal pour ajouter du contexte

### Niveau 3 : Page "Questions"

**Route** : `/projects/:project_id/questions`

**Objectif** : Vue globale de toutes les questions (système + custom)

```
┌─────────────────────────────────────────────────┐
│ Questions Collectives                           │
│                                                 │
│  [+ Ajouter une question]              [🔍]    │
│                                                 │
├─────────────────────────────────────────────────┤
│  Questions système                              │
│                                                 │
│  ┌─────────────────┐  ┌─────────────────┐     │
│  │ 🔴 Difficultés  │  │ 🟢 Réussites    │     │
│  │                 │  │                 │     │
│  │ ↗️ En amélioration│  │ ↘️ En baisse    │     │
│  │ 20 réponses     │  │ 20 réponses     │     │
│  └─────────────────┘  └─────────────────┘     │
│                                                 │
│  ┌─────────────────┐  ┌─────────────────┐     │
│  │ 🟠 Objectifs    │  │ 🔵 Améliorations│     │
│  │                 │  │                 │     │
│  │ → Stable        │  │ ↗️ En amélioration│     │
│  │ 20 réponses     │  │ 20 réponses     │     │
│  └─────────────────┘  └─────────────────┘     │
│                                                 │
├─────────────────────────────────────────────────┤
│  Questions ajoutées                             │
│                                                 │
│  ┌────────────────────────────────────────┐    │
│  │ Comment l'IA affecte l'autonomie ?     │    │
│  │ → Stable    20 réponses                │    │
│  │ Par Anna D. - Il y a 2 mois            │    │
│  └────────────────────────────────────────┘    │
│                                                 │
│  ┌────────────────────────────────────────┐    │
│  │ Quelles mesures d'accompagnement ?     │    │
│  │ ↗️ En amélioration    15 réponses      │    │
│  │ Par Marc L. - Il y a 1 mois            │    │
│  └────────────────────────────────────────┘    │
│                                                 │
└─────────────────────────────────────────────────┘
```

### Modal "Ajouter une question"

```
┌─────────────────────────────────────────────────┐
│ Ajouter une question collective        [✕]     │
├─────────────────────────────────────────────────┤
│                                                 │
│  Question :                                     │
│  ┌─────────────────────────────────────────┐   │
│  │ Comment évoluent nos pratiques de...   │   │
│  │                                         │   │
│  └─────────────────────────────────────────┘   │
│                                                 │
│  💡 Conseil : Posez une question ouverte qui   │
│     peut être répondue à partir des            │
│     témoignages collectifs.                    │
│                                                 │
│  Exemples :                                     │
│  • "Quelles difficultés rencontrons-nous ?"    │
│  • "Comment évolue notre charge de travail ?"  │
│  • "Quels sont nos besoins en formation ?"     │
│                                                 │
│  Fréquence d'analyse :                         │
│  [•] Hebdomadaire  [ ] Bimensuelle  [ ] Mensuelle│
│                                                 │
│  Icône (optionnel) :                           │
│  [🎯]                                           │
│                                                 │
│              [Annuler]  [Créer la question]    │
│                                                 │
└─────────────────────────────────────────────────┘
```

### Modal "Ajouter une annotation"

```
┌─────────────────────────────────────────────────┐
│ Ajouter du contexte                     [✕]     │
├─────────────────────────────────────────────────┤
│  Semaine du 17-23 mars 2025                     │
│  Difficultés : "Polarisation des rôles..."      │
│                                                 │
│  Votre annotation :                             │
│  ┌─────────────────────────────────────────┐   │
│  │ Ce pic de difficultés correspond au     │   │
│  │ lancement du nouveau CRM. La formation  │   │
│  │ prévue a été reportée.                  │   │
│  └─────────────────────────────────────────┘   │
│                                                 │
│  Type :                                         │
│  [•] Contexte  [ ] Décision  [ ] Action  [ ] Insight│
│                                                 │
│  💡 Les annotations aident à comprendre les    │
│     causes des évolutions observées.           │
│                                                 │
│              [Annuler]  [Ajouter l'annotation] │
│                                                 │
└─────────────────────────────────────────────────┘
```

---

## 🔀 Système de Fork & Analyses Multiples

### Concept

**Problème** : Une analyse automatique hebdomadaire peut manquer des événements importants, ou on veut comparer différentes périodes.

**Solution** : Permettre de "forker" ou créer de nouvelles analyses manuellement.

### Use cases

1. **Analyse événementielle** : "Que s'est-il passé le jour du lancement du CRM ?"
   - Créer une analyse pour une période spécifique (1 jour au lieu d'1 semaine)

2. **Comparaison de périodes** : "Comparer janvier vs mars"
   - Créer une analyse "agrégée" de tout janvier
   - Créer une analyse "agrégée" de tout mars
   - Comparer les deux

3. **Reanalyse avec prompt différent** : "Poser la même question mais formulée différemment"
   - Forker une analyse existante
   - Modifier légèrement la question
   - Relancer l'analyse sur les mêmes témoignages

### UI : Bouton "Nouvelle analyse"

Sur la page Timeline d'une question :

```
┌─────────────────────────────────────────────────┐
│ 🔴 Quelles sont les difficultés ?               │
│                                          [+ Nouvelle analyse]│
├─────────────────────────────────────────────────┤
│  ...timeline normale...                         │
└─────────────────────────────────────────────────┘
```

### Modal "Nouvelle analyse"

```
┌─────────────────────────────────────────────────┐
│ Créer une analyse                       [✕]     │
├─────────────────────────────────────────────────┤
│                                                 │
│  Question :                                     │
│  ┌─────────────────────────────────────────┐   │
│  │ Quelles sont les difficultés ?          │   │
│  └─────────────────────────────────────────┘   │
│                                                 │
│  Période à analyser :                          │
│  Du [17 mars 2025 ▼] au [23 mars 2025 ▼]      │
│                                                 │
│  📊 15 témoignages trouvés pour cette période   │
│                                                 │
│  [ ] Forker l'analyse de la semaine du 17 mars │
│      (créer une variation)                      │
│                                                 │
│              [Annuler]  [Lancer l'analyse]     │
│                                                 │
└─────────────────────────────────────────────────┘
```

### Backend : Fork d'analyse

```elixir
defmodule Roda.CollectiveQuestions do
  def create_manual_analysis(attrs) do
    %QuestionAnalysis{}
    |> QuestionAnalysis.changeset(%{
      collective_question_id: attrs.question_id,
      period_start: attrs.period_start,
      period_end: attrs.period_end,
      analyzed_by_user_id: attrs.user_id,
      forked_from_id: attrs.forked_from_id, # Optional
      status: "pending"
    })
    |> Repo.insert()
    |> case do
      {:ok, analysis} ->
        # Enqueue worker immédiatement
        %{
          question_id: attrs.question_id,
          analysis_id: analysis.id,
          period_start: attrs.period_start,
          period_end: attrs.period_end
        }
        |> CollectiveQuestionWorker.new()
        |> Oban.insert()

        {:ok, analysis}

      error -> error
    end
  end
end
```

### Affichage des analyses forkées

Dans la timeline, afficher différemment les analyses manuelles :

```
📅 Semaine du 17-23 mars 2025          DERNIER
...réponse automatique...

  └─ 🔀 Analyse custom par Anna D. (21 mars)
     Période : 20-21 mars uniquement
     "Focus sur le lancement CRM : ..."
     [Comparer avec analyse hebdo]
```

---

## 🚀 Phases d'implémentation

### V1 : MVP (Minimum Viable Product)
**Objectif** : Valider le concept avec les 4 questions système

**Scope** :
- ✅ Tables : `collective_questions`, `question_analyses`
- ✅ Seed des 4 questions système lors de création de projet
- ✅ Worker Oban hebdomadaire (cron lundi 9h)
- ✅ Page "Synthèse" avec grille 2x2 (sans indicateurs de tendance pour V1)
- ✅ Page "Timeline" avec scroll infini
- ✅ Calcul de distance sémantique (embeddings)

**Hors scope V1** :
- ❌ Questions custom (ajout par utilisateur)
- ❌ Indicateurs de tendance ↗️ ↘️ →
- ❌ Annotations
- ❌ Fork d'analyses
- ❌ Graphique d'évolution
- ❌ Insight automatique

**Durée estimée** : 1-2 semaines

### V2 : Tendances & Insights
**Objectif** : Ajouter les indicateurs de tendance et insights automatiques

**Scope** :
- ✅ Indicateurs de tendance (↗️ ↘️ →) sur tableau de bord
- ✅ Calcul de tendance via `TrendAnalyzer.calculate_trend/2`
- ✅ Insight automatique généré par LLM
- ✅ Mini-graphique d'évolution sur page Timeline
- ✅ Badge "DERNIER" sur réponse la plus récente

**Durée estimée** : 1 semaine

### V3 : Questions Custom & Annotations
**Objectif** : Permettre aux utilisateurs d'ajouter leurs questions et annoter

**Scope** :
- ✅ UI "Ajouter une question" (modal)
- ✅ Validation : question déjà existante ?
- ✅ Page "Questions" listant toutes les questions
- ✅ Distinction visuelle système vs custom
- ✅ Table `analysis_annotations`
- ✅ UI "Ajouter une annotation" sur chaque analyse
- ✅ Affichage des annotations dans la timeline

**Durée estimée** : 1-2 semaines

### V4 : Fork & Analyses Avancées
**Objectif** : Analyses manuelles, fork, comparaison de périodes

**Scope** :
- ✅ Bouton "Nouvelle analyse" sur page Timeline
- ✅ Modal pour sélectionner période custom
- ✅ Fork d'analyses (champ `forked_from_id`)
- ✅ Enqueue manuel du worker
- ✅ Affichage différencié des analyses manuelles
- ✅ Mode "Comparaison" côte-à-côte (optionnel)

**Durée estimée** : 1-2 semaines

### V5+ : Features Avancées (Roadmap)
**Nice to have** :
- Export PDF "Rapport d'évolution T1 2025"
- Alertes automatiques "⚠️ Nouvelle tendance détectée"
- Analyse de sentiment (positif/négatif/neutre)
- Filtres temporels avancés ("Voir T1 2025", "Comparer Q1 vs Q2")
- Partage externe sécurisé (lien public anonymisé)
- Intégration notifications (email/Slack) pour nouvelles analyses

---

## 🧪 User Stories & Scénarios

### User Story 1 : DRH veut suivre l'impact d'une formation

**Persona** : Marie, DRH chez TechCorp

**Contexte** : TechCorp a lancé une formation IA le 1er février. Marie veut savoir si ça a réduit les craintes des salariés.

**Scénario** :
1. Marie se connecte et va sur `/projects/techcorp/synthesis`
2. Elle voit la grille avec "🔴 Difficultés" qui affiche ↗️ (amélioration)
3. Elle clique sur "Voir l'évolution"
4. Sur la timeline, elle voit :
   - **Fin janvier** : "Craintes sur l'emploi, manque de formation..."
   - **Mi-février** : "Formation IA appréciée, mais encore des questions..."
   - **Fin février** : "Les craintes ont diminué, meilleure compréhension..."
5. Elle ajoute une annotation sur l'analyse de mi-février : "✍️ Formation IA lancée le 1er février"
6. Elle partage le lien de la timeline avec la direction

**Résultat** : Marie a la preuve objective que la formation a eu un impact positif, sans avoir interrogé directement les salariés.

### User Story 2 : Manager veut anticiper un problème émergent

**Persona** : Thomas, Manager Tech

**Contexte** : Thomas voit sur le tableau de bord "🔴 Difficultés ↘️" (en dégradation).

**Scénario** :
1. Thomas clique sur "Voir l'évolution" pour comprendre
2. Il voit sur la timeline que depuis 3 semaines, les mentions de "charge de travail" augmentent
3. L'insight automatique dit : "La charge mentale augmente depuis le lancement du projet Phoenix (+30% de mentions)"
4. Thomas crée une nouvelle question custom : "Quel est l'impact du projet Phoenix sur l'équilibre vie pro/perso ?"
5. Le lundi suivant, la première réponse arrive automatiquement
6. Thomas utilise ces données pour ajuster la roadmap et répartir la charge

**Résultat** : Thomas anticipe un burnout potentiel grâce aux signaux faibles captés par le système.

### User Story 3 : Analyste veut comparer deux périodes

**Persona** : Sophie, Analyste RH

**Contexte** : Sophie prépare un rapport annuel et veut comparer Q1 vs Q2.

**Scénario** :
1. Sophie va sur `/projects/company/questions`
2. Elle clique sur "🔴 Difficultés"
3. Elle clique sur "Nouvelle analyse"
4. Elle sélectionne période : "1er janvier - 31 mars 2025"
5. Le système crée une analyse agrégée de Q1
6. Elle refait la même chose pour Q2 (1er avril - 30 juin)
7. Elle compare les deux analyses côte-à-côte
8. Elle exporte en PDF pour son rapport

**Résultat** : Sophie a des données objectives sur l'évolution trimestrielle, sans questionnaire fastidieux.

### User Story 4 : CEO veut un tableau de bord exécutif

**Persona** : Jean, CEO

**Contexte** : Jean veut un coup d'œil rapide sur "l'état d'esprit" de l'entreprise.

**Scénario** :
1. Jean se connecte chaque lundi matin
2. Il va directement sur `/projects/company/synthesis`
3. En 10 secondes, il voit les 4 métriques avec indicateurs de tendance
4. Cette semaine : 🔴↗️ 🟢↘️ 🟠→ 🔵↗️
5. Il clique sur "🟢 Réussites ↘️" car ça baisse
6. Il lit la dernière réponse et voit l'insight : "Les gains de productivité liés à l'IA stagnent depuis 3 semaines"
7. Il envoie un message à sa DRH : "On dirait qu'on plafonne sur l'IA, on en parle ?"

**Résultat** : Jean pilote l'entreprise avec des données qualitatives continues, pas juste des KPI chiffrés.

---

## 📚 Nomenclature & Glossaire

- **Question collective** : Question posée sur les témoignages collectifs (ex: "Quelles difficultés ?")
- **Question système** : Une des 4 questions créées automatiquement (difficultés, réussites, objectifs, améliorations)
- **Question custom** : Question ajoutée par un utilisateur
- **Analyse** : Réponse générée par le LLM pour une question à une période donnée
- **Période** : Plage temporelle analysée (par défaut : 1 semaine, du lundi au dimanche)
- **Tendance** : Évolution entre deux analyses successives (↗️ amélioration, ↘️ dégradation, → stable)
- **Distance sémantique** : Mesure de similarité entre deux embeddings (cosine distance)
- **Insight** : Résumé automatique de l'évolution généré par LLM
- **Annotation** : Contexte ajouté manuellement par un utilisateur sur une analyse
- **Fork** : Création d'une nouvelle analyse basée sur une existante (pour comparaison ou reanalyse)
- **Analyse automatique** : Analyse lancée par le worker Oban chaque lundi
- **Analyse manuelle** : Analyse lancée manuellement par un utilisateur (période custom)

---

## 🔐 Permissions & Sécurité

### Qui peut quoi ?

| Action | Admin Projet | Membre Projet | Externe |
|--------|-------------|---------------|---------|
| Voir synthèse | ✅ | ✅ | ❌ |
| Voir timeline question | ✅ | ✅ | ❌ |
| Ajouter question custom | ✅ | ✅ | ❌ |
| Désactiver question custom | ✅ | ✅ (seulement si créateur) | ❌ |
| Désactiver question système | ✅ | ❌ | ❌ |
| Ajouter annotation | ✅ | ✅ | ❌ |
| Modifier annotation | ✅ | ✅ (seulement si créateur) | ❌ |
| Créer analyse manuelle | ✅ | ✅ | ❌ |
| Exporter PDF | ✅ | ✅ | ❌ |

### Règles métier

1. **Questions système non supprimables** : Les 4 questions système ne peuvent pas être supprimées, seulement désactivées
2. **Une analyse par période** : Une question ne peut avoir qu'une seule analyse automatique par période
3. **Annotations publiques** : Toutes les annotations sont visibles par tous les membres du projet
4. **Fork limité** : Maximum 10 analyses manuelles par question par mois (éviter le spam)

---

## 📊 KPIs du système lui-même

Pour mesurer l'adoption et l'utilité des questions collectives :

1. **Taux d'utilisation** : % de projets avec au moins 1 vue sur la synthèse par semaine
2. **Engagement** : Nombre moyen d'annotations par analyse
3. **Adoption questions custom** : Nombre moyen de questions custom par projet
4. **Utilité perçue** : Feedback utilisateur (à implémenter : pouce 👍/👎 sur analyses)
5. **Temps de consultation** : Durée moyenne passée sur les pages Timeline
6. **Analyses manuelles** : Nombre de fork/analyses manuelles créées (indicateur de besoin)

---

## 💡 Idées pour amélioration continue

### Futures itérations possibles

1. **Analyse multi-projets** : Permettre d'agréger les analyses de plusieurs projets d'une organisation
2. **Benchmark inter-organisations** : Comparer les tendances avec d'autres organisations (anonymisé)
3. **IA proactive** : Le système détecte automatiquement les anomalies et envoie des alertes
4. **Questions suggérées** : Le LLM propose de nouvelles questions pertinentes basées sur les témoignages
5. **Analyse vocale** : Transcrire et analyser des témoignages audio/vidéo
6. **Timeline visuelle** : Graphique interactif plus riche (zoom, filtres, sélection de périodes)
7. **Collaboration** : Permettre de répondre aux analyses (commentaires threadés)
8. **Intégration Slack/Teams** : Bot qui envoie la synthèse hebdomadaire automatiquement
9. **Mode "Conseil mixte"** : Vue dédiée pour les instances représentatives du personnel
10. **Export données** : API pour extraire les données et les analyser dans des outils BI externes

---

## 🎯 Conclusion

Ce système de Questions Collectives transforme les témoignages individuels en intelligence collective continue. Au lieu d'interroger explicitement les personnes, nous analysons ce qu'elles disent spontanément pour extraire des tendances objectives.

**Valeur ajoutée principale** :
- 🧠 **Moins de biais** : Pas de désirabilité sociale dans les réponses
- ⏱️ **Temps réel** : Évolution continue, pas de questionnaire annuel
- 📈 **Dynamique** : Comprendre les tendances, pas juste l'état actuel
- 🎯 **Actionnable** : Annotations permettent de lier insights et actions

**Next step** : Commencer par V1 (MVP avec les 4 questions système) pour valider l'approche, puis itérer selon les retours utilisateurs.
