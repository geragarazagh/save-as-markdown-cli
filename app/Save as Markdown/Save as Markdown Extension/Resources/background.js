// Save as Markdown (Opus 5.5, 2026-11-29): the toolbar button and the context menu take the page as it
// is at that moment (Defuddle main text with links and tables, or the Google AI Mode chat, or a YouTube video's
// data), and the app's native handler delivers it as the app's window set: «YYYY-MM-DD HH-MM-SS Title.md» in the chosen folder
// and/or the Markdown or the file's path on the clipboard.
// A save shows nothing (his word 2026-11-29: «не надо этих уведомлений»): the file (or the clipboard) is the answer.
// Only a failure marks the button with «!» and says why in the page, since a silent failure would look like a save.
// One item, «Save as Markdown», the same name as the Services item everywhere else; never two in one menu (his word
// 2026-11-29: «если будет две кнопки… лучше пускай вообще нигде не будет»). The Services item shows in Safari's menu
// whenever text is selected (seen in his recording 07:31) and nothing can hide it there, so this item takes only the
// menus without a selection («page» does not apply when text is selected): with a selection the service saves it
// (WebKit hands it over as HTML, links kept), without one this item saves the whole page the smart way. Only «page»:
// on a link Safari offers Services (the link's text), and on an image or a video it does whenever any text is selected
// on the page (a right click on a link selects the link's text), so «link», «image» and «video» each put two in one
// menu (seen on a default macOS 27.2 Safari, 2026-11-29). On an image or a video with nothing selected the menu then
// has none: zero beats two (his word above).
// Built once per run: onInstalled and onStartup both fired and their removeAll/create pairs interleaved.
let menusBuilt = null;
const menus = () => menusBuilt || (menusBuilt = browser.contextMenus.removeAll().then(() =>
  browser.contextMenus.create({ id: "save", title: "Save as Markdown", contexts: ["page"] })));
browser.runtime.onInstalled.addListener(menus);
browser.runtime.onStartup && browser.runtime.onStartup.addListener(menus);
menus();

async function badge(tabId, text, color) {
  try {
    await browser.action.setBadgeBackgroundColor({ color, tabId });
    await browser.action.setBadgeText({ text, tabId });
    setTimeout(() => browser.action.setBadgeText({ text: "", tabId }), 2500);
  } catch (e) {}
}

// The person right-clicked and looks at the page: the «!» may be on a button they do not have, and it cannot say why. So a
// failed save says so in the page, as the Services helper's does in a window.
const say = (tab, text) => browser.scripting.executeScript({ target: { tabId: tab.id }, func: (t) => { setTimeout(() => alert(t), 0); }, args: [text] }).catch(() => {});

const saving = new Set();   // tabs with a save under way: a second click on a slow one (a transcript) made a second file

// `selection`: the selected text when there is some, with the page's title and address over it, else the page.
async function snap(tab, selection) {
  if (saving.has(tab.id)) return;
  saving.add(tab.id);
  try {
    await browser.scripting.executeScript({ target: { tabId: tab.id }, files: ["defuddle.js"] });
    const [r] = await browser.scripting.executeScript({ target: { tabId: tab.id }, files: ["extract.js"] });
    const fn = selection ? "__saveAsMarkdownSelection" : "__saveAsMarkdownPage";
    const [res] = await browser.scripting.executeScript({ target: { tabId: tab.id }, func: (f) => window[f](), args: [fn] });
    const doc = await res.result;
    if (!doc || !doc.md) throw new Error((doc && doc.error) || "The page could not be read.");
    const reply = await browser.runtime.sendNativeMessage("com.geragaraza.SaveAsMarkdown", { title: doc.title, md: doc.md });
    if (!reply || !reply.ok) throw new Error((reply && reply.error) || "Save as Markdown did not answer.");
  } catch (e) {
    console.error("Save as Markdown:", e);
    badge(tab.id, "!", "#c62828");
    say(tab, `The page was not saved.\n\n${e.message}`);
  } finally {
    saving.delete(tab.id);
  }
}

// The toolbar glyph in Safari's own grey for each theme (measured 2026-11-29 on his dark toolbar: #DEDEDE glyphs on
// #272727; light set darker). Safari tints a glyph it reads as grayscale in the accent colour while the extension has
// access to the page (Lapcat, «The Safari extension blues»), so the blue channel sits 5 above the others: not seen by
// the eye, enough for Safari to draw the picture as it is. Why not a template: he wants it like Safari's glyphs, never blue.
function themeIcon() {
  const dark = !globalThis.matchMedia || matchMedia("(prefers-color-scheme: dark)").matches;
  const t = dark ? "dark" : "light";
  const path = {};
  for (const s of [16, 19, 32, 38]) path[s] = `images/toolbar-${t}-${s}.png`;
  browser.action.setIcon({ path }).catch(() => {});
}
themeIcon();
if (globalThis.matchMedia) matchMedia("(prefers-color-scheme: dark)").addEventListener("change", themeIcon);

browser.action.onClicked.addListener((tab) => snap(tab, true));   // one button, as one item: the selection when there is one
browser.contextMenus.onClicked.addListener((info, tab) => snap(tab, false));
