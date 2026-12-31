# Architecture — MarkdownViewer

> Cette version FR est maintenue en miroir de [`ARCHITECTURE_EN.md`](./ARCHITECTURE_EN.md).
> En cas d'écart, la version anglaise fait foi.

## Vue d'ensemble

```
┌─────────────────────────────────────────────────┐
│                   macOS Finder                  │
│         (double-clic sur fichier .md)           │
└─────────────────────┬───────────────────────────┘
                      │ Launch Services
                      ▼
┌─────────────────────────────────────────────────┐
│      MarkdownViewer.app  (SwiftUI + AppKit)     │
│                                                 │
│  ┌─────────────────────────────────────────┐    │
│  │            DocumentGroup                │    │
│  │     (multi-fenêtres, Open Recent,       │    │
│  │      auto-save, dirty indicator)        │    │
│  └─────────────────┬───────────────────────┘    │
│                    │                            │
│  ┌─────────────────▼───────────────────────┐    │
│  │      MarkdownDocument: FileDocument     │    │
│  │   readableContentTypes = [.markdown]    │    │
│  └─────────────────┬───────────────────────┘    │
│                    │                            │
│  ┌─────────────────▼───────────────────────┐    │
│  │   ContentView ⊕ FindBar / Toolbar       │    │
│  │   switch viewMode (Preview/Split/Source)│    │
│  └─────────────────┬───────────────────────┘    │
│                    │                            │
│  ┌─────────────────▼───────────────────────┐    │
│  │     WebView (NSViewRepresentable)       │    │
│  │  ┌───────────────────────────────────┐  │    │
│  │  │ Coordinator                       │  │    │
│  │  │  ├─ FileWatcher (DispatchSource)  │  │    │
│  │  │  ├─ Theme observer (KVO)          │  │    │
│  │  │  └─ Notification observers        │  │    │
│  │  └───────────────────────────────────┘  │    │
│  │              ┌─────────┐                │    │
│  │              │WKWebView│                │    │
│  │              └────┬────┘                │    │
│  │                                         │    │
│  │   MarkdownEditor (NSViewRepresentable)  │    │
│  │   ┌──────────┐  highlight via           │    │
│  │   │NSTextView│  NSTextStorage           │    │
│  │   └──────────┘                          │    │
│  └─────────────────────────────────────────┘    │
└──────────────────────┬──────────────────────────┘
                       │ evaluateJavaScript
                       ▼
┌─────────────────────────────────────────────────┐
│   Resources/web/  (bundled, file://)            │
│   ├── index.html                                │
│   ├── render.js                                 │
│   └── vendor/                                   │
│       ├── markdown-it · markdown-it-task-lists  │
│       ├── markdown-it-footnote                  │
│       ├── markdown-it-footnote                  │
│       ├── highlight.js + thèmes GitHub          │
│       ├── katex + fonts                        │
│       ├── mermaid                               │
│       ├── dompurify                             │
│       └── github-markdown.css                   │
└─────────────────────────────────────────────────┘
```

## Pile technique

| Couche | Choix | Raison |
|---|---|---|
| Langage | Swift 5.9+ | Natif macOS, futur iOS / iPadOS |
| UI | SwiftUI | Cross-platform Apple, multi-fenêtres simple |
| Document model | `DocumentGroup` + `FileDocument` | File association native, Open Recent, save / dirty indicator gratuits |
| Hôte de rendu | `WKWebView` via `NSViewRepresentable` | Permet de réutiliser l'écosystème JS Markdown |
| Éditeur | `NSTextView` via `NSViewRepresentable` | Undo/Redo natif, find natif, attributes via `NSTextStorage` |
| Parser MD | `markdown-it` 14 | CommonMark + GFM, plugin-friendly |
| Coloration code | `highlight.js` 11 | Léger (~100 KB), thèmes GitHub light/dark |
| Math | `KaTeX` 0.16 | Qualité serveur, rapide |
| Diagrammes | `Mermaid` 11 | Standard de fait |
| Sanitisation | `DOMPurify` 3 | Défense en profondeur au-dessus de `html: false` |
| Style | `github-markdown-css` 5 | Look familier, light + dark |
| File watching | `DispatchSource.makeFileSystemObjectSource` | Bas niveau, robuste, debouncé |
| Project file | `XcodeGen` | Source de vérité YAML, pas de douleur de merge `.pbxproj` |

