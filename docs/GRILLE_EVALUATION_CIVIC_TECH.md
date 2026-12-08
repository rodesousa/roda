# Grille d'évaluation : Application d'analyse de données Civic Tech

## Contexte

Ce document définit les critères d'évaluation pour une application permettant d'explorer et d'analyser des données issues de consultations citoyennes (type Grand Débat National, conventions citoyennes, etc.).

**Objectif** : Permettre à un utilisateur (chercheur, élu, journaliste, citoyen) d'interroger des milliers/millions de témoignages et d'en extraire des insights actionnables.

**Notation** : Sur 100 points, répartis en 10 catégories de 10 points chacune.

---

## 1. QUANTIFICATION (10 points)

### Pourquoi c'est critique
Un rapport sans chiffres n'a aucune valeur pour la prise de décision. "Beaucoup de citoyens pensent..." ne permet pas de prioriser, comparer ou agir. C'est du bruit.

### Critères d'évaluation

| Critère | Points | Exigence |
|---------|--------|----------|
| **Total affiché** | 2 | Le nombre total de témoignages analysés est visible en header. Ex: "Analyse de 45 230 contributions" |
| **Pourcentages systématiques** | 3 | Chaque affirmation est quantifiée. Jamais "une majorité" mais "67% (30 456 témoignages)" |
| **Intervalles de confiance** | 2 | Pour les échantillons, indication de la marge d'erreur. Ex: "67% ± 3%" |
| **Comparaison au total** | 2 | Chaque sous-groupe est rapporté au total. Ex: "18% du corpus total" |
| **Évolution temporelle** | 1 | Si données datées : tendances visibles. Ex: "RIC : +12% entre janvier et mars 2019" |

### Exemples

**❌ 0 points :**
> "De nombreux citoyens expriment leur mécontentement vis-à-vis du système électoral."

**🟡 5 points :**
> "2 340 citoyens (sur 45 230) mentionnent le vote obligatoire."

**✅ 10 points :**
> "Le vote obligatoire est mentionné par 2 340 citoyens (5.2% du corpus, ±0.4%). Cette proportion a augmenté de 23% entre la semaine 1 et la semaine 4 du Grand Débat, passant de 4.1% à 5.2%."

---

## 2. HIÉRARCHISATION DES IDÉES (10 points)

### Pourquoi c'est critique
Si toutes les idées sont présentées de manière égale, le décideur ne sait pas où concentrer son attention. Ce qui est marginal doit être identifié comme tel.

### Critères d'évaluation

| Critère | Points | Exigence |
|---------|--------|----------|
| **Ranking explicite** | 3 | Les propositions sont classées par ordre d'importance (nombre de mentions, engagement, etc.) |
| **Top N visible** | 2 | Un "Top 5" ou "Top 10" des idées principales est présenté en priorité |
| **Distinction massif/marginal** | 2 | Claire séparation entre ce qui est majoritaire (>20%) et ce qui est marginal (<5%) |
| **Visualisation du ranking** | 2 | Graphique en barres horizontales ou équivalent pour visualiser instantanément la hiérarchie |
| **Seuil de significativité** | 1 | Les idées en dessous d'un seuil (<1% ou <50 mentions) sont explicitement identifiées comme marginales |

### Exemples

**❌ 0 points :**
> "Les citoyens proposent le RIC, le vote blanc, le vote obligatoire, la proportionnelle..."
(Liste sans ordre ni poids)

**🟡 5 points :**
> "Top 3 des propositions : 1. RIC 2. Vote blanc 3. Vote obligatoire"
(Ordre mais pas de chiffres)

**✅ 10 points :**
```
TOP 5 DES PROPOSITIONS SUR LE VOTE
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
1. RIC                    ████████████████████ 34% (15 378)
2. Vote blanc reconnu     ████████████         22% (9 950)
3. Vote obligatoire       ███████              15% (6 784)
4. Proportionnelle        █████                11% (4 975)
5. Moins d'élus           ███                   7% (3 166)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
Autres propositions (<5% chacune) : 11% (4 977)
```

---

## 3. ANALYSE GÉOGRAPHIQUE (10 points)

