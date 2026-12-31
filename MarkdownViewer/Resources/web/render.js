(function () {
    'use strict';

    const target = document.getElementById('content');
    const words = /^fr\b/i.test(navigator.language)
        ? { copy: 'Copier', copied: 'Copié', copyBlock: 'Copier le bloc de code', noDiagram: 'Diagramme indisponible',
            note: 'Note', tip: 'Conseil', important: 'Important', warning: 'Avertissement', caution: 'Attention' }
        : { copy: 'Copy', copied: 'Copied', copyBlock: 'Copy code block', noDiagram: 'Diagram unavailable',
            note: 'Note', tip: 'Tip', important: 'Important', warning: 'Warning', caution: 'Caution' };

    const md = window.markdownit({
        html: false,
        xhtmlOut: false,
        breaks: false,
        linkify: true,
        typographer: true,
        highlight: function (str, lang) {
            if (lang === 'mermaid') {
                return '<pre><code class="language-mermaid">' + md.utils.escapeHtml(str) + '</code></pre>';
            }
            const label = /^[a-z0-9_+#.-]{1,48}$/i.test(lang) ? lang : '';
            return '<pre><code class="hljs" data-language="' + label + '">' +
                md.utils.escapeHtml(str) + '</code></pre>';
        }
    });

    if (window.markdownitTaskLists) {
        md.use(window.markdownitTaskLists, { enabled: true, label: true, lineNumber: false });
    }
    if (window.markdownitFootnote) {
        // As on GitHub: [^1] only, so that "x^[2]" stays text.
        md.use(window.markdownitFootnote).disable('footnote_inline');
    }

    // GitHub alerts: a top-level quote whose first line is only [!NOTE], [!TIP]…
    md.core.ruler.after('block', 'alerts', function (state) {
        const tokens = state.tokens;
        for (let i = 0; i + 2 < tokens.length; i++) {
            if (tokens[i].type !== 'blockquote_open' || tokens[i].level || tokens[i + 2].type !== 'inline') continue;
            const inline = tokens[i + 2];
            const mark = inline.content.match(/^\[!(note|tip|important|warning|caution)\][ \t]*(?:\n|$)/i);
            if (!mark) continue;
            const close = tokens.findIndex((t, n) => n > i && t.type === 'blockquote_close' && !t.level);
            const kind = mark[1].toLowerCase();
            const rest = inline.content.slice(mark[0].length);
            if (!rest && close === i + 4) continue;  // nothing but the mark: a plain quote
            inline.content = rest;
            tokens[i].tag = tokens[close].tag = 'div';
            tokens[i].attrJoin('class', 'markdown-alert markdown-alert-' + kind);
            tokens[i].meta = {alert: kind};
            if (!inline.content) tokens.splice(i + 1, 3);
        }
    });
    md.renderer.rules.blockquote_open = (tokens, i, options, env, self) => self.renderToken(tokens, i, options) +
        (tokens[i].meta?.alert ? '<p class="markdown-alert-title">' + words[tokens[i].meta.alert] + '</p>\n' : '');

    // [[Note]], [[Note|label]], [[Note#Heading]], [[#Heading]] and ![[image.png]].
    // Paths are relative to the document, like every other local link.
    md.inline.ruler.before('link', 'wikilink', function (state, silent) {
        const image = state.src[state.pos] === '!';
        const start = state.pos + (image ? 1 : 0);
        if (!state.src.startsWith('[[', start) || state.linkLevel > 0) return false;
        const match = /^\[\[([^\[\]\n|]+)(?:\|([^\[\]\n]+))?\]\](?![(\[])/.exec(state.src.slice(start, start + 1000));
        if (!match || start + match[0].length > state.posMax) return false;
        const name = match[1];
        // "[[ -f x ]]" is shell, "[[1]]" may be a reference defined below, [[_TOC_]] a GitLab mark.
        if (name !== name.trim() || /^_?toc_?$/i.test(name) ||
            state.env.references?.[md.utils.normalizeReference(name)]) return false;
        const hash = name.indexOf('#');
        const path = hash < 0 ? name : name.slice(0, hash);
        const encoded = path.split('/').map(encodeURIComponent).join('/');
        const picture = image && /\.(?:png|jpe?g|gif|webp|heic|avif)$/i.test(path);
        if (!silent) {
            if (picture) {
                const token = state.push('image', 'img', 0);
                token.attrs = [['src', encoded]];
                token.content = path;
            } else {
                const file = !path || /\.(?:md|markdown|mdown)$/i.test(path) ? encoded : encoded + '.md';
                const anchor = hash < 0 ? '' : '#' + encodeURIComponent(slugify(name.slice(hash + 1)));
                state.push('link_open', 'a', 1).attrs = [['href', file + anchor]];
                // Not 'text': the typographer would rewrite "../x".
                state.push('text_special', '', 0).content = (match[2] || name.replace(/^#/, '')).trim();
                state.push('link_close', 'a', -1);
            }
        }
        state.pos = start + match[0].length;
        return true;
    });

    // Source line of each block, for the synchronized scrolling of the Split mode.
    md.core.ruler.push('source_lines', function (state) {
        const offset = state.env.firstLine || 0;
        for (const token of state.tokens) {
            if (token.map && token.nesting >= 0 && token.type !== 'inline') {
                token.attrSet('data-line', String(token.map[0] + offset));
            }
        }
    });
    const fence = md.renderer.rules.fence;
    md.renderer.rules.fence = (tokens, i, options, env, self) =>
        fence(tokens, i, options, env, self).replace(/^<pre/, '<pre data-line="' + tokens[i].attrGet('data-line') + '"');

    // Take formulas out before Markdown reads their backslashes, underscores and
    // quotes. They stay as readable source until KaTeX replaces them.
    const mathDelimiters = [
        {open: '$$', close: '$$', display: true},
        {open: '\\\\[', close: '\\\\]', display: true},
        {open: '\\\\(', close: '\\\\)', display: false},
        {open: '$', close: '$', display: false}
    ];

    // WebKit lays out tens of thousands of inline elements very slowly, so any
    // formula past this count stays as source text.
    const maxFormulas = 10000;
    let formulas = 0;
    function mathHTML(raw, display) {
        if (++formulas > maxFormulas) return escapeHtml(raw);
        return '<span class="md-math"' + (display ? ' data-display' : '') + '>' + escapeHtml(raw) + '</span>';
    }
    md.renderer.rules.math_inline = (tokens, i) => mathHTML(tokens[i].content, tokens[i].meta.display);
    md.renderer.rules.math_block = (tokens, i) =>
        '<p data-line="' + tokens[i].attrGet('data-line') + '">' + mathHTML(tokens[i].content, true) + '</p>\n';

    md.inline.ruler.before('escape', 'math', function (state, silent) {
        const src = state.src;
        const kind = mathDelimiters.find(d => src.startsWith(d.open, state.pos));
        if (!kind) return false;
        const start = state.pos + kind.open.length;
        const missing = state.mathMissing || (state.mathMissing = {});
        if (missing[kind.open]) return false;
        let end = src.indexOf(kind.close, start);
        if (kind.close[0] === '$') {
            while (end > 0 && src[end - 1] === '\\' && src[end - 2] !== '\\') end = src.indexOf(kind.close, end + 1);
        }
        if (end < 0 || end + kind.close.length > state.posMax) {
            // Nothing further on can close it either: never search the same text twice.
            if (end < 0) missing[kind.open] = true;
            return false;
        }
        const content = src.slice(start, end);
        if (!content.trim()) return false;
        // Keep prices and shell variables as text: "$5 and $10", "$HOME and $PATH".
        if (kind.open === '$' && (/^\s|\s$|`/.test(content) || /\d/.test(src[end + 1] || ''))) return false;
        const stop = end + kind.close.length;
        if (!silent) {
            const token = state.push('math_inline', 'span', 0);
            token.content = src.slice(state.pos, stop);
            token.meta = {display: kind.display};
        }
        state.pos = stop;
        return true;
    });

    // A block between $$ lines, without blank lines. MarkdownOutline.swift applies the
    // same rule, so that "=" or "#" inside a formula is not a heading on either side.
    md.block.ruler.before('fence', 'math', function (state, startLine, endLine, silent) {
        if (state.sCount[startLine] - state.blkIndent >= 4) return false;
        const line = n => state.src.slice(state.bMarks[n] + state.tShift[n], state.eMarks[n]);
        let text = line(startLine);
        if (!text.startsWith('$$')) return false;
        text = text.slice(2);
        for (let n = startLine; ; text = line(n)) {
            const end = text.indexOf('$$');
            if (end >= 0) {
                if (text.slice(end + 2).trim()) return false;
                if (n === startLine && !text.slice(0, end).trim()) return false;
                if (silent) return true;
                const token = state.push('math_block', 'p', 0);
                token.content = state.getLines(startLine, n + 1, state.blkIndent, false).trim();
                token.map = [startLine, n + 1];
                token.block = true;
                state.line = n + 1;
                return true;
            }
            n += 1;
            if (n >= endLine || state.isEmpty(n) || state.sCount[n] < state.blkIndent) return false;
        }
    }, {alt: ['paragraph', 'blockquote', 'list']});

    // Never put a document-supplied image URL into an active src attribute.
    md.renderer.rules.image = function (tokens, index) {
        const token = tokens[index];
        const src = token.attrGet('src') || '';
        return '<img data-source="' + escapeHtml(src) + '" alt="' + escapeHtml(token.content) + '">';
    };

    const libraries = new Map();
    function load(name) {
        if (!libraries.has(name)) {
            libraries.set(name, new Promise((resolve, reject) => {
                const script = document.createElement('script');
                script.src = 'vendor/' + name + '.min.js';
                script.onload = resolve;
                script.onerror = reject;
                document.head.appendChild(script);
            }));
        }
        return libraries.get(name);
    }

    function plain(text) {
        const pre = document.createElement('pre');
        pre.style.whiteSpace = 'pre-wrap';
        pre.textContent = text;
        target.replaceChildren(pre);
        // No block has a position here: the lines share the height.
        lineCount = text.split('\n').length;
        positionsKey = keptY = null;
    }

    function setHTML(el, html, images) {
        const fragment = DOMPurify.sanitize(html, {
            RETURN_DOM_FRAGMENT: true,
            USE_PROFILES: {html: true},
            FORBID_ATTR: ['src', 'srcset', 'style']
        });
        let blocked = false;
        fragment.querySelectorAll('img[data-source]').forEach(img => {
            const src = img.dataset.source;
            img.removeAttribute('data-source');
            const remote = /^https:\/\//i.test(src);
            if (remote && images === 'ask') blocked = true;
            if (images === 'none' || (remote && images !== 'allow') ||
                (!remote && /^(?:[a-z][a-z0-9+.-]*:|\/)/i.test(src))) {
                img.replaceWith(document.createTextNode(img.alt || '[Image]'));
                return;
            }
            img.loading = 'lazy';
            img.src = 'mdasset://image/?src=' + encodeURIComponent(src);
        });
        fragment.querySelectorAll('a[href]').forEach(link => {
            const href = link.getAttribute('href');
            if (href.startsWith('#')) {
                link.addEventListener('click', event => {
                    event.preventDefault();
                    let slug;
                    try { slug = decodeURIComponent(href.slice(1)); } catch { return; }
                    const heading = Array.from(target.querySelectorAll('[data-slug]')).find(h => h.dataset.slug === slug);
                    if (heading) heading.scrollIntoView({behavior: 'auto'});
                    else if (/^(?:md-heading-\d+|fn(?:ref)?\d+(?::\d+)?)$/.test(slug)) document.getElementById(slug)?.scrollIntoView();
                });
            } else if (!/^(?:[a-z][a-z0-9+.-]*:|\/)/i.test(href)) {
                link.href = 'mddoc://open/?path=' + encodeURIComponent(href);
            }
        });
        el.replaceChildren(fragment);
        return blocked;
    }

    let mermaidCounter = 0;
    function setUpMermaid() {
        mermaid.initialize({startOnLoad: false, securityLevel: 'strict', maxTextSize: 50000,
            theme: document.body.dataset.theme === 'dark' ? 'dark' : 'default',
            // Black in every theme otherwise.
            themeVariables: {treeView: {labelColor: 'currentColor', lineColor: 'currentColor'}}});
    }

    async function transformMermaid() {
        if (!window.mermaid) return;
        const blocks = target.querySelectorAll('pre > code.language-mermaid');
        setUpMermaid();
        blocks.forEach(function (code, index) {
            if (index >= 30 || code.textContent.length > 50000) return;
            const wrapper = document.createElement('div');
            wrapper.className = 'mermaid';
            wrapper.id = 'mermaid-' + (++mermaidCounter);
            wrapper.textContent = code.textContent;
            wrapper.dataset.line = code.parentElement.dataset.line;
            code.parentElement.replaceWith(wrapper);
        });
        // One at a time: a diagram that fails must not take the others with it.
        const current = revision;
        for (const el of target.querySelectorAll('.mermaid')) {
            if (current !== revision) return;
            try {
                await mermaid.run({nodes: [el]});
            } catch {
                el.textContent = words.noDiagram;
                mermaid.mermaidAPI.reset();  // forget the settings of this diagram
            }
        }
    }

    function renderMath() {
        // Work outside the page: WebKit is far slower when each formula changes it.
        const content = document.createDocumentFragment();
        while (target.firstChild) content.append(target.firstChild);
        const macros = {};  // \gdef in one formula applies to the next ones
        // 5,000 simple formulas take about 0.3 s. Past 5 s, keep the others as source.
        const deadline = performance.now() + 5000;
        content.querySelectorAll('.md-math').forEach(el => {
            if (performance.now() > deadline) return;
            const raw = el.textContent;
            const size = raw.startsWith('$$') ? 2 : raw.startsWith('$') ? 1 : 3;
            try {
                katex.render(raw.slice(size, -size), el,
                    {displayMode: 'display' in el.dataset, throwOnError: false, macros});
            } catch { el.textContent = raw; }
        });
        target.append(content);
    }

    function extractFrontmatter(text) {
        // Bloc YAML délimité par --- au début du fichier (Obsidian / Tolaria / Jekyll)
        const m = text.match(/^[ \t]*---[ \t]*\r?\n(?:([\s\S]*?)\r?\n)??[ \t]*---[ \t]*(?:\r?\n|$)/);
        if (!m) return { yaml: null, body: text };
        return { yaml: m[1] || "", body: text.slice(m[0].length) };
    }

    function escapeHtml(s) {
        return s
            .replace(/&/g, '&amp;')
            .replace(/</g, '&lt;')
            .replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;')
            .replace(/'/g, '&#39;');
    }

    // Numbers the *top-level* headings so the Swift outline menu can scroll by index.
    // `:scope >` is deliberate: markdown-it also emits <h1>-<h6> inside blockquotes
    // and list items, which MarkdownOutline.swift does not count — numbering those
    // too would shift every following index and scroll to the wrong heading. It also
    // excludes the frontmatter <aside> for free.
    function slugify(text) {
        return text.trim().toLowerCase().replace(/[^\p{L}\p{N}\p{M} _-]/gu, '').replace(/ /g, '-');
    }

    function assignHeadingIds() {
        const headings = target.querySelectorAll(
            ':scope > h1, :scope > h2, :scope > h3, :scope > h4, :scope > h5, :scope > h6'
        );
        const used = new Set();
        headings.forEach((el, i) => {
            el.id = 'md-heading-' + i;
            const base = slugify(el.textContent);
            let slug = base;
            for (let n = 1; used.has(slug); n++) slug = base + '-' + n;
            el.dataset.slug = slug;
            used.add(slug);
        });
    }

    let lastHadFrontmatter = false;

    window.setReadingStyle = function (style) {
        const fonts = {System: '-apple-system, system-ui', Serif: 'ui-serif, Georgia, serif',
            Rounded: 'ui-rounded, system-ui', Monospaced: 'ui-monospace, monospace'};
        target.style.fontFamily = fonts[style.typeface];
        target.style.fontSize = style.fontSize + 'px';
        target.style.lineHeight = style.lineSpacing;
        target.style.maxWidth = style.width + 'px';
        target.classList.toggle('wrap-code', style.wrapCode);
        target.classList.toggle('code-tools', style.showCodeTools);
    };

    function enhanceCode() {
        target.querySelectorAll('pre > code[data-language]').forEach((el, index) => {
            const lang = el.dataset.language;
            const tools = document.createElement('div');
            tools.className = 'code-tools-row';
            tools.textContent = lang;
            const button = document.createElement('a');
            button.textContent = words.copy;
            button.href = 'mdcopy://code/' + index;
            button.setAttribute('aria-label', words.copyBlock);
            tools.appendChild(button);
            el.parentNode.before(tools);
            if (window.hljs && lang && hljs.getLanguage(lang) && el.textContent.length < 100000) {
                el.classList.add('language-' + lang);
                hljs.highlightElement(el);
            }
        });
    }

    /// Lay the page out as on paper, for a PDF export: that capture shows the screen styles.
    window.setPaper = function (on) {
        document.getElementById('paper-style').media = on ? 'all' : 'print';
        if (on) fitTables();
    };

    /// Before printing on a page of this width: sizes used by the print styles only.
    window.fitPrint = function (width) {
        const root = document.documentElement.style, body = document.body.style;
        const before = [root.width, body.paddingInline, scrollX, scrollY];
        root.width = width + 'px';
        body.paddingInline = Math.min(Math.max(20, width * 0.06), 64) + 'px';  // as in the page
        setPaper(true);
        setPaper(false);
        [root.width, body.paddingInline] = before;
        scrollTo(before[2], before[3]);
    };

    function fitTables() {
        const edge = target.getBoundingClientRect().right;
        for (const table of target.querySelectorAll('table')) {
            table.style.removeProperty('--paper-scale');
            table.classList.remove('paper-break', 'paper-fixed');
            const excess = () => {
                const box = table.getBoundingClientRect();
                return box.right > edge + 1 ? box.width / (edge - box.left) : 1;
            };
            // Smaller, but still readable. In steps: small text is spaced out a little more.
            let scale = 1;
            for (let i = 0; i < 5 && scale > 0.6 && excess() > 1; i++) {
                scale = Math.max(scale * 0.99 / excess(), 0.6);
                table.style.setProperty('--paper-scale', scale);
            }
            // Still too wide: break inside the words, then give all columns the same width.
            if (excess() > 1) table.classList.add('paper-break');
            if (excess() > 1) table.classList.add('paper-fixed');
        }
    }

    window.copyCode = function (index) {
        const el = target.querySelectorAll('pre > code[data-language]')[index];
        if (!el) return null;
        const button = el.parentElement.previousElementSibling.querySelector('a');
        button.textContent = words.copied;
        setTimeout(() => { button.textContent = words.copy; }, 1500);
        return el.textContent;
    };

    let revision = 0;
    window.renderPlain = function (text) {
        ++revision;
        lastHadFrontmatter = extractFrontmatter(text).yaml !== null;
        plain(text);
        window.renderReady = Promise.resolve();
        return false;
    };

    window.renderMarkdown = function (text, images = 'none') {
        const current = ++revision;
        const { yaml, body } = extractFrontmatter(text || '');
        lastHadFrontmatter = yaml !== null;
        if (!window.DOMPurify?.isSupported || text.length > 5000000) {
            plain(text);
            window.renderReady = Promise.resolve();
            return false;
        }
        const work = [];
        // Until its diagrams are drawn, the page may be too short to stay where it was.
        if (!editorPosition) keptY ??= scrollY;
        const firstLine = text.slice(0, text.length - body.length).split('\n').length - 1;
        const diagrams = /(?:```|~~~)\s*mermaid\b/i.test(body);
        const code = yaml !== null || /(?:```|~~~)\s*[\w-]+/.test(body);
        if (code && !window.hljs) work.push(load('highlight'));
        if (diagrams && !window.mermaid) work.push(load('mermaid'));
        const render = () => {
            let html = '';
            formulas = 0;
            if (yaml !== null) {
                html += '<aside class="frontmatter"><pre><code class="language-yaml">'
                      + escapeHtml(yaml) + '</code></pre></aside>';
            }
            const blocked = setHTML(target, html + md.render(body, {firstLine}), images);
            assignHeadingIds();
            lineCount = firstLine + body.split('\n').length;
            followEditor();
            return blocked;
        };
        try {
            const blocked = render();
            const math = !!target.querySelector('.md-math');
            if (math && !window.katex) work.push(load('katex'));
            window.renderReady = Promise.allSettled(work).then(async () => {
                if (current !== revision) return;
                enhanceCode();
                if (window.hljs && yaml !== null) {
                    const el = target.querySelector('.frontmatter code.language-yaml');
                    if (el) hljs.highlightElement(el);
                }
                if (math && window.katex) renderMath();
                if (diagrams) await transformMermaid();
                if (current !== revision) return;
                if (keptY !== null && keptY !== scrollY) scrollTo(scrollX, keptY);
                keptY = null;
                followEditor();
            }).catch(() => {
                if (current !== revision) return;
                keptY = null;
                target.querySelectorAll('.mermaid').forEach(el => {
                    el.textContent = words.noDiagram;
                });
            });
            return blocked;
        } catch {
            plain(text);
            window.renderReady = Promise.resolve();
            return false;
        }
    };

    // `behavior: 'auto'` (instant) is mandatory: an animated scroll drives the
    // CoreAnimation blit path that aborts on the macOS 26.5 / 27 seeds (see the
    // crash-workaround comments in WebView.swift). Never switch this to 'smooth'.
    window.scrollToHeadingIndex = function (index) {
        stopFollowingEditor();
        const el = document.getElementById('md-heading-' + index);
        if (el) el.scrollIntoView({ behavior: 'auto', block: 'start' });
    };

    // --- Synchronized scrolling (Split mode) ---
    let lineCount = 0;
    let editorPosition = null;  // where the editor asked to be, until the reader scrolls the page
    let readerUntil = 0;
    let keptY = null;  // where the page was before a render still in progress

    /// [line, y] pairs in increasing order. Footnotes are shown away from their source line.
    let positions, positionsKey;
    function linePositions() {
        // Kept until a render, a new width, or an image or diagram that changes the height.
        const key = [revision, target.offsetWidth, document.documentElement.scrollHeight].join();
        if (key === positionsKey) return positions;
        const points = [[0, 0]];
        for (const el of target.querySelectorAll('[data-line]')) {
            if (el.closest('.footnotes')) continue;
            const line = Number(el.dataset.line), y = el.getBoundingClientRect().top + scrollY;
            const last = points[points.length - 1];
            if (line > last[0] && y >= last[1]) points.push([line, y]);
        }
        points.push([Math.max(lineCount, points[points.length - 1][0] + 1), document.documentElement.scrollHeight]);
        positionsKey = key;
        return positions = points;
    }

    function interpolate(points, value, from, to) {
        let low = 0, high = points.length - 1;
        while (high - low > 1) {
            const middle = (low + high) >> 1;
            if (points[middle][from] <= value) low = middle; else high = middle;
        }
        const a = points[low], b = points[high];
        const part = b[from] > a[from] ? (value - a[from]) / (b[from] - a[from]) : 0;
        return a[to] + Math.min(Math.max(part, 0), 1) * (b[to] - a[to]);
    }

    function followEditor() {
        if (!editorPosition) return;
        const {line, atEnd} = editorPosition;
        // Instant, like scrollToHeadingIndex.
        scrollTo(scrollX, atEnd ? document.documentElement.scrollHeight : interpolate(linePositions(), line, 0, 1));
    }

    /// Put this source line (0-based, with a fraction) at the top of the page.
    window.scrollToLine = function (line, atEnd = false) {
        readerUntil = 0;
        editorPosition = {line, atEnd};
        keptY = null;
        followEditor();
    };

    /// The page was moved on purpose, to a heading or a search result: the next render keeps it there.
    window.stopFollowingEditor = function () { editorPosition = keptY = null; };

    // Report only what the reader does: a render also moves the page.
    for (const name of ['wheel', 'touchmove', 'mousedown', 'keydown']) {
        addEventListener(name, () => { readerUntil = performance.now() + 500; keptY = null; }, {passive: true});
    }
    addEventListener('scroll', () => {
        const handler = window.webkit?.messageHandlers?.previewScroll;
        if (!handler || performance.now() > readerUntil) return;
        readerUntil = performance.now() + 500;  // the page keeps moving after the fingers left
        editorPosition = null;
        const atEnd = scrollY > 0 && scrollY + innerHeight >= document.documentElement.scrollHeight - 1;
        handler.postMessage({line: interpolate(linePositions(), scrollY, 1, 0), atEnd});
    }, {passive: true});

    window.setFrontmatterVisible = function (visible) {
        document.body.classList.toggle('hide-frontmatter', !visible);
    };

    window.hasFrontmatter = function () {
        return lastHadFrontmatter;
    };

    window.setTheme = function (theme) {
        document.body.dataset.theme = theme;
        document.documentElement.dataset.theme = theme;
        const dark = document.getElementById('hljs-dark');
        const light = document.getElementById('hljs-light');
        if (dark && light) {
            dark.disabled = theme !== 'dark';
            light.disabled = theme === 'dark';
        }
        if (window.mermaid) setUpMermaid();
    };

    document.addEventListener('DOMContentLoaded', function () {
        if (!target.firstChild) {
            const placeholder = document.createElement('p');
            placeholder.style.opacity = '0.6';
            placeholder.style.fontStyle = 'italic';
            placeholder.textContent = 'Waiting for markdown content…';
            target.appendChild(placeholder);
        }
    });
})();