## Modules Swift

```
MarkdownViewer/Sources/
├── MarkdownViewerApp.swift     — @main, DocumentGroup(newDocument:), commandes menu
├── MarkdownDocument.swift      — FileDocument + UTType.markdown (read+write)
├── ContentView.swift           — Picker de mode (toolbar sur macOS, barre du bas sur iOS) + Button frontmatter + ZStack(content, FindBar)
│                                 switch Preview / Split / Source via @SceneStorage
├── ViewMode.swift              — enum Preview / Split / Source + helper cycle
├── WebView.swift               — NS/UIViewRepresentable autour de WKWebView
│                                 (Coordinator possède FileWatcher + observers)
├── MarkdownEditor.swift        — wrapper NS/UITextView avec syntax highlighting
│                                 via NSTextStorage (regex) + undo/redo natif,
│                                 Highlighter + Palette partagés macOS/iOS
├── LineNumberRulerView.swift   — sous-classe NSRulerView attachée comme
│                                 verticalRulerView de l'éditeur. macOS uniquement
│                                 (#if os(macOS)). Soft-wrap-aware : seul le 1er
│                                 fragment de chaque paragraphe reçoit un numéro.
├── FindBar.swift               — find bar SwiftUI flottante (à la NSSearchField)
├── FileWatcher.swift           — live reload basé sur DispatchSource (macOS uniquement)
├── AppLinks.swift              — toutes les adresses web ouvertes ou chargées par l'app
└── HelpWindows.swift           — fenêtres internes Help / What's New / About
                                  (macOS uniquement). Help & What's New
                                  fetchent en live depuis GitHub raw / API et
                                  rendent via le même pipeline WebView que les
                                  documents. About remplace le panel système
                                  pour exposer un bouton "View on GitHub".

MarkdownViewer/Resources/
└── web/
    ├── index.html            — page hôte
    ├── render.js             — pipeline markdown-it + highlight.js + KaTeX + Mermaid + frontmatter
    └── vendor/               — libs tierces épinglées (téléchargées par Scripts/fetch-vendor.sh)

MarkdownViewerQL/                — extension Quick Look (macOS, v0.8)
├── Sources/
│   └── PreviewViewController.swift — QLPreviewingController + WKWebView, réutilise
│                                     le même pipeline web/ bundlé que l'app
└── MarkdownViewerQL.entitlements  — app-sandbox + read-only user-selected + network.client
                                     (seule cible sandboxée)
```

## Flux de données

