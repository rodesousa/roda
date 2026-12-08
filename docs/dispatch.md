# CustomEvent & dispatchEvent en JavaScript

## Le problème

Tu as deux composants JS qui ne se connaissent pas :

```
┌─────────────┐          ???          ┌─────────────┐
│  Composant A │  ──────────────────►  │  Composant B │
│  (FranceMap) │                       │  (AgGrid)    │
└─────────────┘                        └─────────────┘
```

Comment les faire communiquer sans créer de dépendance directe ?

---

## La solution : Le pattern Pub/Sub du browser

Le browser a un système d'événements natif. Tu le connais déjà :

```javascript
button.addEventListener("click", () => console.log("cliqué !"))
```

Mais tu peux aussi **créer tes propres événements** !

---

## 1. CustomEvent - Créer un événement

```javascript
// Syntaxe
const event = new CustomEvent(nomEvenement, options)
```

### Exemple simple

```javascript
const event = new CustomEvent("mon-evenement")
```

### Avec des données

```javascript
const event = new CustomEvent("user-selected", {
  detail: {
    userId: 42,
    userName: "Alice"
  }
})
```

> 💡 **`detail`** est la propriété standard pour passer des données. C'est une convention du browser.

---

## 2. dispatchEvent - Émettre l'événement

```javascript
// Syntaxe
element.dispatchEvent(event)
```

### Sur quel élément ?

| Cible | Usage |
|-------|-------|
| `window` | Communication globale (recommandé pour hooks séparés) |
| `document` | Alternative à window |
| `element` | Communication locale (parent/enfant) |

### Exemple complet - Émetteur

```javascript
// Dans FranceMap, quand on clique sur un département
function emitDepartmentClick(name, code) {
  const event = new CustomEvent("department-selected", {
    detail: { name, code }
  })

  window.dispatchEvent(event)
}
```

---

## 3. addEventListener - Écouter l'événement

```javascript
// Syntaxe
element.addEventListener(nomEvenement, callback)
```

### Exemple complet - Récepteur

```javascript
// Dans AgGrid, au montage du composant
window.addEventListener("department-selected", (event) => {
  console.log("Département reçu :", event.detail.name)
  console.log("Code :", event.detail.code)

  // Faire quelque chose avec les données...
})
```

---

## 4. removeEventListener - Nettoyer (important !)

Quand ton composant est détruit, **retire le listener** pour éviter les fuites mémoire :

```javascript
// Garder une référence à la fonction
const handleDepartment = (event) => {
  console.log(event.detail)
}

// Au montage
window.addEventListener("department-selected", handleDepartment)

// À la destruction
window.removeEventListener("department-selected", handleDepartment)
```

> ⚠️ **Attention** : `removeEventListener` a besoin de la **même référence** de fonction.
> Une arrow function inline ne marchera pas !

```javascript
// ❌ NE FONCTIONNE PAS
window.addEventListener("foo", (e) => console.log(e))
window.removeEventListener("foo", (e) => console.log(e))  // Différente fonction !

// ✅ FONCTIONNE
const handler = (e) => console.log(e)
window.addEventListener("foo", handler)
window.removeEventListener("foo", handler)  // Même référence
```

---

## 5. Comparaison avec Elixir

| JavaScript | Elixir |
|------------|--------|
| `new CustomEvent("name", {detail: data})` | `{:name, data}` (message) |
| `window.dispatchEvent(event)` | `Phoenix.PubSub.broadcast(topic, message)` |
| `window.addEventListener("name", fn)` | `Phoenix.PubSub.subscribe(topic)` |
| `window.removeEventListener("name", fn)` | Automatique (process meurt) |

C'est le même pattern **Pub/Sub** :
- Un émetteur publie sans savoir qui écoute
- Des récepteurs s'abonnent sans savoir qui émet
- Découplage total !

---

## 6. Pattern complet pour tes hooks LiveView

### Émetteur (FranceMap)

```javascript
const FranceMap = {
  mounted() {
    // ... setup ...
  },

  emitSelection(name, code) {
    window.dispatchEvent(
      new CustomEvent("department-selected", {
        detail: { name, code }
      })
    )
  },

  // Dans le handler de click D3 :
  // .on("click", (event, d) => {
  //   this.emitSelection(d.properties.nom, d.properties.code)
  // })
}
```

### Récepteur (AgGrid)

```javascript
const AgGridHook = {
  mounted() {
    // ... setup grid ...

    // Garder la référence pour cleanup
    this.handleDepartmentSelected = (event) => {
      const { name, code } = event.detail
      this.filterByDepartment(name)
    }

    window.addEventListener("department-selected", this.handleDepartmentSelected)
  },

  filterByDepartment(name) {
    // Utiliser l'API AG Grid pour filtrer...
  },

  destroyed() {
    // Cleanup !
    window.removeEventListener("department-selected", this.handleDepartmentSelected)
  }
}
```

---

## 7. Débugger les CustomEvents

Ouvre la console du browser et tape :

```javascript
// Écouter tous les événements "department-selected"
window.addEventListener("department-selected", (e) => {
  console.log("🔔 Event reçu:", e.detail)
})
```

Puis déclenche l'événement manuellement :

```javascript
window.dispatchEvent(
  new CustomEvent("department-selected", {
    detail: { name: "Moselle", code: "57" }
  })
)
```

Tu devrais voir le log apparaître !

---

## 8. Bonnes pratiques

### Nommage des événements

```javascript
// ✅ Bon - descriptif, avec namespace
"map:department-selected"
"grid:filter-applied"
"auth:user-logged-in"

// ❌ Éviter - trop générique
"click"
"update"
"change"
```

### Structure du detail

```javascript
// ✅ Bon - objet avec propriétés nommées
detail: {
  departmentName: "Moselle",
  departmentCode: "57"
}

// ❌ Éviter - valeurs positionnelles
detail: ["Moselle", "57"]
```

### Typage (TypeScript)

```typescript
// Définir une interface pour l'événement
interface DepartmentSelectedEvent extends CustomEvent {
  detail: {
    name: string
    code: string
  }
}

// Utilisation typée
window.addEventListener("department-selected", (event: DepartmentSelectedEvent) => {
  event.detail.name  // ✅ Autocomplete !
})
```

---

## Résumé

```
┌─────────────┐                              ┌─────────────┐
│  Émetteur   │                              │  Récepteur  │
├─────────────┤                              ├─────────────┤
│             │   new CustomEvent("x", {     │             │
│  DispatchE  │ ───── detail: {...} }) ────► │  addEventListener │
│             │                              │  ("x", fn)  │
│             │         window               │             │
└─────────────┘                              └─────────────┘
                                                    │
                                                    ▼
                                             event.detail
                                             contient tes
                                               données
```

1. **Créer** : `new CustomEvent("nom", { detail: data })`
2. **Émettre** : `window.dispatchEvent(event)`
3. **Écouter** : `window.addEventListener("nom", handler)`
4. **Nettoyer** : `window.removeEventListener("nom", handler)`

---

## Exercice

Maintenant, essaie d'implémenter la communication entre `FranceMap` et `AgGridHook` !

1. Dans `france_map.ts`, émets un événement quand on clique sur un département
2. Dans `aggrid.ts`, écoute cet événement et utilise `gridApi` pour filtrer
3. N'oublie pas le cleanup dans `destroyed()` !
