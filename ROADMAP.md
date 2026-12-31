# MarkdownViewer — Feuille de route validée

Plan validé le 19 décembre 2026 à partir de la v0.10.0. Ce document fait référence pour les prochaines versions. [TODOS.md](TODOS.md) conserve l’historique et les tâches antérieures. Les anciennes étapes « v1 à v4 » du backlog sont distinctes des numéros de livraison ci-dessous.

**Cap produit** — Ouvrir un Markdown depuis le Finder aussi simplement qu’un document dans Aperçu. Privilégier la lecture immédiate, l’intégration native, une édition légère, la navigation dans les longues documentations, la confidentialité et la préservation des données.

Fonctionner hors ligne, sans compte obligatoire ni télémétrie par défaut. Garder les fonctions avancées facultatives, limiter la mémoire et l’énergie, conserver macOS 13 et iOS 16 tant que raisonnable. Activer les nouveautés système selon leur disponibilité. Éviter la réécriture du moteur, Electron, une base obligatoire, les plugins JavaScript arbitraires, l’indexation permanente du disque, le cloud propriétaire, la collaboration temps réel et l’IA activée par défaut.

## Pilotage

**Dernière vérification locale du 19 décembre 2026** — 46 tests macOS réussis et scénario iOS réussi sur simulateur. Le précédent lot a aussi été testé sur iPhone Duo physique, 31 ressources web vérifiées après téléchargement. Le scénario iOS redimensionne une vue hébergée. La manipulation de la charnière et la recette manuelle du navigateur de fichiers restent ouvertes.

Cocher chaque lot après vérification et ajouter la référence du test, de la PR ou de la livraison. Scinder un lot si une partie seulement est terminée. Les critères et budgets sont des objectifs à vérifier. Les charges initiales sont indicatives, hors imprévus, et doivent être réestimées après le prototype Duo et les premières mesures.

| Version | Livraison | Priorité | Jours estimés |
|---|---|---|---:|
| 0.11 | Intégrité des documents et mesures initiales | Critique | 3–5 |
| 0.12 | Sécurité et confidentialité | Critique | 3–5 |
| 0.13 | Performances | Haute | 5–8 |
| 0.14 | Interface et préférences | Haute | 5–8 |
| 0.15 | Navigation et lecture | Haute | 4–6 |
| 0.16 | Édition | Haute | 5–8 |
| 0.17 | Rendu enrichi | Moyenne | 4–7 |
| 0.18 | Intégration macOS et productivité | Moyenne | 4–6 |
| 0.19 | iPhone Duo, iPhone, iPad et accessibilité | Moyenne | 5–8 avant ajout du Duo |
| 0.20 | Stabilisation et industrialisation | Haute | 4–6 |
| 1.0 | Publication stable | Critique | 2–4 |

Total initial de 44 à 71 jours, hors surcoût Duo. Les trois premiers sprints suivent l’ordre du tableau. Anticiper les tests et la qualité dès la 0.11. Les petits gains de performance peuvent avancer dès que les mesures de référence existent.

## 0.11 — Fiabilité des documents

**Livrée le 19 décembre 2026 (v0.11.0)**, avec les premiers lots de 0.12, 0.13, 0.14 et 0.19. Les cases ouvertes passent aux versions suivantes.

**Deuxième lot, 19 décembre 2026** — 37 tests macOS réussis. Les cases ci-dessous portent sur les lots complets.

