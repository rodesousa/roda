# Architecture d'Analyse Longitudinale des Témoignages

## Problématique

Au fil du temps, le volume de témoignages augmente exponentiellement. La question centrale : **comment analyser l'évolution sans perdre le contexte ni exploser les coûts ?**

## Options d'architecture

### ❌ Option 1 : Un prompt par mois (analyse des témoignages bruts)

**Avantages :**
- ✅ Granularité fine, aucune perte de détail
- ✅ Détection de signaux faibles
- ✅ Citations directes préservées
- ✅ Pas de "telephone game" (analyse d'analyse)

**Inconvénients :**
- ❌ Explosion du contexte (100 témoignages/mois × 12 mois = impossible)
- ❌ Coût tokens exponentiel
- ❌ Pas de vision tendance long terme
- ❌ Nécessite méta-analyse manuelle après

---

### ❌ Option 2 : Prompt avec analyses agrégées (analyse des analyses)

**Avantages :**
- ✅ Vision d'ensemble long terme
- ✅ Économie de tokens massive
- ✅ Tendances macro détectables

**Inconvénients :**
- ❌ **Perte de nuance critique** (analyse d'analyse = déformation)
- ❌ Biais de confirmation (LLM renforce les patterns déjà identifiés)
- ❌ Impossible de revenir au détail
- ❌ Citations perdues

---

### ✅ Option 3 : Approche HYBRIDE (recommandée)

#### Architecture en niveaux

```
Niveau 1 : MENSUEL (détail)
├─ Témoignages bruts du mois
├─ Analyse détaillée avec thèmes + sentiment + citations
└─ Stockage structuré (JSON)

Niveau 2 : TRIMESTRIEL (tendances)
├─ 3 derniers rapports mensuels
├─ Sélection de citations clés
└─ Méta-analyse : évolutions, alertes, tendances

Niveau 3 : ANNUEL (stratégique)
├─ 4 rapports trimestriels
├─ Top 10 citations les plus significatives
└─ Bilan QVCT + recommandations stratégiques
```

#### Exemple d'implémentation

**Mois 1 (Janvier) :**
```elixir
prompt = """
Analysez ces #{count} témoignages de janvier 2025.
Identifiez thèmes, sentiment, intensité, citations clés.
"""
# Résultat stocké en JSON structuré
```

**Trimestre 1 (fin Mars) :**
```elixir
prompt = """
Voici 3 analyses mensuelles :

Janvier : #{json_jan}
Février : #{json_fev}
Mars : #{json_mar}

+ Citations les plus significatives :
#{top_citations}

Identifiez :
1. Tendances sur 3 mois
2. Thèmes qui s'intensifient/disparaissent
3. Alertes QVCT urgentes
"""
```

---

### 🚀 Option 4 : RAG intelligent (scalabilité maximale)

Pour un **très grand volume** de témoignages, la meilleure approche est le RAG.

#### Architecture RAG

```
┌─────────────────────────────────────┐
│  Base vectorielle (embeddings)     │
│  - Tous les témoignages bruts      │
│  - Métadonnées : date, service...  │
└─────────────────────────────────────┘
              ↓
┌─────────────────────────────────────┐
│  Recherche sémantique ciblée        │
│  "Témoignages sur autonomie"       │
│  "Témoignages mars-mai 2025"       │
└─────────────────────────────────────┘
              ↓
┌─────────────────────────────────────┐
│  Analyse LLM sur subset pertinent   │
│  (50-100 témoignages max)          │
└─────────────────────────────────────┘
```

**Avantages :**
- ✅ Scalable à l'infini
- ✅ Analyse toujours sur données brutes (pas d'analyses d'analyses)
- ✅ Requêtes thématiques ("comment évolue la surveillance ?")
- ✅ Fenêtres temporelles dynamiques

**Note :** L'architecture existante avec Memgraph + embeddings est déjà prête pour cette approche.

#### Exemple d'implémentation RAG

```elixir
defmodule Roda.Questions.LongitudinalAnalysis do
  @doc """
  Analyzes the evolution of a specific theme over time using semantic search.

  ## Example

      iex> LongitudinalAnalysis.analyze_theme_evolution("autonomie", ~D[2025-01-01], ~D[2025-06-30])
      {:ok, %{evolution: "dégradation", intensity_trend: [7.2, 7.8, 8.2, 8.5, 8.7, 8.9]}}
  """
  def analyze_theme_evolution(theme, start_date, end_date) do
    # 1. Recherche sémantique
    testimonies = Memgraph.search_similar(theme,
      start_date: start_date,
      end_date: end_date,
      limit: 100
    )

    # 2. Grouper par mois
    by_month = group_by_month(testimonies)

    # 3. Analyse comparative
    prompt = build_evolution_prompt(theme, by_month)
    LLM.analyze(prompt)
  end

  defp group_by_month(testimonies) do
    Enum.group_by(testimonies, fn t ->
      Date.beginning_of_month(t.inserted_at)
    end)
  end

  defp build_evolution_prompt(theme, by_month) do
    """
    Analysez l'évolution du thème "#{theme}" sur ces périodes :

    #{format_monthly_testimonies(by_month)}

    Identifiez :
    1. Tendance générale (amélioration/dégradation/stable)
    2. Points d'inflexion
    3. Intensité sur échelle 1-10 par mois
    4. Citations les plus représentatives
    """
  end
end
```

---

## Stockage structuré des analyses

Pour que l'approche hybride fonctionne, chaque analyse mensuelle doit être stockée en JSON structuré :

```json
{
  "period": "2025-01",
  "testimonies_count": 47,
  "themes": [
    {
      "name": "Autonomie",
      "intensity": 8.2,
      "sentiment": "négatif",
      "evolution": "dégradation",
      "affected_count": 32,
      "key_citations": [
        "certains collègues semblent moins enclins à prendre des initiatives"
      ]
    },
    {
      "name": "Surveillance",
      "intensity": 7.5,
      "sentiment": "négatif",
      "evolution": "intensification",
      "affected_count": 28,
      "key_citations": [
        "peur de se tromper devant la machine"
      ]
    }
  ],
  "alerts": [
    {
      "level": "high",
      "type": "fracture_equipe",
      "description": "Fracture d'équipe détectée entre adaptateurs rapides et résistants"
    }
  ],
  "summary": "Phase de désenchantement pragmatique",
  "metadata": {
    "analyzed_at": "2025-01-31T10:00:00Z",
    "model": "claude-sonnet-4-5",
    "version": "1.0"
  }
}
```

### Schéma de base de données

```elixir
defmodule Roda.Analyses.MonthlyAnalysis do
  use Ecto.Schema

  schema "monthly_analyses" do
    field :period, :date  # Premier jour du mois
    field :testimonies_count, :integer
    field :themes, {:array, :map}  # JSON structuré
    field :alerts, {:array, :map}
    field :summary, :string
    field :metadata, :map

    belongs_to :organization, Roda.Organizations.Organization
    belongs_to :project, Roda.Organizations.Project

    timestamps()
  end
end
```

---

## Stratégie recommandée

### Court terme (< 6 mois de données)

**Approche Hybride niveau 1 + 2**

1. **Mensuel** : Analyse détaillée de tous les témoignages du mois
2. **Trimestriel** : Méta-analyse des 3 rapports mensuels + citations clés
3. **Stockage** : JSON structuré dans la base de données

### Long terme (> 6 mois de données)

**RAG intelligent**

1. Tous les témoignages restent dans Memgraph avec embeddings
2. Recherche sémantique par thème et période
3. Analyse LLM sur subsets pertinents (50-100 témoignages)
4. Possibilité de requêtes ad-hoc ("Comment évolue l'autonomie sur 12 mois ?")

---

## Exemple de prompt pour analyse temporelle

### Prompt mensuel (niveau 1)

```elixir
"""
Analysez ces témoignages collectés en #{month_name} #{year}.

## Témoignages (#{count})

#{testimonies}

## Analyse attendue

Produisez un JSON structuré avec :

{
  "themes": [
    {
      "name": "nom du thème",
      "intensity": 1-10,
      "sentiment": "positif/négatif/neutre",
      "affected_count": nombre estimé,
      "key_citations": ["citation 1", "citation 2"]
    }
  ],
  "alerts": [
    {
      "level": "low/medium/high",
      "type": "type d'alerte",
      "description": "description"
    }
  ],
  "summary": "résumé en 2-3 phrases"
}

Concentrez-vous sur :
- Les thèmes QVCT : autonomie, reconnaissance, relations, charge, sens du travail
- Les signaux de risques psychosociaux
- Les évolutions par rapport aux normes du secteur
"""
```

### Prompt trimestriel (niveau 2)

```elixir
"""
Analysez l'évolution sur le trimestre Q#{quarter} #{year}.

## Analyses mensuelles

### #{month1}
#{json_month1}

### #{month2}
#{json_month2}

### #{month3}
#{json_month3}

## Citations les plus significatives
#{top_citations}

## Analyse attendue

1. **Tendances sur 3 mois** : Pour chaque thème, identifiez :
   - Évolution (amélioration/dégradation/stable/nouveau/disparu)
   - Intensité de l'évolution
   - Points d'inflexion

2. **Alertes QVCT urgentes** :
   - Risques psychosociaux émergents
   - Dégradations critiques
   - Fractures sociales

3. **Recommandations priorisées** :
   - Actions immédiates (< 1 mois)
   - Actions court terme (1-3 mois)
   - Actions structurelles (> 3 mois)

4. **Métriques** :
   - Thèmes en amélioration : X
   - Thèmes en dégradation : Y
   - Nouveaux risques : Z
"""
```

---

## Implémentation dans le code existant

### Fichiers à modifier/créer

```
lib/roda/analyses.ex                          # Context principal
lib/roda/analyses/monthly_analysis.ex         # Schema
lib/roda/analyses/longitudinal_analyzer.ex    # Logique d'analyse temporelle
lib/roda/workers/monthly_analysis_worker.ex   # Job Oban mensuel
priv/repo/migrations/xxx_add_monthly_analyses.exs
```

### Exemple de worker

```elixir
defmodule Roda.Workers.MonthlyAnalysisWorker do
  use Oban.Worker, queue: :analysis, max_attempts: 3

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"project_id" => project_id, "period" => period}}) do
    # 1. Récupérer tous les témoignages du mois
    testimonies = Roda.Questions.list_testimonies_for_period(project_id, period)

    # 2. Générer le prompt
    prompt = build_monthly_prompt(testimonies, period)

    # 3. Appeler le LLM
    {:ok, analysis_json} = Roda.LLM.analyze(prompt)

    # 4. Parser et stocker
    {:ok, parsed} = Jason.decode(analysis_json)

    Roda.Analyses.create_monthly_analysis(%{
      project_id: project_id,
      period: period,
      testimonies_count: length(testimonies),
      themes: parsed["themes"],
      alerts: parsed["alerts"],
      summary: parsed["summary"]
    })
  end

  # Scheduler : dernier jour du mois
  def schedule_monthly_analyses do
    projects = Roda.Projects.list_active_projects()
    period = Date.beginning_of_month(Date.utc_today())

    Enum.each(projects, fn project ->
      %{project_id: project.id, period: period}
      |> __MODULE__.new(scheduled_at: end_of_month())
      |> Oban.insert()
    end)
  end
end
```

---

## Avantages de cette architecture

1. **Scalabilité** : Fonctionne avec 10 ou 10 000 témoignages
2. **Coût maîtrisé** : Analyse uniquement ce qui est pertinent
3. **Flexibilité** : Requêtes ad-hoc possibles
4. **Traçabilité** : Historique complet des analyses
5. **Pas de perte** : Témoignages bruts toujours accessibles
6. **Vision multi-échelle** : Du détail mensuel à la tendance annuelle

---

## Métriques à suivre

- **Coût par analyse** : Tokens utilisés × prix
- **Temps de traitement** : Par niveau d'analyse
- **Pertinence** : Feedback utilisateurs sur les analyses
- **Couverture** : % de témoignages analysés
- **Latence** : Délai entre témoignage et inclusion dans analyse

---

## Évolutions futures possibles

1. **Analyse temps réel** : Alertes immédiates sur signaux critiques
2. **Comparaison inter-projets** : Benchmarking entre organisations
3. **Prédiction** : ML pour anticiper les évolutions
4. **Visualisations** : Dashboards d'évolution temporelle
5. **Export réglementaire** : Format DUERP, rapport CSE
