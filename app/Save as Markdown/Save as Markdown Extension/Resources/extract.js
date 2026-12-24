// Runs in the page (the extension's isolated world), after defuddle.js. Returns {title, md}, or {error} when the page gave
// no text.
// The file starts with a header: title, who wrote the page and when (when the page says), address, date. Then:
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
  // What is no letter, a space or a line break, stays encoded: «Annual%20Report.pdf» was cut at the space, and a
  // link ending in «#%0A%0A## …» wrote its own lines into the file, above a page that never said them (2026-12-22).
  const href = () => { try { return decodeURI(location.href).replace(/[\s\p{Cc}\p{Cf}]/gu, encodeURIComponent); } catch (e) { return location.href; } };
  // A tag, a picture or a link in a title or a name is its text, not something a Markdown viewer loads.
  const asText = (s) => seen(s).replace(/\\(?=[\\<!\]])|<(?=[a-z/!?])|!(?=\[)|\](?=\()/gi, "\\$&");
  // Two spaces end a line that stays a line: without them a viewer runs the address and the date together.
  const header = (title, facts = "") => `# ${asText(title)}\n\n${facts ? asText(facts) + "  \n" : ""}${href()}  \n${stamp()}\n\n`;
  // Who wrote the page and when, in one line: «By Jane Doe, published 2026-12-01, updated 2026-12-20», each part only
  // when the page itself names it, no line when it names none. Why: Defuddle takes the byline out of the text as page
  // furniture, so a saved article no longer said whose it was or how old, the first things a reader (or a model fed the
  // file) asks. In words, since the header's last line is a date too, the one of the save. Opus 5.6, 2026-12-22.
  // A date is the day as the page wrote it: «2026-12-01T23:30:00-05:00» stays the 1st, not the reader's own 2nd. Other
  // spellings («December 1, 2026») are read as local midnight. A year or a month alone stays that. What is no date, lies
  // ahead or can be read two ways («01/12/2026») is left out, not guessed.
  function day(s) {
    s = clean(String(s || ""));
    const p = (n) => String(n).padStart(2, "0");
    if (/^[12]\d{3}(-(0[1-9]|1[0-2]))?$/.test(s)) return s <= new Date().toISOString().slice(0, s.length) ? s : "";
    let m = s.match(/^(\d{4})-(\d{2})-(\d{2})(?!\d)/);
    // With dots the day stands first («01.12.2026»); with strokes only a number past 12 tells which one it is.
    const two = s.match(/^(\d{1,2})([./-])(\d{1,2})\2(\d{4})\b/);
    const dots = two && two[2] === "." && !/^en/i.test(document.documentElement.lang);   // an English page may mean either
    if (two && +two[3] <= 12 && (dots || +two[1] > 12)) m = [0, two[4], p(+two[3]), p(+two[1])];
    else if (two && +two[3] <= 12 && +two[1] !== +two[3]) return "";
    if (!m) {
      const d = /\b\d{4}\b/.test(s) ? new Date(s) : new Date(NaN);
      if (isNaN(d)) return "";
      m = [0, String(d.getFullYear()).padStart(4, "0"), p(d.getMonth() + 1), p(d.getDate())];
    }
    const [, y, mo, da] = m, real = new Date(Date.UTC(+y, mo - 1, +da));
    if (real.getUTCMonth() !== mo - 1 || real.getUTCDate() !== +da) return "";
    return +y >= 1000 && real.getTime() < Date.now() + 864e5 ? `${y}-${mo}-${da}` : "";
  }
  // Only the dates a page states as its own, in schema.org's words or a meta tag. Defuddle's date falls back on the first
  // <time> it meets, which on a list is some entry's and on MDN the last change (seen 2026-12-23): no date rather than that.
  // The one text the page's schema.org data is about: its article, or the page itself. Null when it lists several articles
  // (a blog's front page), whose dates and authors are its entries', and never a comment's, a review's or a video's.
  function nodesOf(schema, lists = []) {
    const nodes = [];
    const walk = (o, depth) => {
      if (!o || typeof o !== "object" || depth > 4) return;
      if (Array.isArray(o)) return o.forEach((v) => walk(v, depth + 1));
      nodes.push(o); walk(o["@graph"], depth + 1); walk(o.mainEntity, depth + 1);
      lists.forEach((k) => walk(o[k], depth + 1));
    };
    walk(schema, 0);
    return nodes;
  }
  // Defuddle strings together the headlines of every article the page's data names («Twelve, Post one» for a post with
  // one beside it): then the page's own title.
  function titleOf(r) {
    const title = clean(r.title), own = clean((document.querySelector('meta[property="og:title"]') || {}).content) || clean(document.title);
    const heads = nodesOf(r.schemaOrgData, ["blogPost", "hasPart", "itemListElement", "item"]).map((o) => clean(typeof o.headline === "string" ? o.headline : "")).filter((h) => h && h !== title && title.includes(h));
    return (new Set(heads).size > 1 && own) || title || own;
  }
  function subject(schema) {
    const nodes = nodesOf(schema);
    const is = (o, what) => [].concat(o["@type"] || []).some((t) => what.test(t));
    let articles = nodes.filter((o) => is(o, /(Article|Posting|Report)$/));
    if (!articles.length) articles = nodes.filter((o) => is(o, /(Recipe|HowTo)$/));
    if (!articles.length && nodes.some((o) => is(o, /^QAPage$/))) articles = nodes.filter((o) => is(o, /^Question$/));
    // An article that names others beside itself says which one this address is.
    // Whole paths, not parts of them: a blog's «/blog» stands in the address of every entry, «/post/1» in «/post/12».
    const path = (u) => { try { return decodeURI(new URL(u, location.href).pathname).replace(/\/+$/, ""); } catch (e) { return ""; } };
    const names = (o) => [o.url, o["@id"]].concat(o.mainEntityOfPage || []).map((v) => (v && typeof v === "object" ? v["@id"] || v.url : v)).filter((v) => typeof v === "string" && v && v[0] !== "#");
    const mine = path(location.href), here = mine ? articles.filter((o) => names(o).some((u) => path(u) === mine)) : [];
    const called = (o) => clean(String(o.headline || o.name || o.url || ""));
    // Two pieces of a site's software may each describe the one article, one of them with its headline cut short.
    const alike = (a, b) => { const cut = /(…|\.{3})$/.test(a.length < b.length ? a : b); [a, b] = [a, b].map((t) => t.replace(/\s*(…|\.{3})$/, "")).sort((x, y) => x.length - y.length); return a === b || b.startsWith(a) && (cut || a.length > 59 || /^\s+[|–—-]\s/.test(b.slice(a.length))); };   // «… | Acme Blog»
    if (here.length) return here.every((o) => alike(called(o), called(here[0]))) ? here[0] : null;
    if (articles.length) return articles.every((o) => called(o) === called(articles[0])) ? articles[0] : null;
    return nodes.find((o) => is(o, /Page$/) && (o.datePublished || o.dateModified || o.author)) || null;
  }
  function dated(about, key, metas) {
    // The first that is a date: «01/12/2026» in one place says nothing, the same day in another may.
    const own = about && typeof about[key] === "string" ? day(about[key]) : "";
    if (own) return own;
    for (const m of metas) for (const by of ["property", "name", "itemprop"]) {
      const found = [...document.querySelectorAll(`meta[${by}="${m}"]`)].map((e) => day(e.getAttribute("content"))).filter(Boolean);
      // itemprop stands in the page's body too, one for every card or comment.
      if (found.length && (by !== "itemprop" || found.length === 1)) return found[0];
    }
    return "";
  }
  // Defuddle's author falls back on whatever the page marks as one, a commenter too. Taken when the page's own data or its
  // rel=author link says that name, when it is one name standing outside the comments, or when a line reads «By …».
  function author(r, about) {
    const by = clean(r.author).split(/\s+[|·•]\s+/)[0];   // «Jane Doe | 5 min read»
    // Not in a comment, a card or a menu; «comment» in the class of the whole page or article says nothing.
    // A comment is often an <article> itself: such a one is told by its own class, or by the list it stands in.
    // («comments-open» and the like say it of the article they stand on.)
    const says = (c) => /(^|[_-])(comments?|repl(y|ies))([_-]|$)/i.test(c) || /^[cC]omment[A-Z]|[a-z]Comment/.test(c);
    const only = (c) => /^(has|no|with|without|allow|show|hide|enable)[_A-Z-]/.test(c) || !/^(comment|repl)/i.test(c) && /[_-](has|no|with|without|allow|show|hide)[_-](comments?|replies)([_-]|$)/i.test(c) || /[_-](open|closed?|count|enabled|disabled|status|on|off)$/i.test(c);
    const comment = (p) => `${p.getAttribute("class") || ""} ${p.id}`.split(/\s+/).some((c) => says(c) && !only(c));
    const inside = (p) => { for (; p && !/^(MAIN|BODY)$/.test(p.tagName); p = p.parentElement) if (comment(p) || /^(ASIDE|NAV|FOOTER)$/.test(p.tagName)) return true; return false; };
    // An article without a heading of the first rank, beside a longer one that has it, is a card of another story («Related»).
    const main = (document.querySelector("article h1") || document.body).closest("article");
    const other = (a) => !!main && !main.contains(a) && !a.contains(main) && a.textContent.length < main.textContent.length;
    const beside = (e) => { for (let p = e; p && !/^(MAIN|BODY)$/.test(p.tagName); p = p.parentElement)
      if (p.tagName === "ARTICLE") return inside(p) || other(p);
      else if (/^(ASIDE|NAV|FOOTER)$/.test(p.tagName) && !p.closest("article") || /comment/i.test(`${p.getAttribute("class")} ${p.id}`) || comment(p) || /^(comment|review)$/.test(p.getAttribute("itemprop") || "")) return true;
      return false; };
    // Defuddle cuts out a line marked as the byline even when it takes no name from it, and then nothing says whose the text is.
    if (!by) {
      const lines = [...document.querySelectorAll(".byline")].filter((e) => !beside(e) && e.getClientRects().length);
      // Only a line that says «By», or a link to the one who wrote it: «Share this article» stands there as well.
      const text = lines.length === 1 ? clean(lines[0].innerText) : "", name = text.replace(/^((written |posted )?by|von|par|por|автор:?)\s+/i, "");
      if (name === text && !(text && lines[0].querySelector('[rel~=author], [href*="/author"], [href*="/people/"], [href*="/profile"]'))) return "";
      return /^\p{Lu}[^\d|·•:/]{2,60}$/u.test(name) ? name : "";
    }
    // Some pages put a profile's address where the name belongs (article:author is often a Facebook link).
    if (!/\p{L}/u.test(by) || by.length > 120 || /:\/\//.test(by)) return "";
    const names = by.split(/\s*,\s*/).filter(Boolean), words = (t) => String(t || "").split(/[^\p{L}\p{N}'’-]+/u);
    const said = new Set([...document.querySelectorAll("meta[content]")].filter((e) => /author|creator|^byl$/i.test(e.getAttribute("name") || e.getAttribute("property") || ""))
      .map((e) => e.getAttribute("content")).concat(JSON.stringify((about && about.author) || ""), [...document.querySelectorAll("[rel~=author]")].map((e) => e.textContent)).flatMap(words));
    if (words(by).every((w) => !w || said.has(w))) return by;
    const all = [...document.querySelectorAll('[itemprop="author"], .author, .byline, [href*="/author/"], .authors a')], marked = all.filter((e) => !beside(e));
    const at = names.map((n) => marked.find((e) => clean(e.textContent).includes(n)));
    // Several names are one text's authors when they stand together.
    const together = at.every(Boolean) && (names.length === 1 || new Set(at.map((e) => e.parentElement)).size === 1 || new Set(at.map((e) => e.parentElement.parentElement)).size === 1);
    // «By John Gruber» in the page's own plain words, a line that begins so: more of them than cards and comments have.
    const byIt = (l) => { const at = clean(l).toLowerCase().indexOf(by.toLowerCase()); return at > 0 && /^((written |posted )?by|von|par|por|автор:?)$/.test(clean(l).toLowerCase().slice(0, at).trim()); };
    const theirs = new Set(all.filter((e) => !marked.includes(e)).map((e) => [e, e.parentElement].find((p) => p && byIt(p.textContent))).filter(Boolean));   // «By <a>Jane</a>»
    const line = document.body.innerText.split("\n").filter(byIt).length > theirs.size;
    return together || line ? by : "";
  }
  function facts(r) {
    const about = subject(r.schemaOrgData);
    const by = author(r, about), first = dated(about, "datePublished", ["article:published_time", "datePublished", "dc.date", "date"]),
      last = dated(about, "dateModified", ["article:modified_time", "og:updated_time", "dateModified"]);
    const parts = [];
    if (by) parts.push(`by ${by}`);
    if (first) parts.push(`published ${first}`);
    if (last && last > first) parts.push(`updated ${last}`);
    const line = parts.join(", ");
    return line.charAt(0).toUpperCase() + line.slice(1);
  }

  // Everything but fenced code goes through fn: spaces and blank lines are part of the code.
  const outsideCode = (md, fn) => {
    const out = []; let text = [], fence = null;
    const flush = () => { if (text.length) out.push(fn(text.join("\n"))); text = []; };
    for (const line of md.split("\n")) {
      const m = line.match(/^\s*(`{3,}(?!.*`)|~{3,})/);
      if (!fence && m) { flush(); fence = m[1]; out.push(line); }
      else if (fence) { out.push(line); if (m && m[1][0] === fence[0] && m[1].length >= fence.length && /^\s*[`~]+\s*$/.test(line)) fence = null; }
      else text.push(line);
    }
    flush();
    return out.join("\n");
  };
  // Characters nobody sees and a model reads: Unicode's tag letters spell whole sentences. The flags of England, Scotland
  // and Wales are written with them and stay.
  const seen = (s) => s.replace(/(\u{1F3F4}[\u{E0061}-\u{E007A}]{4,6}\u{E007F})|[\u{E0000}-\u{E007F}]/gu, (m, flag) => flag || "");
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
      return `## ${asText(m ? m[1] : clean(h && h.innerText))}\n\n${md}`;
    });
    const q = clean(new URLSearchParams(location.search).get("q")) || "Google AI Mode";
    return { title: q, md: header(`Google AI Mode: ${q}`) + tidy(turns.join("\n\n")) };
  }

  async function youtube() {
    // YouTube keeps the watch page behind a Short, hidden, with the video before in it: a Short takes what Defuddle reads.
    const watch = !/^\/shorts\//.test(location.pathname);
    const $ = (css) => (watch && document.querySelector(css)) || null;
    const title = clean(($("ytd-watch-metadata h1") || {}).innerText) || document.title.replace(/^\(\d+\) | - YouTube$/g, "");
    const top = header(title);   // now, with the address: the person may go on to another video during the wait below
    let channel = clean(($("ytd-watch-metadata ytd-channel-name a") || {}).innerText);
    const subs = clean(($("#owner-sub-count") || {}).innerText);
    const info = clean(($("ytd-watch-info-text #info") || $("#info-container") || {}).innerText);
    const likeBtn = $("like-button-view-model button, #segmented-like-button button");
    const likes = likeBtn ? clean(likeBtn.getAttribute("aria-label")) : "";
    const comments = watch ? loadedComments() : [];
    // Defuddle finds the video in a /watch or a /shorts/ address only.
    const live = location.pathname.match(/^\/live\/([\w-]+)/);
    const url = live ? `https://www.youtube.com/watch?v=${live[1]}` : location.href;
    let body = "";
    try {   // offline or refused: what the page itself shows is still saved, and the line below says what is missing
      // Pick the video's own caption language from its title (otherwise Defuddle prefers English when a video has
      // multiple manual tracks, e.g. en/de/pl/uk on a Ukrainian video) and strip styled <font> tags / zero-width spaces.
      const lang = /[іїєґ]/i.test(title) ? "uk" : /[а-яё]/i.test(title) ? "ru" : undefined;
      const r = await new Cls(document.cloneNode(true), { url, markdown: true, ...(lang ? { language: lang } : {}) }).parseAsync();
      body = (r.content || "").replace(/\\?<\/?font\b[^>]*>/gi, "").replace(/\u200b+/g, "").replace(/[ \t]{2,}/g, " ");
      channel = channel || clean(r.author);   // Shorts lay the page out differently
    } catch (e) {}
    const meta = [channel && `Channel: ${channel}${subs ? ` (${subs})` : ""}`, info, likes].filter(Boolean).map(asText).join("  \n");
    if (!body && !meta && !comments.length) return { error: "The page has no text." };
    // A model handed a file without it answers about a video it never read.
    const missing = /^#+ Transcript\b/m.test(body) ? "" : "\n\nTranscript: not captured";
    const cm = comments.length ? `\n\n## Comments (${comments.length} loaded on the page)\n\n${comments.join("\n")}` : "";
    return { title, md: top + (meta ? meta + "\n\n" : "") + tidy(body.replace(/^!\[\]\([^)]*\)\s*/, "")) + missing + cm };
  }

  // Anybody writes a comment: a picture or a tag in one is its text, not something a Markdown viewer loads.
  function loadedComments() {
    const plain = (s) => seen(clean(s)).replace(/[<\\]|!(?=\[)/g, "\\$&");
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
    let md = r.content || "", about = facts(r);
    const words = (s) => (s.match(/[\p{L}\p{N}]+/gu) || []).length;
    // A listing, feed or app page has no one main text: then the whole body.
    if (words(md) < 300 && words(document.body.innerText) > 4 * Math.max(1, words(md))) {
      const c = visibleClone(document.body, document.body, false);
      c.querySelectorAll("script, style, noscript, svg, template, iframe").forEach((x) => x.remove());
      md = toMd(c.innerHTML);
      // A list of many texts has no one author or date; a short article under a long menu says that it is one.
      const kind = document.querySelector('meta[property="og:type"]'), one = subject(r.schemaOrgData);
      if (!(kind && kind.content === "article") && !(one && !/Page$/.test([].concat(one["@type"])[0]))) about = "";
    }
    const title = titleOf(r) || location.hostname;
    md = tidy(md);
    return md ? { title, md: header(title, about) + md } : { error: "The page has no text." };
  }

  window.__saveAsMarkdownPage = async () => {
    if (/^www\.google\./.test(location.hostname) && /[?&]udm=50/.test(location.search)) {
      const g = googleAI(); if (g) return g;
    }
    if (/(^|\.)youtube\.com$/.test(location.hostname) && /^\/(watch$|shorts\/|live\/)/.test(location.pathname)) return youtube();
    return generic();
  };
})();
