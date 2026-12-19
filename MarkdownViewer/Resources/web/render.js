(function () {
    'use strict';

    const target = document.getElementById('content');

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
    function transformMermaid() {
        if (!window.mermaid) return;
        const blocks = target.querySelectorAll('pre > code.language-mermaid');
        mermaid.initialize({startOnLoad: false, securityLevel: 'strict', maxTextSize: 50000,
            theme: document.body.dataset.theme === 'dark' ? 'dark' : 'default'});
        blocks.forEach(function (code, index) {
            if (index >= 30 || code.textContent.length > 50000) return;
            const wrapper = document.createElement('div');
            wrapper.className = 'mermaid';
            wrapper.id = 'mermaid-' + (++mermaidCounter);
            wrapper.textContent = code.textContent;
            code.parentElement.replaceWith(wrapper);
        });
        if (target.querySelectorAll('.mermaid').length) {
            return mermaid.run({nodes: target.querySelectorAll('.mermaid')});
        }
    }

    function renderMath() {
        if (!window.renderMathInElement) return;
        renderMathInElement(target, {
            delimiters: [
                { left: '$$', right: '$$', display: true },
                { left: '\\[', right: '\\]', display: true },
                { left: '$', right: '$', display: false },
                { left: '\\(', right: '\\)', display: false }
            ],
            throwOnError: false,
            ignoredTags: ['script', 'noscript', 'style', 'textarea', 'pre', 'code']
        });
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
            button.textContent = 'Copy';
            button.href = 'mdcopy://code/' + index;
            button.setAttribute('aria-label', 'Copy code block');
            tools.appendChild(button);
            el.parentNode.before(tools);
            if (window.hljs && lang && hljs.getLanguage(lang) && el.textContent.length < 100000) {
                el.classList.add('language-' + lang);
                hljs.highlightElement(el);
            }
        });
    }

    window.copyCode = function (index) {
        const el = target.querySelectorAll('pre > code[data-language]')[index];
        if (!el) return null;
        const button = el.parentElement.previousElementSibling.querySelector('a');
        button.textContent = 'Copied';
        setTimeout(() => { button.textContent = 'Copy'; }, 1500);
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
        const math = /\$|\\\(|\\\[/.test(body);
        const diagrams = /(?:```|~~~)\s*mermaid\b/i.test(body);
        const code = yaml !== null || /(?:```|~~~)\s*[\w-]+/.test(body);
        if (code && !window.hljs) work.push(load('highlight'));
        if (math && !window.renderMathInElement) work.push(load('katex').then(() => load('katex-auto-render')));
        if (diagrams && !window.mermaid) work.push(load('mermaid'));
        const render = () => {
            let html = '';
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
            window.renderReady = Promise.allSettled(work).then(async () => {
                if (current !== revision) return;
                enhanceCode();
                if (window.hljs && yaml !== null) {
                    const el = target.querySelector('.frontmatter code.language-yaml');
                    if (el) hljs.highlightElement(el);
                }
                if (math) renderMath();
                if (diagrams) await transformMermaid();
            }).catch(() => {
                if (current === revision) target.querySelectorAll('.mermaid').forEach(el => {
                    el.textContent = 'Diagram unavailable';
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
        if (window.mermaid) {
            mermaid.initialize({
                startOnLoad: false,
                securityLevel: 'strict',
                theme: theme === 'dark' ? 'dark' : 'default'
            });
        }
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
