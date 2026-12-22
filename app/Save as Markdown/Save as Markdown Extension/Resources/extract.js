// Runs in the page (the extension's isolated world), after defuddle.js. Returns {title, md}, or {error} when the page gave
// no text.
// The file starts with a header: title, address, date. Then:
//   Google AI Mode (udm=50): every turn of the chat, its question as a heading (the generic path keeps the
//     sidebar and buttons); measured on 2026-11-29: each turn is a [data-subtree=aimc] block.
//   YouTube watch page: title, channel, views and date, likes, description and transcript from Defuddle's
//     YouTube extractor, then the comments that are loaded on the page.
//   Anything else: Defuddle's main text with links and tables; its whole page if the main text is thin.
(() => {
  const D = window.Defuddle;
  const Cls = D && (D.default || D);
  const toMd = (html) => (D && D.createMarkdownContent ? D.createMarkdownContent(html, location.href) : html);
  const clean = (s) => (s || "").replace(/\s+/g, " ").trim();
  const stamp = () => {
    const d = new Date(), p = (n) => String(n).padStart(2, "0");
    return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}`;
  };
  // decodeURI throws on a lone «%» («?q=100%»), which failed the whole save (security pass 2026-11-29): the raw address then.
  // Nor is it decoded when that puts a space or a line break into it: «Annual%20Report.pdf» was cut at the space, and a
  // link ending in «#%0A%0A## …» wrote its own lines into the file, above a page that never said them (2026-12-22).
  const broken = /[\s\p{Cc}\p{Cf}]/u;
  const href = () => { try { const d = decodeURI(location.href); return broken.test(d) ? location.href : d; } catch (e) { return location.href; } };
  const header = (title) => `# ${title}\n\n${href()}\n${stamp()}\n\n`;
  // Everything but fenced code goes through fn: spaces and blank lines are part of the code.
  const outsideCode = (md, fn) => {
    const out = []; let text = [], fence = null;
    const flush = () => { if (text.length) out.push(fn(text.join("\n"))); text = []; };
    for (const line of md.split("\n")) {
      const m = line.match(/^\s*(`{3,}|~{3,})/);
      if (!fence && m) { flush(); fence = m[1]; out.push(line); }
      else if (fence) { out.push(line); if (m && m[1][0] === fence[0] && m[1].length >= fence.length && /^\s*[`~]+\s*$/.test(line)) fence = null; }
      else text.push(line);
    }
    flush();
    return out.join("\n");
  };
  // Characters nobody sees and a model reads: Unicode's tag letters spell whole sentences. The flags of England, Scotland
  // and Wales are written with them and stay.
  const seen = (s) => s.replace(/(\u{1F3F4}[\u{E0020}-\u{E007F}]+)|[\u{E0000}-\u{E007F}]/gu, (m, flag) => flag || "");
  const tidy = (md) => outsideCode(seen(md), tidyText).trim();
  const tidyText = (md) => md
    .replace(/!\[[^\]]*\]\((?:<data:[^>]*>|data:[^)]*)\)/g, "")  // inline pictures as data: URLs, «<…>» form too
    // An address is shown decoded only when that keeps it one Markdown link: «%20», «%0A», «%29» or «%5C» decoded
    // to a space, a line break, «)» or «\» ended or broke the link («Annual%20Report.pdf» was no link any more).
    .replace(/\]\(([^)\s]+)/g, (m, u) => { try { const d = decodeURI(u); return /[\s\x00-\x1f\x7f)\\]/.test(d) ? m : "](" + d; } catch (e) { return m; } })
    .replace(/\[\]\((https?:[^)]*)\)/g, "[↗]($1)")              // links without text (citation chips)
    .replace(/\n{3,}/g, "\n\n");

  // A copy of an element without what the person does not see: Google keeps its toasts («Скопировано в буфер обмена»),
  // the feedback dialog and menus in the page, hidden, and an HTML copy would bring them along (his file 2026-11-29).
  // `copy` is what is copied, `root` or the whole document holding it (Defuddle takes a document). `claims`: also what
  // only says it is hidden (aria-hidden, dialogs, menus), right for Google's chat; on other pages a modal library puts
  // aria-hidden on the whole page under it, and a post opened in a dialog is the very text the person reads.
  function visibleClone(root, copy = root, claims = true) {
    const marked = [];
    // Not text: scripts carry the page's JSON-LD metadata, which Defuddle reads for the title, author and date.
    const skip = new Set(["SCRIPT", "STYLE", "LINK", "META", "TEMPLATE"]);
    for (const e of root.querySelectorAll("*")) {
      if (skip.has(e.tagName)) continue;
      const cs = getComputedStyle(e);
      if (cs.display === "none" || (claims && (e.getAttribute("aria-hidden") === "true" ||
          e.getAttribute("role") === "dialog" || e.getAttribute("role") === "menu"))) {
        e.setAttribute("data-save-as-markdown-hidden", ""); marked.push(e);
      } else if (cs.visibility === "hidden") {
        // visibility, unlike display, can be turned back on inside: such a child is on the screen and stays.
        e.setAttribute("data-save-as-markdown-hidden", "self"); marked.push(e);
      }
    }
    const c = copy.cloneNode(true);
    marked.forEach((e) => e.removeAttribute("data-save-as-markdown-hidden"));
    c.querySelectorAll('[data-save-as-markdown-hidden=""]').forEach((x) => x.remove());
    [...c.querySelectorAll("[data-save-as-markdown-hidden]")].reverse().forEach((x) => {   // the innermost first
      if (!x.firstElementChild) return x.remove();
      [...x.childNodes].forEach((n) => { if (n.nodeType === 3) n.remove(); });
      x.removeAttribute("data-save-as-markdown-hidden");
    });
    return c;
  }

  function googleAI() {
    const blocks = [...document.querySelectorAll("[data-subtree=aimc]")];
    if (!blocks.length) return null;
    const turns = blocks.map((b) => {
      const h = b.querySelector("h3");
      const m = h && h.innerText.match(/[:：]\s*[«"“](.*)[»"”]\s*$/);
      const c = visibleClone(b);
      c.querySelectorAll("h3, button, svg, style, script, [role=button]").forEach((x) => x.remove());
      let md = toMd(c.innerHTML)
        .replace(/\\?\[(Начало|Конец) выделения\\?\]\s*/g, "")
        .replace(/^\s*-\s*$\n?/gm, "");
      // Source cards come indented by tabs; a list inside a list and code are indented too, and mean it.
      md = outsideCode(md, (t) => t.replace(/^[ \t]+(?=\S)(?![-*+] |\d+[.)] )/gm, ""));
      return `## ${m ? m[1] : clean(h && h.innerText)}\n\n${md}`;
    });
    const q = clean(new URLSearchParams(location.search).get("q")) || "Google AI Mode";
    return { title: q, md: header(`Google AI Mode: ${q}`) + tidy(turns.join("\n\n")) };
  }

  async function youtube() {
    const title = clean((document.querySelector("ytd-watch-metadata h1") || {}).innerText) || document.title.replace(/ - YouTube$/, "");
    let channel = clean((document.querySelector("ytd-watch-metadata ytd-channel-name a") || {}).innerText);
    const subs = clean((document.querySelector("#owner-sub-count") || {}).innerText);
    const info = clean((document.querySelector("ytd-watch-info-text #info") || document.querySelector("#info-container") || {}).innerText);
    const likeBtn = document.querySelector("like-button-view-model button, #segmented-like-button button");
    const likes = likeBtn ? clean(likeBtn.getAttribute("aria-label")) : "";
    // Read before the wait below: the person may go on to another video meanwhile.
    const comments = loadedComments();
    let body = "";
    try {   // offline or refused: what the page itself shows is still saved, and the line below says what is missing
      // Pick the video's own caption language from its title (otherwise Defuddle prefers English when a video has
      // multiple manual tracks, e.g. en/de/pl/uk on a Ukrainian video) and strip styled <font> tags / zero-width spaces.
      const lang = /[іїєґ]/i.test(title) ? "uk" : /[а-яё]/i.test(title) ? "ru" : undefined;
      const r = await new Cls(document.cloneNode(true), { url: location.href, markdown: true, ...(lang ? { language: lang } : {}) }).parseAsync();
      body = (r.content || "").replace(/\\?<\/?font\b[^>]*>/gi, "").replace(/\u200b+/g, "").replace(/[ \t]{2,}/g, " ");
      channel = channel || clean(r.author);   // Shorts lay the page out differently
    } catch (e) {}
    const meta = [channel && `Channel: ${channel}${subs ? ` (${subs})` : ""}`, info, likes].filter(Boolean).join("\n");
    if (!body && !meta && !comments.length) return { error: "The page has no text." };
    // A model handed a file without it answers about a video it never read.
    const missing = /^#+ Transcript\b/m.test(body) ? "" : "\n\nTranscript: none";
    const cm = comments.length ? `\n\n## Comments (${comments.length} loaded on the page)\n\n${comments.join("\n")}` : "";
    return { title, md: header(title) + (meta ? meta + "\n\n" : "") + tidy(body.replace(/^!\[\]\([^)]*\)\s*/, "")) + missing + cm };
  }

  // Anybody writes a comment: a picture or a tag in one is its text, not something a Markdown viewer loads.
  function loadedComments() {
    const plain = (s) => seen(clean(s)).replace(/<|!(?=\[)/g, "\\$&");
    return [...document.querySelectorAll("ytd-comment-thread-renderer")].map((c) => {
      const a = plain((c.querySelector("#author-text") || {}).innerText);
      const t = plain((c.querySelector("#content-text") || {}).innerText);
      const v = clean((c.querySelector("#vote-count-middle") || {}).innerText);
      return t ? `- **${a}**${v ? ` (${v})` : ""}: ${t}` : "";
    }).filter(Boolean);
  }

  // Defuddle 0.19.13 removeMetadataBlock (src/removals/metadata-block.ts, run whenever the page has an author or date)
  // deletes the first short element with a date among the h1's next three siblings, meant for the byline under a title.
  // It walks past section headings: on daringfireball.net/projects/markdown (h1, submenu, «Download» h2, «Markdown 1.0.1
  // (18 KB) — 17 Dec 2004») it took the download line and left «## Download» empty (2026-11-29). A byline comes before
  // the first section heading, so the walk is made to end there: three empty spans before it use up the steps left. They
  // carry no text, so the Markdown is unchanged otherwise. A heading that is itself a date is a byline, not a section,
  // and stays in the walk (Daring Fireball's articles: h1, then <h6 class="dateline">Thursday, 26 November 2026</h6>).
  // DATE is Defuddle's own regex from that file, so both agree on what a date is.
  const DATE = /\b(?:(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\s+\d{1,2}[\s,]+\d{4}|\d{1,2}(?:st|nd|rd|th)?\s+(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\s+\d{4}|\d{4}[-/]\d{1,2}[-/]\d{1,2})\b/i;
  function endBylineSearchAtHeading(doc) {
    for (const h1 of doc.querySelectorAll("h1")) {
      let e = h1.nextElementSibling;
      for (let i = 0; i < 3 && e; i++, e = e.nextElementSibling) {
        if (/^H[1-6]$/.test(e.tagName) && !DATE.test(e.textContent || "")) {
          for (let k = 0; k < 3; k++) e.before(doc.createElement("span"));
          break;
        }
      }
    }
    return doc;
  }

  async function generic() {
    let r = {};
    // useAsync off: Defuddle's async extractors fetch from third parties (its X extractor matches any host containing
    // «x.com», netflix.com and dropbox.com too, and sends the page's address to api.fxtwitter.com and publish.twitter.com;
    // security pass 2026-11-29). A save reads only the page in front of the person. YouTube keeps it: those requests go
    // to youtube.com itself, for the transcript.
    // Defuddle reads a copy of the page without what is not drawn (display none, visibility hidden): a copy is not
    // rendered, so Defuddle itself cannot tell a closed menu or a hidden toast from the text (security pass 2026-11-29).
    try { r = await new Cls(endBylineSearchAtHeading(visibleClone(document.body, document, false)), { url: location.href, markdown: true, useAsync: false }).parseAsync(); } catch (e) {}
    let md = r.content || "";
    const words = (s) => (s.match(/[\p{L}\p{N}]+/gu) || []).length;
    // A listing, feed or app page has no one main text: then the whole body.
    if (words(md) < 300 && words(document.body.innerText) > 4 * Math.max(1, words(md))) {
      const c = visibleClone(document.body, document.body, false);
      c.querySelectorAll("script, style, noscript, svg, template, iframe").forEach((x) => x.remove());
      md = toMd(c.innerHTML);
    }
    const title = clean(r.title) || clean(document.title) || location.hostname;
    md = tidy(md);
    return md ? { title, md: header(title) + md } : { error: "The page has no text." };
  }

  window.__saveAsMarkdownPage = async () => {
    if (/^www\.google\./.test(location.hostname) && /[?&]udm=50/.test(location.search)) {
      const g = googleAI(); if (g) return g;
    }
    if (/(^|\.)youtube\.com$/.test(location.hostname) && /^\/(watch$|shorts\/|live\/)/.test(location.pathname)) return youtube();
    return generic();
  };

  window.__saveAsMarkdownSelection = async () => {
    const s = window.getSelection();
    if (!s || s.isCollapsed) return window.__saveAsMarkdownPage();
    const box = document.createElement("div");
    for (let i = 0; i < s.rangeCount; i++) box.appendChild(s.getRangeAt(i).cloneContents());
    // The selection brings hidden parts too; what the person did not see is not saved.
    document.body.appendChild(box); box.style.cssText = "position:fixed;left:-99999px;top:0";
    const seen = visibleClone(box); box.remove();
    box.innerHTML = seen.innerHTML;
    const title = clean(document.title) || location.hostname;
    const md = tidy(toMd(box.innerHTML));
    return md ? { title, md: header(title) + md } : window.__saveAsMarkdownPage();   // only a picture was selected
  };
})();