- [x] Vérifier la reprise de saisie en Split après écriture externe sur une fenêtre parmi cinq, sans changement des quatre autres aperçus. Voir [testExternalSaveUpdatesOnlyItsDocumentWindow](MarkdownViewerTests/FileWatcherTests.swift).
- [x] Vérifier les sauvegardes atomiques successives et la suppression suivie d’une recréation avec le même observateur. Voir [FileWatcherTests](MarkdownViewerTests/FileWatcherTests.swift).
- [x] Tester les décisions de rechargement, les fins de ligne, le BOM UTF-8 et le frontmatter Swift. Voir [DocumentReloadTests](MarkdownViewerTests/WebPipelineTests.swift).
- [x] Comparer les sources côte à côte et invalider la confirmation si la version locale, le chemin ou le contenu sur disque change. Tester les instantanés, l’annulation des écritures en attente et la restauration dans une copie sans écrasement. Voir [DraftRecoveryTests](MarkdownViewerTests/DraftRecoveryTests.swift).
- [x] Vérifier Enregistrer sous, le suivi du nouveau chemin, les exports PDF d’une et de plusieurs pages et le texte extrait dans [FileWatcherTests](MarkdownViewerTests/FileWatcherTests.swift). Le chemin d’export direct évite la pagination sans fin observée avec NSPrintOperation en fenêtre arrière.
- [x] Mesurer la partie Swift sur quatre tailles dans [Benchmarks](Benchmarks/README.md). Médianes de 1,10 ms, 10,32 ms, 119,84 ms et 584,25 ms pour 10 Ko, 100 Ko, 1 Mo et 5 Mo. Le temps d’ouverture et le rendu WebKit restent à mesurer.
- [x] Terminer la recette interactive du conflit, de la restauration après arrêt forcé, de l’impression système et des exports incluant diagrammes et images (validée le 19 décembre 2026). Vérifier les déplacements et renommages externes. Voir [DocumentIntegrityTests](MarkdownViewerTests/DocumentIntegrityTests.swift).

- [x] Identifier les révisions du document, écarter les analyses périmées, synchroniser les accents Unicode et contrôler la génération du rendu entre les pages PDF. Voir testRevisionTracksCanonicalUnicodeEdits et testExternalSaveUpdatesOnlyItsDocumentWindow.
- [ ] Vérifier en interaction la navigation et l’export pendant une saisie rapide et une annulation.
- [x] Ne plus signaler de conflit après une sauvegarde de l’app suivie d’une saisie, suivre sans alerte un fichier déplacé, conserver le texte d’un fichier supprimé jusqu’à son retour, effacer le brouillon après Enregistrer sous et vérifier que l’enregistrement automatique n’écrase pas un contenu externe. Voir [DocumentIntegrityTests](MarkdownViewerTests/DocumentIntegrityTests.swift).
- [ ] Distinguer modifications locales, sauvegardes internes et écritures externes. En cas de conflit, proposer de conserver la version locale, recharger avec confirmation ou comparer. Livrer la comparaison détaillée en seconde itération si nécessaire.
- [ ] Gérer renommage, remplacement atomique, déplacement et suppression. Réattacher FileWatcher après Enregistrer sous. Préserver LF, CRLF et BOM UTF-8. Harmoniser le YAML entre WebPipeline, MarkdownOutline et render.js. Expliquer les erreurs de lecture et d’écriture.
- [ ] Cibler la fenêtre active via FocusedValues pour le mode, la recherche, le zoom, le frontmatter, le rechargement, l’impression et l’export.
- [ ] Restaurer les brouillons locaux après incident, proposer la reprise de session, ignorer le document fautif, prévoir un lancement sécurisé après crashs répétés et purger les anciennes sauvegardes de secours. Suivre le dossier CoreAnimation/Metal dans TODOS.md.
- [ ] Ajouter les tests de régression et enregistrer les mesures initiales du corpus 0.13.

**Validation** — Ouvrir cinq documents indépendants. En Split, modifier sur disque puis saisir et exporter. Vérifier la même révision partout, y compris après Enregistrer sous. Simuler un conflit et une interruption forcée. Aucun écrasement silencieux, brouillon récupérable et navigation indépendante.

## 0.12 — Sécurité et confidentialité

- [x] Premier lot vérifié dans [PreviewPolicyTests](MarkdownViewerTests/PreviewPolicyTests.swift). CSP, stockage éphémère, texte brut sans DOMPurify, filtrage des liens et chemins, réglages d’images HTTPS et aperçu Quick Look hors ligne.
- [x] Comparer les 31 ressources à [vendor.sha256](Scripts/vendor.sha256), refuser une copie altérée et contrôler [l’inventaire CycloneDX web](Scripts/web-sbom.json) en CI. Sources retéléchargées et vérifiées le 19 décembre 2026.
- [x] Valider le script de distribution sur une livraison réelle (v0.11.0), puis ne livrer un DMG qu’après tous les contrôles.
- [x] Auditer les dépendances chaque semaine avec [osv.dev](Scripts/audit-dependencies.py), hors bibliothèques incluses dans une autre (DOMPurify dans Mermaid). Secrets : détection et blocage au push activés sur GitHub, historique contrôlé avec gitleaks le 19 décembre 2026.