### Ouverture d'un fichier
1. Finder → Launch Services → `MarkdownViewer.app`
2. `DocumentGroup` instancie un `MarkdownDocument` (lit en UTF-8)
3. `ContentView` rend `WebView(markdown: document.text)` plus l'overlay `FindBar` optionnel et la toolbar
4. `WebView.makeNSView` construit un `WKWebView` et appelle `loadFileURL(index.html, allowingReadAccessTo: web/)`
5. Sur `webView(_:didFinish:)`, le Coordinator injecte `window.renderMarkdown(<json string>)`
6. `render.js` parse le Markdown, colorise le code via `highlight.js`, rend les math via KaTeX, remplace les blocs ` ```mermaid ` par des diagrammes Mermaid

### Live reload
1. Le Coordinator récupère `webView.window?.representedURL` (posée par `DocumentGroup` une fois la fenêtre attachée)
2. `FileWatcher` ouvre un fd `O_EVTONLY` et un `DispatchSource` avec mask `[.write, .delete, .rename, .extend]`. Tant que le fichier est absent, il surveille ses dossiers parents et signale son retour. Dans les deux cas, il surveille aussi chaque lien symbolique rencontré sur le chemin du fichier, un saut à la fois (y compris les liens qui mènent à d'autres liens, jusqu'à 32 sauts) : rediriger l'un d'eux n'envoie aucun événement au fichier ou au dossier vers lequel il menait. Tant que le fichier est absent, il surveille aussi le dernier dossier atteint en suivant ces liens, car un lien peut mener hors des dossiers du document, ainsi que les dossiers au-dessus de lui et de chaque lien, qui ne leur envoient aucun événement quand ils sont renommés ou supprimés. Tant que le fichier est ouvert, il surveille pour la même raison les dossiers au-dessus du fichier, de son chemin et de chaque lien : en renommer ou en remplacer un mène le chemin vers un autre fichier sans rien signaler au fichier ouvert
3. Sur tout événement, le change est debouncé 120 ms, le fichier relu et `renderMarkdown(...)` ré-injecté
4. Sur `.delete` / `.rename` (atomic save : vim, VS Code), le watcher ferme l'ancien fd et en ouvre un nouveau sur le même path avant de reload
5. Latence mesurée : ≈130 ms entre la modif disque et le re-render

### Dark mode
- KVO sur `NSApp.effectiveAppearance`
- Sur changement, `webView.evaluateJavaScript("window.setTheme('dark' | 'light')")`
- `setTheme()` toggle `body[data-theme]`, switch la stylesheet `highlight.js` active, et ré-initialise Mermaid avec le thème correspondant

### Find
1. `Cmd+F` (commande menu) poste `.toggleFindBar` → `ContentView` affiche l'overlay avec `@FocusState`
2. Le typing poste `.findRequest(query, forward: true)` à chaque keystroke
3. `Cmd+G` / `Cmd+Shift+G` postent `.findNext` / `.findPrevious` (réutilisent la dernière query)
4. Le Coordinator filtre par `webView.window?.isKeyWindow` pour que les fenêtres inactives restent muettes, puis appelle `WKWebView.find(_:configuration:)` (natif macOS 12+)

### Mode édition (v0.2)
1. `DocumentGroup(newDocument: MarkdownDocument())` active toute l'édition — `Cmd+S`, dirty indicator (point dans close button) et auto-save sur perte de focus sont hérités de la plomberie `NSDocument`
2. `ContentView` expose un `Picker` 3 voies (Preview / Split / Source) lié à `@SceneStorage("viewMode")` — la sélection persiste par fenêtre
3. **Source** : monte `MarkdownEditor` (wrapper NSTextView) lié à `$document.text` ; les éditions se propagent via le binding SwiftUI
4. **Split** : wrap les deux panneaux dans `HSplitView` — divider draggable, chaque pane a `minWidth: 240`
5. **Preview** : garde le `WebView` original — taper dans l'éditeur re-rend la preview au tour suivant SwiftUI
6. Le syntax highlighting de l'éditeur est implémenté via spans d'attributs sur `NSTextStorage`, recompilé sur chaque `textDidChange` via un petit set de regex (titres, gras, italique, code inline, fenced code, liens, citations, marqueurs de listes)
7. Undo / Redo natif via `NSTextView.allowsUndo = true`
8. `Cmd+/` poste `.toggleViewMode` qui cycle Preview → Split → Source → Preview

### Gutter de numéros de ligne (v0.5, macOS uniquement)
1. `MarkdownEditor.makeNSView` instancie `LineNumberRulerView(textView:scrollView:)`, l'attache à `scroll.verticalRulerView` et active `hasVerticalRuler = true`, `rulersVisible = true`. AppKit prend en charge la synchro de scroll, la prise en compte du wrapping et le clipping nativement — exactement la même plomberie que la gutter de Xcode.
2. La largeur est recalculée à chaque `NSText.didChangeNotification` à partir de `ceil(log10(lineCount + 1))` digits + padding horizontal (minimum 28 pt). Quand elle change de plus de 0.5 pt, le ruler appelle `invalidateHashMarks()` pour qu'AppKit re-layout sans flicker.
3. Trois observers maintiennent le ruler en cohérence : `NSText.didChangeNotification` (édition), `boundsDidChangeNotification` sur le clip view (scroll), `frameDidChangeNotification` sur le text view (resize de fenêtre).
4. `drawHashMarksAndLabels(in:)` parcourt la range de glyphs visibles via `layoutManager.enumerateLineFragments(forGlyphRange:)`. Un fragment reçoit un numéro uniquement si le caractère à sa position est en début de document ou juste après un `\n` — les continuations soft-wrap sont skip (convention Xcode / VS Code).
5. Deux edge cases gérés explicitement : un document vide affiche quand même `"1"` en haut, et un document terminé par `\n` numérote la dernière ligne vide via `layoutManager.extraLineFragmentRect`.
6. Le Coordinator garde un `weak ruler` pour que `updateNSView` puisse appeler `ruler?.needsDisplay = true` quand le texte est remplacé depuis l'extérieur (live-reload).

### Auto-update via Sparkle 2 (v0.6, macOS uniquement)
1. `MarkdownViewerApp` instancie un `SPUStandardUpdaterController(startingUpdater: true, …)`. Sparkle commence à poller au démarrage et selon un schedule de 24h (`SUEnableAutomaticChecks` + `SUScheduledCheckInterval: 86400` dans `Info.plist`). Depuis v0.6.2, Sparkle **ne télécharge jamais silencieusement** : `automaticallyDownloadsUpdates = false` (plus `SUAutomaticallyUpdate: false` en garde-fou plist) — l'utilisateur voit toujours un prompt avant tout download/install. Introduit après qu'un install silencieux en arrière-plan contre notre DMG à layout custom a échoué et tué l'app en cours d'usage.
2. Sparkle lit `SUFeedURL` depuis `Info.plist` (= `https://raw.githubusercontent.com/vincentlauriat/MarkdownViewer/main/appcast.xml`) et télécharge l'appcast.
3. Chaque item de l'appcast est signé avec une signature EdDSA (attribut `sparkle:edSignature` sur `<enclosure>`). Sparkle vérifie la signature contre la clé publique embarquée dans `Info.plist` (`SUPublicEDKey`) avant d'accepter une mise à jour — en plus des vérifications Apple Developer ID + notarization.
4. Si l'appcast liste une `<sparkle:version>` plus haute que le **`CFBundleVersion`** de l'app courante (un build number entier, bumpé à chaque release — *pas* la version marketing ; depuis v0.7 `release.sh` lit le vrai build number via PlistBuddy, suite à un bug de comparaison où `0.7.0` était jugée plus ancienne que le build `1`), l'UI Sparkle propose **Install and Relaunch** / **Remind Me Later** / **Skip This Version**. À l'install, Sparkle télécharge le DMG, le monte, valide la signature, swap le `.app` courant, et relance la nouvelle version — entièrement automatique, sans drag-and-drop utilisateur.
5. L'entrée menu **MarkdownViewer → Check for Updates…** appelle `updaterController.checkForUpdates(nil)` qui force un check non-silent (affiche un résultat même si l'app est à jour).
6. Le pipeline qui produit les DMG publiés est `Scripts/release.sh <version>`. Après notarization Apple + stapling, il auto-fetch le `sign_update` de Sparkle 2 (caché dans `.sparkle-tools/`, gitignored), utilise la clé privée EdDSA depuis le keychain macOS (account "MarkdownViewer", générée une fois via `generate_keys`) pour signer le DMG, puis écrit / écrase le `appcast.xml` à la racine du repo avec la nouvelle entrée. Le script imprime les deux commandes suggérées (`gh release create` + `git add appcast.xml && commit && push`) — il ne push jamais tout seul.
7. **La paire EdDSA ne doit jamais être régénérée.** La clé publique est embarquée dans chaque `Info.plist` livré ; régénérer la paire casse silencieusement l'auto-update pour toutes les installs existantes (elles rejettent la nouvelle signature). C'est arrivé une fois : la clé d'origine (v0.6 → v0.8.0) a été écrasée sans backup, forçant une rotation assumée avec v0.8.1 — les utilisateurs ≤ v0.8.0 ont dû télécharger cette release manuellement. La clé publique active est `9PD2SBwLL4XoycyAGzaE+gO7ctuxSfuFMMajiZdXhXQ=` ; `release.sh` porte un bloc d'avertissement « DO NOT REGENERATE », et la clé privée doit être exportée une fois (`generate_keys -x`) vers un backup hors keychain.

