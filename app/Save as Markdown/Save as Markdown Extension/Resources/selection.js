// The page's title and address for a saved selection (Opus 5.6, 2026-12-26). With text selected the menu's «Save as
// Markdown» is the Services item, whose helper gets the text alone (WebKit's web archive names only the address the page was
// first loaded from, wrong once a page has moved on by itself, and no title). So a right click on a selection tells the
// background, which hands the tab's title and address over; the selection's first and last letters tie the two together
// (Shared/PageSource.swift). Heard before the page's own listeners, and after WebKit has selected the word under the pointer.
let kept = 0, id = "";   // the id: another page's record, written since, is not this one's to forget
// Two minutes on, or with the page, it is forgotten. Timed here: Safari unloads an idle background with its timers.
const forget = () => { if (kept) { clearTimeout(kept); kept = 0; browser.runtime.sendMessage({ forget: id }).catch(() => {}); } };
addEventListener("pagehide", forget);
addEventListener("contextmenu", () => {
  const text = String(getSelection());
  if (!text.trim()) return;
  // Only letters, small ones: spaces, line breaks and list numbers differ between a page's text and what WebKit hands over.
  const letters = (s) => s.normalize("NFC").toLowerCase().replace(/[^\p{L}]/gu, "");
  const n = 40, enough = 4000;   // a table of figures has few letters: far enough to find forty
  id = String(Math.random());
  browser.runtime.sendMessage({ selection: { id, head: [...letters(text.slice(0, enough))].slice(0, n).join(""), tail: [...letters(text.slice(-enough))].slice(-n).join("") } }).catch(() => {});
  clearTimeout(kept);
  kept = setTimeout(forget, 120000);
}, true);
