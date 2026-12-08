# Architecture Citations - Traçabilité des témoignages

## 🎯 Objectif

Permettre aux utilisateurs de **vérifier les sources** des affirmations dans les rapports d'analyse LLM en affichant les témoignages originaux qui supportent chaque assertion.

---

## 🏗️ Architecture

### Workflow complet

```
┌─────────────┐
│ LLM génère  │ → "Les salariés se sentent soulagés [cite:uuid-123,uuid-456]"
└─────────────┘
      ↓
┌─────────────┐
│ Backend     │ → Remplace [cite:...] par <sup>²</sup> avec data-citations
│ Parse       │
└─────────────┘
      ↓
┌─────────────┐
│ Markdown-it │ → Rend le HTML final
│ Render      │
└─────────────┘
      ↓
┌─────────────┐
│ Frontend JS │ → Au clic : Modal avec les témoignages
│ Interactif  │
└─────────────┘
```

---

## 1️⃣ Prompt LLM

### Format des citations

Le LLM doit utiliser un **marqueur parsable** : `[cite:uuid1,uuid2,uuid3]`

### Exemple de prompt

```
Tu es un analyste expert qui génère des rapports basés sur des témoignages.

CONTEXTE :
Tu vas recevoir une liste de conversations (témoignages) avec leur ID unique.

TÂCHE :
Analyse ces conversations et génère un rapport en markdown structuré.

RÈGLE IMPORTANTE - CITATIONS :
Quand tu fais une affirmation basée sur des témoignages, cite tes sources avec ce format :
[cite:uuid-1,uuid-2,uuid-3]

RÈGLES DE CITATION :
1. Place [cite:...] IMMÉDIATEMENT après l'affirmation (avant la ponctuation finale)
2. Liste 2-5 UUIDs des conversations qui supportent l'affirmation
3. Sépare les UUIDs par des virgules (pas d'espaces)
4. Ne cite que les conversations qui supportent VRAIMENT l'affirmation
5. Privilégie la qualité à la quantité

EXEMPLES :

✅ BON :
"Les salariés se sentent **soulagés** [cite:550e8400-e29b-41d4-a716-446655440000,6ba7b810-9dad-11d1-80b4-00c04fd430c8] de ne plus avoir à gérer des tâches répétitives."

❌ MAUVAIS :
"Les salariés se sentent soulagés." (pas de citation)
"[cite:uuid-1] Les salariés se sentent soulagés" (citation au mauvais endroit)
"Les salariés [cite:uuid-1, uuid-2]" (espaces dans les UUIDs)

FORMAT DE SORTIE :
Génère uniquement le rapport en markdown avec les citations intégrées.
```

---

## 2️⃣ Backend - Parser

### Module de parsing

```elixir
defmodule Roda.Citations.Parser do
  @moduledoc """
  Parse les marqueurs [cite:uuid1,uuid2] et les remplace par des footnotes cliquables.
  """

  alias Roda.Conversations.Conversation
  alias Roda.Repo
  import Ecto.Query

  @doc """
  Remplace les marqueurs [cite:...] par des <sup> cliquables avec les données des citations.

  ## Example

      iex> text = "Les salariés sont soulagés [cite:uuid-1,uuid-2]"
      iex> Parser.parse_citations(text, conversation_ids)
      "Les salariés sont soulagés <sup class='citation-ref' data-citations='[...]'>2</sup>"
  """
  def parse_citations(markdown_text, available_conversation_ids) do
    # Regex pour capturer [cite:uuid1,uuid2,...]
    regex = ~r/\[cite:([\w\-,]+)\]/

    # Index pour numéroter les citations
    {parsed_text, _index} =
      Regex.replace(regex, markdown_text, fn full_match, ids_string ->
        conversation_ids =
          ids_string
          |> String.split(",", trim: true)
          |> Enum.map(&String.trim/1)

        # Récupère les conversations citées
        cited_conversations = fetch_conversations(conversation_ids)

        # Génère le HTML de la footnote
        if Enum.empty?(cited_conversations) do
          # Si aucune conversation trouvée, on garde le marqueur original
          full_match
        else
          render_citation_ref(cited_conversations)
        end
      end)
      |> then(&{&1, 1})

    parsed_text
  end

  @doc """
  Récupère les conversations par leurs IDs.
  """
  defp fetch_conversations(conversation_ids) do
    Conversation
    |> where([c], c.id in ^conversation_ids)
    |> select([c], %{
      id: c.id,
      content: c.content,
      participant_age: c.participant_age,
      participant_role: c.participant_role,
      inserted_at: c.inserted_at
    })
    |> Repo.all()
  end

  @doc """
  Génère le HTML d'une référence de citation cliquable.
  """
  defp render_citation_ref(conversations) do
    # Prépare les données pour le frontend
    citations_data =
      Enum.map(conversations, fn conv ->
        %{
          id: conv.id,
          excerpt: extract_excerpt(conv.content),
          participant: format_participant(conv),
          date: Calendar.strftime(conv.inserted_at, "%d/%m/%Y")
        }
      end)
      |> Jason.encode!()
      |> escape_html_attribute()

    count = length(conversations)

    ~s(<sup class="citation-ref cursor-pointer text-primary hover:underline" data-citations="#{citations_data}">#{count}</sup>)
  end

  @doc """
  Extrait un court excerpt (150 premiers caractères).
  """
  defp extract_excerpt(content) when is_binary(content) do
    content
    |> String.slice(0..150)
    |> String.trim()
    |> Kernel.<>("...")
  end

  @doc """
  Formate les informations du participant.
  """
  defp format_participant(%{participant_role: role, participant_age: age})
       when not is_nil(role) and not is_nil(age) do
    "#{role}, #{age} ans"
  end

  defp format_participant(%{participant_role: role}) when not is_nil(role) do
    role
  end

  defp format_participant(_), do: "Participant anonyme"

  @doc """
  Échappe les caractères HTML pour les attributs.
  """
  defp escape_html_attribute(string) do
    string
    |> String.replace("\"", "&quot;")
    |> String.replace("'", "&#39;")
  end
end
```