### Zoom du contenu et highlight de la ligne courante (v0.7, macOS uniquement)
1. **Zoom** — `ContentView` détient `@SceneStorage("zoomRatio")` (Double, défaut 1.0). `Cmd+` / `Cmd-` / `Cmd0` postent `.zoomIn` / `.zoomOut` / `.zoomReset` ; les receivers SwiftUI clampent la valeur dans `[0.5, 3.0]` avec un step de 0.1 et la persistent dans la scene storage. `WebView` déclare `var zoom: Double = 1.0` ; `updateNSView` applique `webView.pageZoom = CGFloat(zoom)` uniquement quand la valeur a changé (évite un relayout inutile). Sur iOS la prop existe mais est ignorée — `WKWebView.pageZoom` est macOS-only.
2. **Highlight ligne courante** — `LineNumberRulerView` ajoute un `currentLineNumber: Int` et un `var highlightCurrentLine: Bool = true`. Un nouvel observer sur `NSTextView.didChangeSelectionNotification` recalcule la ligne en comptant les `\n` avant `selectedRange().location` ; le ruler court-circuite le redraw quand la ligne n'a pas changé. `drawNumber(_:atTextContainerY:textView:attrs:)` utilise un style semibold + `controlAccentColor` pour le numéro courant, fallback gris tertiaire sinon.
3. **Plumbing** — `MarkdownEditor` expose `var highlightCurrentLine: Bool = true` et le pousse au ruler dans `makeNSView` (initial) et `updateNSView` (quand le binding bascule). `ContentView` garde `@SceneStorage("highlightCurrentLine")` et le toggle via `.toggleCurrentLineHighlight`, posté depuis un menu item *View*.

