/* MarkView preview runtime. Talks to Swift via webkit.messageHandlers.mv */
(function () {
  "use strict";

  const post = (msg) => {
    try { window.webkit.messageHandlers.mv.postMessage(msg); } catch (_) {}
  };
  const content = document.getElementById("content");

  // ---------- markdown-it setup ----------
  const md = window.markdownit({
    html: true,
    linkify: true,
    typographer: false,
    breaks: false,
    highlight(code, lang) {
      lang = (lang || "").trim().split(/\s+/)[0].toLowerCase();
      if (lang && window.hljs && hljs.getLanguage(lang)) {
        try { return hljs.highlight(code, { language: lang, ignoreIllegals: true }).value; } catch (_) {}
      }
      return "";
    },
  })
    .use(window.markdownitTaskLists, { enabled: true, label: true, labelAfter: true })
    .use(window.markdownitFootnote);

  // Tag every block with its source line so the editor and preview can be mapped.
  md.core.ruler.push("source_lines", (state) => {
    for (const t of state.tokens) {
      if (t.map && t.block && t.nesting >= 0 && t.type !== "html_block" && t.type !== "inline") {
        t.attrSet("data-line", String(t.map[0]));
      }
    }
  });

  // GitHub-style heading ids so in-document #links work.
  const slugify = (s) =>
    s.trim().toLowerCase()
      .replace(/<[^>]+>/g, "")
      .replace(/[^\p{L}\p{N}\s_-]/gu, "")
      .replace(/\s/g, "-");

  md.renderer.rules.heading_open = (tokens, idx, options, env, self) => {
    const inline = tokens[idx + 1];
    const text = inline && inline.children
      ? inline.children.filter((c) => c.type === "text" || c.type === "code_inline").map((c) => c.content).join("")
      : (inline ? inline.content : "");
    let slug = slugify(text) || "section";
    env.slugs = env.slugs || {};
    if (env.slugs[slug] !== undefined) {
      env.slugs[slug] += 1;
      slug = `${slug}-${env.slugs[slug]}`;
    } else {
      env.slugs[slug] = 0;
    }
    tokens[idx].attrSet("id", slug);
    return self.renderToken(tokens, idx, options);
  };

  // ---------- lazily loaded vendor scripts (KaTeX, Mermaid) ----------
  // They're large, so they live as separate files next to the bundle and are only loaded
  // when a document actually contains math or a diagram.
  const VENDOR = window.MV_VENDOR || "vendor/";
  const loaded = {};
  function loadOnce(key, build) {
    if (!loaded[key]) {
      loaded[key] = new Promise((resolve, reject) => {
        const el = build();
        el.onload = resolve;
        el.onerror = () => { delete loaded[key]; reject(new Error(`Couldn't load ${key}`)); };
        document.head.appendChild(el);
      });
    }
    return loaded[key];
  }
  const loadScript = (path) => loadOnce(path, () => {
    const s = document.createElement("script");
    s.src = VENDOR + path;
    return s;
  });
  const loadStyle = (path) => loadOnce(path, () => {
    const l = document.createElement("link");
    l.rel = "stylesheet";
    l.href = VENDOR + path;
    return l;
  });

  // ---------- math: $inline$, $$display$$ and ```math fences (KaTeX) ----------
  const mathCache = new Map();
  function mathHTML(tex, display) {
    const key = (display ? "D" : "I") + tex;
    let html = mathCache.get(key);
    if (html === undefined) {
      html = window.katex.renderToString(tex, {
        displayMode: display, throwOnError: false, output: "html", strict: "ignore",
      });
      if (mathCache.size > 2000) mathCache.clear();
      mathCache.set(key, html);
    }
    return html;
  }
  function mathElement(tag, cls, tex, display, line) {
    const dl = line != null ? ` data-line="${line}"` : "";
    if (window.katex) return `<${tag} class="math ${cls}"${dl}>${mathHTML(tex, display)}</${tag}>`;
    // KaTeX not loaded yet: show the source; render() loads KaTeX and renders again.
    return `<${tag} class="math ${cls}" data-pending${dl}>${md.utils.escapeHtml(tex)}</${tag}>`;
  }

  // A `$` can open math unless followed by whitespace, and close it unless preceded by
  // whitespace or followed by a digit — so "costs $5 and $10" stays plain text.
  function dollarFlags(src, pos, max) {
    const prev = pos > 0 ? src.charCodeAt(pos - 1) : -1;
    const next = pos + 1 < max ? src.charCodeAt(pos + 1) : -1;
    const isSpace = (c) => c === 0x20 || c === 0x09 || c === 0x0a;
    return {
      open: next !== -1 && !isSpace(next),
      close: !isSpace(prev) && !(next >= 0x30 && next <= 0x39),
    };
  }

  function mathInline(state, silent) {
    const src = state.src;
    if (src.charCodeAt(state.pos) !== 0x24 /* $ */) return false;
    if (src.charCodeAt(state.pos + 1) === 0x24) return false; // "$$" is not inline math
    if (!dollarFlags(src, state.pos, state.posMax).open) return false;
    const start = state.pos + 1;
    let end = start;
    for (;;) {
      end = src.indexOf("$", end);
      if (end === -1 || end >= state.posMax) return false;
      let backslashes = 0;
      for (let p = end - 1; p >= start && src.charCodeAt(p) === 0x5c; p--) backslashes++;
      if (backslashes % 2 === 0 && end > start && dollarFlags(src, end, state.posMax).close) break;
      end += 1;
    }
    if (!silent) {
      const token = state.push("math_inline", "math", 0);
      token.markup = "$";
      token.content = src.slice(start, end);
    }
    state.pos = end + 1;
    return true;
  }

  function mathBlock(state, startLine, endLine, silent) {
    let pos = state.bMarks[startLine] + state.tShift[startLine];
    let max = state.eMarks[startLine];
    if (state.sCount[startLine] - state.blkIndent >= 4) return false;
    if (!state.src.startsWith("$$", pos)) return false;
    const first = state.src.slice(pos + 2, max).trim();
    let line = startLine;
    let body;
    if (first.endsWith("$$")) {
      body = first.slice(0, -2);                       // $$ ... $$ on one line
    } else {
      const parts = first ? [first] : [];
      let closed = false;
      while (++line < endLine) {
        pos = state.bMarks[line] + state.tShift[line];
        max = state.eMarks[line];
        if (pos < max && state.sCount[line] < state.blkIndent) break;
        const text = state.src.slice(pos, max).trim();
        if (text.endsWith("$$")) {
          if (text.length > 2) parts.push(text.slice(0, -2));
          closed = true;
          break;
        }
        parts.push(state.src.slice(state.bMarks[line] + Math.min(state.tShift[line], state.tShift[startLine]), max));
      }
      if (!closed) return false;                       // unterminated: leave as text
      body = parts.join("\n");
    }
    if (silent) return true;
    state.line = line + 1;
    const token = state.push("math_block", "math", 0);
    token.block = true;
    token.content = body;
    token.map = [startLine, state.line];
    token.markup = "$$";
    return true;
  }

  md.inline.ruler.after("escape", "math_inline", mathInline);
  md.block.ruler.before("fence", "math_block", mathBlock, { alt: ["paragraph", "reference", "blockquote", "list"] });
  md.renderer.rules.math_inline = (tokens, idx) => mathElement("span", "math-inline", tokens[idx].content, false);
  md.renderer.rules.math_block = (tokens, idx) =>
    mathElement("div", "math-display", tokens[idx].content.trim(), true, tokens[idx].attrGet("data-line"));

  // ---------- diagrams: ```mermaid fences ----------
  const isDark = () => window.matchMedia("(prefers-color-scheme: dark)").matches;
  const mermaidCache = new Map();  // theme + "\n" + source -> { svg } | { error }
  let lastDiagrams = [];           // svg shown at each diagram position on the last render
  let diagramIndex = 0;
  const mermaidKey = (src) => (isDark() ? "dark" : "default") + "\n" + src;

  function mermaidElement(src, line) {
    const i = diagramIndex++;
    const hit = mermaidCache.get(mermaidKey(src));
    const dl = ` data-line="${line}"`;
    if (hit && hit.svg) return `<div class="mermaid-block"${dl}>${hit.svg}</div>\n`;
    if (hit && hit.error) return mermaidError(hit.error, src, dl);
    // Not rendered yet: keep the previous diagram in this spot (dimmed) to avoid flicker
    // while typing, or show the source the first time.
    const pending = ` data-pending data-src="${md.utils.escapeHtml(src)}"`;
    const prev = lastDiagrams[i];
    if (prev) return `<div class="mermaid-block stale"${dl}${pending}>${prev}</div>\n`;
    return `<div class="mermaid-block"${dl}${pending}><pre><code>${md.utils.escapeHtml(src)}</code></pre></div>\n`;
  }
  function mermaidError(message, src, dl) {
    return `<div class="mermaid-error"${dl}><div class="mermaid-error-title">Mermaid: ${md.utils.escapeHtml(message)}</div>` +
      `<pre><code>${md.utils.escapeHtml(src)}</code></pre></div>\n`;
  }

  let mermaidTheme = null;
  let mermaidSeq = 0;
  let mermaidQueue = Promise.resolve();

  async function renderDiagram(src) {
    const key = mermaidKey(src);
    if (mermaidCache.has(key)) return;
    const theme = isDark() ? "dark" : "default";
    if (mermaidTheme !== theme) {
      window.mermaid.initialize({ startOnLoad: false, securityLevel: "strict", theme, suppressErrorRendering: true });
      mermaidTheme = theme;
    }
    const id = `mv-mermaid-${++mermaidSeq}`;
    try {
      const { svg } = await window.mermaid.render(id, src);
      mermaidCache.set(key, { svg });
    } catch (err) {
      // Parser errors look like "Parse error on line 4:\n...\n---^\nExpecting 'X', got 'EOF'".
      const lines = String((err && (err.message || err.str)) || err).split("\n").map((l) => l.trim()).filter(Boolean);
      const msg = lines.length > 1 && /^Expecting|^Lexical/.test(lines[lines.length - 1])
        ? `${lines[0].replace(/:$/, "")} — ${lines[lines.length - 1]}` : lines[0] || "Invalid diagram";
      mermaidCache.set(key, { error: msg });
    } finally {
      document.getElementById(id)?.remove();
      document.getElementById("d" + id)?.remove();
    }
    if (mermaidCache.size > 200) mermaidCache.delete(mermaidCache.keys().next().value);
  }

  function fillDiagrams() {
    let changed = false;
    for (const el of content.querySelectorAll(".mermaid-block[data-pending]")) {
      const src = el.getAttribute("data-src");
      const hit = mermaidCache.get(mermaidKey(src));
      if (!hit) continue;
      const dl = ` data-line="${el.getAttribute("data-line")}"`;
      el.outerHTML = hit.svg ? `<div class="mermaid-block"${dl}>${hit.svg}</div>` : mermaidError(hit.error, src, dl);
      changed = true;
    }
    if (changed) {
      rememberDiagrams();
      afterAsyncContent();
    }
  }
  // Remember the svg shown at each diagram position (a stale or broken diagram keeps the
  // last good one) so the next render can show it while the new version is rendering.
  function rememberDiagrams() {
    const prev = lastDiagrams;
    lastDiagrams = Array.from(content.querySelectorAll(".mermaid-block, .mermaid-error"), (el, i) => {
      if (el.classList.contains("mermaid-error")) return prev[i] || null;
      if (el.hasAttribute("data-pending")) return el.classList.contains("stale") ? el.innerHTML : null;
      return el.innerHTML;
    });
  }

  function processDiagrams() {
    const pending = content.querySelectorAll(".mermaid-block[data-pending]");
    if (!pending.length) return;
    loadScript("mermaid.min.js").then(() => {
      // Render one at a time, newest content first; skip sources that are gone by then
      // (e.g. intermediate states while typing).
      mermaidQueue = mermaidQueue.then(async () => {
        for (const el of content.querySelectorAll(".mermaid-block[data-pending]")) {
          if (!el.isConnected) continue;
          await renderDiagram(el.getAttribute("data-src"));
          fillDiagrams();
        }
      });
    }, (err) => console.error(err));
  }

  function processMath() {
    if (window.katex || !content.querySelector(".math[data-pending]")) return;
    Promise.all([loadStyle("katex/katex.min.css"), loadScript("katex/katex.min.js")]).then(() => {
      if (lastSrc !== null) MV.render(lastSrc);
    }, (err) => console.error(err));
  }

  // Content changed after render() returned (async math/diagrams): refresh scroll anchors
  // and find highlights.
  function afterAsyncContent() {
    anchors = null;
    if (finder.query) {
      const keep = finder.index;
      markAll(finder.query);
      finder.index = finder.marks.length ? Math.min(Math.max(keep, 0), finder.marks.length - 1) : -1;
      paintCurrent(false);
    }
  }

  window.matchMedia("(prefers-color-scheme: dark)").addEventListener("change", () => {
    if (lastSrc !== null) MV.render(lastSrc);
  });

  // Fences: keep data-line on <pre>, show the language label.
  md.renderer.rules.fence = (tokens, idx, options) => {
    const t = tokens[idx];
    const info = (t.info || "").trim();
    const lang = info.split(/\s+/)[0];
    const line = t.attrGet("data-line");
    if (lang.toLowerCase() === "mermaid") return mermaidElement(t.content, line);
    if (lang.toLowerCase() === "math") return mathElement("div", "math-display", t.content.trim(), true, line) + "\n";
    const highlighted = options.highlight(t.content, lang) || md.utils.escapeHtml(t.content);
    const cls = lang ? ` class="language-${md.utils.escapeHtml(lang)}"` : "";
    const dl = lang ? ` data-lang="${md.utils.escapeHtml(lang)}"` : "";
    return `<pre data-line="${line}"${dl}><code${cls}>${highlighted}</code></pre>\n`;
  };

  // ---------- front matter ----------
  const escapeHtml = (s) => md.utils.escapeHtml(s);

  function extractFrontMatter(src) {
    const m = /^---[ \t]*\r?\n([\s\S]*?)\r?\n(?:---|\.\.\.)[ \t]*(?:\r?\n|$)/.exec(src);
    if (!m) return { body: src, html: "" };
    const block = m[0];
    const lineCount = (block.match(/\n/g) || []).length;
    const yaml = m[1];
    // Keep line numbers stable for the rest of the document.
    const body = "\n".repeat(lineCount) + src.slice(block.length);
    const rows = [];
    let simple = true;
    for (const raw of yaml.split(/\r?\n/)) {
      if (!raw.trim()) continue;
      const kv = /^([A-Za-z0-9_.-]+):\s*(.*)$/.exec(raw);
      if (kv) rows.push([kv[1], kv[2]]);
      else if (rows.length && /^\s+/.test(raw)) rows[rows.length - 1][1] += "\n" + raw.trim();
      else { simple = false; break; }
    }
    let inner;
    if (simple && rows.length) {
      inner = "<table><tbody>" + rows.map(([k, v]) =>
        `<tr><th>${escapeHtml(k)}</th><td>${escapeHtml(v.replace(/^["']|["']$/g, "")).replace(/\n/g, "<br>")}</td></tr>`
      ).join("") + "</tbody></table>";
    } else {
      inner = `<pre><code>${escapeHtml(yaml)}</code></pre>`;
    }
    return { body, html: `<div class="frontmatter" data-line="0">${inner}</div>` };
  }

  // ---------- post-processing ----------
  const CALLOUTS = { NOTE: "Note", TIP: "Tip", IMPORTANT: "Important", WARNING: "Warning", CAUTION: "Caution" };

  function decorate() {
    // GitHub alerts:  > [!NOTE]
    for (const bq of content.querySelectorAll("blockquote")) {
      const p = bq.firstElementChild;
      if (!p || p.tagName !== "P") continue;
      const m = /^\s*\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]\s*/i.exec(p.innerHTML);
      if (!m) continue;
      const kind = m[1].toUpperCase();
      p.innerHTML = p.innerHTML.slice(m[0].length).replace(/^<br>\s*/, "");
      if (!p.textContent.trim() && !p.querySelector("img")) p.remove();
      const div = document.createElement("div");
      div.className = `callout ${kind.toLowerCase()}`;
      for (const a of bq.attributes) div.setAttribute(a.name, a.value);
      div.innerHTML = `<div class="callout-title">${CALLOUTS[kind]}</div>` + bq.innerHTML;
      bq.replaceWith(div);
    }
    for (const cb of content.querySelectorAll(".task-list-item-checkbox")) {
      const li = cb.closest(".task-list-item");
      if (li) li.classList.toggle("done", cb.checked);
    }
  }

  // ---------- line <-> scroll mapping ----------
  let anchors = null; // [{line, top}] sorted
  function buildAnchors() {
    const list = [];
    const seen = new Set();
    const sy = window.scrollY;
    for (const el of content.querySelectorAll("[data-line]")) {
      const line = parseInt(el.getAttribute("data-line"), 10);
      if (Number.isNaN(line) || seen.has(line)) continue;
      seen.add(line);
      list.push({ line, top: el.getBoundingClientRect().top + sy });
    }
    list.sort((a, b) => a.line - b.line);
    // enforce monotonic tops
    for (let i = 1; i < list.length; i++) if (list[i].top < list[i - 1].top) list[i].top = list[i - 1].top;
    anchors = list;
    return list;
  }
  const getAnchors = () => anchors || buildAnchors();
  const maxScroll = () => Math.max(0, document.documentElement.scrollHeight - window.innerHeight);

  function topForLine(line) {
    const a = getAnchors();
    if (!a.length) return 0;
    if (line <= a[0].line) return a[0].line === 0 ? 0 : a[0].top * (line / Math.max(1, a[0].line));
    let i = a.length - 1;
    for (let k = 0; k < a.length; k++) { if (a[k].line > line) { i = k - 1; break; } }
    const cur = a[i], next = a[i + 1];
    const endTop = next ? next.top : document.documentElement.scrollHeight;
    const endLine = next ? next.line : cur.line + 1;
    const frac = Math.min(1, Math.max(0, (line - cur.line) / Math.max(1, endLine - cur.line)));
    return cur.top + (endTop - cur.top) * frac;
  }

  function lineForTop(y) {
    const a = getAnchors();
    if (!a.length || y <= 0) return 0;
    let i = 0;
    while (i + 1 < a.length && a[i + 1].top <= y) i++;
    const cur = a[i], next = a[i + 1];
    if (y < cur.top) return cur.line * (y / Math.max(1, cur.top));
    if (!next) return cur.line;
    const frac = (y - cur.top) / Math.max(1, next.top - cur.top);
    return cur.line + (next.line - cur.line) * Math.min(1, Math.max(0, frac));
  }

  // ---------- user scroll detection ----------
  let userUntil = 0, pointerDown = false, rafPending = false;
  const markUser = () => { userUntil = performance.now() + 450; };
  window.addEventListener("wheel", markUser, { passive: true });
  window.addEventListener("keydown", markUser);
  window.addEventListener("mousedown", () => { pointerDown = true; markUser(); });
  window.addEventListener("mouseup", () => { pointerDown = false; });
  window.addEventListener("scroll", () => {
    if (rafPending) return;
    rafPending = true;
    requestAnimationFrame(() => {
      rafPending = false;
      const y = window.scrollY;
      post({
        type: "scroll",
        line: lineForTop(y + 1),
        atBottom: y >= maxScroll() - 2 && y > 2,
        user: pointerDown || performance.now() < userUntil,
      });
    });
  }, { passive: true });
  window.addEventListener("resize", () => { anchors = null; });


  // ---------- adjustable content width (drag the text edge) ----------
  const handles = ["left", "right"].map((side) => {
    const h = document.createElement("div");
    h.className = `mv-resize ${side}`;
    h.title = "Drag to change the text width";
    h.appendChild(document.createElement("span"));
    document.body.appendChild(h);
    return h;
  });
  const fontPx = () => parseFloat(getComputedStyle(content).fontSize) || 17;
  const pads = () => {
    const cs = getComputedStyle(content);
    return { l: parseFloat(cs.paddingLeft), r: parseFloat(cs.paddingRight) };
  };
  function placeHandles() {
    const r = content.getBoundingClientRect();
    const p = pads();
    handles[0].style.left = Math.max(2, r.left + p.l - 28) + "px";
    handles[1].style.left = Math.min(window.innerWidth - 14, r.right - p.r + 16) + "px";
  }
  function applyWidth(em) {
    document.documentElement.style.setProperty("--measure", em > 0 ? em + "em" : "none");
    document.body.classList.toggle("full-width", !(em > 0));
    placeHandles();
  }
  let drag = null;
  handles.forEach((h, i) => {
    h.addEventListener("mousedown", (e) => {
      e.preventDefault();
      const r = content.getBoundingClientRect();
      drag = { side: i === 0 ? -1 : 1, x: e.clientX, width: r.width, line: lineForTop(window.scrollY + 1), em: 0 };
      document.body.classList.add("resizing");
    });
  });
  window.addEventListener("mousemove", (e) => {
    if (drag) {
      const px = Math.min(window.innerWidth, Math.max(fontPx() * 24, drag.width + (e.clientX - drag.x) * 2 * drag.side));
      const full = px >= window.innerWidth - 6;
      drag.em = full ? 0 : Math.round((px / fontPx()) * 2) / 2;
      applyWidth(drag.em);
      anchors = null;
      window.scrollTo(0, topForLine(drag.line));
      return;
    }
    const near = handles.some((h) => Math.abs(e.clientX - (h.getBoundingClientRect().left + 6)) < 36);
    document.body.classList.toggle("near-resize", near);
  });
  window.addEventListener("mouseup", () => {
    if (!drag) return;
    document.body.classList.remove("resizing");
    post({ type: "width", em: drag.em });
    drag = null;
  });
  document.addEventListener("mouseleave", () => document.body.classList.remove("near-resize"));
  window.addEventListener("resize", placeHandles);

  // ---------- clicks ----------
  document.addEventListener("click", (e) => {
    const cb = e.target.closest && e.target.closest(".task-list-item-checkbox, .task-list-item > label");
    if (cb) {
      e.preventDefault();
      const li = e.target.closest("[data-line]");
      if (li) post({ type: "toggleTask", line: parseInt(li.getAttribute("data-line"), 10) });
      return;
    }
    const a = e.target.closest && e.target.closest("a[href]");
    if (!a) return;
    const href = a.getAttribute("href");
    e.preventDefault();
    if (href.startsWith("#")) {
      const id = decodeURIComponent(href.slice(1));
      const el = document.getElementById(id) || document.querySelector(`[name="${CSS.escape(id)}"]`);
      if (el) { markUser(); el.scrollIntoView({ behavior: "smooth", block: "start" }); }
      return;
    }
    post({ type: "link", href: a.href });
  });


  // ---------- find in preview ----------
  // Matches are wrapped in <mark class="mv-find"> elements. (The CSS Custom Highlight
  // API was tried first, but WebKit doesn't repaint removed highlights, leaving stale marks.)
  const finder = { query: "", marks: [], index: -1 };
  const fold = (str) => {
    // Length-preserving case fold (toLowerCase can change length, e.g. "İ").
    let out = "";
    for (const ch of str) {
      const l = ch.toLowerCase();
      out += l.length === ch.length ? l : ch;
    }
    return out;
  };

  function unmarkAll() {
    const parents = new Set();
    for (const m of content.querySelectorAll("mark.mv-find")) {
      parents.add(m.parentNode);
      m.replaceWith(...m.childNodes);
    }
    for (const p of parents) p.normalize(); // merge the split text nodes back
    finder.marks = [];
  }

  function markAll(query) {
    unmarkAll();
    if (!query) return;
    const needle = fold(query);
    const nodes = [];
    const walker = document.createTreeWalker(content, NodeFilter.SHOW_TEXT, {
      // Skip scripts/styles and SVG text (diagrams): an HTML <mark> can't live inside SVG.
      acceptNode: (n) => (n.parentNode && (/^(SCRIPT|STYLE)$/.test(n.parentNode.nodeName) || n.parentNode.closest("svg"))
        ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT),
    });
    let node;
    while ((node = walker.nextNode())) nodes.push(node);
    for (const textNode of nodes) {
      const hay = fold(textNode.nodeValue);
      const hits = [];
      let at = hay.indexOf(needle);
      while (at !== -1) { hits.push(at); at = hay.indexOf(needle, at + needle.length); }
      // Wrap from the end so earlier offsets stay valid.
      for (let i = hits.length - 1; i >= 0; i--) {
        const middle = textNode.splitText(hits[i]);
        middle.splitText(needle.length);
        const mark = document.createElement("mark");
        mark.className = "mv-find";
        middle.replaceWith(mark);
        mark.appendChild(middle);
      }
    }
    finder.marks = Array.from(content.querySelectorAll("mark.mv-find"));
  }

  function paintCurrent(scroll) {
    for (const m of content.querySelectorAll("mark.mv-find.current")) m.classList.remove("current");
    const cur = finder.marks[finder.index];
    if (!cur) return;
    cur.classList.add("current");
    if (scroll) {
      const rect = cur.getBoundingClientRect();
      if (rect.top < 60 || rect.bottom > window.innerHeight - 40) {
        window.scrollTo({ top: window.scrollY + rect.top - window.innerHeight / 3 });
      }
    }
  }

  function firstIndexBelowViewport() {
    for (let i = 0; i < finder.marks.length; i++) {
      if (finder.marks[i].getBoundingClientRect().top >= 0) return i;
    }
    return 0;
  }

  // ---------- API for Swift ----------
  let lastSrc = null;
  window.MV = {
    render(src) {
      lastSrc = src;
      const fm = extractFrontMatter(src);
      const env = {};
      diagramIndex = 0;
      let html = fm.html + md.render(fm.body, env);
      if (!src.trim()) html = '<p class="empty">Empty document — switch to the source view (⌘1 / ⌘2) to start writing.</p>';
      content.innerHTML = html;
      rememberDiagrams();
      processMath();
      processDiagrams();
      decorate();
      placeHandles();
      anchors = null;
      if (finder.query) {
        const keep = finder.index;
        markAll(finder.query);
        finder.index = finder.marks.length ? Math.min(Math.max(keep, 0), finder.marks.length - 1) : -1;
        paintCurrent(false);
      }
      for (const img of content.querySelectorAll("img")) {
        if (!img.complete) img.addEventListener("load", () => { anchors = null; }, { once: true });
      }
      return true;
    },

    scrollToLine(line, atBottom) {
      const y = atBottom ? maxScroll() : topForLine(line);
      window.scrollTo(0, Math.round(y));
    },

    revealLine(line) {
      let best = null, bestDist = Infinity;
      for (const h of content.querySelectorAll("h1[data-line],h2[data-line],h3[data-line],h4[data-line],h5[data-line],h6[data-line]")) {
        const d = Math.abs(parseInt(h.getAttribute("data-line"), 10) - line);
        if (d < bestDist) { bestDist = d; best = h; }
      }
      if (!best) { window.scrollTo({ top: topForLine(line), behavior: "smooth" }); return; }
      const top = best.getBoundingClientRect().top + window.scrollY - 20;
      userUntil = 0; // programmatic: the editor was already positioned by Swift
      window.scrollTo({ top, behavior: "smooth" });
      best.classList.add("flash");
      setTimeout(() => best.classList.remove("flash"), 650);
    },

    /** step: 0 = (re)search from viewport, 1 = next, -1 = previous */
    find(query, step) {
      if (query !== finder.query || step === 0) {
        finder.query = query;
        markAll(query);
        finder.index = finder.marks.length ? firstIndexBelowViewport() : -1;
      } else if (finder.marks.length) {
        const n = finder.marks.length;
        finder.index = (finder.index + step + n) % n;
      }
      paintCurrent(true);
      return { count: finder.marks.length, index: finder.index };
    },

    clearFind() {
      finder.query = "";
      finder.index = -1;
      unmarkAll();
    },

    selectionText() {
      return String(window.getSelection() || "");
    },

    setBase(href) {
      let base = document.querySelector("base");
      if (!base) { base = document.createElement("base"); document.head.prepend(base); }
      if (base.href !== href) {
        base.href = href;
        // Re-resolve relative URLs already in the DOM.
        if (lastSrc !== null) MV.render(lastSrc);
      }
    },

    setWidth(em) {
      const line = lineForTop(window.scrollY + 1);
      applyWidth(em);
      anchors = null;
      if (window.scrollY > 0) window.scrollTo(0, topForLine(line));
    },

    showResizeHint() {
      const tip = document.createElement("div");
      tip.className = "mv-hint";
      tip.textContent = "↔  Drag the edge of the text to make it wider or narrower";
      document.body.appendChild(tip);
      document.body.classList.add("hinting");
      setTimeout(() => { tip.classList.add("gone"); document.body.classList.remove("hinting"); }, 5000);
      setTimeout(() => tip.remove(), 5800);
    },

    setStyle(fontSize, serif) {
      document.documentElement.style.setProperty("--font-size", fontSize + "px");
      document.body.classList.toggle("serif", !!serif);
      anchors = null;
      placeHandles();
    },
  };

  post({ type: "ready" });
})();