- [ ] Traiter chaque document comme non fiable dans l’app et Quick Look. Définir une CSP restrictive, limiter les origines et fonctions WebKit, étudier le stockage non persistant. Garder le HTML brut désactivé et Mermaid en mode strict. Si DOMPurify manque, afficher le texte brut sans injecter de HTML.
- [ ] Ouvrir HTTPS dans le navigateur, HTTP selon préférence et mailto dans le client mail sur action explicite. Résoudre les ancres dans la page, les .md relatifs dans l’app et les images locales dans le périmètre autorisé. Demander l’accès hors périmètre. Refuser javascript: et les schémas inconnus.
- [ ] Contenu distant dans l’app avec choix demander par défaut, autoriser ou bloquer. Bloquer les ressources non sécurisées par défaut. Dans Quick Look, aucun chargement distant automatique. Couvrir les images, polices et redirections.
- [x] Établir un manifeste des ressources web avec versions et empreintes SHA-256 vérifiées avant installation. Auditer les dépendances, produire une SBOM, détecter les secrets et masquer chemins et données personnelles dans les journaux.
- [x] Contrôler les entitlements et automatiser les vérifications du Hardened Runtime, des signatures, de la notarisation agrafée et de Sparkle dans Scripts/release.sh.
- [x] App Sandbox étudié le 19 décembre 2026 sur une copie signée, puis écarté tant que l'App Store n'est pas visé : il coupe l'accès aux images placées à côté du document et au fichier supprimé puis recréé. L'extension Quick Look reste en sandbox.
- [x] Borner la complexité et le temps de rendu des documents coûteux : limites de taille et de nombre, page bloquée remplacée par le texte brut dans l’app et Quick Look.

**Validation** — Tester hors ligne, avec une ressource distante témoin, une bibliothèque absente, des liens interdits et une empreinte erronée. Vérifier l’absence de requête de contenu avant accord, le repli en texte et le refus d’une ressource altérée.

## 0.13 — Performances

- [x] Charger Highlight.js, KaTeX et Mermaid à la demande. Vérifier le DOM enrichi et le cas sans bibliothèque lourde dans WebKit. Attendre la fin du rendu avant l’export PDF.
- [x] Regrouper les saisies sur 140 ms, éviter le rendu à texte inchangé et calculer les statistiques et le plan dans une tâche annulable par révision.
- [ ] Mesurer l’ouverture complète et les latences après optimisation, puis comparer à la référence native de la 0.11.

- [ ] Dans Benchmarks/, générer des fichiers de 10 Ko, 100 Ko, 1 Mo, 5 Mo et des cas de 100 images, 50 diagrammes, 500 formules, 1 000 blocs de code. Ajouter un grand README réel. Prévoir generate-fixtures.swift, run-benchmarks.sh et baseline.json.
- [ ] Mesurer en Release avec XCTest, signposts et Instruments sur Apple Silicon identifié. Consigner matériel, OS, révision, nombre de répétitions, médiane et p95. Séparer démarrage à froid, ouverture à chaud, premier texte lisible et fin du rendu enrichi. Inclure les processus WebKit. Publier les écarts en CI.
- [ ] Afficher le texte en premier. Initialiser Highlight.js, KaTeX et Mermaid uniquement si utiles. Différer les images et blocs complexes hors écran. Attendre la fin du rendu pour imprimer et exporter.
- [ ] Éviter flush() à texte inchangé. Regrouper les frappes sur 100 à 250 ms, numéroter les révisions, annuler ou ignorer les résultats périmés et préserver la position de lecture.
- [ ] Calculer plan, YAML, mots et temps de lecture une fois par révision hors du thread principal si coûteux. Réduire les copies, colorer les lignes modifiées, borner les caches de diagrammes et formules. Évaluer le partage des ressources WebKit et le DOM incrémental après profilage.
- [ ] Adapter le rendu à la complexité. Sous 100 Ko, rendu immédiat. Jusqu’à 1 Mo, enrichissement différé. De 1 à 5 Mo, rendu progressif. De 5 à 20 Mo, mode gros document. Au-delà, proposer une ouverture simplifiée.