### Fenêtres internes Help / What's New / About (v0.6, macOS uniquement)
1. **Help** (`⌘?`) — `HelpWindowView` fetch `https://raw.githubusercontent.com/vincentlauriat/MarkdownViewer/main/README.md` via URLSession, puis injecte le markdown dans le même pipeline `WebView` que les documents. Un bouton footer ouvre la page README sur GitHub dans Safari.
2. **What's New** — `WhatsNewWindowView` interroge `https://api.github.com/repos/vincentlauriat/MarkdownViewer/releases/latest` (depuis v0.8 : objet release unique au lieu de la liste complète), et rend un seul bloc markdown `# titre` + date + body de la même façon. Le lien « View all releases on GitHub » du footer donne accès à l'historique complet.
3. **About** — `AboutWindowView` remplace le panel About SwiftUI standard via `CommandGroup(replacing: .appInfo)`. Affiche l'icône (96×96), le nom, version + build (lus depuis `CFBundleShortVersionString` et `CFBundleVersion`), description, bouton **View on GitHub**, et copyright. `windowResizability(.contentSize)` empêche le resize, mimicking le panel About système.
4. Les trois fenêtres sont exposées via des scenes SwiftUI `Window` avec des `id` stables (`"about"`, `"help"`, `"whats-new"`) ; les menu items utilisent `@Environment(\.openWindow)` pour les ouvrir.
5. **Piège évité** : une extension `View` qui wrappait `self` dans son body causait une récursion infinie (`KERN_PROTECTION_FAILURE` stack overflow). Toujours utiliser une sub-view sibling (ici `FooterBar`), pas une extension qui ré-émet la calling view.