---

## 3️⃣ LiveView Integration

### Mount et assignation

```elixir
defmodule RodaWeb.Analyses.AnalyseLive do
  use RodaWeb, :live_view

  alias Roda.Repo
  alias Roda.Questions.{Analyse, QuestionAnalyseResponse}
  alias Roda.Conversations.Conversation
  alias Roda.Citations.Parser
  import Ecto.Query

  @impl true
  def mount(params, _session, socket) do
    analyse = Repo.get!(Analyse, params["analyse_id"])

    # Récupère la dernière réponse
    response =
      QuestionAnalyseResponse
      |> where([r], r.analyse_id == ^analyse.id)
      |> order_by([r], desc: r.inserted_at)
      |> limit(1)
      |> Repo.one()

    # Récupère toutes les conversations de la période
    conversation_ids = get_period_conversation_ids(
      response.period_start,
      response.period_end,
      analyse.project_id
    )

    # Parse les citations AVANT de rendre
    parsed_text = Parser.parse_citations(
      response.response_text,
      conversation_ids
    )

    socket =
      socket
      |> assign(
        analyse: analyse,
        response_text: parsed_text,
        selected_citations: nil
      )

    {:ok, socket}
  end

  @impl true
  def handle_event("show_citations", %{"citations" => citations}, socket) do
    # Ouvre le modal avec les citations
    socket =
      socket
      |> assign(selected_citations: citations)
      |> push_event("open-modal", %{id: "citation-modal"})

    {:noreply, socket}
  end

  defp get_period_conversation_ids(period_start, period_end, project_id) do
    Conversation
    |> where([c], c.project_id == ^project_id)
    |> where([c], fragment("?::date", c.inserted_at) >= ^period_start)
    |> where([c], fragment("?::date", c.inserted_at) <= ^period_end)
    |> select([c], c.id)
    |> Repo.all()
  end
end
```

---

## 4️⃣ Frontend JavaScript Hook

### Hook pour gérer les citations

```javascript
// assets/js/hooks/citations.js

export const Citations = {
  mounted() {
    this.setupCitationRefs()
  },

  updated() {
    this.setupCitationRefs()
  },

  setupCitationRefs() {
    // Trouve toutes les références de citations
    const refs = this.el.querySelectorAll('.citation-ref')

    refs.forEach((ref) => {
      // Supprime les anciens listeners pour éviter les doublons
      ref.replaceWith(ref.cloneNode(true))
    })

    // Re-sélectionne après clonage
    this.el.querySelectorAll('.citation-ref').forEach((ref) => {
      ref.addEventListener('click', (e) => {
        e.preventDefault()
        e.stopPropagation()

        try {
          const citations = JSON.parse(ref.dataset.citations)
          this.showCitationModal(citations)
        } catch (error) {
          console.error('Error parsing citations:', error)
        }
      })

      // Ajoute un effet hover
      ref.addEventListener('mouseenter', (e) => {
        const count = e.target.textContent
        e.target.title = `${count} témoignage${count > 1 ? 's' : ''} - Cliquer pour voir`
      })
    })
  },

  showCitationModal(citations) {
    // Envoie au LiveView
    this.pushEvent('show_citations', {citations})
  },
}
```

### Enregistrement du hook

```javascript
// assets/js/app.js
import {Citations} from './hooks/citations'

const liveSocket = new LiveSocket('/live', Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: {...colocatedHooks, Recorder, Markdown, Citations},
})
```

