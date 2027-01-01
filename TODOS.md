# TODOS — MarkdownViewer

Consulter le [plan validé de la v0.11 à la v1.0 et les pistes suivantes](ROADMAP.md), dont le volet iPhone Duo en v0.19.

Légende : `[ ]` à faire · `[~]` en cours · `[x]` fait · `[-]` annulé

## v1 — MVP Viewer

### Indispensables
- [x] Initialiser le projet Xcode SwiftUI (cible macOS 13+) — via XcodeGen
- [x] Configurer file association `.md` / `.markdown` dans `Info.plist` (CFBundleDocumentTypes + UTImportedTypeDeclarations)
- [x] Architecture `DocumentGroup` + `FileDocument` pour multi-fenêtres et Open Recent gratuits
- [x] `WKWebView` intégré dans une vue SwiftUI (`NSViewRepresentable`)
- [x] Bundle web local : `index.html` + markdown-it + highlight.js + KaTeX + Mermaid + DOMPurify + CSS GitHub
- [x] Pipeline de rendu : Swift lit le fichier → injecte le contenu via `evaluateJavaScript` → markdown-it parse → DOM rendu
- [x] Support dark mode auto (CSS `prefers-color-scheme` + injection de `data-theme` synchro avec NSApp.effectiveAppearance)
- [x] Sélection / copier texte natif WKWebView

### Fonctionnalités validées
- [x] Live reload : observer le fichier (DispatchSource sur file descriptor) et rafraîchir le rendu
  - URL récupérée via `webView.window?.representedURL` (posée par DocumentGroup, pas besoin de `ReferenceFileDocument`)
  - Debounce 120 ms, gestion atomic save (rename → re-bind sur nouveau fd)
  - Latence mesurée : 130 ms entre modif disque et re-rendu
