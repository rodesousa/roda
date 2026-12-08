# Session Lucille5 UI Refactoring - 19 Dec 2025

## 1. Header unifié

**Avant** : Header différent selon le contexte (data vs analyse)

**Après** : Même structure pour les deux :
- Row 1 : Titre ("Grand Débat National" ou "Analyse + titre") + bouton Analyses
- Row 2 : Onglets unifiés

## 2. Alignement sidebar/header

- Restructuré le sidebar header pour s'aligner avec le header principal
- "Studio v5" + espace vide (h-10) dans le header
- Tous les boutons (Thèmes, Polarité, etc.) en dessous de la bordure

## 3. État des onglets unifié

**Avant** : 2 états séparés (`view_mode` + `analysis_tab`) → problème de synchronisation (2 onglets sélectionnés en même temps)

**Après** : 1 seul état `active_tab` avec valeurs :

| Valeur | Affichage |
|--------|-----------|
| `:data` | Grid seule |
| `:data_map` | Grid + Carte |
| `:rapport` | Rapport d'analyse |
| `:prompt` | Prompt utilisé |
| `:filter` | Filtrer les données |

Event handler unifié : `change_tab` (remplace `change_view_mode` et `switch_analysis_tab`)

## 4. Grid filtering

- Ajouté handler `update-grid` dans AgGridHook (`assets/js/hooks/aggrid.ts`)
- Ajouté `all_rows` assign pour garder les données originales
- Mise à jour de `filtered_count` quand un filtre d'analyse est appliqué

## Fichiers modifiés

- `lib/roda_web/live/lucille5_live.ex` - État et handlers
- `lib/roda_web/live/lucille5_live.html.heex` - Template
- `assets/js/hooks/aggrid.ts` - Handler pour update-grid

## À tester

1. [ ] Vérifier que les onglets ne sont plus doublement sélectionnés
2. [ ] Vérifier que le filtre d'analyse filtre bien la grid (ex: 65 témoignages au lieu de 5000)
3. [ ] Vérifier l'alignement du header sidebar/main
4. [ ] Vérifier que le footer affiche le bon count filtré