| Mesure | Cible initiale |
|---|---:|
| 10 Ko à chaud / à froid | < 150 / 300 ms |
| Premier affichage 100 Ko / 1 Mo / 5 Mo | < 500 ms / 1,5 s / 4 s |
| Saisie / aperçu après dernière frappe | < 16 / 250 ms |
| CPU au repos / mémoire totale petit document | < 1 % / 150 Mo |
| Défilement sur écran 60 Hz | 60 images/s |

**Validation** — Comparer à la référence 0.11, mesurer aussi la consommation énergétique et documenter les écarts. Vérifier qu’un README simple n’initialise ni KaTeX ni Mermaid.

## 0.14 — Interface et préférences

- [x] Premier panneau Lecture et confidentialité sur macOS et iOS, mode Focus, préférences typographiques, largeur et interligne, retour à la ligne du code, masquage des statistiques et copie des blocs.
- [x] Prototyper le Split adaptatif sur iPhone Duo. Voir la recette 0.19.

- [ ] Barre native personnalisable avec modes Aperçu, Split et Code, recherche, menu Aa, partage, actions secondaires, infobulles et raccourcis. Panneaux masquables. Afficher mots, durée, encodage, fins de ligne, zoom et progression selon la place.
- [ ] Préférences ⌘, avec Général, Apparence, Lecture, Éditeur, Markdown, Confidentialité, Avancé et Mises à jour. Inclure restauration, mode initial, diagnostics, gros fichiers, fréquence et canal Sparkle.
- [ ] Régler séparément zoom, polices de lecture et monospace, taille, largeur, interligne, paragraphes, alignement et marges. Réinitialisation possible. Thèmes système, GitHub clair/sombre, Sepia, Paper, Midnight et contraste élevé.
- [ ] Mode Focus avec commandes à la demande et sortie par Échap. Accueil désactivable avec dépôt, ouverture, création et documents récents, uniquement sans document.
- [ ] Prototyper les dispositions Duo de la 0.19 dès la conception des barres et du Split. Réestimer la charge après essai.

**Validation** — Tester petite fenêtre, plein écran, clavier seul, thèmes et ouverture Finder sans passage par l’accueil. Comparer les temps d’ouverture à la 0.13.

## 0.15 — Navigation et lecture

- [ ] Plan latéral ou flottant facultatif H1 à H6 avec sections repliables, titre actif, défilement automatique, filtre, copie d’ancre, clavier et largeur mémorisée. Conserver le menu compact.
- [ ] Recherche dans le rendu et la source avec compteur, résultat actif, surlignage global, casse et mots entiers. Expressions régulières et remplacement en source.
- [ ] Liens relatifs et ancres, historique précédent/suivant, nouvel onglet ou fenêtre, liens cassés explicites, restauration de section et position.
- [ ] Signets locaux renommables sans modifier le Markdown. Palette de commandes avec ⌘K si disponible.

**Validation** — Parcourir plusieurs fichiers liés, revenir au titre d’origine, rouvrir le document et vérifier les signets sans changement du fichier.

## 0.16 — Édition légère

- [x] Premier lot : listes et citations continuées, paires, ⌘B, ⌘I, ⇧⌘K, rechercher et remplacer dans la source (⌥⌘F). Voir [EditorAssistTests](MarkdownViewerTests/EditorAssistTests.swift).
- [x] Défilement synchronisé dans les deux sens, désactivable. Voir testSplitPanesFollowEachOther.
- [x] Images collées ou déposées sur Mac, rangées dans `assets/`. Voir testPastedImagesAreStoredNextToTheDocument.

