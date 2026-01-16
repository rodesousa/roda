defmodule Roda do
  @moduledoc """
  Roda keeps the contexts that define your domain
  and business logic.

  Contexts are also responsible for managing your data, regardless
  if it comes from the database, an external API or others.
  """
  #
  # alias Roda.Organizations.{Organization, Project}
  # alias Roda.{Repo, Organizations, Conversations}
  # alias Roda.Conversations.{Chunk, Conversation}
  # alias Roda.LLM.Provider
  #
  # def test(project) do
  #   now = NaiveDateTime.utc_now()
  #
  #   week =
  #     NaiveDateTime.utc_now()
  #     |> NaiveDateTime.add(-7, :day)
  #
  #   two_week =
  #     NaiveDateTime.utc_now()
  #     |> NaiveDateTime.add(-14, :day)
  #
  #   four_week =
  #     NaiveDateTime.utc_now()
  #     |> NaiveDateTime.add(-21, :day)
  #
  #   insert_conversation(
  #     project,
  #     """
  #     En observant mes collègues, je perçois différents niveaux de réaction : certains se disent soulagés de ne plus avoir à gérer toutes les décisions manuellement, tandis que d’autres se sentent dépossédés de leur expertise. Des discussions s’installent dans les pauses : peut-on vraiment faire confiance à la machine ? Est-ce que nos compétences sont encore reconnues ? Ces échanges m’aident à me situer moi-même dans ce changement, à identifier mes propres réticences.
  #
  #     Je commence à réfléchir à des façons d’utiliser le logiciel comme un support plutôt qu’un juge. Par exemple, nous pourrions établir des points réguliers pour valider les décisions de l’IA collectivement, ou garder certaines tâches stratégiques sous contrôle humain. Je me demande aussi comment ces changements affecteront la dynamique de l’équipe sur le long terme et si nous arriverons à maintenir un équilibre entre autonomie et assistance technologique.”
  #     """,
  #     now
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “Après deux semaines d’utilisation, je constate que le logiciel soulage sur certaines tâches répétitives, mais il crée aussi des tensions. Certains membres de l’équipe ont l’impression que l’IA les observe et les contrôle, ce qui entraîne un stress latent. Lors de mes conversations avec eux, il apparaît que la peur de se tromper devant la machine est presque plus forte que celle des erreurs humaines.
  #
  #     J’ai aussi remarqué des changements positifs : l’outil nous pousse à formaliser et documenter nos méthodes, ce qui facilite la transmission de connaissances aux nouveaux arrivants. Nous commençons à avoir des réunions pour discuter des anomalies détectées par l’IA et pour décider ensemble si elles sont pertinentes. Cette collaboration forcée autour de l’outil change la façon dont nous échangeons, parfois pour le mieux.
  #
  #     Cependant, je reste attentive aux signaux de malaise : certains collègues semblent moins enclins à prendre des initiatives, se reposant sur les recommandations de la machine. Cela me pousse à réfléchir sur la manière de préserver notre rôle actif et notre capacité à juger par nous-mêmes, tout en tirant parti des avantages de l’IA.”
  #     """,
  #     week
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “On nous a présenté un système d’IA pour analyser la qualité des pièces sur la chaîne de production. La technologie est impressionnante, et on voit clairement l’intérêt pour réduire les erreurs humaines. Mais rapidement, j’ai ressenti un décalage : avant, nos décisions étaient discutées et partagées entre collègues, maintenant, l’IA émet un verdict instantané. Certains se sentent dépossédés de leur expertise, et cette sensation crée une tension palpable.
  #
  #     En observant l’équipe, je me rends compte que l’outil modifie aussi les interactions : les discussions informelles sur les critères de qualité diminuent, chacun se fient davantage aux instructions de la machine. Cela réduit le temps d’échange et la transmission des connaissances tacites. Je m’inquiète de l’impact sur la cohésion et la confiance mutuelle.
  #
  #     Personnellement, je cherche à intégrer l’IA dans notre processus sans la laisser prendre toute la place. Je commence à noter les points où le jugement humain reste indispensable et à proposer des validations collectives avant d’accepter les conclusions du système. C’est un équilibre difficile à trouver, mais essentiel pour que la technologie serve réellement l’équipe et non l’inverse.”
  #     """,
  #     now
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “Avec quelques jours de recul, j’ai observé que l’IA nous force à formaliser nos connaissances et nos gestes de production, ce qui est positif. Nous avons commencé à documenter nos critères et nos décisions, et cela facilite les échanges avec les nouveaux opérateurs. Mais certains craignent que la machine devienne une référence incontestable, limitant notre marge de manœuvre et notre autonomie.
  #
  #     La question revient souvent lors des pauses et des briefings : comment concilier la rapidité et la précision apportées par l’IA avec notre expertise humaine ? Certains collègues se sentent frustrés de ne plus pouvoir appliquer leur jugement sur des cas complexes, et cela suscite parfois des discussions tendues.
  #
  #     Je tente de rester pragmatique et d’accompagner mes collègues dans cette transition, en insistant sur le rôle complémentaire de l’outil. Nous envisageons de mettre en place des réunions hebdomadaires pour analyser les cas où l’IA se trompe ou semble discutable, afin de maintenir un équilibre entre assistance technologique et responsabilité humaine.”
  #     """,
  #     week
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “L’IA a été introduite pour traiter plus rapidement les dossiers clients et détecter les anomalies. Au départ, j’étais excitée : cela promettait un gain de temps considérable et une meilleure fiabilité. Mais dès les premiers jours, je me suis rendue compte que le rôle de l’humain change radicalement. Ce qui était une analyse réfléchie devient une validation des recommandations de la machine. Certains collègues se sentent dévalorisés, d’autres enthousiastes à l’idée de déléguer la charge cognitive.
  #
  #     J’ai commencé à observer les impacts sur les relations de travail : les discussions entre collègues diminuent, chacun s’en remet aux suggestions de l’IA sans chercher à confronter les points de vue. Cela m’inquiète, car une partie de notre expertise risque de s’éroder si on se repose trop sur l’outil.
  #
  #     J’essaie d’équilibrer les usages : utiliser l’IA pour gagner du temps sur les tâches routinières, mais maintenir des espaces de discussion collective pour les décisions complexes. L’idée est de ne pas transformer notre métier en simple validation automatique, mais de préserver la réflexion humaine et le dialogue au sein de l’équipe.”
  #     """,
  #     now
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “Après quelques semaines, l’IA commence à proposer des solutions que je n’aurais pas envisagées. C’est stimulant intellectuellement, mais cela soulève des questions éthiques : jusqu’où peut-on déléguer des décisions à un algorithme, et qui est responsable en cas d’erreur ? Certains collègues restent méfiants et se demandent si la direction utilise ces outils pour évaluer les performances individuelles plus que pour nous assister.
  #
  #     J’ai également remarqué que l’outil met en lumière des variations de compétence dans l’équipe : ceux qui s’adaptent rapidement à la machine prennent une position plus valorisée, tandis que d’autres se sentent déstabilisés. Cela génère des tensions subtiles mais réelles.
  #
  #     Pour ma part, je m’efforce de créer des moments de partage et de réflexion collective, où l’on peut discuter des décisions proposées par l’IA et confronter nos points de vue. Ce processus permet de maintenir notre autonomie et notre esprit critique, tout en tirant parti des capacités de l’outil.”
  #     """,
  #     week
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “Nous avons mis en place un outil d’IA pour prioriser les patients et organiser les plannings. Au premier abord, cela semblait une aide bienvenue face à la surcharge. Mais rapidement, j’ai observé des inquiétudes chez mes collègues : le logiciel ne prend pas en compte le contexte émotionnel ou l’expérience humaine dans certaines situations complexes. Certains médecins et infirmiers se sentent frustrés de devoir se plier aux recommandations de la machine.
  #
  #     Les interactions dans l’équipe ont changé : nous discutons moins des priorités et nous suivons davantage ce que propose l’IA. Cela réduit les échanges informels, la transmission d’expérience et le soutien entre collègues.
  #
  #     J’essaie de trouver un équilibre en utilisant l’outil comme guide plutôt que directive absolue. Nous avons commencé à instaurer des réunions hebdomadaires pour examiner les décisions critiques proposées par l’IA et ajuster les priorités selon notre jugement collectif. Cela permet de préserver notre autonomie et de limiter le risque d’erreurs liées à la seule machine.”
  #     """,
  #     now
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “Avec un peu de recul, j’ai constaté que l’IA peut être un véritable soutien si elle est intégrée correctement. Nous avons mis en place des procédures pour vérifier ses recommandations et garder une prise de décision humaine. Les tensions initiales se sont atténuées, mais certains collègues restent sceptiques, surtout lorsqu’il s’agit de situations sensibles ou urgentes.
  #
  #     L’outil modifie aussi la dynamique de l’équipe : ceux qui s’adaptent facilement à la machine prennent un rôle plus central, tandis que d’autres se sentent mis à l’écart. C’est un sujet récurrent lors des réunions de service.
  #
  #     Mon rôle, en tant qu’élu, est de m’assurer que l’intégration de l’IA respecte l’expertise et la responsabilité humaine, tout en exploitant ses avantages. Je réfléchis à des formations et des points collectifs réguliers pour que l’outil devienne un appui, et non une source de division ou de stress.”
  #     """,
  #     week
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “On nous a présenté un assistant IA pour le suivi des dossiers administratifs. Tout le monde est intrigué, mais certains collègues se sentent surveillés plutôt qu’aidés. Je remarque déjà que les interactions se transforment : chacun se fie davantage aux suggestions de la machine et discute moins des cas avec ses collègues. Cela crée un mélange de curiosité et de méfiance dans l’équipe.
  #
  #     Je me pose aussi des questions sur les responsabilités : si une erreur survient, est-ce moi, la machine ou la direction qui sera tenue responsable ? Certains collègues craignent que l’IA soit utilisée pour évaluer leur performance individuelle, ce qui augmente la tension et réduit la confiance.
  #
  #     Pour ma part, j’essaie de proposer une utilisation équilibrée : suivre l’outil pour gagner du temps sur les tâches routinières, mais maintenir des moments de décision collective et d’échange pour les dossiers complexes. Mon objectif est que l’IA devienne un support et non une directive imposée.”
  #     """,
  #     now
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “Après quelques semaines d’usage, je constate que l’IA peut vraiment faciliter le travail administratif et éviter certaines erreurs. Cependant, il y a toujours un sentiment latent de contrôle et de surveillance, surtout parmi les collègues les plus anciens. L’outil modifie nos pratiques et impose un rythme différent, parfois plus rapide, ce qui peut être déstabilisant.
  #
  #     Les discussions entre collègues deviennent plus techniques, centrées sur la validation des recommandations de la machine, et moins sur l’analyse critique des dossiers. Je m’inquiète de l’effet à long terme sur la collaboration et la confiance au sein de l’équipe.
  #
  #     Mon rôle est de créer un espace où l’on peut confronter les décisions de l’IA et ajuster nos pratiques collectivement. L’outil doit rester un appui et non un juge. C’est un équilibre fragile, mais il est crucial pour que notre travail garde du sens et que chacun conserve une autonomie professionnelle.”
  #     """,
  #     week
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “La période d’observation touche à sa fin, et on commence à mieux comprendre comment fonctionne le logiciel. Les équipes s’habituent, mais je remarque un glissement : les opérateurs suivent les recommandations sans trop les questionner. Il y a moins de débats sur la répartition des tâches, moins de prise d’initiative. En voulant fluidifier le travail, l’IA a aussi lissé nos interactions.
  #
  #     D’un autre côté, la direction se félicite des gains de productivité et de la baisse des erreurs. Ce sont des arguments difficiles à contester, même si je sens que le coût humain — la perte de spontanéité et d’autonomie — n’est pas mesuré. Je m’efforce de faire remonter ces points dans les réunions syndicales, mais j’ai parfois l’impression que les inquiétudes sont perçues comme de la résistance au changement.
  #
  #     J’essaie maintenant de redonner de la place à la parole collective : on organise des temps d’échange informels pour partager les retours d’expérience. Je crois que c’est le seul moyen d’éviter que l’IA s’impose comme une autorité invisible à laquelle tout le monde finit par obéir sans réfléchir.”
  #     """,
  #     two_week
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “Nous avons eu notre première réunion d’évaluation sur l’outil. La direction parle d’un succès, mais sur le terrain, le ressenti est plus mitigé. Certains apprécient la régularité et la clarté des plannings générés par l’IA, d’autres se plaignent de ne plus comprendre la logique derrière certaines décisions. C’est comme si la machine avait remplacé une part de bon sens collectif.
  #
  #     Pour moi, la période est charnière. Les premiers ajustements sont faits, et il faut maintenant penser à long terme : comment redonner du sens à ce qu’on fait, comment éviter que tout soit décidé “par algorithme” ? On parle de créer un groupe de suivi interne, avec des salariés formés pour interpréter et contester les recommandations de l’outil.
  #
  #     Je sens que mon rôle d’élue prend une nouvelle dimension : il ne s’agit plus seulement de défendre les conditions de travail, mais aussi d’expliquer la technologie, d’en discuter les impacts, de réclamer de la transparence. C’est stimulant, mais aussi épuisant — on avance à tâtons dans un monde qu’on ne maîtrise pas encore.”
  #     """,
  #     four_week
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “Après un mois d’utilisation, la relation à la machine a changé. Les opérateurs ne s’en méfient plus autant, mais ils s’y fient presque trop. Le verdict du module qualité est rarement discuté, même quand on voit que la pièce est bonne. La machine a gagné une forme d’autorité silencieuse.
  #
  #     Cette évolution me dérange un peu, parce qu’on perd la dimension collective de notre métier : avant, les décisions se prenaient à plusieurs, avec des débats, des compromis. Aujourd’hui, c’est un écran qui tranche. Ce n’est pas de la mauvaise volonté, c’est une adaptation naturelle, mais elle pose un vrai risque de déresponsabilisation.
  #
  #     Je plaide pour qu’on instaure un espace de retour d’expérience toutes les semaines, pour comparer les résultats humains et ceux de l’IA. Je sens que c’est important de réintroduire la discussion, de rappeler que la technologie doit nous servir — pas nous remplacer dans notre capacité à juger.”
  #     """,
  #     two_week
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “La direction nous a présenté les premiers indicateurs de performance depuis la mise en place du module. Les taux d’erreur ont baissé, mais ce chiffre cache une autre réalité : on produit plus vite, mais avec moins d’attention. Certains gestes autrefois minutieux disparaissent, remplacés par des automatismes.
  #
  #     Je remarque aussi que l’outil crée une nouvelle hiérarchie invisible : ceux qui maîtrisent l’interface ou comprennent mieux les algorithmes ont plus de poids dans les décisions. Les anciens, eux, se sentent mis de côté. Ce déséquilibre génère des tensions silencieuses que personne n’aborde directement.
  #
  #     J’aimerais que l’entreprise prenne conscience que l’IA ne se résume pas à une question d’efficacité, mais de culture de travail. Si on ne redéfinit pas collectivement nos responsabilités, on risque de perdre une partie de notre savoir-faire au profit d’une dépendance aux systèmes. C’est une réflexion que je compte amener au prochain CSE.”
  #     """,
  #     four_week
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “Je commence à voir comment l’IA influence la hiérarchie informelle dans notre service. Ceux qui s’adaptent le mieux à la machine sont désormais considérés comme les plus performants, même si leur compréhension du métier n’est pas toujours la plus fine. Cela crée une forme d’injustice silencieuse.
  #
  #     L’outil, censé libérer du temps, semble au contraire nous enchaîner à de nouvelles exigences de rapidité et de contrôle. On doit sans cesse justifier nos choix quand on n’applique pas les suggestions de la machine. Ce climat de suspicion commence à peser, surtout sur ceux qui tiennent à garder une part d’autonomie intellectuelle.
  #
  #     Pour moi, la solution passe par la transparence. Nous devons comprendre comment les recommandations sont générées, sur quelles données elles reposent. Je milite pour que les salariés aient accès à cette information — c’est une condition essentielle pour maintenir la confiance et la légitimité de nos décisions humaines.”
  #     """,
  #     two_week
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “Les débats sur l’IA se sont intensifiés ces derniers jours. On sent un clivage entre ceux qui voient l’outil comme un levier de modernisation et ceux qui y voient une menace. Personnellement, je suis dans un entre-deux : je reconnais son utilité, mais je ne veux pas qu’elle remplace notre sens critique.
  #
  #     Lors d’une réunion d’équipe, j’ai proposé de partager les cas où l’IA se trompe ou donne des résultats incohérents. Cela a permis de libérer la parole, de montrer que la machine n’est pas infaillible. Étonnamment, cela a aussi apaisé certaines peurs : le fait de constater ses limites redonne confiance aux collègues.
  #
  #     Ce que j’observe, c’est que l’IA agit comme un révélateur : elle amplifie nos manques de dialogue et nos inégalités de compétences. Mais elle nous oblige aussi à repenser nos façons de travailler. Si on apprend à la remettre à sa juste place, elle pourrait devenir un outil d’émancipation plutôt que de contrôle.”
  #     """,
  #     four_week
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “L’IA a commencé à être intégrée dans davantage de services. Ce qui me frappe, c’est la diversité des réactions : certains y voient une aide bienvenue, d’autres une intrusion. Dans mon service, on l’utilise pour planifier les urgences, mais je remarque que les décisions sont de plus en plus perçues comme automatiques, sans débat collectif.
  #
  #     Les jeunes soignants s’y adaptent très vite, tandis que les plus expérimentés la contestent davantage. J’essaie de maintenir un équilibre entre les deux groupes, en expliquant que l’outil n’est pas une vérité absolue, mais une aide. Pourtant, je sens bien que la confiance dans la machine grandit plus vite que la compréhension de son fonctionnement.
  #
  #     En tant qu’élu, je pousse pour que les équipes soient formées, pas seulement à “utiliser” l’IA, mais à la comprendre. On ne peut pas collaborer sereinement avec un système qu’on ne maîtrise pas intellectuellement.”
  #     """,
  #     two_week
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “On commence à accumuler du recul sur l’IA de triage, et le constat est nuancé. Globalement, le service tourne mieux, les délais d’attente ont diminué, mais la charge émotionnelle des soignants n’a pas baissé. L’outil optimise les flux, pas le ressenti.
  #
  #     Une collègue m’a confié qu’elle se sentait ‘déconnectée’ de son métier, comme si la machine décidait à sa place du sens de ses actions. Cela m’a frappé : l’IA ne modifie pas seulement la façon dont on travaille, mais aussi notre rapport au soin et à la responsabilité.
  #
  #     J’en ai parlé en réunion syndicale : il faudra bientôt poser la question de la place de l’humain dans la prise de décision médicale. Pas pour refuser la technologie, mais pour la remettre au service d’une finalité humaine, pas seulement d’efficacité.”
  #     """,
  #     four_week
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “L’IA s’est installée dans nos pratiques quotidiennes. Au départ, elle servait surtout à suivre les dossiers ; maintenant, elle commence à proposer des priorisations et des alertes. C’est pratique, mais cela crée aussi une dépendance : certains collègues n’osent plus agir sans validation de l’outil.
  #
  #     Ce qui me trouble le plus, c’est le changement d’ambiance : la confiance mutuelle s’effrite, car chacun craint que ses décisions soient comparées à celles de la machine. L’outil est devenu une sorte de témoin permanent, silencieux mais présent.
  #
  #     Je commence à organiser des temps d’échange pour remettre un peu d’humain dans nos décisions. Les collègues apprécient de pouvoir parler de leurs doutes et des erreurs de l’IA. Cela montre qu’on peut coopérer avec la technologie, à condition de ne pas lui laisser le dernier mot.”
  #     """,
  #     two_week
  #   )
  #
  #   insert_conversation(
  #     project,
  #     """
  #     “La période d’expérimentation touche à sa fin, et la direction évoque déjà une généralisation de l’outil. Dans l’ensemble, le bilan est positif sur le plan opérationnel, mais humainement, c’est plus contrasté. Certains collègues disent qu’ils se sentent plus efficaces, d’autres avouent qu’ils ont perdu confiance en leur jugement.
  #
  #     L’IA a introduit une nouvelle manière de travailler : plus rapide, plus mesurée, mais aussi plus froide. On échange moins, on doute plus. Pour moi, cette transformation ne peut pas être évaluée uniquement en termes de performance. Il faut parler de sens, de reconnaissance, de confiance.
  #
  #     J’ai proposé que la collectivité crée un espace de discussion éthique sur les usages de l’IA dans la fonction publique. Si on ne réfléchit pas à ces questions maintenant, on risque de subir les décisions plutôt que de les construire ensemble.”
  #     """,
  #     four_week
  #   )
  #
  #   #
  #   # insert_conversation(project, """
  #   # Mathilde Panot « ne croit pas » en un gouvernement socialiste
  #   #
  #   # Interrogée sur BFM TV par Apolline de Malherbe, la députée Mathilde Panot, présidente du groupe LFI à l’Assemblée nationale, « ne croit pas » en un gouvernement socialiste.
  #   # """)
  #
  #   #
  #   # insert_conversation(project, """
  #   # Lescure n’est pas contre un Premier ministre de gauche
  #   #
  #   # A la question de savoir si un Premier ministre de gauche lui poserait problème, Roland Lescure, ministre de l’Economie démissionnaire, a répondu sur France Inter : « Non. A une condition quand même, c’est qu’il puisse faire ce qu’on n’a pas réussi à faire depuis un an, c’est-à-dire à trouver une majorité capable de voter un budget. »
  #   # """)
  #   #
  #   # insert_conversation(project, """
  #   # Lecornu devrait prendre la parole à 9h30
  #   #
  #   # Le Premier ministre démissionnaire fera une déclaration depuis Matignon, juste avant de recevoir les représentants du Parti socialiste, dans le cadre de ses consultations pour tenter de trouver une issue à la crise politique, a annoncé son entourage.
  #   # """)
  #   #
  #   # insert_conversation(project, """
  #   # Olivier Faure revendique toujours un Premier ministre de gauche
  #   #
  #   # Olivier Faure, premier secrétaire du PS, revendique toujours un Premier ministre de gauche, comme il l’affirme sur France Info. « Nous ne serons pas dans la confusion. Le débat [parlementaire] doit avoir lieu sur tous les sujets », a-t-il déclaré avant sa rencontre avec Sébastien Lecornu à 10 heures pendant laquelle il voudra « vérifier » que la suspension de la réforme des retraites, qui serait « un geste important et une avancée pour les salariés », n'est pas « un écran de fumée ». 
  #   # « Personne ne considère que je suis le prochain Premier ministre », a-t-il ensuite ajouté.
  #   # """)
  #   #
  #   # insert_conversation(project, """
  #   # Pour Mathilde Panot, Olivier Faure se contenterait « des miettes »
  #   # A la question de « censurer un gouvernement Faure », Mathilde Panot a répondu à Apolline de Malherbe : « Nous sommes en train de parler de quelque chose qui n’arrivera jamais. La seule manière pour Olivier Faure d’être nommé Premier ministre, c’est de se contenter des miettes d’un pouvoir qui est en décomposition. »
  #   #
  #   # Puis, en listant les choses qu’il ne ferait pas comme abroger la réforme de la retraite, augmenter le SMIC dans ce pays, ne pas remettre de l’argent dans les services publics.
  #   # """)
  #   #
  #   # insert_conversation(project, """
  #   # « Le compte à rebours pour Macron est lancé », pour Mathilde Panot
  #   #
  #   # Toujours sur BFM TV, Mathilde Panot, présidente du groupe LFI à l’Assemblée nationale, a déclaré : « La macronie est en train d’essayer de gagner du temps car le compte à rebours pour le départ d’Emmanuel Macron est lancé. Quand vous voyez, à la fois dans son propre camp, et un peu partout, le mot d’ordre du départ du président de la République. Et nous, nous sommes magnanimes, nous lui proposons soit de démissionner soit d’être destitué, nous lui laissons le choix. »
  #   # """)
  #   #
  #   # insert_conversation(project, """
  #   # « Il y a une volonté partagée d’avoir un budget avant le 31 décembre », assure Lecornu
  #   #
  #   # Sébastien Lecornu a commencé sa déclaration en assurant qu’il se rendrait à l’Elysée pour présenter au président de la République « des solutions qu’il y a sur la table, si nous arrivons à trouver des solutions. »
  #   # _a
  #   # « Si on voit beaucoup de choses dans la presse, notamment hier, j’ai des bonnes raisons de vous dire, que parmi les bonnes nouvelles, avec l’ensemble des consultations que j’ai pu avoir […] il y a une volonté d’avoir, pour la France, un budget avant le 31 décembre de cette année », a-t-il assuré. Avant d’ajouter : « Et cette volonté créée un mouvement et une convergence évidemment éloignent la perspective de dissolution », a ajouté Sébastien Lecornu.
  #   #
  #   # Il a ensuite évoqué la « réduction de notre déficit qui est clé » pour « la crédibilité de la signature de la France à l’étranger » et la « capacité à emprunter ». « Tout le monde s’accorde à dire que la cible de déficit publique doit être tenue en dessous de 5 % », a dit le Premier ministre.
  #   # """)
  #   #
  #   # insert_conversation(project, """
  #   # « Les ministres qui ont été ministres quelques heures n’auront pas le droit à leurs indemnités », a déclaré Lecornu
  #   #
  #   # Le Premier ministre a voulu terminer sa déclaration sur « un point qui n’est pas que technique » puisqu’il a pu voir qu’un « certain nombre de Français et de Françaises qui se sont émus » : « Il se trouve que les membres du gouvernement lorsqu’ils quittent leurs fonctions ont le droit à trois mois d’indemnités lorsqu’ils n’ont pas de revenus par ailleurs. Il est évident que les ministres qui auront été ministres seulement quelques heures n’auront pas le droit à ces indemnités, j’ai décidé de les suspendre. »
  #   #
  #   # Et de conclure : « On ne peut pas vouloir faire des économies si on ne maintient pas par ailleurs une règle d’exemplarité et de rigueur dans la suite des autres décisions que j’ai pu prendre. »
  #   # """)
  #   #
  #   # insert_conversation(project, """
  #   # 09h44
  #   # La déclaration du Premier ministre est déjà terminée
  #   #
  #   # Elle aura duré moins de cinq minutes. Le Premier ministre a parlé de la Nouvelle-Calédonie, de la situation internationale au Proche-Orient et en Ukraine mais il n'a pas parlé de la réforme des retraites. Il devra s'exprimer de nouveau en fin de journée après les consultations avec la gauche pour voir « quelles concessions elle demande pour garantir une stabilité », « après ou avant » s'être rendu auprès du chef de l'État à l'Élysée.
  #   # """)
  #   #
  #   # insert_conversation(project, """
  #   # Mélenchon ne veut pas du PS à Matignon 
  #   # Consternant ralliement d'Olivier Faure au sauvetage du système. Cessez d'assimiler son choix personnel aux autres composantes du NFP. LFI n'a rien à voir avec ça.
  #   # """)
  #   #
  #   # insert_conversation(project, """
  #   # Le PS reçu par Lecornu
  #   #
  #   # Après son rapide point presse, Sébastien Lecornu reçoit à Matignon la délégation socialiste. Des sujets comme la réforme des retraites et un gouvernement de gauche seront évoqués. Le Premier ministre recevra ensuite les communistes à 11h15 et les écologistes à 12h15.
  #   # """)
  #
  #   # %{
  #   # conversation_id: Repo., organization_id: orga.id}
  #   # |> Roda.Workers.EmbeddingWorker.new()
  #   # |> Oban.insert()
  # end
  #
  # def embed() do
  #   org =
  #     Repo.all(Organization)
  #     |> hd()
  #
  #   conversation =
  #     Repo.all(Conversation)
  #     |> List.last()
  #
  #   %{
  #     organization_id: org.id,
  #     conversation_id: conversation.id
  #   }
  #   |> Roda.Workers.EmbeddingWorker.new()
  #   |> Oban.insert()
  # end
  #
  # def insert_conversation(project, content, date) do
  #   conversation =
  #     Conversations.add_conversation!(%{
  #       project_id: project.id,
  #       fully_transcribed: true,
  #       inserted_at: date
  #     })
  #
  #   chunk =
  #     Conversations.add_chunk!(%{
  #       position: 0,
  #       conversation_id: conversation.id,
  #       path: nil,
  #       text: content,
  #       inserted_at: date
  #     })
  #
  #   # Conversation.update_changeset(conversation, %{inserted_at: date})
  #   # |> Repo.update!()
  #   #
  #   # Chunk.update_changeset(chunk, %{inserted_at: date})
  #   # |> Repo.update!()
  # end
  #
  # alias Roda.LLM.Provider
  # alias Roda.Conversations.Conversation
  #
  # #
  # # def mistral() do
  # #   %{
  # #     name: "Mistral mistral-medium-2508",
  # #     provider_type: "openai",
  # #     api_base_url: "https://api.mistral.ai",
  # #     api_key: "WaI5foGtA6c8EizOmT4LsZhgfG50ZhEq",
  # #     model: "mistral-medium-2508"
  # #   }
  # #   |> changeset()
  # #   |> Ecto.Changeset.apply_changes()
  # # end
  # #
  # # def mistral_e() do
  # #   %{
  # #     name: "Mistral mistral-medium-2508",
  # #     provider_type: "openai",
  # #     api_base_url: "https://api.mistral.ai",
  # #     api_key: "WaI5foGtA6c8EizOmT4LsZhgfG50ZhEq",
  # #     model: "mistral-embed"
  # #   }
  # #   |> changeset()
  # #   |> Ecto.Changeset.apply_changes()
  # # end
  #
  # def trans() do
  #   %{conversation_id: "0199e7ef-d3d9-732a-975b-e530238aaea7"}
  #   |> Roda.Workers.TranscribeWorker.new()
  #   |> Oban.insert()
  # end
  #
  # def r() do
  #   """
  #   "L’introduction de l’IA dans les environnements professionnels a un **impact ambivalent sur l’autonomie des salariés**, oscillant entre **soulagement** et **perte de contrôle**, selon les témoignages analysés. Voici les principaux effets observés, illustrés par des extraits concrets :\n\n---\n\n### **1. Réduction de l’autonomie décisionnelle et dépossession de l’expertise**\nL’IA **standardise les processus** et **remplace partiellement le jugement humain**, ce qui peut **diminuer la marge de manœuvre** des salariés et **dévaloriser leur expertise** :\n- Les décisions autrefois **collégiales et contextualisées** (ex. : évaluation de la qualité des pièces, priorisation des patients) sont désormais **automatisées**, avec des verdicts instantanés qui laissent peu de place à la nuance [cite:019a0720-780a-766c-8a8e-4a05e920934e,019a0720-df14-773a-a1d0-2fa5c123a213].\n- Certains salariés expriment un **sentiment de dépossession** : *\"Avant, nos décisions étaient discutées et partagées entre collègues, maintenant, l’IA émet un verdict instantané. Certains se sentent dépossédés de leur expertise\"* [cite:019a0720-780a-766c-8a8e-4a05e920934e].\n- La **transmission des connaissances tacites** (savoir-faire informel, expérience) se réduit, car les échanges entre collègues diminuent au profit d’une confiance accrue dans les instructions de la machine [cite:019a0720-780a-766c-8a8e-4a05e920934e,019a0720-b040-719c-a652-69f9981f1323].\n\n---\n### **2. Codification des tâches et perte de flexibilité**\nL’IA **structure les routines** de manière plus rigide, ce qui peut **limiter l’adaptabilité** des équipes :\n- Les processus deviennent **\"plus codifiés\"** : *\"Ce qui semblait simple devient plus codifié, et certains expriment une inquiétude : vont-ils perdre leur autonomie ?\"* [cite:019a071f-fc43-7249-adae-7dde70ca96bd].\n- Les salariés doivent **revoir leurs méthodes de travail** et leurs priorités, parfois au détriment de leur **autonomie opérationnelle** (ex. : réorganisation des flux en entrepôt, gestion des plannings médicaux) [cite:019a071f-fc43-7249-adae-7dde70ca96bd,019a0720-df14-773a-a1d0-2fa5c123a213].\n\n---\n### **3. Polarisation des réactions : entre soulagement et résistance**\nLes salariés adoptent des **postures contrastées** face à l’IA :\n- **Soulagement** pour ceux qui voient l’IA comme un **outil de délégation** :\n  - Réduction de la **charge cognitive** (ex. : moins de décisions manuelles à prendre, gain de temps sur les tâches routinières) [cite:019a071f-fc43-7249-adae-7dde70ca96bd,019a0720-b040-719c-a652-69f9981f1323].\n  - Certains y voient une **opportunité de se concentrer sur des tâches à plus forte valeur ajoutée** [cite:019a0720-b040-719c-a652-69f9981f1323].\n- **Résistance** pour ceux qui craignent une **perte de contrôle** :\n  - **Méfiance** envers la machine (*\"Peut-on vraiment faire confiance à l’IA ?\"*) et **crainte pour la reconnaissance de leurs compétences** [cite:019a071f-fc43-7249-adae-7dde70ca96bd].\n  - **Sentiment de dévalorisation** : *\"Certains collègues se sentent dévalorisés\"* quand leur rôle se réduit à valider des propositions algorithmiques [cite:019a0720-b040-719c-a652-69f9981f1323].\n\n---\n### **4. Transformation des dynamiques collectives**\nL’IA **modifie les interactions** au sein des équipes, avec des risques pour la **cohésion** et la **confiance** :\n- **Diminution des échanges informels** : les discussions sur les critères de qualité, les priorités ou les cas complexes deviennent plus rares, ce qui **affaiblit la transmission des savoirs** et le **soutien mutuel** [cite:019a0720-780a-766c-8a8e-4a05e920934e,019a0720-df14-773a-a1d0-2fa5c123a213].\n- **Crainte d’une surveillance accrue** : certains redoutent que l’IA serve à **évaluer leur performance**, ce qui génère de la **méfiance** envers la direction [cite:019a0721-101b-79dd-b14c-6d475f8f3e0f].\n\n---\n### **5. Stratégies d’adaptation pour préserver l’autonomie**\nFace à ces défis, les salariés développent des **pratiques pour rééquilibrer le rapport humain/IA** :\n- **Validation collective des décisions** : instaurer des **points réguliers** pour examiner les
  #   """
  #   |> extract_citation_ids()
  #   |> Roda.Conversations.get_chunk_by_ids()
  # end
  #
  # defp extract_citation_ids(text) do
  #   ~r/\[cite:([\w\-,]+)\]/
  #   |> Regex.scan(text)
  #   |> Enum.flat_map(fn [_full_match, ids_string] ->
  #     ids_string
  #     |> String.split(",")
  #     |> Enum.map(&String.trim/1)
  #   end)
  #   |> Enum.uniq()
  # end
  #
  # def g() do
  #   [a, b] = Repo.all(Provider)
  #
  #   Roda.LLM.chat_completion_stream(b, [%{role: "user", content: "donne moi la méteo sur paris"}])
  #   |> Enum.each(fn
  #     {:chunk, text} ->
  #       IO.inspect(text)
  #       IO.write(text)
  #
  #     {:done} ->
  #       IO.puts("\n\nDone!")
  #
  #     {:error, reason} ->
  #       IO.puts("Error: #{reason}")
  #   end)
  # end
end