### Toggle frontmatter YAML (v0.2.x)
1. `render.js` exécute `extractFrontmatter(text)` contre `^---\n…\n---\n` au début de la source. Le YAML capturé est rendu dans un `<aside class="frontmatter">` stylisé au-dessus du contenu principal ; le body est parsé par markdown-it normalement
2. `body.hide-frontmatter` (CSS) masque l'aside sans le retirer du DOM. `window.setFrontmatterVisible(bool)` toggle la classe
3. `ContentView` expose un `Button` toolbar (`tag` / `tag.fill`, raccourci `⇧⌘Y`) lié à `@SceneStorage("showFrontmatter")` (default : `false` — masqué, à la Obsidian)
4. Le bouton est `.disabled(!hasFrontmatter)` — Swift parse les premières lignes pour `---` … `---` afin que l'UI reste cohérente sans round-trip JS
5. L'état de visibilité est ré-appliqué à chaque `flush()` du `WebView.Coordinator`, donc le live-reload n'efface pas le toggle
6. `highlight.js` est invoqué explicitement sur le bloc YAML `<code class="language-yaml">` (le callback `highlight` de markdown-it ne se déclenche que sur les fences Markdown parsées, pas sur le HTML qu'on injecte nous-mêmes)

### Extension Quick Look (v0.8, macOS uniquement)
1. `MarkdownViewerQL` est une cible app-extension (extension point `com.apple.quicklook.preview`) embarquée dans `MarkdownViewer.app/Contents/PlugIns/` — `embed: true, link: false` dans `project.yml`. Le sandbox exige aussi `network.client`, sans quoi `WKWebView` ne charge rien ; la CSP bloque toujours les contenus distants. `release.sh` refuse une extension sans sandbox.
2. `PreviewViewController: QLPreviewingController` reçoit l'URL du fichier depuis Quick Look, lit le markdown, charge le **même dossier `web/` bundlé** (compilé dans le bundle propre de l'extension) dans un `WKWebView`, et injecte `window.renderMarkdown(...)` exactement comme le main app — la preview barre d'espace bénéficie gratuitement de la coloration, KaTeX, Mermaid et du dark mode.
3. `QLSupportedContentTypes: [net.daringfireball.markdown]`. Contrairement au main app, l'extension **est sandboxée** (entitlements `app-sandbox` + `files.user-selected.read-only` + `network.client`) — requis pour les process d'extension.
4. `release.sh` signe le `.appex` en Developer ID avant de signer l'app hôte. La validation runtime exige une vraie identité de signature : en ad-hoc, le process d'extension crashe à l'enregistrement XPC (team ID nil), donc Quick Look ne fonctionne que sur les builds signés Developer ID.

### Workaround crash CoreAnimation half-float (v0.8.1, macOS uniquement)
1. **Symptôme** : `SIGABRT` côté système dans QuartzCore pendant le scroll d'un document (surtout visible en mode Split) sur Apple Silicon M4 — `Function image_rect_blit_frag_lph was not found in the library`. La fonction manquante est le variant **half-float / EDR** du shader de blit de CoreAnimation ; reproduit sur macOS 26.5.1 (release) et 27.0 (beta). Aucune frame MarkdownViewer dans la pile fautive : le défaut est dans l'OS (remonté à Apple, voir `docs/apple-feedback-coreanimation-crash.md`).
2. **Mitigation couche 1 — WebView opaque** : `drawsBackground=false` retiré, `underPageBackgroundColor` posé selon le thème, et `index.html` utilise des fonds solides thématisés (`#ffffff` / `#0d1117`) pour que le compositing utilise un blit copie simple au lieu de l'alpha blending.
3. **Mitigation couche 2 — épinglage sRGB 8-bit** (celle qui a marché) : `pinSRGBColorSpace()` pose `window.colorSpace = .sRGB` et le `contentsFormat = .RGBA8Uint` de la layer, routant CoreAnimation vers les shaders 8-bit standard qui existent. Inconvénient : la fenêtre rend sans wide-gamut/EDR — sans importance pour un lecteur markdown.