- [ ] Continuer listes, numérotation et citations. Gérer indentation, tabulations, espaces, fermeture des délimiteurs, déplacement et duplication de lignes, commentaires, sélection et accès à une ligne.
- [ ] Tester les raccourcis proposés face aux conventions natives. ⌘B/I pour gras et italique, ⌘⇧K/C pour lien et code, ⌘⇧7/8/9 pour listes numérotées, simples et tâches, ⌘L pour une ligne, ⌥↑/↓ pour déplacer, ⌘D pour dupliquer.
- [ ] Mapper les lignes aux blocs HTML. Synchroniser le défilement dans les deux sens sans boucle, permettre de le désactiver, retrouver la source au clic, surligner brièvement le bloc et conserver la position au changement de mode.
- [ ] Déposer une image ou coller une capture. Gérer assets/, chemins relatifs, aperçu, fichiers manquants et compression facultative.
- [ ] Assistant de tableaux, alignement, lignes, navigation par Tab et conversion CSV/TSV.

**Validation** — Tester annuler/rétablir, sauvegarde et réouverture après chaque famille d’actions. Vérifier la synchronisation sur un document avec images et diagrammes de hauteurs variables.

## 0.17 — Rendu Markdown enrichi

- [x] Alertes GitHub, notes de bas de page et wikilinks relatifs au document. Voir checkExtensions dans [PreviewPolicyTests](MarkdownViewerTests/PreviewPolicyTests.swift).

- [ ] Profils CommonMark, GitHub Flavored Markdown, compatibilité Obsidian et personnalisé. Prioriser alertes GitHub, notes de bas de page, ancres GitHub, [TOC] et tâches interactives. Puis wikilinks, callouts et surlignage. Enfin définitions et codes emoji.
- [ ] Blocs de code avec copie, langage, numéros facultatifs, retour à la ligne, plein écran, lignes mises en évidence et thème indépendant. Comparer Highlight.js et Shiki avant toute migration.
- [ ] Mermaid avec agrandissement, déplacement, zoom, copie, export SVG/PNG, adaptation au thème, limites de rendu et source lisible avec message en cas d’erreur.
- [ ] Frontmatter masqué, YAML brut ou vue structurée avec champs et étiquettes. Préserver la source.

**Validation** — Comparer les rendus de référence par profil et par thème. Vérifier les ancres du plan, le repli en cas d’erreur et l’annulation des changements de tâches en édition. Garder Quick Look en lecture seule.

## 0.18 — Intégration macOS et productivité

- [ ] PDF A4/US Letter avec marges, en-têtes, pieds, pagination, sommaire facultatif, thème distinct et gestion des sauts dans le code et les diagrammes.
- [ ] Export HTML autonome ou fragment, texte brut, RTF et capture PNG de section. Évaluer DOCX après la 1.0.
- [ ] Accélérer Quick Look, simplifier les gros fichiers, préserver le fonctionnement hors ligne, aligner les thèmes, traiter les erreurs et étudier les miniatures Finder.
- [ ] CLI mdview avec fichier, entrée standard via -, --split, --line, --section, --export-pdf et --export-html. Tester notamment git show HEAD:README.md | mdview -.
- [ ] Raccourcis Apple, App Intents et Services macOS pour ouvrir, prévisualiser une sélection, convertir en HTML, exporter en PDF et copier le rendu.
- [ ] Mode dossier facultatif avec arborescence et navigation relative, sans indexation permanente ni base obligatoire.

**Validation** — Vérifier les exports hors ligne avec images, code et diagrammes, les chemins contenant des espaces et l’entrée standard. Mesurer Quick Look à froid.

## 0.19 — iPhone Duo, iPhone, iPad et accessibilité

### iPhone Duo — continuité lecture et édition