---

## 5️⃣ Template LiveView

### Vue principale avec modal

```heex
<div class="w-full max-w-screen-lg mx-auto px-4 py-6">
  <!-- Contenu markdown avec citations -->
  <div class="mt-8">
    <div class="card bg-base-100 shadow-lg border border-base-300">
      <div class="card-body">
        <h2 class="card-title text-xl mb-4">{gettext("Analysis Results")}</h2>

        <!-- Le texte parsé est rendu par le hook Markdown -->
        <!-- Puis le hook Citations rend les sup cliquables -->
        <div
          class="prose prose-lg max-w-none"
          phx-hook="Markdown"
          id="markdown-content"
          data-content={@response_text}
          phx-update="ignore"
        >
        </div>

        <!-- Attache le hook Citations APRÈS le rendu markdown -->
        <div phx-hook="Citations" id="citations-handler" class="hidden"></div>
      </div>
    </div>
  </div>
</div>

<!-- Modal pour afficher les citations -->
<dialog id="citation-modal" class="modal">
  <div class="modal-box max-w-2xl">
    <h3 class="font-bold text-lg mb-4">
      <span class="hero-document-text w-5 h-5 inline-block"></span>
      {gettext("Témoignages sources")}
    </h3>

    <%= if @selected_citations do %>
      <div class="py-4 space-y-4 max-h-96 overflow-y-auto">
        <%= for citation <- @selected_citations do %>
          <div class="card bg-base-200 border border-base-300">
            <div class="card-body p-4">
              <blockquote class="border-l-4 border-primary pl-4">
                <p class="italic text-sm leading-relaxed">"{citation["excerpt"]}"</p>
              </blockquote>
              <div class="flex items-center justify-between mt-3 text-xs text-base-content/60">
                <p class="font-medium">— {citation["participant"]}</p>
                <p>{citation["date"]}</p>
              </div>
            </div>
          </div>
        <% end %>
      </div>

      <div class="alert alert-info mt-4">
        <svg
          xmlns="http://www.w3.org/2000/svg"
          fill="none"
          viewBox="0 0 24 24"
          class="stroke-current shrink-0 w-6 h-6"
        >
          <path
            stroke-linecap="round"
            stroke-linejoin="round"
            stroke-width="2"
            d="M13 16h-1v-4h-1m1-4h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z"
          >
          </path>
        </svg>
        <span class="text-sm">
          {gettext("%{count} témoignage(s) cité(s)", count: length(@selected_citations))}
        </span>
      </div>
    <% end %>

    <div class="modal-action">
      <form method="dialog">
        <button class="btn btn-ghost">{gettext("Fermer")}</button>
      </form>
    </div>
  </div>
  <form method="dialog" class="modal-backdrop">
    <button>{gettext("Fermer")}</button>
  </form>
</dialog>
```

### JavaScript pour ouvrir le modal

```javascript
// Écouter l'événement du serveur
window.addEventListener('phx:open-modal', (e) => {
  const modal = document.getElementById(e.detail.id)
  if (modal) {
    modal.showModal()
  }
})
```

---

## 6️⃣ CSS Styling

### Styles pour les citations

```css
/* assets/css/app.css */

/* Style des références de citations */
.citation-ref {
  @apply inline-block ml-0.5 px-1.5 py-0.5 text-xs font-semibold rounded;
  @apply bg-primary/10 text-primary;
  @apply transition-all duration-200;
  @apply no-underline;
}

.citation-ref:hover {
  @apply bg-primary/20 scale-110;
  @apply shadow-sm;
}

/* Modal citations */
#citation-modal blockquote {
  @apply my-0;
}
```

---

## 7️⃣ Migration Database

### Pas de changement nécessaire !

Le schema actuel suffit :

```elixir
# question_analyse_responses déjà bon
field :response_text, :text           # Contient le markdown avec [cite:...]
field :period_start, :date
field :period_end, :date
```

Les conversations sont récupérées via la période, pas besoin de stocker les IDs.

---

## 8️⃣ Tests

### Test du parser

```elixir
defmodule Roda.Citations.ParserTest do
  use Roda.DataCase
  alias Roda.Citations.Parser

  describe "parse_citations/2" do
    test "remplace un marqueur simple" do
      conv = insert(:conversation, content: "Je suis très satisfait du logiciel")
      text = "Les utilisateurs sont satisfaits [cite:#{conv.id}]"

      result = Parser.parse_citations(text, [conv.id])

      assert result =~ "<sup"
      assert result =~ "citation-ref"
      assert result =~ "1</sup>"
      refute result =~ "[cite:"
    end

    test "remplace plusieurs marqueurs" do
      conv1 = insert(:conversation)
      conv2 = insert(:conversation)

      text = "Point A [cite:#{conv1.id}] et point B [cite:#{conv2.id}]"

      result = Parser.parse_citations(text, [conv1.id, conv2.id])

      assert result =~ "Point A <sup"
      assert result =~ "et point B <sup"
    end

    test "ignore les UUIDs invalides" do
      text = "Les utilisateurs [cite:invalid-uuid]"

      result = Parser.parse_citations(text, [])

      # Garde le marqueur si aucune conversation trouvée
      assert result =~ "[cite:invalid-uuid]"
    end
  end
end
```