### Défilement synchronisé en Split
1. `render.js` pose `data-line` (ligne source, frontmatter compris) sur chaque bloc. Entre deux blocs, la position est interpolée.
2. L'éditeur poste `.editorScrolled` avec un `ScrollPosition` (ligne fractionnaire en haut du volet). `WebView` appelle `scrollToLine`, un appel à la fois, toujours avec la dernière position.
3. Dans l'autre sens, la page envoie sa ligne par le message `previewScroll`, uniquement après un geste du lecteur (molette, doigt, clavier) : un rendu qui déplace la page ne déplace pas la source. L'éditeur ignore le défilement qu'il vient d'appliquer, ce qui évite la boucle.
4. Un titre choisi dans le plan ou un résultat de recherche arrête le suivi (`stopFollowingEditor`) : le rendu suivant laisse la page en place, et l'y remet une fois les diagrammes dessinés.

### Aide à la saisie et images
1. `EditorAssist.swift` calcule chaque modification (`TextEdit`) sans vue. Les coordinateurs macOS et iOS l'appliquent par le chemin de la frappe, donc avec l'annulation native.
2. `ImageAssets.swift` (macOS) range les images collées ou déposées dans `assets/`, sans jamais en remplacer une. Une image déjà sous le dossier du document est liée sans copie.
3. Seul le texte tapé est complété : `insertText` sur macOS et, sur iOS, ni un collage (`UITextPasteDelegate`) ni un changement fait pendant que la barre de recherche a le clavier.
4. `SearchCommands` (`FindBar.swift`) envoie chaque commande de recherche à la source ou à l'aperçu ; en Split, « Rechercher le suivant » va au volet cherché en dernier.
5. Les wikilinks sont résolus par rapport au document, avec les mêmes règles d'accès que les autres liens locaux (`PreviewPolicy.local`) : aucune recherche dans un coffre.

### Print / Export PDF
1. `Cmd+P` (commande menu) poste `.printActiveDocument`
2. Le Coordinator construit un `NSPrintInfo`, demande à `webView.printOperation(with:)` un `NSPrintOperation`, le run modal contre la fenêtre active
3. La dialog d'impression macOS native gère "Save as PDF" via le menu PDF standard — pas de code en plus
4. Le papier est toujours clair : l'impression et *Exporter en PDF…* activent `Coordinator.paper`, qui applique le thème GitHub Light à la page (et redessine les diagrammes Mermaid) jusqu'à la fermeture de la feuille d'impression ou la fin de l'export, puis remet le thème de la fenêtre

## Points d'attention

- **Sécurité `WKWebView`** : JavaScript activé, `markdown-it` tourne avec `html: false`, et DOMPurify wrap la sortie avant injection — aucun HTML non-fiable n'atteint le DOM. Navigation interceptée dans `decidePolicyFor` : les clics de liens externes ouvrent via `NSWorkspace.shared.open`, tout le reste est refusé.
- **Formules** : `render.js` extrait les formules pendant l'analyse Markdown, pour que les `\` et les `_` arrivent intacts à KaTeX. `MarkdownOutline.swift` saute les blocs `$$` selon la même règle. 10 000 formules au plus sont rendues, et aucune n'est commencée après 5 s ; les autres restent en source.
- **Arrêt du processus web** : quand le processus de contenu WebKit plante, l'aperçu est rechargé. Un document qui l'arrête deux fois s'affiche en texte brut, avec un bandeau pour réessayer, jusqu'à sa modification (`WebView.Coordinator`).
- **Rendu bloqué** : un rendu qui bloque la page pendant 15 s est détecté côté Swift, car la page ne répond plus. Libérer la `WKWebView` arrête son processus ; une nouvelle affiche le texte brut. Quick Look renonce après 10 s et utilise une vue de texte native.
- **Dépendances** : bibliothèques web épinglées par SHA-256 et Sparkle par version exacte. `Scripts/audit-dependencies.py` les compare à osv.dev chaque semaine et à chaque changement. Il ne voit pas la copie de DOMPurify incluse dans Mermaid (3.4.12 dans Mermaid 11.17.2) : ses avis ouverts supposent `IN_PLACE`, `SAFE_FOR_TEMPLATES` ou une analyse XHTML, que Mermaid n'active pas et qu'un document ne peut pas activer. À revoir à chaque mise à jour de Mermaid.
- **Images locales relatives** : à résoudre par rapport au dossier parent du fichier. Actuellement délégué au `WKWebView` puisque l'app n'est pas sandboxée ; si le sandbox est activé plus tard, un security-scoped bookmark sur le dossier parent est requis et `loadFileURL(_:allowingReadAccessTo:)` doit être ré-appliqué.
- **Gros fichiers** : au-dessus de ~500 KB le rendu Markdown commence à ramer. Un renderer progressif (chunks, intersection observer) est la bonne piste mais hors v1. Mesures du 2026-12-21 (build Debug, Apple silicon, temps jusqu'à l'affichage de la dernière ligne, bornes hautes) :
  - 200 KB : environ 2 s à l'ouverture, 0,8 s pour afficher une modification externe ;
  - 1 MB : 3,5 à 4,5 s, puis 2,5 s ;
  - 3 MB : 7 à 13 s, puis 6 à 14 s ;
  - 100 images locales : 2 s à l'ouverture ; export PDF de 100 pages en 3,3 s.

  Le menu Plan contient au plus 200 entrées (`MarkdownOutline.menuEntries`) : tous les titres des niveaux les plus hauts qui tiennent, complétés par les premiers titres du niveau suivant dans l'ordre du document, puis « N autres titres ». Avec une entrée par titre, un fichier de 3 MB figeait la fenêtre 2 à 6 s à chaque reconstruction du menu par SwiftUI ; limité, le plus long blocage est d'environ 0,3 s.