- [x] Vérifier le maintien de la vue native pendant un redimensionnement programmé de 780 à 360 puis 780 points sur simulateur et appareil physique iPhone Duo, le 19 décembre 2026. Le [test iOS](MarkdownViewerIOSTests/AdaptiveSplitTests.swift) couvre la saisie dans les deux largeurs, la sélection et le contenu du titre WebKit. L’identifiant de test est distinct de celui de production.
- [ ] Vérifier manuellement le pliage réel, les transitions avec clavier visible, la recherche active, la position de lecture, VoiceOver et les interfaces de grande taille. Les redimensionnements logiciels ne couvrent pas ces interactions.

**Parcours cible** — Commencer une lecture sur l’écran externe, déplier pour corriger le texte face à l’aperçu, puis refermer et reprendre au même passage. La session du document reste propriétaire du texte et de la sélection, quelle que soit la disposition.

- [ ] Dans [ContentView.swift](MarkdownViewer/Sources/ContentView.swift), remplacer l’exclusion systématique de Split sur .phone par une décision selon l’espace réellement utilisable, les régions réservées, le clavier et la taille du texte. Séparer le mode préféré du mode temporairement affiché. Préserver le comportement compact sur les autres iPhone.
- [ ] Exploiter les informations de disposition du système quand disponibles. Respecter les zones sûres, occultations et divisions. Éviter les dimensions propres à un modèle et les commandes sous la charnière. Prévoir un repli adaptatif sur les anciennes versions d’iOS.

| Configuration | Expérience à réaliser |
|---|---|
| Fermé, écran externe | Une vue à la fois, bascule lecture/source à portée du pouce, plan en feuille et commandes système adaptées à la faible hauteur. |
| Ouvert à plat | Offrir source et aperçu côte à côte ou plan et lecture. Garder la lecture centrée si l’utilisateur préfère un seul panneau. Agrandir tableaux et diagrammes à la demande. |
| Partiellement ouvert en livre | Utiliser la séparation verticale pour aligner les deux volets. Garder boutons et poignées hors du pli. En lecture simple, proposer le plan face au texte. |
| Posé comme un portable | Si la hauteur utile le permet, aperçu en haut et édition en bas. Quand le clavier occupe le bas, privilégier la ligne active et les outils d’édition, avec retour rapide à l’aperçu. |
| En appui pour lecture mains libres | Mode Focus lisible, taille réglable et commandes accessibles sur la surface visible. |
| Fenêtre étroite ou multitâche | Revenir à un volet si nécessaire, sans perdre la préférence Split. Restaurer la disposition quand la place revient. |

- [ ] Conserver le brouillon, l’historique d’annulation, la sélection, le focus, le résultat de recherche, le zoom et la section visible. Restaurer la position par bloc ou ligne source après remise en page plutôt que par nombre de pixels.
- [ ] Éviter de rouvrir le fichier ou de relancer le rendu complet à chaque variation de géométrie. Mesurer les transitions et vérifier les grands documents, tableaux, images et diagrammes.
- [ ] Tester dans le simulateur Duo de Device Hub puis sur appareil réel si disponible. Consigner matériel, version système et limites de validation.

**Recette Duo** — Ouvrir un fichier depuis Fichiers, chercher une occurrence, déplier, passer en Split, saisir sans enregistrer, tourner, plier en livre puis poser avec clavier, refermer et rouvrir. Répéter avec grande police, VoiceOver et clavier externe. Vérifier sélection, annulation, résultat actif et ancre de lecture. Aucun texte perdu, commande masquée par le pli ou enregistrement involontaire. Tester aussi le retour à un seul volet en multitâche.

