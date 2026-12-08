# TypeScript pour développeurs Elixir

Un guide pratique basé sur les vrais problèmes rencontrés.

---

## Table des matières

1. [Lire une signature de type](#1-lire-une-signature-de-type)
2. [Types de base](#2-types-de-base)
3. [Union types (le `|`)](#3-union-types-le-)
4. [Fonctions et le `=>`](#4-fonctions-et-le-)
5. [Generics (les `T`, `TModel`, etc.)](#5-generics-les-t-tmodel-etc)
6. [Interfaces et objets](#6-interfaces-et-objets)
7. [Le problème du `this`](#7-le-problème-du-this)
8. [Typer les événements](#8-typer-les-événements)
9. [Pièges courants](#9-pièges-courants)

---

## 1. Lire une signature de type

### Structure de base

```typescript
nomFonction = (param1: Type1, param2: Type2) => ReturnType
              └──────── paramètres ────────┘    └─ retour ─┘
```

### Comparaison Elixir ↔ TypeScript

```elixir
# Elixir @spec
@spec set_filter(column :: String.t(), model :: map() | nil) :: :ok
```

```typescript
// TypeScript
setFilter = (column: string, model: object | null) => void
```

### Comment identifier une fonction ?

| Syntaxe | C'est quoi ? |
|---------|--------------|
| `name: string` | Variable de type string |
| `name: () => string` | Fonction qui retourne string |
| `name: (x: number) => string` | Fonction avec paramètre |

**La clé : le `=>` dans le type indique une fonction.**

---

## 2. Types de base

| TypeScript | Elixir | Exemple |
|------------|--------|---------|
| `string` | `String.t()` | `"hello"` |
| `number` | `integer()` ou `float()` | `42`, `3.14` |
| `boolean` | `boolean()` | `true`, `false` |
| `null` | `nil` | `null` |
| `undefined` | (n'existe pas) | `undefined` |
| `void` | `:ok` (retour ignoré) | fonction sans retour utile |
| `any` | `any()` | n'importe quoi |
| `unknown` | `term()` | n'importe quoi (mais safe) |
| `never` | (pas d'équivalent) | fonction qui crash toujours |

### Arrays

```typescript
// TypeScript
const names: string[] = ["alice", "bob"]
const names: Array<string> = ["alice", "bob"]  // équivalent
```

```elixir
# Elixir
@spec names :: [String.t()]
```

### Objects / Maps

```typescript
// TypeScript - object typé
const user: { name: string, age: number } = { name: "Alice", age: 30 }

// TypeScript - Record (map avec clés typées)
const scores: Record<string, number> = { "alice": 100, "bob": 85 }
```

```elixir
# Elixir
@type user :: %{name: String.t(), age: integer()}
@type scores :: %{String.t() => integer()}
```

---

## 3. Union types (le `|`)

Le `|` signifie "OU" - la valeur peut être l'un ou l'autre type.

```typescript
// Peut être string OU null
let name: string | null = "Alice"
name = null  // ✅ OK

// Peut être plusieurs types
type Status = "pending" | "success" | "error"
let status: Status = "pending"  // ✅
status = "other"                // ❌ Erreur !
```

### Comparaison Elixir

```elixir
# Elixir - union avec |
@type name :: String.t() | nil
@type status :: :pending | :success | :error
```

### Narrowing (rétrécir le type)

```typescript
function greet(name: string | null) {
  // Ici, name est string | null

  if (name === null) {
    return "Hello stranger"
  }

  // Ici, TypeScript SAIT que name est string
  return "Hello " + name.toUpperCase()  // ✅ OK
}
```

C'est comme le pattern matching Elixir :

```elixir
def greet(nil), do: "Hello stranger"
def greet(name), do: "Hello #{String.upcase(name)}"
```

---

## 4. Fonctions et le `=>`

### Dans les TYPES (signatures)

Le `=>` sépare les paramètres du type de retour :

```typescript
// Type d'une fonction
type Greeter = (name: string) => string
//             └─ param ────┘    └ retour ┘

// Utilisation
const greet: Greeter = (name) => `Hello ${name}`
```

### Dans le CODE (arrow functions)

Le `=>` crée une fonction :

```typescript
// Fonction classique
function add(a: number, b: number): number {
  return a + b
}

// Arrow function (équivalent)
const add = (a: number, b: number): number => {
  return a + b
}

// Arrow function courte (return implicite)
const add = (a: number, b: number): number => a + b
```

### Comparaison Elixir

```elixir
# Elixir - fonction anonyme
add = fn a, b -> a + b end

# Elixir - capture
add = &(&1 + &2)
```

| Elixir | TypeScript |
|--------|------------|
| `fn x -> x end` | `(x) => x` |
| `&(&1 + &2)` | `(a, b) => a + b` |

### Promise et async

```typescript
// Promise<T> = opération async qui retournera T
type AsyncFn = () => Promise<string>

// async/await
const fetchName = async (): Promise<string> => {
  const response = await fetch("/api/name")
  return response.text()
}
```

```elixir
# Elixir - Task (similaire conceptuellement)
task = Task.async(fn -> fetch_name() end)
result = Task.await(task)
```

| TypeScript | Signification |
|------------|---------------|
| `Promise<string>` | Async qui retournera string |
| `Promise<void>` | Async qui ne retourne rien d'utile |
| `await fn()` | Attendre le résultat |

---

## 5. Generics (les `T`, `TModel`, etc.)

### C'est quoi ?

Un generic est un **placeholder** pour un type qu'on ne connaît pas encore.

```typescript
// T = "un certain type, on verra lequel"
function identity<T>(value: T): T {
  return value
}

// À l'appel, T est déterminé automatiquement
identity("hello")  // T = string
identity(42)       // T = number
identity({ a: 1 }) // T = { a: number }
```

### Comparaison Elixir

```elixir
# Elixir - type paramétré
@spec identity(a) :: a when a: any()

# MapSet avec type paramétré
@spec new() :: MapSet.t(any())
@spec put(MapSet.t(a), a) :: MapSet.t(a) when a: any()
```

### Conventions de nommage

| Nom | Usage | Exemple |
|-----|-------|---------|
| `T` | Type générique | `Array<T>` |
| `K` | Key (clé) | `Record<K, V>` |
| `V` | Value (valeur) | `Map<K, V>` |
| `TModel` | Type model/data | AG Grid filters |
| `TProps` | Props React | Components |

### Contraintes avec `extends`

Sans contrainte = peut être TOUT :

```typescript
function log<T>(value: T): void {
  console.log(value)  // OK, tout a un toString()
}
```

Avec contrainte = limité :

```typescript
// T doit avoir une propriété 'length'
function logLength<T extends { length: number }>(value: T): void {
  console.log(value.length)  // ✅ OK, on sait que length existe
}

logLength("hello")     // ✅ string a length
logLength([1, 2, 3])   // ✅ array a length
logLength(42)          // ❌ number n'a pas length
```

```elixir
# Elixir - contrainte avec protocole
@spec length(a) :: integer() when a: Enumerable.t()
```

### Exemple réel : AG Grid

```typescript
// Signature AG Grid
setColumnFilterModel<TModel>(column: string, model: TModel | null): Promise<void>

// TModel peut être :
// - TextFilterModel pour les filtres texte
// - NumberFilterModel pour les nombres
// - DateFilterModel pour les dates
// etc.

// À l'appel, tu décides :
gridApi.setColumnFilterModel('name', {
  filterType: 'text',
  type: 'equals',
  filter: 'Alice'
})
// TypeScript déduit TModel = { filterType: 'text', ... }
```

---

## 6. Interfaces et objets

### Interface = forme d'un objet

```typescript
interface User {
  name: string
  age: number
  email?: string  // ? = optionnel
}

const alice: User = {
  name: "Alice",
  age: 30
  // email est optionnel, on peut l'omettre
}
```

### Comparaison Elixir

```elixir
# Elixir - @type pour les maps
@type user :: %{
  name: String.t(),
  age: integer(),
  optional(:email) => String.t()
}

# Ou avec un struct
defmodule User do
  @type t :: %__MODULE__{
    name: String.t(),
    age: integer(),
    email: String.t() | nil
  }
  defstruct [:name, :age, :email]
end
```

### Type vs Interface

```typescript
// Interface - extensible
interface User {
  name: string
}

// Type alias - plus flexible
type User = {
  name: string
}

// Type peut faire des unions, interface non
type Status = "active" | "inactive"  // ✅ type
interface Status = "active" | "inactive"  // ❌ impossible
```

**Règle simple** : utilise `interface` pour les objets, `type` pour les unions et alias.

### Étendre une interface

```typescript
interface Animal {
  name: string
}

interface Dog extends Animal {
  breed: string
}

const rex: Dog = {
  name: "Rex",
  breed: "Labrador"
}
```

---

## 7. Le problème du `this`

### Le piège des objets littéraux

```typescript
const MyHook = {
  gridApi: null as GridApi | null,

  mounted() {
    this.gridApi  // ❌ TypeScript ne sait pas ce qu'est "this"
  }
}
```

**Pourquoi ?** TypeScript ne peut pas deviner que `this` = `MyHook` dans les méthodes.

### Solution 1 : Typer `this` explicitement

```typescript
const MyHook = {
  gridApi: null as GridApi | null,

  mounted(this: typeof MyHook) {  // ← dis à TS que this = MyHook
    this.gridApi  // ✅ Maintenant TS comprend !
  }
}
```

### Solution 2 : Interface complète

```typescript
interface MyHookType {
  gridApi: GridApi | null
  mounted(): void
  destroyed(): void
}

const MyHook: MyHookType = {
  gridApi: null,

  mounted() {
    this.gridApi  // ✅ TS sait que this = MyHookType
  },

  destroyed() {
    // ...
  }
}
```

### Solution 3 : Classe (le plus simple)

```typescript
class MyHook {
  gridApi: GridApi | null = null

  mounted() {
    this.gridApi  // ✅ TS sait automatiquement
  }
}
```

**Mais** : LiveView attend un objet, pas une classe. Donc solutions 1 ou 2.

### `this` dans les callbacks

```typescript
// ❌ PROBLÈME : this change dans les callbacks
const MyHook = {
  gridApi: null,

  mounted() {
    window.addEventListener("click", function(event) {
      this.gridApi  // ❌ this = window, pas MyHook !
    })
  }
}

// ✅ SOLUTION : arrow function (capture this du parent)
const MyHook = {
  gridApi: null,

  mounted() {
    window.addEventListener("click", (event) => {
      this.gridApi  // ✅ this = MyHook (capturé)
    })
  }
}
```

**Règle** : dans les callbacks, utilise toujours `=>` pour garder le bon `this`.

---

## 8. Typer les événements

### Événements DOM standard

```typescript
// Click event
element.addEventListener("click", (event: MouseEvent) => {
  event.clientX  // ✅ position X du clic
})

// Input event
input.addEventListener("input", (event: Event) => {
  const target = event.target as HTMLInputElement
  target.value  // ✅ valeur de l'input
})
```

### CustomEvent (événements personnalisés)

```typescript
// Sans typage - event.detail est "any"
window.addEventListener("my-event", (event) => {
  event.detail  // any 😢
})

// Avec typage - event.detail est typé !
window.addEventListener("my-event", (event: CustomEvent<{ name: string }>) => {
  event.detail.name  // ✅ string, avec autocomplétion !
})
```

### Créer un CustomEvent typé

```typescript
// Définir le type des données
interface DepartmentSelectedDetail {
  name: string
  code: string
}

// Créer l'événement
const event = new CustomEvent<DepartmentSelectedDetail>("department-selected", {
  detail: { name: "Moselle", code: "57" }
})

// Émettre
window.dispatchEvent(event)

// Écouter avec le bon type
window.addEventListener("department-selected", (event: CustomEvent<DepartmentSelectedDetail>) => {
  event.detail.name  // ✅ "Moselle"
  event.detail.code  // ✅ "57"
})
```

### Type helper pour les événements

```typescript
// Créer un type réutilisable
type DepartmentSelectedEvent = CustomEvent<{
  name: string
  code: string
}>

// Utilisation
window.addEventListener("department-selected", (event: DepartmentSelectedEvent) => {
  // ...
})
```

---

## 9. Pièges courants

### Piège 1 : Quotes et variables

```typescript
const name = "Moselle"

// ❌ FAUX - string littérale "name"
filter: 'name'

// ✅ CORRECT - la variable name
filter: name

// ❌ FAUX - string littérale "event.detail.name"
filter: 'event.detail.name'

// ✅ CORRECT - accès à la propriété
filter: event.detail.name
```

**En Elixir c'est plus clair visuellement :**

```elixir
name = "Moselle"

filter: name      # → "Moselle" (variable)
filter: "name"    # → "name" (string)
```

### Piège 2 : `null` vs `undefined`

```typescript
// Les deux existent en JS/TS !
let a: string | null = null        // Explicitement "pas de valeur"
let b: string | undefined = undefined  // "pas encore défini"

// Souvent utilisés ensemble
let c: string | null | undefined
```

```elixir
# Elixir - seulement nil
name = nil
```

### Piège 3 : Égalité

```typescript
// == fait des conversions (éviter !)
"1" == 1   // true 😱

// === compare type ET valeur (toujours utiliser)
"1" === 1  // false ✅
```

```elixir
# Elixir - pas de conversions implicites
"1" == 1   # false (toujours)
```

### Piège 4 : Mutation

```typescript
// JS/TS permet la mutation
const arr = [1, 2, 3]
arr.push(4)  // arr = [1, 2, 3, 4] - MUTÉ !

// Pour l'immutabilité, créer une copie
const arr2 = [...arr, 4]  // nouvelle array
```

```elixir
# Elixir - immutable par défaut
arr = [1, 2, 3]
arr2 = arr ++ [4]  # nouvelle liste, arr inchangé
```

### Piège 5 : `async/await` sans `await`

```typescript
// ❌ Oublier await - la fonction continue sans attendre !
async function fetchData() {
  setColumnFilterModel('col', model)  // Retourne Promise, pas attendu !
  onFilterChanged()  // Exécuté AVANT que le filtre soit set
}

// ✅ Avec await
async function fetchData() {
  await setColumnFilterModel('col', model)  // Attend
  onFilterChanged()  // Exécuté APRÈS
}
```

---

## Récapitulatif : Lire les signatures

```typescript
// Exemple complet AG Grid
setColumnFilterModel<TModel>(
    column: string | Column,
    model: TModel | null
) => Promise<void>
```

Lecture :

| Partie | Signification |
|--------|---------------|
| `setColumnFilterModel` | Nom de la méthode |
| `<TModel>` | Type générique (sera déterminé à l'appel) |
| `column: string \| Column` | 1er param : string ou objet Column |
| `model: TModel \| null` | 2ème param : le model ou null |
| `=> Promise<void>` | Retourne une Promise (async), pas de valeur |

Appel :

```typescript
await gridApi.setColumnFilterModel(
  "department",           // column = string ✅
  {                       // model = TModel ✅
    filterType: 'text',
    type: 'equals',
    filter: 'Moselle'
  }
)
```

---

## Cheatsheet final

| TypeScript | Elixir | Signification |
|------------|--------|---------------|
| `x: string` | `x :: String.t()` | Type de variable |
| `x \| y` | `x \| y` | Union (ou) |
| `(a: T) => R` | `(T.t()) :: R.t()` | Signature fonction |
| `T` | `a when a: any()` | Type générique |
| `T extends X` | `a when a: X.t()` | Generic contraint |
| `interface` | `@type %{...}` | Forme d'un objet |
| `Promise<T>` | `Task.t()` | Async |
| `null` | `nil` | Pas de valeur |
| `?:` | `optional/1` | Champ optionnel |