### Pourquoi c'est critique
Les opinions varient selon les territoires. Un élu local veut savoir ce que pensent SES administrés. Un chercheur veut comprendre les clivages territoriaux. Sans géographie, l'analyse est aveugle.

### Critères d'évaluation

| Critère | Points | Exigence |
|---------|--------|----------|
| **Répartition géographique** | 2 | Distribution des témoignages par région/département visible |
| **Normalisation population** | 2 | Comparaison vs population réelle. Ex: "Bretagne surreprésentée (+3pts vs poids démographique)" |
| **Spécificités régionales** | 3 | Identification des idées SUR-représentées ou SOUS-représentées par région. Ex: "RIC : +8pts en Bretagne vs national" |
| **Visualisation cartographique** | 2 | Carte de France interactive ou statique avec code couleur |
| **Drill-down géographique** | 1 | Possibilité de zoomer : Région → Département → Ville |

### Exemples

**❌ 0 points :**
Aucune mention de géographie. Toutes les opinions mélangées.

**🟡 5 points :**
> "Répartition : Île-de-France 21%, Occitanie 13%, Auvergne-Rhône-Alpes 11%..."
(Chiffres mais pas d'analyse des spécificités)

**✅ 10 points :**
```
SPÉCIFICITÉS RÉGIONALES - THÈME "VOTE"
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
                        RIC      Vote blanc   Vote oblig.
Bretagne               +8.2pts     +1.1pts      -2.3pts
PACA                   -2.1pts     +4.5pts      +6.1pts
Île-de-France          +0.3pts     -1.2pts      +1.8pts
Hauts-de-France        -1.5pts     +2.3pts      -0.4pts
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
Écarts significatifs (>2pts) en gras

[CARTE DE FRANCE]
Couleur = intensité de la proposition "RIC" par région
```

---

## 4. POLARITÉ ET TENSIONS (10 points)

### Pourquoi c'est critique
Savoir ce qui rassemble permet de construire du consensus. Savoir ce qui divise permet d'anticiper les blocages. Sans cette analyse, on ne comprend pas la dynamique des opinions.

### Critères d'évaluation

| Critère | Points | Exigence |
|---------|--------|----------|
| **Identification consensus** | 2 | Liste explicite des points qui font l'unanimité (>80% d'accord) |
| **Identification clivages** | 2 | Liste explicite des sujets qui divisent (40-60% pour/contre) |
| **Quantification pour/contre** | 3 | Pour chaque sujet clivant : % pour, % contre, % neutre |
| **Arguments des deux camps** | 2 | Résumé des arguments principaux de chaque position |
| **Intensité des positions** | 1 | Distinction entre opposition molle et opposition forte (analyse de sentiment) |

### Exemples

**❌ 0 points :**
Aucune analyse des tensions. Présentation lisse et consensuelle.

**🟡 5 points :**
> "Points de consensus : besoin de plus de démocratie. Points de clivage : vote obligatoire."
(Identifié mais non quantifié)

**✅ 10 points :**
```
ANALYSE DE POLARITÉ
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

🟢 CONSENSUS FORTS (>75% d'accord)
• Reconnaissance du vote blanc : 84% favorables
• Plus de transparence des élus : 91% favorables
• Éducation civique renforcée : 78% favorables

🔴 SUJETS CLIVANTS (40-60%)
┌─────────────────────┬───────┬─────────┬─────────┐
│ Sujet               │ POUR  │ CONTRE  │ NEUTRE  │
├─────────────────────┼───────┼─────────┼─────────┤
│ Vote obligatoire    │  52%  │   41%   │    7%   │
│ Tirage au sort      │  48%  │   44%   │    8%   │
│ Réduire nb députés  │  61%  │   32%   │    7%   │
└─────────────────────┴───────┴─────────┴─────────┘

Arguments POUR vote obligatoire :
- "Renforce la légitimité" (67% des arguments)
- "Responsabilise le citoyen" (23%)

Arguments CONTRE vote obligatoire :
- "Atteinte à la liberté" (71% des arguments)
- "Vote contraint = vote non réfléchi" (18%)
```

