# Architecture Infographies - Analyses LLM

## 🎯 Approche : Templates + LLM Structure

### Vue d'ensemble

Plutôt que de faire générer du code HTML/CSS par le LLM, on utilise :
1. **Templates HTML/CSS prédéfinis** (contrôlés, maintenables)
2. **LLM génère du JSON structuré** (données uniquement)
3. **Frontend injecte les données dans les templates**

---

## Architecture en 3 couches

### 1️⃣ LLM analyse → Génère JSON structuré

Le LLM retourne deux choses :
- Le texte markdown (comme actuellement)
- Un JSON avec les visualisations possibles

**Exemple de JSON généré :**

```json
{
  "visualizations": [
    {
      "type": "stat_cards",
      "title": "Effets positifs de l'IA",
      "cards": [
        {"icon": "🎯", "label": "Réduction charge cognitive", "value": "80%"},
        {"icon": "✓", "label": "Amélioration précision", "value": "65%"},
        {"icon": "🎯", "label": "Opportunités recentrage", "value": "70%"}
      ]
    },
    {
      "type": "comparison",
      "title": "Risques vs Opportunités",
      "items": [
        {"side": "risk", "text": "Dépossession expertise", "severity": "high"},
        {"side": "risk", "text": "Érosion des compétences", "severity": "medium"},
        {"side": "opportunity", "text": "Temps pour tâches stratégiques", "impact": "high"},
        {"side": "opportunity", "text": "Amélioration précision", "impact": "high"}
      ]
    },
    {
      "type": "key_points",
      "title": "Points clés à retenir",
      "points": [
        "L'IA agit comme un assistant, pas un juge",
        "Nécessité de maintenir l'expertise humaine",
        "Importance de définir les responsabilités"
      ]
    }
  ]
}
```

---

### 2️⃣ Templates HTML/CSS prédéfinis

On crée des composants Phoenix réutilisables.

#### Template "Stat Cards"

```heex
defmodule RodaWeb.Visualizations.StatCards do
  use Phoenix.Component

  attr :data, :map, required: true

  def stat_cards(assigns) do
    ~H"""
    <div class="mb-8">
      <h3 class="text-xl font-semibold mb-4">{@data.title}</h3>
      <div class="grid grid-cols-2 md:grid-cols-4 gap-4">
        <%= for card <- @data.cards do %>
          <div class="stat bg-base-200 rounded-lg shadow-md">
            <div class="stat-figure text-4xl">{card.icon}</div>
            <div class="stat-value text-primary">{card.value}</div>
            <div class="stat-desc text-sm">{card.label}</div>
          </div>
        <% end %>
      </div>
    </div>
    """
  end
end
```

#### Template "Comparison" (Risques vs Opportunités)

```heex
defmodule RodaWeb.Visualizations.Comparison do
  use Phoenix.Component

  attr :data, :map, required: true

  def comparison(assigns) do
    ~H"""
    <div class="mb-8">
      <h3 class="text-xl font-semibold mb-4">{@data.title}</h3>
      <div class="grid grid-cols-1 md:grid-cols-2 gap-4">
        <div class="card bg-error/10 border border-error/30">
          <div class="card-body">
            <h4 class="card-title text-error">⚠️ Risques</h4>
            <%= for item <- Enum.filter(@data.items, & &1.side == "risk") do %>
              <div class="flex items-start gap-2 mb-2">
                <span class="text-error">•</span>
                <p class="text-sm">{item.text}</p>
              </div>
            <% end %>
          </div>
        </div>

        <div class="card bg-success/10 border border-success/30">
          <div class="card-body">
            <h4 class="card-title text-success">✓ Opportunités</h4>
            <%= for item <- Enum.filter(@data.items, & &1.side == "opportunity") do %>
              <div class="flex items-start gap-2 mb-2">
                <span class="text-success">•</span>
                <p class="text-sm">{item.text}</p>
              </div>
            <% end %>
          </div>
        </div>
      </div>
    </div>
    """
  end
end
```

#### Template "Key Points"

```heex
defmodule RodaWeb.Visualizations.KeyPoints do
  use Phoenix.Component

  attr :data, :map, required: true

  def key_points(assigns) do
    ~H"""
    <div class="mb-8">
      <h3 class="text-xl font-semibold mb-4">{@data.title}</h3>
      <div class="alert alert-info">
        <svg xmlns="http://www.w3.org/2000/svg" fill="none" viewBox="0 0 24 24" class="stroke-current shrink-0 w-6 h-6">
          <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M13 16h-1v-4h-1m1-4h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z"></path>
        </svg>
        <ul class="list-disc ml-6">
          <%= for point <- @data.points do %>
            <li class="mb-1">{point}</li>
          <% end %>
        </ul>
      </div>
    </div>
    """
  end
end
```