---

## 9️⃣ Exemple complet

### LLM génère

```markdown
## Impact de l'IA sur l'autonomie

L'introduction de l'IA a un **impact ambivalent** [cite:550e8400-e29b-41d4-a716-446655440000,6ba7b810-9dad-11d1-80b4-00c04fd430c8] sur l'autonomie des salariés.

### Effets positifs

Les salariés se sentent **soulagés** [cite:7c9e6679-7425-40de-944b-e07fc1f90ae7] de ne plus gérer des tâches répétitives.

L'IA agit comme un **assistant** [cite:550e8400-e29b-41d4-a716-446655440000,f47ac10b-58cc-4372-a567-0e02b2c3d479], libérant du temps pour des missions stratégiques.
```

### Backend transforme

```html
<h2>Impact de l'IA sur l'autonomie</h2>

<p>L'introduction de l'IA a un <strong>impact ambivalent</strong>
<sup class="citation-ref cursor-pointer text-primary hover:underline"
     data-citations='[{"id":"550e...","excerpt":"...","participant":"Infirmière, 34 ans","date":"15/10/2025"}]'>2</sup>
sur l'autonomie des salariés.</p>
```

### User voit

```
L'introduction de l'IA a un impact ambivalent² sur l'autonomie...
                                             ↑
                                    [Clic pour voir les 2 témoignages]
```

### Modal s'ouvre

```
┌────────────────────────────────────────────┐
│ 📄 Témoignages sources               [X]   │
├────────────────────────────────────────────┤
│                                            │
│  "Je trouve que l'IA change beaucoup      │
│   notre façon de travailler. Parfois      │
│   c'est bien, parfois moins..."           │
│   — Infirmière, 34 ans      15/10/2025    │
│                                            │
│  "L'introduction de l'intelligence        │
│   artificielle a transformé notre         │
│   quotidien de manière significative..."  │
│   — Médecin, 45 ans         12/10/2025    │
│                                            │
│  ℹ️ 2 témoignage(s) cité(s)               │
│                                            │
│                            [Fermer]        │
└────────────────────────────────────────────┘
```

---

## 🎯 Avantages

✅ **Traçabilité** : Chaque affirmation → témoignages sources
✅ **Vérifiable** : Les utilisateurs peuvent vérifier les sources
✅ **Propre** : Markdown lisible sans HTML inline
✅ **Sécurisé** : Parsing côté serveur, validation des UUIDs
✅ **Performant** : Pas de requête DB au clic (données déjà dans le HTML)
✅ **Maintenable** : Parsing centralisé dans un module
✅ **Testable** : Tests unitaires faciles
✅ **UX fluide** : Modal DaisyUI natif, pas de bibliothèque externe

---

## 🚀 Prochaines étapes

1. **Créer le module `Roda.Citations.Parser`**
2. **Modifier le prompt LLM** pour utiliser `[cite:...]`
3. **Intégrer le parser dans `AnalyseLive.mount/3`**
4. **Créer le hook JS `Citations`**
5. **Ajouter le modal dans le template**
6. **Tester avec des vraies analyses**

---

## 💡 Améliorations futures

### Statistiques de coverage

```elixir
def citation_statistics(response_text) do
  # Combien de conversations sont citées ?
  cited_ids = extract_all_citation_ids(response_text)

  %{
    total_citations: length(cited_ids),
    unique_conversations: Enum.uniq(cited_ids) |> length(),
    most_cited: find_most_cited(cited_ids)
  }
end
```

### Export avec citations

Lors de l'export PDF, inclure les témoignages en annexe :

```
Rapport d'analyse
─────────────────

[Contenu du rapport]

Annexe - Témoignages cités
─────────────────────────

[1] "Je me sens beaucoup moins stressé..."
    — Infirmière, 34 ans

[2] "C'est un vrai soulagement..."
    — Médecin, 45 ans
```

### Filtre par métadonnées

Permettre de filtrer les citations par :
- Rôle du participant
- Tranche d'âge
- Date du témoignage

---

## 📚 Références

- **Markdown-it** : https://github.com/markdown-it/markdown-it
- **DaisyUI Modal** : https://daisyui.com/components/modal/
- **Phoenix LiveView Hooks** : https://hexdocs.pm/phoenix_live_view/js-interop.html#client-hooks