Références Apple consultées le 19 décembre 2026 — [Design for iPhone Duo](https://developer.apple.com/videos/play/tech-talks/111466/), [régions réservées en SwiftUI](https://developer.apple.com/forums/thread/847833), [simulation avec Device Hub](https://developer.apple.com/documentation/xcode/interacting-with-your-app-in-device-hub).

### Socle mobile et accessibilité

- [ ] iPhone compact avec plan en feuille, barre tactile au-dessus du clavier, contrôles simplifiés et tableaux et diagrammes adaptés.
- [ ] iPadOS avec Split redimensionnable, fenêtres multiples, clavier externe, pointeur et glisser-déposer. Évaluer NSFilePresenter pour le rechargement externe.
- [ ] Tester Fichiers et iCloud Drive, ouverture, sauvegarde, conflits, recherche, impression, frontmatter et thèmes sur iPhone et iPad. Traiter séparément la décision de distribution App Store.
- [ ] VoiceOver, navigation au clavier, Dynamic Type, contraste, réduction des animations et de la transparence, libellés, titres sémantiques et alternatives textuelles aux diagrammes.
- [ ] String Catalogs avec anglais et français en P0, allemand et espagnol en P1, italien, portugais et japonais en P2. Vérifier pluriels, raccourcis et sens droite-gauche.

## 0.20 — Stabilisation et industrialisation

- [ ] Extraire progressivement les responsabilités dans App (commandes, préférences), Documents (session, analyse, surveillance et conflits), Editor (commandes, coloration, règle), Preview (coordination, cache et synchronisation), Security (navigation, ressources et WebKit), Services (exports, récupération et mises à jour), Views et Shared (pipeline web, plan et YAML). Mutualiser le moteur et les règles avec Quick Look.
- [ ] Introduire SwiftLint et SwiftFormat, renforcer Strict Concurrency par étapes vers Swift 6, réduire les try? silencieux, structurer erreurs et OSLog, centraliser constantes et URL GitHub, documenter les interfaces et supprimer le code mort.
- [ ] Partir des 29 tests macOS de la 0.10.0. Viser 80 % de couverture de la logique métier testable, des tests de régression systématiques, des captures de référence par thème et des tests Swift/JavaScript sur les exemples du dépôt.
- [ ] Cible indicative de 200 tests. Parsing et YAML 30, documents 25, surveillance et conflits 20, édition 25, rendu JS 25, sécurité 25, export 10, récupération 10, interface 20 et performances 10.
- [ ] CI sur PR avec lint, format, builds macOS et iOS, tests Swift puis JS et UI, benchmarks et contrôles de sécurité. Après validation explicite de la publication, signer, notariser, préparer le DMG et vérifier Sparkle.

**Validation** — Reproduire la compilation depuis un checkout propre, analyser les écarts de performance et de couverture, vérifier les deux plateformes et tester une mise à jour depuis la version distribuée précédente.

## 1.0 — Livraison stable

- [ ] Rejouer le cycle ouverture, édition, conflit, sauvegarde, récupération, export et fermeture sur plusieurs fenêtres. Valider Quick Look, les parcours mobiles dont Duo, l’accessibilité et la localisation.
- [ ] Documenter les performances obtenues, les limites connues et les plateformes réellement testées. Traiter les régressions critiques avant publication.
- [ ] Finaliser le guide utilisateur, les raccourcis, la politique de confidentialité, le dépannage et les notes de version. Vérifier installation, mise à jour et procédure de retour à la version précédente.

## Après la 1.0 — Pistes à évaluer selon les usages

- [ ] **1.5 — Documentation technique.** Ouvrir un dépôt local, parcourir README, CONTRIBUTING, CHANGELOG et docs, rechercher dans le dossier, consulter éventuellement l’historique Git. Évaluer DOCX.
- [ ] **2.0 — Comparaison et validation.** Comparer les sources puis les rendus. Signaler liens, images et ancres absents, hiérarchie des titres, blocs non fermés, erreurs YAML, Mermaid et Markdown.
- [ ] **2.5 — Développeurs et agents.** Vues facultatives AGENTS.md, CLAUDE.md, SKILL.md, MEMORY.md, PLAN.md, TODOS.md et ARCHITECTURE.md. Estimation de tokens, résumé, navigation, métadonnées, copie de sections, références et avancement. Traiter les instructions comme du texte sans exécution.
- [ ] **Présentation.** Diapositives par séparateurs, plein écran, clavier, diagrammes, thèmes, notes et PDF.
- [ ] **3.0 — Documentation locale enrichie si les usages le justifient.** IA facultative pour résumer, expliquer, traduire, reformuler, générer un plan et améliorer la documentation. Privilégier les modèles locaux. Exiger une action et un consentement explicites avant toute transmission à un fournisseur configuré.