---

## 5. CITATIONS ET TRAÇABILITÉ (10 points)

### Pourquoi c'est critique
Chaque affirmation doit pouvoir être vérifiée. Une citation sans contexte est inutile. Le lecteur doit pouvoir remonter à la source.

### Critères d'évaluation

| Critère | Points | Exigence |
|---------|--------|----------|
| **Citation verbatim** | 2 | Les citations sont exactes, pas paraphrasées |
| **Contexte géographique** | 2 | Lieu précis : ville, région |
| **Contexte temporel** | 1 | Date ou période du témoignage |
| **Identifiant unique** | 2 | Chaque citation a un ID permettant de la retrouver dans la base |
| **Lien cliquable** | 2 | Possibilité de cliquer pour voir le témoignage complet |
| **Représentativité** | 1 | Indication si la citation est typique ou atypique. Ex: "Citation représentative de 34% des témoignages similaires" |

### Exemples

**❌ 0 points :**
> "Les citoyens veulent plus de démocratie directe."
(Pas de citation, affirmation non sourcée)

**🟡 5 points :**
> "Il faut instaurer le RIC" (Témoignage #432, Bretagne)
(Citation + région, mais manque détails)

**✅ 10 points :**
```
"Il faut instaurer le RIC pour que les citoyens puissent
s'exprimer entre les élections, pas seulement tous les 5 ans."

— Jean-Pierre M., Rennes (35), 12 février 2019
  Réunion locale "Démocratie et citoyenneté"
  ID: GDN-2019-REN-00432
  [Voir le témoignage complet →]

  ⓘ Citation représentative : similaire à 2,340 autres témoignages (5.2%)
```

---

## 6. RÉPONSE À LA QUESTION (10 points)

### Pourquoi c'est critique
L'utilisateur pose une question précise. Il attend une réponse à SA question, pas un rapport générique sur le thème. Hors-sujet = échec.

### Critères d'évaluation

| Critère | Points | Exigence |
|---------|--------|----------|
| **Réponse directe en premier** | 3 | La réponse à la question est dans les 3 premières lignes, pas noyée dans le rapport |
| **Pertinence du contenu** | 3 | Tout le contenu du rapport est lié à la question posée, pas de hors-sujet |
| **Reformulation de la question** | 1 | Le rapport montre qu'il a compris la question en la reformulant |
| **Réponse nuancée si nécessaire** | 2 | Si la question n'a pas de réponse simple, explication claire des nuances |
| **Recommandations actionnables** | 1 | À la fin : "que faire de cette information ?" |

### Exemples

**Question posée :** "Est-ce que les citoyens votent ?"

**❌ 0 points :**
Rapport sur "la démocratie en général" sans jamais répondre à la question du comportement électoral.

**🟡 5 points :**
Rapport qui parle du vote mais ne répond pas directement : "Les citoyens ont des opinions variées sur le vote..."

**✅ 10 points :**
```
RÉPONSE À : "Est-ce que les citoyens votent ?"
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

RÉPONSE COURTE :
72% des contributeurs déclarent voter systématiquement.
28% s'abstiennent (partiellement ou totalement).

DÉTAIL :
• Votants systématiques : 72% (32 565 témoignages)
• Votants occasionnels : 15% (6 784)
• Abstentionnistes : 13% (5 881)

RAISONS DE L'ABSTENTION (sur 5 881 témoignages) :
1. Défiance envers les élus : 45%
2. Sentiment d'inutilité du vote : 32%
3. Offre politique insatisfaisante : 12%
4. Problèmes logistiques : 8%
5. Autres : 3%

RECOMMANDATION :
Pour réduire l'abstention, les leviers prioritaires sont :
1. Restaurer la confiance (45% des abstentionnistes)
2. Donner du poids au vote blanc (32% sentiment d'inutilité)
```

---

## 7. INTERACTIVITÉ ET DRILL-DOWN (10 points)

### Pourquoi c'est critique
Un rapport statique est mort-né. L'utilisateur veut creuser, filtrer, explorer. Si je ne peux pas cliquer sur "Bretagne" pour voir les détails, l'outil est inutile.

### Critères d'évaluation

| Critère | Points | Exigence |
|---------|--------|----------|
| **Filtres dynamiques** | 3 | Possibilité de filtrer par région, thème, date, mot-clé |
| **Drill-down sur les chiffres** | 2 | Cliquer sur un % pour voir les témoignages sous-jacents |
| **Drill-down géographique** | 2 | Cliquer sur une région pour zoomer |
| **Comparaison interactive** | 2 | Comparer deux régions, deux thèmes, deux périodes |
| **Export des données** | 1 | Télécharger les données filtrées (CSV, Excel) |

### Exemples

**❌ 0 points :**
PDF statique. Aucune interaction possible.

**🟡 5 points :**
Quelques filtres (région, thème) mais pas de drill-down sur les chiffres.

**✅ 10 points :**
```
Interface interactive :

[Filtre région: Bretagne ▼] [Filtre thème: Vote ▼] [Période: Jan-Mar 2019 ▼]

RIC : 42% (1,234 témoignages) [Cliquer pour voir →]
      ↓
      [Liste des 1,234 témoignages]
      [Filtrer par ville ▼]
      [Trier par date / pertinence ▼]
      [Exporter CSV ↓]

[Comparer avec une autre région →]
      ↓
      [Bretagne vs Île-de-France]
      [Graphique comparatif]
```

---

## 8. VISUALISATIONS (10 points)

### Pourquoi c'est critique
Le cerveau humain traite les images 60 000 fois plus vite que le texte. Un mur de texte sans graphique est un échec de communication.

### Critères d'évaluation

| Critère | Points | Exigence |
|---------|--------|----------|
| **Graphiques de distribution** | 2 | Barres horizontales pour les rankings, camemberts pour les répartitions |
| **Cartes géographiques** | 2 | Carte de France avec code couleur par région |
| **Graphiques temporels** | 2 | Courbes d'évolution si données datées |
| **Graphiques de polarité** | 2 | Visualisation pour/contre (ex: barres divergentes) |
| **Lisibilité et accessibilité** | 2 | Couleurs accessibles (daltonisme), légendes claires, pas de surcharge |

### Exemples

**❌ 0 points :**
Aucun graphique. Texte uniquement.

**🟡 5 points :**
Quelques graphiques basiques (camembert) mais pas de carte ni de graphique de polarité.

**✅ 10 points :**
```
Le rapport inclut :

1. BARRE HORIZONTALE - Top propositions
   ████████████████████ RIC (34%)
   ████████████         Vote blanc (22%)
   ███████              Vote oblig. (15%)

2. CARTE DE FRANCE - Intensité du RIC par région
   [Carte choroplèthe avec gradient de couleur]

3. BARRES DIVERGENTES - Polarité vote obligatoire
   CONTRE ◄████████|████████████► POUR
           41%     |     52%

4. COURBE TEMPORELLE - Évolution des mentions
   [Graphique ligne montrant l'évolution sur 3 mois]

5. NUAGE DE MOTS - Termes associés au vote
   [Nuage pondéré par fréquence]
```

---

## 9. FIABILITÉ ET MÉTHODOLOGIE (10 points)

### Pourquoi c'est critique
Sans transparence sur la méthode, les résultats sont suspects. Le lecteur doit pouvoir évaluer la fiabilité de l'analyse.

### Critères d'évaluation

| Critère | Points | Exigence |
|---------|--------|----------|
| **Source des données** | 2 | Origine clairement indiquée (Grand Débat, date de collecte, périmètre) |
| **Méthode d'analyse** | 2 | Explication : NLP, clustering, analyse manuelle, LLM ? |
| **Limites explicites** | 2 | Ce que l'analyse NE peut PAS dire (biais de sélection, non-représentativité, etc.) |
| **Reproductibilité** | 2 | Possibilité de refaire l'analyse avec les mêmes paramètres |
| **Mise à jour** | 2 | Date de dernière mise à jour des données, fraîcheur |

### Exemples

**❌ 0 points :**
Aucune information sur la méthodologie. "Nous avons analysé les données."

**🟡 5 points :**
Source indiquée mais pas de détails sur la méthode ni les limites.

**✅ 10 points :**
```
MÉTHODOLOGIE
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

SOURCE : Grand Débat National
• Période : 15 janvier - 15 mars 2019
• Périmètre : Contributions en ligne + réunions locales
• Volume : 1 934 342 contributions

MÉTHODE D'ANALYSE :
• Extraction thématique : Embeddings + clustering sémantique
• Classification : Modèle LLM fine-tuné sur 10 000 annotations manuelles
• Précision mesurée : 87% (F1-score sur jeu de test)

LIMITES :
⚠️ Biais de participation : surreprésentation des CSP+ et des 45-65 ans
⚠️ Non représentatif de la population française (auto-sélection)
⚠️ Les contributions courtes (<20 mots) ont été exclues

DERNIÈRE MISE À JOUR : 2 décembre 2025
```

---

## 10. EXPLORATION & DÉCOUVERTE (10 points)

### Pourquoi c'est critique
Un outil d'exploration doit permettre à l'utilisateur de naviguer librement dans les données, de formuler ses propres questions et de découvrir des patterns inattendus. Sans flexibilité ni capacité de découverte, l'outil impose une vision rigide des données.

### Critères d'évaluation

| Critère | Points | Exigence |
|---------|--------|----------|
| **Requêtes flexibles** | 3 | L'utilisateur peut formuler des questions/analyses personnalisées (prompts, filtres combinés) |
| **Découverte de patterns** | 2 | L'outil fait émerger des thèmes/pôles que l'utilisateur n'aurait pas anticipés |
| **Navigation fluide** | 2 | Passage facile entre vue macro (statistiques agrégées) et micro (témoignages individuels) |
| **Itération rapide** | 2 | Possibilité d'affiner ou relancer une analyse facilement |
| **Serendipité** | 1 | L'outil suggère des explorations connexes ("voir aussi...", thèmes liés) |

### Exemples

**❌ 0 points :**
Interface figée avec uniquement des rapports prédéfinis. Pas de possibilité de poser ses propres questions.

**🟡 5 points :**
Filtres basiques disponibles mais pas de personnalisation des analyses. Navigation linéaire.

**✅ 10 points :**
```
EXPLORATION COMPLÈTE
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

🔍 REQUÊTES FLEXIBLES
• Prompt personnalisable pour chaque analyse
• Combinaison libre de filtres (géo + thème + période)
• Choix du type d'analyse (polarité, idée principale, synthèse)

🎯 DÉCOUVERTE DE PATTERNS
• Pôles d'opinion générés automatiquement (non prédéfinis)
• Clustering sémantique révélant des groupes inattendus
• Ex: "4 pôles identifiés sur la fiscalité : taxation multinationales,
      anti-fraude, transparence fiscale, réduction inégalités"

🔄 NAVIGATION FLUIDE
• Vue agrégée → clic → témoignages individuels
• Onglets : Données ↔ Carte ↔ Analyse ↔ Explorer
• Breadcrumb pour revenir en arrière

⚡ ITÉRATION RAPIDE
• Modifier le prompt et relancer en 1 clic
• Historique des analyses précédentes
• Affiner une analyse existante (resserrer les critères)

💡 SERENDIPITÉ
• "Thèmes connexes : voir aussi 'transparence des élus' (correlation 0.72)"
• Suggestions basées sur les explorations d'autres utilisateurs
```

---

## GRILLE DE NOTATION RÉCAPITULATIVE

| # | Catégorie | Points | Critères clés |
|---|-----------|--------|---------------|
| 1 | Quantification | /10 | Chiffres, %, totaux, tendances |
| 2 | Hiérarchisation | /10 | Ranking, Top N, massif vs marginal |
| 3 | Géographie | /10 | Cartes, spécificités régionales, normalisation |
| 4 | Polarité | /10 | Consensus, clivages, pour/contre |
| 5 | Citations | /10 | Contexte, traçabilité, représentativité |
| 6 | Réponse question | /10 | Pertinence, réponse directe |
| 7 | Interactivité | /10 | Filtres, drill-down, export |
| 8 | Visualisations | /10 | Graphiques, cartes, lisibilité |
| 9 | Méthodologie | /10 | Source, méthode, limites, fraîcheur |
| 10 | Exploration & Découverte | /10 | Requêtes flexibles, patterns, navigation, itération |
| **TOTAL** | | **/100** | |

---

## BARÈME DE NOTATION

| Score | Niveau | Description |
|-------|--------|-------------|
| 90-100 | Excellent | Produit de référence, prêt pour publication/décision |
| 75-89 | Bon | Utilisable mais perfectible sur certains points |
| 60-74 | Passable | Manques significatifs, nécessite des améliorations |
| 40-59 | Insuffisant | Trop de lacunes pour être exploitable |
| 0-39 | Inacceptable | Ne remplit pas sa fonction, à refaire |

---

## APPLICATION AUX RAPPORTS TESTÉS

### Rapport 1 ("Est-ce que les gens votent ?")
| Catégorie | Note | Commentaire |
|-----------|------|-------------|
| Quantification | 1/10 | "Une majorité", "plusieurs" = aucun chiffre |
| Hiérarchisation | 1/10 | Toutes les idées au même niveau |
| Géographie | 0/10 | Aucune dimension géographique |
| Polarité | 2/10 | Quelques tensions mentionnées sans quantification |
| Citations | 2/10 | Numéros seuls, pas de contexte |
| Réponse question | 1/10 | Ne répond pas à "est-ce que les gens votent" |
| Interactivité | 0/10 | Texte statique |
| Visualisations | 0/10 | Aucune |
| Méthodologie | 0/10 | Aucune info |
| Exploration & Découverte | 0/10 | Rapport statique, aucune exploration possible |
| **TOTAL** | **7/100** | **Inacceptable** |

### Rapport 2 ("Que pensent les gens du vote ?")
| Catégorie | Note | Commentaire |
|-----------|------|-------------|
| Quantification | 4/10 | % géo OK, reste vague |
| Hiérarchisation | 2/10 | Pas de ranking |
| Géographie | 5/10 | Répartition présente, pas de spécificités |
| Polarité | 2/10 | Pas d'analyse pour/contre |
| Citations | 6/10 | Contexte géographique présent |
| Réponse question | 5/10 | Partiellement pertinent |
| Interactivité | 0/10 | Texte statique |
| Visualisations | 0/10 | Aucune |
| Méthodologie | 0/10 | Aucune info |
| Exploration & Découverte | 0/10 | Rapport statique, aucune exploration possible |
| **TOTAL** | **24/100** | **Inacceptable** |

### Rapport 3 ("Que pensent les citoyens du vote ?")
| Catégorie | Note | Commentaire |
|-----------|------|-------------|
| Quantification | 4/10 | Quelques % mais "majorité" reste vague |
| Hiérarchisation | 5/10 | "Idées majoritaires" mais sans % |
| Géographie | 5/10 | Répartition OK, pas de spécificités |
| Polarité | 7/10 | Section consensus/clivages présente |
| Citations | 7/10 | Bon contexte géographique |
| Réponse question | 6/10 | Répond partiellement |
| Interactivité | 0/10 | Texte statique |
| Visualisations | 0/10 | Aucune |
| Méthodologie | 0/10 | Aucune info |
| Exploration & Découverte | 0/10 | Rapport statique, aucune exploration possible |
| **TOTAL** | **34/100** | **Inacceptable** |

---

## CONCLUSION

Pour atteindre un score acceptable (60+/100), une application d'analyse civic tech doit au minimum :

1. **Quantifier systématiquement** : Plus jamais "beaucoup" ou "une majorité"
2. **Hiérarchiser** : Top N avec pourcentages
3. **Géolocaliser** : Cartes + spécificités régionales
4. **Polariser** : Consensus vs clivages quantifiés
5. **Rendre interactif** : Filtres, drill-down, export

Pour atteindre l'excellence (90+/100), il faut en plus :
- Visualisations de qualité
- Méthodologie transparente
- Exploration flexible avec découverte de patterns
- Traçabilité complète des citations