---

### 3️⃣ Hook Phoenix injecte les données

**Frontend Hook JavaScript :**

```javascript
// assets/js/hooks/visualizations.js
export const Visualizations = {
  mounted() {
    this.render()
  },

  updated() {
    this.render()
  },

  render() {
    const data = JSON.parse(this.el.dataset.visualizations || "[]")

    // Envoyer au serveur pour renderer les composants
    this.pushEvent("render_visualizations", { visualizations: data })
  },
}
```

**Backend LiveView :**

```elixir
def handle_event("render_visualizations", %{"visualizations" => viz_data}, socket) do
  socket = assign(socket, :visualizations, viz_data)
  {:noreply, socket}
end
```

---

## Workflow complet

```mermaid
sequenceDiagram
    User->>LiveView: Click "Generate"
    LiveView->>Worker: Oban job (analyse_id)
    Worker->>LLM: Prompt avec conversations
    LLM-->>Worker: {markdown, visualizations_json}
    Worker->>DB: Store response_text + viz_json
    Worker->>LiveView: Broadcast update
    LiveView->>Frontend: Assign @response + @visualizations
    Frontend->>Markdown Hook: Render markdown
    Frontend->>Viz Components: Render infographies
```

---

## Types de templates recommandés

### Phase 1 - Essentiels (HTML/CSS pur)
1. **Stat Cards** - Chiffres clés avec icônes
2. **Comparison** - Risques vs Opportunités
3. **Key Points** - Points à retenir (alert box)
4. **Timeline** - Évolution temporelle

### Phase 2 - Avancé (avec Chart.js)
5. **Bar Chart** - Comparaison de valeurs
6. **Pie Chart** - Répartition
7. **Line Chart** - Tendances

---

## Exemple de prompt LLM

```
Analyse les conversations et génère une réponse en deux parties :

1. **Texte markdown** : Analyse détaillée structurée avec titres (###), listes (-), et emphases (**)

2. **JSON visualizations** : Génère des données pour des infographies selon ce format :

{
  "visualizations": [
    {
      "type": "stat_cards",
      "title": "Titre de la section",
      "cards": [
        {"icon": "emoji", "label": "Description", "value": "XX%"}
      ]
    },
    {
      "type": "comparison",
      "title": "Risques vs Opportunités",
      "items": [
        {"side": "risk", "text": "Description du risque"},
        {"side": "opportunity", "text": "Description de l'opportunité"}
      ]
    }
  ]
}

Types disponibles : stat_cards, comparison, key_points
```

---

## Migration Database

Ajouter une colonne pour stocker les visualizations :

```elixir
alter table(:question_analyse_responses) do
  add :visualizations_json, :jsonb
end

create index(:question_analyse_responses, [:visualizations_json], using: :gin)
```

---

## Avantages de cette approche

✅ **LLM fait ce qu'il sait faire** : Structurer des données
✅ **Pas de génération de code** : Juste du JSON sécurisé
✅ **Templates réutilisables** : Tu les crées une fois, utilisés partout
✅ **Maintenable** : Facile de changer le style globalement
✅ **Performant** : HTML/CSS natif pour les templates simples
✅ **Évolutif** : Ajoute Chart.js plus tard si besoin de vrais graphiques
✅ **Testable** : Les templates sont du code Phoenix standard

---

## Prochaines étapes

1. **Créer 3-4 templates de base** (stat_cards, comparison, key_points)
2. **Modifier le prompt LLM** pour générer markdown + JSON
3. **Ajouter colonne visualizations_json** en DB
4. **Créer un hook JS** pour afficher les visualizations
5. **Tester avec des vraies analyses**
6. **(Optionnel) Ajouter Chart.js** pour graphiques avancés

---

## Exemple d'utilisation dans le LiveView

```heex
<div class="mt-8">
  <div class="card bg-base-100 shadow-lg border border-base-300">
    <div class="card-body">
      <h2 class="card-title text-xl mb-4">{gettext("Analysis Results")}</h2>

      <!-- Infographies (avant le texte) -->
      <%= if @response.visualizations_json do %>
        <div class="mb-6">
          <%= for viz <- @response.visualizations_json["visualizations"] do %>
            <%= case viz["type"] do %>
              <% "stat_cards" -> %>
                <.stat_cards data={viz} />
              <% "comparison" -> %>
                <.comparison data={viz} />
              <% "key_points" -> %>
                <.key_points data={viz} />
              <% _ -> %>
                <!-- Type inconnu, ignore -->
            <% end %>
          <% end %>
        </div>
      <% end %>

      <!-- Texte markdown -->
      <div
        class="prose prose-lg max-w-none"
        phx-hook="Markdown"
        id="markdown-content"
        data-content={@response.response_text}
      >
      </div>
    </div>
  </div>
</div>
```