- **Cross-platform** : garder les imports `AppKit` hors de la couche modèle. `MarkdownDocument` et `FileWatcher` sont déjà AppKit-free ; le port iOS demande surtout un wrapper `WebView` UIKit-flavoured et un `FindBar` redesigné pour les compact width classes.
- **`resources:` dans XcodeGen** : il n'y a *pas* de clé top-level `resources:`. Les ressources vont dans `sources:` avec `buildPhase: resources`. Mal configurer ça produit un `.app` sans `Contents/Resources/` (sans erreur).
- **Swift 6 concurrency + `NotificationCenter`** : la closure passée à `addObserver` n'hérite *pas* du `@MainActor` du contexte appelant. Le helper `observe(_:action:)` type son paramètre `@escaping @MainActor @Sendable (Notification) -> Void` pour que l'inférence se propage aux call sites sans `@MainActor in` partout.
- **`actool` thinning sur Xcode 26** : produit un `AppIcon.icns` à 4 tailles seulement. Workaround : `postCompileScripts` dans `project.yml` qui rebuild le `.icns` via `iconutil` après `actool`. Voir `Scripts/make-icon.swift` pour la génération source.
- **Code partagé avec l'extension QL par copie, pas par module** : `encodeForJS`, la logique de thème et le chargement du bundle web sont dupliqués entre `WebView.swift` et `PreviewViewController.swift`, et le dossier `web/` entier est compilé dans les deux bundles. Acceptable à la taille actuelle ; un framework/package partagé se justifiera si un troisième consommateur apparaît.
- **`sparkle:version` = `CFBundleVersion`** : Sparkle compare des build numbers, pas des versions marketing. Chaque release doit bumper `CFBundleVersion` (entier) dans `project.yml` sur les quatre cibles, sinon les installs plus anciennes se croiront à jour.

### Cible Mac App Store

`MarkdownViewerMAS` compile les mêmes sources avec la condition `APP_STORE` : App Sandbox, sans Sparkle ni relance après plantage. Le bac à sable n'ouvre que le document : `FolderAccess` demande donc son dossier quand une image ou un lien local est refusé, et garde des signets de sécurité. La cible du DMG ne change pas. Les deux partagent un identifiant : les compiler dans des dossiers derived data séparés. La copie App Store ne montre jamais GitHub, dont les pages proposent le DMG et les mises à jour Sparkle : l'aide ouvre la page lauriat.fr, « What's New » disparaît (l'App Store affiche les notes de version) et « À propos » renvoie vers le site. `AppLinks` regroupe toutes les adresses ; `Scripts/release.sh` reprend le dépôt dans `GITHUB_REPO`.
