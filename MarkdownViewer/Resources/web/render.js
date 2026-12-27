(function () {
    'use strict';

    const target = document.getElementById('content');
    const words = /^fr\b/i.test(navigator.language)
        ? { copy: 'Copier', copied: 'Copié', copyBlock: 'Copier le bloc de code', noDiagram: 'Diagramme indisponible' }
        : { copy: 'Copy', copied: 'Copied', copyBlock: 'Copy code block', noDiagram: 'Diagram unavailable' };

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
    md.renderer.rules.math_block = (tokens, i) => '<p>' + mathHTML(tokens[i].content, true) + '</p>\n';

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
                    else if (/^md-heading-\d+$/.test(slug)) document.getElementById(slug)?.scrollIntoView();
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
    function assignHeadingIds() {
        const headings = target.querySelectorAll(
            ':scope > h1, :scope > h2, :scope > h3, :scope > h4, :scope > h5, :scope > h6'
        );
        const used = new Set();
        headings.forEach((el, i) => {
            el.id = 'md-heading-' + i;
            const base = el.textContent.trim().toLowerCase().replace(/[^\p{L}\p{N}\p{M} _-]/gu, '').replace(/ /g, '-');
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
            const blocked = setHTML(target, html + md.render(body), images);
            assignHeadingIds();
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
            }).catch(() => {
                if (current === revision) target.querySelectorAll('.mermaid').forEach(el => {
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
        const el = document.getElementById('md-heading-' + index);
        if (el) el.scrollIntoView({ behavior: 'auto', block: 'start' });
    };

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