- [x] Recent files : géré par `DocumentGroup` (à vérifier au runtime)
- [x] Find in document : `Cmd+F` ouvre une `FindBar` SwiftUI flottante, `Cmd+G` / `Cmd+Shift+G` pour next/prev, Esc pour fermer — utilise `WKWebView.find(_:configuration:)` natif
- [x] Print / Export PDF : `Cmd+P` via `WKWebView.printOperation` natif (le bouton "Save as PDF" du dialog macOS gère l'export)
- [x] Export PDF direct (sans passer par le dialog d'impression) — livré 2026-08-04, bouton toolbar + *File → Export as PDF…*, `NSSavePanel` + `NSPrintInfo.jobDisposition = .save` sur le même `printOperation`. Inspiré de la toolbar BmadBrowser.

### Polish v1
- [x] App icon — "M↓" indigo squircle, généré par `Scripts/make-icon.swift` (10 tailles + Contents.json)
- [x] Test sur fichiers de stress : README de gros repos, fichier de 1 Mo, doc avec 100 images (2026-12-21 : mesures dans ARCHITECTURE ; le menu Plan figeait la fenêtre sur les gros fichiers, limité à 200 entrées)
- [x] Vérifier signing minimal — dépassé : releases signées Developer ID + Hardened Runtime + notarized depuis v0.5.1
- [x] Test runtime : ouvrir sample.md, vérifier rendu (math, code highlight, mermaid, dark mode) — validé visuellement « c'est super propre »
- [x] NSLog → `os.Logger` avec subsystem `com.vincent.MarkdownViewer` (observabilité fiable via `log show`)
- [x] Build Release + install dans `/Applications/MarkdownViewer.app` (4,4 Mo)
- [x] Définir l'app comme handler par défaut `.md` dans Finder via `duti` (couvre aussi `markdown`, `mdown`, `mdwn`, `mkd`, `mkdn`, `public.plain-text`)

## v2 — Édition (livrée 2026-05-02, commit `7f77874`)

- [x] Toggle Preview / Source via segmented Picker en toolbar (`Cmd+/` cycle Preview → Split → Source)
- [x] Mode split (preview + code côte à côte) via `HSplitView` (divider draggable)
- [x] Éditeur natif `MarkdownEditor` (NSTextView wrapper) avec coloration syntaxique Markdown via regex sur `NSTextStorage` (titres, gras, italique, code inline, code blocks, liens, citations, marqueurs de listes)
- [x] Sauvegarde via `FileDocument` (`Cmd+S` natif + auto-save sur perte de focus, géré par DocumentGroup)
- [x] Indicateur "modifié" dans la barre de titre (point dans le close button — comportement NSDocument standard)
- [x] Undo / Redo natif via `NSTextView.allowsUndo = true`
- [x] CFBundleTypeRole : Viewer → Editor

## v3 — Multi-plateforme (Phase A/B/C livrées 2026-05-02, commit `039860a`)

- [x] **Phase A** — Refacto cross-platform de toutes les sources (`#if os(macOS|iOS)`) : WebView dual NS/UIViewRepresentable + Coordinator partagé, MarkdownEditor wrappers NSTextView/UITextView + Highlighter + Palette, ContentView filtre Split sur iPhone + HSplitView→HStack, FindBar débarrassé d'AppKit
- [x] **Phase B** — Second target `MarkdownViewerIOS` dans `project.yml` + `Info-iOS.plist` (UISupportsDocumentBrowser, LSSupportsOpeningDocumentsInPlace, UIFileSharingEnabled, iOS 16+, iPhone+iPad)
- [x] **Phase C** — Asset catalog étendu : entrée universelle 1024x1024 iOS marketing, `Scripts/make-icon.swift` génère le PNG iOS
- [x] **Phase D** — `xcodebuild` iOS Simulator vert (2026-05-02, après install runtime iOS 26.4.1 ~8.5 Go via `xcodebuild -downloadPlatform iOS`). Un fix iOS 16 dans `FindBar.swift` (`.separator` shape style était iOS 17+, remplacé par helper `#if`-guarded `Color(uiColor:.separator)` / `Color(nsColor:.separatorColor)`). Build CLI nécessite `CODE_SIGNING_ALLOWED=NO` à cause du xattr `com.apple.provenance` macOS Sequoia (Xcode IDE gère ça correctement).
- [ ] **Phase E** — Smoke test runtime iPad/iPhone Simulator depuis Xcode IDE (ouvrir un .md, tester preview/split/source, find, print, dark mode auto, frontmatter toggle) — simulateur fait le 2026-12-20 et le 2026-12-23 (iPad Pro 13, iOS 27.2 : ouverture, rendu, sombre/clair auto, frontmatter masqué ; bug du passage sombre → clair corrigé, PR #57 `05a876a`). Reste : recherche et impression, à essayer sur l'iPhone de Vincent (pas d'app Simulator sur ce Mac pour taper)
- [ ] **Phase F** — App Store distribution (signing, sandbox audit, review process) — différé
- [ ] Tester compatibilité Files.app + iCloud Drive — à faire en Phase E
- [ ] Live reload iPadOS via `NSFilePresenter` — backlog post-v3 si demande

## v0.2.x — Polish

- [x] Détection + toggle du YAML frontmatter (Obsidian / Tolaria / Jekyll) — bouton 🏷️ dans la toolbar, raccourci `⇧⌘Y`, persisté via `@SceneStorage`, désactivé si pas de frontmatter

## v4 — Auto-update (macOS, depuis GitHub Releases) — livré puis remplacé par Sparkle en v0.6

- [x] **Choix mécanisme** : version maison (URLSession + GitHub Releases API), Sparkle reporté à plus tard si le projet grandit
- [x] `Sources/UpdateChecker.swift` (macOS-only) : fetch `releases/latest`, compare semver numérique, NSAlert Download/Later/Skip — **supprimé en v0.6, remplacé par Sparkle**
- [x] Auto-check au lancement avec debounce 7 jours + menu "Check for Updates…" (non-silent)
- [x] Bump `MARKETING_VERSION` macOS `0.1.0` → `0.3.0` dans `project.yml`
- [x] Pipeline release : **`Scripts/release.sh <version>`** (build Release + codesign via staging dir `ditto --noextattr` + DMG via `hdiutil`). Imprime la commande `gh release create` à exécuter ensuite.
- [x] **Premier release `v0.3.0` publié** sur GitHub : https://github.com/vincentlauriat/MarkdownViewer/releases/tag/v0.3.0
- [x] **Migration vers Sparkle** — faite en v0.6.0 (Sparkle 2.9.1 SwiftPM, paire EdDSA, `SUFeedURL` + `SUPublicEDKey`, appcast généré par `release.sh`)
- [-] **iOS / iPadOS** : pas applicable hors App Store / TestFlight — feature macOS uniquement

## v0.5 — Polish éditeur (livré 2026-05-04)

- [x] Numéros de ligne dans une marge gauche (gutter) sur le `MarkdownEditor`, modes Source + Split, **macOS uniquement** — `NSRulerView` sous-classée, ~170 lignes Swift, spec : `docs/superpowers/specs/2026-05-03-line-numbers-gutter-design.md`. Validé visuellement par Vincent le 2026-05-04 sur `sample-long.md` (541 lignes, transition 2→3 digits, soft-wrap, mode Source + Split, dark/light, undo)
- [x] **Notarized release pipeline (v0.5.1)** — Developer ID + Hardened Runtime + notarytool submit + stapler staple dans `Scripts/release.sh`. Plus de "right-click → Open" Gatekeeper sur les versions notarized.

## v0.7 — Zoom + highlight ligne courante (livré 2026-05-05)

- [x] **F — Zoom contenu** (`⌘+` / `⌘-` / `⌘0`) — `WKWebView.pageZoom` piloté par `@SceneStorage("zoomRatio")`, step 0.1, range [0.5, 3.0]. macOS only.
- [x] **D — Highlight ligne courante dans le gutter** — `LineNumberRulerView` observe la sélection du `NSTextView`, dessine le numéro en bold + `controlAccentColor`. Toggle via menu + `@SceneStorage`.
- [x] **G — Drag&drop `.md` sur l'icône Dock** — gratuit avec `DocumentGroup`, validé visuellement par Vincent au runtime (2026-05-05).

## v0.6 — Auto-update Sparkle + Help/What's New/About internes (livré 2026-05-04)

- [x] **Sparkle 2** intégré via SwiftPM — remplace le `UpdateChecker` maison. UI moderne, Install-and-Relaunch one-click, EdDSA signature en plus de la notarization Apple. `appcast.xml` hébergé dans `main` (raw.githubusercontent.com).
- [x] **Fenêtre Help interne** (`⌘?`) — fetch README depuis GitHub raw, rendu via le `WebView` existant, bouton "View README on GitHub".
- [x] **Fenêtre What's New interne** — fetch `/releases` via API GitHub, concat des release notes, rendu via WebView, bouton "View all releases on GitHub".
- [x] **Fenêtre About custom** — `CommandGroup(replacing: .appInfo)` + `AboutWindowView` avec icon, version, description, bouton "View on GitHub", copyright. `windowResizability(.contentSize)`.
- [x] **`Scripts/release.sh`** étendu — auto-fetch Sparkle CLI tools, sign chaque sub-binary de `Sparkle.framework` (Autoupdate + 2 XPC + Updater.app + framework), génère `appcast.xml` automatiquement.
- [x] **`UpdateChecker.swift` supprimé** — Sparkle prend tout en charge.
- [x] **Bug fix** — stack overflow dans `HelpWindows.swift` causé par une extension `View.footer` qui wrappait `self`. Refactorisé en `FooterBar` sibling struct.

## v0.8 — Quick Look + robustesse (livré : v0.8.0 le 2026-05-05, v0.8.1 le 2026-06-14)

- [x] **Quick Look extension** (`MarkdownViewerQL`) — preview Finder barre d'espace, même pipeline web, sandbox read-only, validé en prod sur release Developer ID
- [x] **What's New épuré** — endpoint `/releases/latest`, un seul bloc de notes au lieu de tout l'historique
- [x] **Workaround crash CoreAnimation/Metal (v0.8.1)** — fenêtre épinglée sRGB 8-bit (`window.colorSpace = .sRGB` + `contentsFormat = .RGBA8Uint`) + WebView opaque, contourne les shaders half-float manquants sur M4 (macOS 26.5.1 / 27.0 beta). Validé au scroll par Vincent.
- [x] **Escalade crash : `toneMapMode = .never` (2026-07-05)** — couche WebView + arbre de layers complet de chaque fenêtre au `didBecomeKey`, après récidive sur cache Metal vierge (hypothèse cache corrompu réfutée). Branche `fix/tonemap-never-mitigation`, build + tests OK — **validation scroll confirmée par Vincent (2026-07-18)**.
- [ ] **Soumettre le rapport de bug à Apple** via Feedback Assistant (`docs/apple-feedback-coreanimation-crash.md` + 13 `.ips` dans `docs/crash-reports/`) — **encore plus urgent** : l'hypothèse cache est réfutée, seul Apple peut corriger la racine
- [x] **Rotation clé Sparkle assumée** — clé `9PD2` officielle, warning DO NOT REGENERATE dans `release.sh`, note « update manuel une fois » dans les release notes v0.8.1
- [x] **Backup de la clé privée Sparkle** hors keychain — fait le 2026-07-02, intégrité vérifiée par signature comparée (emplacement documenté dans MEMORY.md ; reste à le copier dans un gestionnaire de mots de passe)

## v0.9.1 — Robustesse crash + Save As (livrée 2026-07-18)

- [x] **CrashRecovery** (`Sources/CrashRecovery.swift`) — watchdog `/bin/sh` détaché qui survit au process, relance l'app après une sortie anormale (le crash CoreAnimation/Metal ci-dessus peut encore `abort()` le process depuis son propre thread de rendu, sans code app sur la pile fautive). Marqueur de session dans Application Support (epoch + compteur de relances + documents ouverts), garde-fou 3 relances consécutives max, reset après 60 s de session saine, purge le Saved Application State d'Apple après une relance (observé : conflit CoreUI recursive-lock au premier rendu sinon).
- [x] **Save As… visible dans le menu File** — `CommandGroup(after: .saveItem)` envoie `NSDocument.saveAs(_:)` via la responder chain. Le natif `.saveItem` par défaut de `DocumentGroup` expose déjà "Save As…" mais uniquement caché derrière ⌥ (alternate de "Duplicate") — item ajouté pour le rendre toujours visible, sans remplacer le groupe par défaut (`CommandGroup(replacing: .saveItem)` casse le bridge SwiftUI/NSDocument : Save lui-même cesse de fonctionner, vérifié empiriquement avant d'adopter la bonne approche).

## v0.10.0 — Menu Plan, Export PDF direct, barre de stats (livrée 2026-08-04)

- [x] **Menu "Plan" (document outline)** — icône toolbar listant les titres du document, clic → scroll direct. `MarkdownOutline.swift` (parseur Swift aligné sur ce que `markdown-it` rend comme titre top-level). Porté depuis la toolbar de l'app sœur BmadBrowser.
- [x] **Export PDF direct** — bouton toolbar + *File → Export as PDF…*, `NSSavePanel` + `NSPrintInfo.jobDisposition = .save` sur le `printOperation` existant.
- [x] **Barre de statistiques** — nombre de mots + temps de lecture, sous l'aperçu (masquée en mode Source).
- Détails techniques et vérifications dans `CHANGES.md`. PR #6, mergée sur `main`, release DMG notarisée + stapled + Sparkle EdDSA signée.

## Backlog (post-v3)

- [x] Quick Look extension (preview Markdown dans Finder avec barre d'espace) — livré v0.8.0, validé par Vincent en prod
- [x] Sélecteur de thèmes (Auto / GitHub Light / GitHub Dark / Sépia) — livré le 2026-07-02 (branch `feat/theme-picker`) : menu 🎨 toolbar, persisté par fenêtre, thème forcé via appearance de la WKWebView, palette sépia via custom properties CSS. Extension future : thèmes custom utilisateur.
- [x] Table of contents flottante / sidebar — livré 2026-08-04 sous forme de menu toolbar "Plan" (`MarkdownOutline.swift`, pas une sidebar : outline calculé côté Swift, scroll géré côté JS par index) ; branche `feature/outline-toolbar`, inspiré de la toolbar BmadBrowser
- [x] Zoom contenu (Cmd +/-) — livré v0.7.0
- [x] Drag & drop de `.md` sur l'icône Dock (gratuit avec DocumentGroup) — validé v0.7.0
- [ ] Distribution App Store (signing + sandbox + review process)
- [ ] Migrer highlight.js → Shiki si la qualité de coloration devient un problème
- [x] Init repo git + premier commit + repo public GitHub : https://github.com/vincentlauriat/MarkdownViewer
- [x] README anglais top qualité (badges, archi diagram, tech stack, roadmap, contributing)
- [x] LICENSE MIT

## Intégrité des documents — restes de la relecture du 2026-12-19

- [x] Signaler sans fenêtre modale qu'un fichier ouvert a été supprimé ou mis à la corbeille (bandeau avec « Save As… »)
- [x] Reproposer les brouillons au lancement suivant après « Later » ; « Later » ne masque plus les suivants ; ignorer les brouillons d'une autre copie de l'app en cours d'exécution
- [x] Mettre à jour le marqueur de session quand un fichier ouvert est déplacé
- [x] FileWatcher : `ENOTDIR` traité comme `ENOENT` ; renommage d'un dossier parent pendant l'attente ; tout retour du fichier est signalé (la course à la réinscription n'a pas été reproduite en 30 essais)
- [x] Tester l'enregistrement automatique après « Keep My Edits » : macOS refuse d'écraser le disque
- [x] Après « Keep My Edits », macOS affiche sa propre feuille « Save Anyway / Revert » à l'enregistrement automatique suivant : conservée (décision du 2026-12-19)
- [x] Arrêt forcé réel sur une instance isolée : marqueur, dossier personnel temporaire et proposition du brouillon vérifiés
- [x] Vérifier à la main la réouverture des documents (« Open Selected ») et « Save a Copy… » après un arrêt forcé
- [x] La barre de recherche recouvre les boutons des bandeaux (images distantes, fichier supprimé)
- [x] FileWatcher : un lien symbolique parent redirigé pendant l'attente n'est pas détecté
- [x] FileWatcher : le retour d'un fichier dans un dossier illisible est détecté (vérification toutes les 2 s)
- [x] Brouillons : une session qui disparaît pendant le listage ne doit pas l'interrompre ; distinguer une erreur de lecture passagère d'un brouillon endommagé

## v0.11.0 à v0.12.0 (2026-12-19) — suites

- [x] `release.sh` : construire le DMG hors de `release/` et ne l'y déplacer qu'après notarisation et signature Sparkle vérifiées
- [x] `release.sh` : exiger `status: Accepted`, lancer `spctl` sur l'app du DMG, refuser un `CFBundleVersion` qui n'augmente pas
- [x] Formules : markdown-it retirait des `\` avant KaTeX (`\\` des matrices et `\,` perdus) ; extraire les formules avant l'analyse Markdown
- [x] CI : `testExternalSaveUpdatesOnlyItsDocumentWindow` ouvre ses fenêtres une par une ; des processus web lancés ensemble se partageaient un emplacement du cache des shaders Metal et l'un attendait son verrou sans fin (60/60 passages sur 3 machines GitHub, 2026-12-21)
- [ ] Question ouverte : un utilisateur sous macOS 15 qui ouvre plusieurs fichiers d'un coup peut-il voir un aperçu bloqué par cette collision ? Non observé ; sur le Mac de Vincent (macOS 27), les processus web de l'app n'ont pas de cache Metal
- [x] iPhone et iPad : le menu Rename prenait les touches du sélecteur de mode, impossible de passer en Source ; sélecteur déplacé dans la barre du bas (2026-12-20)
- [x] iPad en paysage : Split disparaissait, une bande réservée au bord de l'écran étant prise pour une pliure (2026-12-20)
- [-] iOS : écran blanc au retour à l'aperçu, vu seulement en Debug sur simulateur ; Vincent ne le voit pas sur son iPhone Duo (2026-12-20)
- [x] iOS : boutons du système (« Create Document », « Rename ») dans la langue de l'appareil (2026-12-20)
- [x] iOS : modification d'un fichier confirmée par Vincent sur son iPhone Duo (2026-12-20)
- [x] iOS : Split confirmé par Vincent sur son iPhone Duo (2026-12-20)
- [x] CI : lancer `AdaptiveSplitTests` sur un simulateur iPhone (2026-12-20)
- [x] Traduire les textes propres à l'app en français, sur Mac, iPhone et iPad (`Localizable.xcstrings`)
- [x] v0.12.0 : mise à jour Sparkle depuis 0.11.1 et Quick Look confirmés par Vincent, lauriat.fr envoyé par FTP (2026-12-20)
- [x] `release.sh` : retirer la copie `build/…/Release/MarkdownViewer.app` de Launch Services et la supprimer en fin de script ; le 2026-12-20 macOS l'ouvrait à la place de celle d'Applications
- [x] Proposer MarkdownViewer comme app par défaut des fichiers Markdown (non publié)
- [x] Mermaid 11.17.2 (DOMPurify 3.4.12 inclus, avis restants non applicables)
- [ ] Mermaid 13 : réécriture sans nettoyage HTML, sortie le 2026-12-16 ; à réévaluer quand elle aura mûri
- [x] Mermaid : une couleur invalide casse tous les diagrammes jusqu'au rechargement (appeler `mermaid.mermaidAPI.reset()` après un échec)
- [x] Mermaid : un libellé en `position:fixed` peut dessiner hors de son diagramme (`contain: paint` sur `.mermaid`)
- [x] Mermaid : texte de `treeView` presque illisible en thème sombre
- [x] Quick Look : l'erreur tardive d'une ancienne page pourrait toucher la nouvelle (comparer aussi la vue web)
- [x] Quick Look : texte brut si WebKit s'arrête ou ne répond plus
- [x] Aperçu bloqué : taper sans pause repousse le passage au texte brut (le délai repart à chaque modification)
- [x] Export PDF : une modification qui bloque la page pendant l'export garde l'ancien processus en vie (`PreviewPDF.write` retient la vue) — la vue n'est plus retenue entre deux étapes
- [x] TestFlight : icône, déclaration de confidentialité et de chiffrement
- [x] TestFlight iPhone/iPad : fiche App Store Connect et premier envoi (0.14.0 build 12, validé par Apple)
- [x] TestFlight Mac : cible `MarkdownViewerMAS` envoyée (PR #31)
- [x] TestFlight : groupe interne « Interne » créé, builds iOS et Mac 12 dedans
- [x] TestFlight : Vincent ajouté comme testeur du groupe « Interne » (nouvelle fiche par l'API)
- [x] Export PDF : texte sombre sur fond blanc quel que soit le thème de la fenêtre (retour de Vincent sur TestFlight 15 : l'export reprenait le fond noir), impression comprise (2026-12-22)
- [x] TestFlight Mac : impression et app par défaut vérifiées dans le build installé (Vincent, 2026-12-22)
- [x] Avant une sortie sur l'App Store : « What's New » et l'aide renvoient vers GitHub, où se trouve le DMG (copie App Store : aide → lauriat.fr, sans « What's New »)
- [x] iOS : un fichier ouvert de l'extérieur alors que l'app est déjà sur son accueil ne s'affiche pas (simulateur iOS 27.2 ; une app `DocumentGroup` minimale fait pareil). À vérifier sur un vrai iPhone — fonctionne sur l'iPhone de Vincent, TestFlight 15 (2026-12-22)
- [x] FileWatcher (relecture PR #40) : surveiller aussi les dossiers au-dessus du dossier atteint par un lien (2026-12-21)
- [x] FileWatcher (relecture PR #45, faible) : dans une chaîne `lien1 → /A/B/lien2 → …`, les dossiers au-dessus des liens intermédiaires (`/A/B`) sont surveillés pendant l'attente (2026-12-21)
- [ ] FileWatcher (relecture PR #45, faible) : un dossier créé entre `open` et l'enregistrement de la source pourrait être manqué. Possible à la lecture du code, non reproduit en 10 essais (2026-12-21) ; le gestionnaire d'enregistrement pourrait comparer `resolve(url).end`
- [x] FileWatcher : document ouvert, les dossiers au-dessus du fichier, de son chemin et des liens sont surveillés ; un dossier remplacé mène au nouveau fichier (2026-12-22) ; limite de fichiers ouverts relevée à 4096 au lancement (256 pour une app lancée du Finder, mesuré)
- [x] FileWatcher, version Mac App Store : vérifié le 2026-12-22 sur l'archive TestFlight 0.14.4 (17). Le rechargement d'un document modifié fonctionne. Aucun refus du bac à sable dans la console. En revanche, remplacer un dossier au-dessus du document n'est pas suivi : la fenêtre garde l'ancien fichier (elle relit le chemin seulement quand l'ancien fichier change). Même comportement qu'avant la 0.14.4 ; la version DMG, elle, suit (13 dossiers surveillés, vu avec lsof). Cas rare, laissé tel quel
- [ ] FileWatcher : en attente, regrouper les redémarrages quand le dossier surveillé est très actif. Mesuré le 2026-12-21 : 200 fichiers créés d'un coup, 11 redémarrages ; pas de besoin démontré
- [x] FileWatcher : un lien cassé vers un dossier hors du chemin du document (`lien → /ailleurs/manquant`) : le retour de ce dossier n'est pas vu, seuls les dossiers du chemin lexical sont surveillés (déjà le cas avant la PR #39) ; le dernier dossier atteint en suivant les liens est surveillé (2026-12-21)
- [x] FileWatcher : liens symboliques en chaîne, seul le lien du chemin est surveillé ; chaque lien rencontré est surveillé, fichier ouvert ou absent (2026-12-21)
- [x] Imprimer ou exporter en PDF pendant un rendu bloqué garde l'ancien processus en vie (l'appel en attente retient la vue)
- [x] Interrompre un rendu qui ne se termine pas (remplacer la WKWebView bloquée)
- [x] lauriat.fr : compléter la page MarkdownViewer (marché, concurrents, gains, description technique) — lauriat.fr PR #78
- [x] lauriat.fr : page 0.14.2 en ligne, identique à origin/main `bae06c7` (2026-12-22)
- [x] v0.14.1 (build 14) publiée : DMG notarisé (Accepted, agrafé, spctl OK), release GitHub, appcast (PR #42), page lauriat.fr (PR #80) (2026-12-21)
- [x] v0.14.2 (build 15) publiée : DMG notarisé (Accepted, agrafé, spctl OK), release GitHub, appcast, page lauriat.fr (PR #83) (2026-12-21)
- [x] Mise à jour Sparkle 0.13.0 → 0.14.2 confirmée par Vincent (« Check for Updates… » dans la copie de /Applications)
- [x] v0.14.3 (build 16) publiée : export et impression sur fond blanc (#49), chaînes de liens (#48) ; DMG notarisé (Accepted, agrafé, spctl OK), release GitHub, appcast, page lauriat.fr (PR #86), TestFlight 16 iOS et Mac envoyés (2026-12-22)
- [x] Mise à jour Sparkle 0.14.2 → 0.14.3 : « ça fonctionne » (Vincent, 2026-12-22)
- [x] v0.14.4 (build 17) publiée : dossiers au-dessus d'un document ouvert surveillés, limite de fichiers ouverts relevée (#53) ; DMG notarisé (Accepted, agrafé, spctl OK), release GitHub, appcast, page lauriat.fr (PR #87), TestFlight 17 iOS et Mac envoyés (2026-12-22)
- [x] Mise à jour Sparkle 0.14.3 → 0.14.4 faite par Vincent (2026-12-22)
- [x] TestFlight 16 : export PDF sur fond blanc, « ça fonctionne » (Vincent, 2026-12-22)
- [x] lauriat.fr : page 0.14.3 envoyée par FTP, en ligne identique à `bad7961` (2026-12-22)

## Rendu enrichi, Split synchronisé et aide à la saisie (non publié)

- [x] Notes de bas de page, alertes GitHub, wikilinks, défilement synchronisé, aide à la saisie, rechercher et remplacer dans la source, images collées (Mac)
- [ ] Vincent : essayer à la main le défilement synchronisé au trackpad et la saisie de `` ` `` et `~` au clavier français (touches mortes)
- [ ] iPad : essayer ⌘G / ⇧⌘G en Split et en Source, et « Remplacer » par un seul caractère avec la vraie barre de recherche, y compris après avoir touché le texte
- [ ] Images collées dans la version App Store : vérifier l'écriture dans `assets/` avec et sans accès accordé au dossier

## Dette technique & qualité (identifiée le 2026-07-02, socle livré le 2026-07-02 — branch `chore/quality-foundation`)

- [x] Supprimer les projets périmés `MarkdownViewer 2.xcodeproj` / `MarkdownViewer 3.xcodeproj`
- [x] Premiers tests automatisés — cible `MarkdownViewerTests` (hosted), 25 tests / 3 suites : `WebPipelineTests` (encodeForJS + frontmatter), `HighlighterTests` (regex/attributs), `FileWatcherTests` (write in-place, atomic save + rebind, stop)
- [x] Factoriser le code dupliqué app ↔ extension QL — `Sources/Shared/WebPipeline.swift` (`encodeForJS`, `hasFrontmatter`, `darkBackground`), compilé dans les 3 cibles
- [x] Désactiver `developerExtrasEnabled` (KVC privé) hors Debug — `#if os(macOS) && DEBUG`
- [x] Supprimer le code mort `ViewMode.cycled()` (aurait d'ailleurs été incorrect sur iPhone : ne filtrait pas Split)
- [x] Centraliser la couleur dark `#0d1117` côté Swift (`WebPipeline.darkBackground`, commentaire de synchro vers le CSS)
- [x] Centraliser les URLs GitHub hardcodées (HelpWindows + release.sh) : `AppLinks` et `GITHUB_REPO`
- [x] Remonter les erreurs `evaluateJavaScript` dans `os.Logger` (flush / setTheme / frontmatter, app + QL) + `console.error` dans les catch highlight/mermaid de render.js
- [x] Retrait du KVC privé `drawsBackground=false` dans le QL (aligné sur le workaround crash : fond opaque via CSS)
- [x] CI GitHub Actions — `.github/workflows/ci.yml` : build + tests macOS, build iOS Simulator (à valider au premier run sur GitHub)
- [x] CI Mac et iOS sur le Mac de Vincent (2026-12-27) — `Scripts/ci-remote.sh` : tests par SSH, résultat affiché sur le commit. Pas de runner GitHub, car le dépôt est public
- [x] 0.14.5 (build 18) publiée le 2026-12-23 : correctif iOS sombre → clair (PR #57) ; DMG notarisé, release GitHub, TestFlight 18 iOS et Mac VALID
- [x] Mise à jour Sparkle 0.14.4 → 0.14.5 (confirmée par Vincent le 2026-12-23)
- [x] 0.14.6 (build 19) publiée le 2026-12-23 : menu « ⋯ » iOS (recherche, impression, export PDF), PR #61 ; DMG notarisé, release GitHub, TestFlight 19 iOS et Mac VALID
- [x] 0.14.7 (build 20) publiée le 2026-12-27 : PDF iOS à la largeur du papier, texte toujours sombre en mode sombre, zoom conservé (PR #64) ; DMG notarisé, release GitHub, TestFlight 20 iOS et Mac envoyés
- [x] 0.14.8 (build 21) publiée le 2026-12-28 : code et tableaux larges tiennent dans la page des PDF et à l'impression, lien « Copier » masqué (PR #68) ; DMG notarisé, release GitHub, TestFlight 21 iOS et Mac envoyés
- [ ] Vincent : essayer sur iPhone le menu « ⋯ » (recherche, impression, export PDF) et le passage sombre → clair
- [x] TestFlight iPhone : invitation renvoyée et acceptée le 2026-12-23 (état INSTALLED)
- [x] iOS : menu d'actions dans la barre (Rechercher, Imprimer, Exporter en PDF via la feuille de partage) — aujourd'hui recherche et impression ne passent que par les raccourcis clavier (⌘F, ⌘P) et l'export PDF est macOS seul ; constaté par Vincent sur iPhone le 2026-12-23 — fait PR #61
- [x] iOS : PDF exporté à la largeur du papier (texte à 12 pt, même résultat sur iPhone et iPad) au lieu de la largeur de l'écran — publié en 0.14.7
- [x] Export PDF et impression (Mac et iOS) : code long renvoyé à la ligne, tableau trop large réduit pour tenir dans la page, lien « Copier » masqué — publié en 0.14.8
- [ ] iOS : vérifier que le bouton « ⋯ » reste visible sur un petit iPhone (SE, mini) ; sinon y déplacer Apparence et Frontmatter
