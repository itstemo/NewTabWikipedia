/* Curiosaria
 *
 * The page's one job: paint a legible encyclopedia entry the instant the tab
 * opens. Everything here is arranged around that.
 *
 * Storage is localStorage, not chrome.storage.local, because localStorage is
 * synchronous: the queue is read and the entry painted in the first script
 * turn, before the first frame. chrome.storage is promise-based and would
 * cost a frame of empty page on every single tab.
 *
 * All filtering happens at write time, when entries enter the queue, so the
 * render path never blocks, retries, or discards. Pure logic lives in
 * reader.js (tested under node); this file is the wiring.
 */

const QUEUE_KEY = "wnt.queue";
const LAST_KEY = "wnt.last";
const SETTINGS_KEY = "wnt.settings";
const STATS_KEY = "wnt.stats";
const SAVED_KEY = "wnt.saved";
const RECENT_KEY = "wnt.recent";
const RECENT_PAUSED_KEY = "wnt.recent.paused";
const CONSUMED_KEY = "wnt.consumed"; // ids only; keeps refills from re-queueing what was read
const MEMBERS_KEY = "wnt.members"; // section member ids, per edition and category, with fetch time

const DEFAULT_SETTINGS = { topics: [], customCategories: [], theme: "system", language: "en", entryLength: "standard" };
const DEFAULT_STATS = { articles: 0, links: 0 };
const TOPICS = window.WikipediaTopics.TOPICS;
const R = window.WikipediaReader;
const { t } = window.WikipediaI18n;

const THEMES = ["system", "light", "dark"];
const ENTRY_LENGTHS = { brief: 340, standard: 640, long: 1100 };
const LANGUAGES = ["en", "es", "de", "fr", "it", "pt", "nl", "pl", "sv", "ja"];

const QUEUE_TARGET = 8;   // a few days of casual use, offline
const QUEUE_MIN = 4;      // top up when we drop below this
const FETCH_COUNT = 12;   // over-fetch: filters reject a good share
const LOOKUP_COUNT = 20;  // TextExtracts returns at most 20 intro extracts per request
const MAX_EXTRACT = 640;  // trimmed at a sentence boundary
const PRELOAD_AHEAD = 2;  // plates warmed ahead of the reader
const SAVED_LIMIT = 200;
const RECENT_LIMIT = 30;
const CONSUMED_LIMIT = 100;
const BACK_LIMIT = 50;
const EXPLORE_COUNT = 3;

const el = (id) => document.getElementById(id);

let current = null; // the entry on screen, for the viewer and reader tools
let currentStale = false;

/* ----------------------------------------------------------- storage -- */

function readJSON(key, fallback) {
  try {
    const raw = localStorage.getItem(key);
    return raw ? JSON.parse(raw) : fallback;
  } catch {
    return fallback;
  }
}

function writeJSON(key, value) {
  try {
    localStorage.setItem(key, JSON.stringify(value));
    return true;
  } catch {
    return false;
  }
}

function readList(key) {
  const list = readJSON(key, []);
  return Array.isArray(list) ? list : [];
}

const readQueue = () => readList(QUEUE_KEY);
const writeQueue = (queue) => writeJSON(QUEUE_KEY, queue);
const readLast = () => readJSON(LAST_KEY, null);
const readConsumed = () => readList(CONSUMED_KEY);
const historyPaused = () => readJSON(RECENT_PAUSED_KEY, false) === true;

function recordConsumed(entry) {
  if (historyPaused()) return;
  writeJSON(CONSUMED_KEY, [...readConsumed(), R.idOf(entry)].slice(-CONSUMED_LIMIT));
}

function normalizeSettings(saved) {
  const rawTopics = Array.isArray(saved?.topics)
    ? saved.topics
    : (saved?.topic && saved.topic !== "all" ? [saved.topic] : []);
  const topics = [...new Set(rawTopics.filter((id) => id !== "all" && TOPICS[id]?.category))];
  const customCategories = Array.isArray(saved?.customCategories)
    ? saved.customCategories
      .map((item) => typeof item === "string" ? { title: item, label: item.replace(/^Category:/, "") } : item)
      .filter((item) => item?.title?.startsWith("Category:"))
      .map((item) => ({ title: item.title, label: item.label || item.title.replace(/^Category:/, "") }))
      .filter((item, index, items) => items.findIndex((candidate) => candidate.title === item.title) === index)
      .slice(0, 8)
    : [];
  const theme = THEMES.includes(saved?.theme) ? saved.theme : DEFAULT_SETTINGS.theme;
  const language = LANGUAGES.includes(saved?.language) ? saved.language : DEFAULT_SETTINGS.language;
  const entryLength = ENTRY_LENGTHS[saved?.entryLength] ? saved.entryLength : DEFAULT_SETTINGS.entryLength;
  return { topics, customCategories, theme, language, entryLength };
}

const readSettings = () => normalizeSettings(readJSON(SETTINGS_KEY, DEFAULT_SETTINGS));
const writeSettings = (settings) => writeJSON(SETTINGS_KEY, settings);

function readStats() {
  const saved = readJSON(STATS_KEY, {}) || {};
  return {
    articles: Number.isFinite(saved.articles) ? saved.articles : DEFAULT_STATS.articles,
    links: Number.isFinite(saved.links) ? saved.links : DEFAULT_STATS.links,
  };
}

function updateStatsUI() {
  const stats = readStats();
  el("article-count").textContent = String(stats.articles);
  el("link-count").textContent = String(stats.links);
  el("article-label").textContent = t(stats.articles === 1 ? "statArticlesOne" : "statArticlesOther");
  el("link-label").textContent = t(stats.links === 1 ? "statLinksOne" : "statLinksOther");
}

function incrementStat(name) {
  const stats = readStats();
  stats[name] += 1;
  writeJSON(STATS_KEY, stats);
  updateStatsUI();
}

/* Screen-reader announcements for state that changes without moving focus. */
function announce(text) {
  const region = el("announce");
  region.textContent = "";
  requestAnimationFrame(() => { region.textContent = text; });
}

/* ----------------------------------------------------------- settings -- */

let draftSettings = null;
let categorySearchTimer = null;
let categorySearchSeq = 0;

function hasSelection(settings) {
  return settings.topics.length > 0 || settings.customCategories.length > 0;
}

function renderCustomCategories() {
  const categories = draftSettings?.customCategories || [];
  document.querySelectorAll(".selected-category").forEach((button, index) => {
    const category = categories[index];
    button.hidden = !category;
    if (category) {
      button.textContent = category.label;
      button.dataset.category = category.title;
      button.setAttribute("aria-label", t("removeCategory", category.label));
    }
  });
}

function applyTheme(theme) {
  document.documentElement.dataset.theme = theme;
}

/* Sections are English Wikipedia categories; off English they would be
 * ignored, so they are shown disabled rather than silently doing nothing. */
function syncLanguageControls(language) {
  const english = language === "en";
  el("sections-lang-hint").hidden = english;
  document.querySelectorAll('input[name="topic"]').forEach((input) => {
    if (input.value !== "all") input.disabled = !english;
  });
  document.querySelectorAll("#more-toggle, #category-search, .category-result, .selected-category")
    .forEach((control) => { control.disabled = !english; });
  if (!english) setMoreOpen(false);
}

function setMoreOpen(open) {
  el("more-categories-body").hidden = !open;
  el("more-toggle").setAttribute("aria-expanded", String(open));
  el("more-toggle").querySelector("span").textContent = open ? "−" : "+";
}

function refreshTopicInputs() {
  document.querySelectorAll('input[name="topic"]').forEach((input) => {
    input.checked = input.value === "all"
      ? !hasSelection(draftSettings)
      : draftSettings.topics.includes(input.value);
  });
  renderCustomCategories();
}

function renderSettings() {
  draftSettings = readSettings();
  refreshTopicInputs();
  document.querySelectorAll('input[name="theme"]').forEach((input) => {
    input.checked = input.value === draftSettings.theme;
  });
  document.querySelectorAll('input[name="length"]').forEach((input) => {
    input.checked = input.value === draftSettings.entryLength;
  });
  el("language-select").value = draftSettings.language;
  syncLanguageControls(draftSettings.language);
  updateStatsUI();
}

function setSettingsOpen(open) {
  const panel = el("settings-panel");
  const toggle = el("settings-toggle");
  panel.hidden = !open;
  toggle.setAttribute("aria-expanded", String(open));
  if (open) renderSettings();
  else applyTheme(readSettings().theme); // closing without Apply restores
}

/* ------------------------------------------------------------ images -- */

/* Commons thumbnail URLs carry their width in the path
 * (.../thumb/4/42/Name.jpg/500px-Name.jpg), so a different size is one string
 * edit away — no second API call to get a bigger copy of the same file.
 *
 * But only these widths exist. Wikimedia rejects hotlinked thumbnails at any
 * other size with a 400, so an invented width like 336px is not a smaller
 * image, it is a broken one (T414805). Requests are rounded *up* to a step,
 * then downsized by the browser.
 *
 * https://www.mediawiki.org/wiki/Common_thumbnail_sizes
 */
const STEPS = [20, 40, 60, 120, 250, 330, 500, 960, 1280, 1920, 3840];

/* Smallest step that covers `need`, never exceeding `cap` (the original's
 * own width — asking for an upscale is what makes a plate look pixelated).
 * A vector original has no meaningful width, so it is never capped. */
function step(need, cap) {
  const pool = cap ? STEPS.filter((s) => s <= cap) : STEPS;
  if (!pool.length) return STEPS[0];
  return pool.find((s) => s >= need) ?? pool[pool.length - 1];
}

function atWidth(url, width) {
  return url.replace(/\/\d+px-/, `/${width}px-`);
}

function urlWidth(url) {
  const m = url.match(/\/(\d+)px-/);
  return m ? Number(m[1]) : 0;
}

function plateWidth() {
  const token = getComputedStyle(document.documentElement).getPropertyValue("--plate-w");
  return parseInt(token, 10) || 168;
}

function cap(entry) {
  return entry.vector ? 0 : entry.width || 0;
}

function plateSrc(entry) {
  if (!urlWidth(entry.thumbnail)) return entry.thumbnail; // not a thumb URL
  const need = plateWidth() * (window.devicePixelRatio || 1);
  return atWidth(entry.thumbnail, step(need, cap(entry)));
}

/* Deliberately not `original`: that can be a 40-megapixel scan. A viewport-
 * sized copy is indistinguishable on screen and arrives in a fraction of the
 * time. Only fetched when the plate is actually clicked. */
function fullSrc(entry) {
  if (!urlWidth(entry.thumbnail)) return entry.thumbnail; // already an original
  const viewport = Math.min(window.innerWidth, window.innerHeight * 1.2);
  const need = Math.min(viewport * (window.devicePixelRatio || 1), 1920);
  return atWidth(entry.thumbnail, step(need, cap(entry)));
}

/* Fills the browser's HTTP cache so the plate is already decoded by the time
 * an entry reaches the front of the queue. Only the next few: the tail of
 * the queue may wait days, and its images would be evicted unseen. */
const preloaded = new Set();

function preloadAhead() {
  for (const entry of R.preloadTargets(readQueue(), preloaded, PRELOAD_AHEAD)) {
    if (!commonsFilePage(entry.thumbnail)) continue;
    preloaded.add(R.idOf(entry));
    new Image().src = plateSrc(entry);
  }
}

/* ------------------------------------------------------------ render -- */

function trimExtract(text) {
  const limit = ENTRY_LENGTHS[readSettings().entryLength] || MAX_EXTRACT;
  const clean = text.replace(/\s+/g, " ").trim();
  if (clean.length <= limit) return clean;
  const cut = clean.slice(0, limit);
  const stop = Math.max(cut.lastIndexOf(". "), cut.lastIndexOf("? "), cut.lastIndexOf("! "));
  return stop > limit * 0.5 ? cut.slice(0, stop + 1) : cut.trimEnd() + "…";
}

function setNotice(text) {
  el("notice").hidden = !text;
  el("notice-text").textContent = text || "";
}

function render(entry, { stale = false } = {}) {
  document.title = entry.title;

  el("gloss").textContent = entry.description || "";
  el("headword").textContent = entry.title;
  el("headword").href = entry.url;
  el("read").href = entry.url;
  el("extract").textContent = trimExtract(entry.extract);
  setNotice(stale ? t("staleNotice") : "");

  const img = el("plate-img");
  const button = el("plate-btn");
  current = entry;
  currentStale = stale;
  const credit = commonsFilePage(entry.thumbnail);
  if (credit) {
    el("plate-credit").href = credit;
    img.classList.remove("fade-in");
    img.src = plateSrc(entry);
    img.alt = entry.description || entry.title;
    button.hidden = false;

    // Fade only on a cache miss. A preloaded plate completes synchronously
    // and should simply be there; anything that arrives later gets the 160ms.
    if (!img.complete) {
      img.addEventListener("load", () => img.classList.add("fade-in"), { once: true });
    }
    img.addEventListener("error", () => { button.hidden = true; }, { once: true });
  } else {
    // The column holds its width and stays empty. Never reflow the text.
    button.hidden = true;
    img.removeAttribute("src");
  }

  el("status").hidden = true;
  el("entry").hidden = false;
  resetExplore();
  updateReaderUI();

  writeJSON(LAST_KEY, entry);
}

/* ---------------------------------------------------------- history -- */

/* Per-tab trail for Previous, seeded at boot with the entry the last tab
 * showed, so Previous works from the very first paint. */
const backStack = [];

const canGoBack = () => backStack.some((entry) => R.idOf(entry) !== R.idOf(current));

/* Every route onto the page goes through here. `fresh` entries come off the
 * queue and count as encountered; revisits (Previous, the library) do not. */
function show(entry, { stale = false, fresh = false, back = false } = {}) {
  if (!historyPaused() && !back && current && R.idOf(current) !== R.idOf(entry)) {
    backStack.push(current);
    if (backStack.length > BACK_LIMIT) backStack.shift();
  }
  render(entry, { stale });
  if (fresh) incrementStat("articles");
  if (!stale && !historyPaused()) writeJSON(RECENT_KEY, R.remember(readList(RECENT_KEY), entry, RECENT_LIMIT));
}

function showPrevious() {
  while (backStack.length && R.idOf(backStack.at(-1)) === R.idOf(current)) backStack.pop();
  const entry = backStack.pop();
  if (entry) show(entry, { back: true });
}

function updateReaderUI() {
  const saved = Boolean(current) && R.contains(readList(SAVED_KEY), current);
  el("save").setAttribute("aria-pressed", String(saved));
  el("previous").setAttribute("aria-disabled", String(!canGoBack()));
}

function toggleSave() {
  if (!current) return;
  const list = readList(SAVED_KEY);
  const wasSaved = R.contains(list, current);
  if (!wasSaved && list.length >= SAVED_LIMIT) {
    setNotice(t("savedFull"));
    return;
  }
  if (!writeJSON(SAVED_KEY, R.toggle(list, current, SAVED_LIMIT))) {
    setNotice(t("storageUnavailable"));
    return;
  }
  setNotice("");
  updateReaderUI();
  announce(wasSaved ? t("announceRemoved", current.title) : t("announceSaved", current.title));
}

/* ---------------------------------------------------------- library -- */

let shelfMode = "saved";

function shelfItem(entry, removable, index) {
  const node = el("shelf-item").content.firstElementChild.cloneNode(true);
  node.querySelector(".shelf-title").textContent = entry.title;
  node.querySelector(".shelf-gloss").textContent = entry.description || "";
  node.querySelector(".shelf-open").addEventListener("click", () => {
    el("shelf").close();
    show(entry);
  });
  const remove = node.querySelector(".shelf-remove");
  remove.hidden = !removable;
  remove.setAttribute("aria-label", t("removeFromSaved", entry.title));
  remove.addEventListener("click", () => {
    writeJSON(SAVED_KEY, R.forget(readList(SAVED_KEY), entry));
    renderShelf();
    updateReaderUI();
    announce(t("announceRemoved", entry.title));
    // Keep focus in the list rather than dropping it to the document.
    const opens = el("shelf-list").querySelectorAll(".shelf-open");
    (opens[index] || opens[index - 1] || el("shelf-close")).focus();
  });
  return node;
}

function renderShelf() {
  const saved = shelfMode === "saved";
  const paused = historyPaused();
  const items = readList(saved ? SAVED_KEY : RECENT_KEY);

  el("shelf-title").textContent = t(saved ? "saved" : "recent");
  el("recent-controls").hidden = saved;
  el("recent-pause").textContent = t(paused ? "resumeHistory" : "pauseHistory");
  el("recent-clear").disabled = !items.length;

  let note = "";
  if (saved && !items.length) note = t("noteNothingSaved");
  else if (!saved && paused) note = t("notePaused");
  else if (!saved && !items.length) note = t("noteNoRecent");
  el("shelf-note").hidden = !note;
  el("shelf-note").textContent = note;

  el("shelf-list").replaceChildren(...items.map((entry, index) => shelfItem(entry, saved, index)));
}

function openShelf(mode) {
  shelfMode = mode;
  renderShelf();
  el("shelf").showModal();
}

function wireLibrary() {
  const shelf = el("shelf");
  el("saved-toggle").addEventListener("click", () => openShelf("saved"));
  el("recent-toggle").addEventListener("click", () => openShelf("recent"));
  el("shelf-close").addEventListener("click", () => shelf.close());
  // The dialog box itself is unpadded, so a click landing on it is a backdrop click.
  shelf.addEventListener("click", (event) => { if (event.target === shelf) shelf.close(); });

  el("recent-pause").addEventListener("click", () => {
    const paused = !historyPaused();
    writeJSON(RECENT_PAUSED_KEY, paused);
    renderShelf();
    announce(t(paused ? "historyPausedAnn" : "historyResumedAnn"));
  });

  el("recent-clear").addEventListener("click", () => {
    writeJSON(RECENT_KEY, []);
    localStorage.removeItem(CONSUMED_KEY);
    backStack.length = 0; // Previous would otherwise still walk the cleared trail
    updateReaderUI();
    renderShelf();
    el("shelf-close").focus();
    announce(t("historyClearedAnn"));
  });

  el("previous").addEventListener("click", () => {
    if (canGoBack()) showPrevious();
  });
  el("save").addEventListener("click", toggleSave);

  // Another tab saved or unsaved the entry this tab is showing.
  window.addEventListener("storage", (event) => {
    if (event.key === RECENT_KEY && event.newValue === "[]") {
      backStack.length = 0;
      updateReaderUI();
      if (shelf.open) renderShelf();
    }
    if (event.key === SAVED_KEY || event.key === null) updateReaderUI();
  });
}

/* ---------------------------------------------------------- explore -- */

const sectionCache = new Map();

function fillExplore(entry, sections) {
  document.querySelectorAll(".explore-list li").forEach((item, index) => {
    const section = sections[index];
    const link = item.querySelector("a");
    item.hidden = !section;
    // Plain text through textContent only; the heading markup never reaches the DOM.
    link.textContent = section ? section.label : "";
    link.href = section ? R.sectionLink(entry.url, section.anchor) : "#";
  });
}

function resetExplore() {
  el("explore").hidden = true;
  el("explore-toggle").setAttribute("aria-expanded", "false");
  el("explore-status").textContent = "";
  fillExplore(null, []);
}

/* On demand only: nothing about Explore touches the network until asked. */
async function toggleExplore() {
  const panel = el("explore");
  const status = el("explore-status");
  if (!panel.hidden || !current) {
    resetExplore();
    return;
  }
  panel.hidden = false;
  el("explore-toggle").setAttribute("aria-expanded", "true");

  const entry = current;
  const id = R.idOf(entry);
  let sections = sectionCache.get(id);
  if (!sections) {
    status.textContent = t("findingSections");
    try {
      const language = R.languageOf(entry.url);
      if (!language) throw new Error("not a Wikipedia article");
      const data = await fetchJSON(window.WikipediaTopics.sectionsURL(entry.pageid, language));
      sections = R.pickSections(data?.parse?.sections, EXPLORE_COUNT);
      sectionCache.set(id, sections);
    } catch {
      sections = null;
    }
    if (current !== entry || panel.hidden) return; // the reader moved on
  }

  if (!sections) status.textContent = t("sectionsFailed");
  else status.textContent = sections.length ? "" : t("noSections");
  fillExplore(entry, sections || []);
  if (sections?.length) announce(sections.length === 1 ? t("sectionsCountOne") : t("sectionsCountOther", sections.length));
  else announce(status.textContent);
}

/* ------------------------------------------------------------- fetch -- */

async function fetchJSON(url) {
  const res = await fetch(url, { cache: "no-store", signal: AbortSignal.timeout(12000) });
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  return res.json();
}

/* Sections draw fairly: each topic's member ids are cached for a few hours
 * (following continuation for large categories), then ids are sampled one
 * topic at a time so a huge category cannot crowd out a small one. A topic
 * whose request fails sits out (or serves its last list) instead of failing
 * the batch; only when every topic fails does the refill fail. */
async function fetchCategoryEntries(categories, language) {
  const stored = readJSON(MEMBERS_KEY, {});
  const cache = stored && typeof stored === "object" && !Array.isArray(stored) ? stored : {};
  const now = Date.now();
  const lists = await Promise.all(categories.map((category) => R.topicMembers({
    cache,
    key: `${language}|${category}`,
    now,
    fetchPage: (cont) => fetchJSON(window.WikipediaTopics.categoryMembersURL(category, 500, language, cont)),
  }).catch(() => null)));
  writeJSON(MEMBERS_KEY, R.pruneMembers(cache, now));
  if (lists.every((list) => list === null)) throw new Error("No section could be loaded");

  const pageIds = R.sampleAcrossTopics(lists, LOOKUP_COUNT);
  if (!pageIds.length) return [];
  const data = await fetchJSON(window.WikipediaTopics.pageLookupURL(pageIds, language));
  return R.orderBy(data?.query?.pages, pageIds).filter(R.keepPage).map(R.toEntry);
}

/* Settings are passed in, not re-read, so callers can tell whether the
 * results still match the settings in force when they arrive. */
async function fetchEntries(settings) {
  // Curated and custom sections are English Wikipedia categories — other
  // languages fall back to pure random until the sections map across.
  const categories = settings.language === "en" ? [
    ...settings.topics.map((id) => TOPICS[id]?.category).filter(Boolean),
    ...settings.customCategories.map((category) => category.title),
  ] : [];
  if (categories.length) return fetchCategoryEntries(categories, settings.language);

  const data = await fetchJSON(window.WikipediaTopics.randomURL(FETCH_COUNT, settings.language));
  return (data?.query?.pages || []).filter(R.keepPage).map(R.toEntry);
}

const currentKey = () => R.contentKey(readSettings());

/* Background refill. One tab at a time holds the lock; the others skip, and
 * find the queue full on their next turn. Failures stay silent here — the
 * queue is the fallback. */
function topUp() {
  return R.withLock(navigator.locks, "wnt.refill", async () => {
    try {
      await R.refill({
        settings: readSettings(),
        readQueue,
        writeQueue,
        fetchEntries,
        currentKey,
        consumed: readConsumed,
        min: QUEUE_MIN,
        target: QUEUE_TARGET,
      });
    } catch { /* offline or rate-limited: try again on the next tab */ }
    preloadAhead();
  });
}

/* -------------------------------------------------------------- boot -- */

/* Takes the next entry and paints it. Returns false if the queue is dry. */
function advance() {
  const queue = readQueue();
  const entry = queue.shift();
  if (!entry) return false;
  writeQueue(queue);
  recordConsumed(entry);
  show(entry, { fresh: true });
  return true;
}

const STATUS = {
  loading: { key: "statusLoading", retry: false },
  offline: { key: "statusOffline", retry: true },
  failed: { key: "statusFailed", retry: true },
};

/* Only used when there is nothing at all to paint. */
function setStatus(kind) {
  const { key, retry } = STATUS[kind];
  const text = t(key);
  el("status").hidden = false;
  el("status-text").textContent = text;
  el("status-retry").hidden = !retry;
  announce(text);
}

let coldRun = 0;

/* First install, an empty queue, or new settings. The one place the network
 * is on the critical path, so it is the one place failure is made visible. */
async function coldStart() {
  const run = ++coldRun;
  const settings = readSettings();
  const key = R.contentKey(settings);
  const slow = setTimeout(() => { if (!current && run === coldRun) setStatus("loading"); }, 400);

  let fresh = [];
  try {
    fresh = await fetchEntries(settings);
  } catch { /* handled below */ } finally {
    clearTimeout(slow);
  }

  if (run !== coldRun) return false;          // a newer cold start owns the page
  if (currentKey() !== key) return coldStart(); // settings changed in another tab

  const consumed = readConsumed();
  const unseen = R.mergeQueue([], fresh, { exclude: consumed });
  const [first, ...rest] = unseen.length ? unseen : fresh;
  if (first) {
    writeQueue(R.mergeQueue(readQueue(), rest, { exclude: [...consumed, R.idOf(first)], target: QUEUE_TARGET }));
    recordConsumed(first);
    show(first, { fresh: true });
    preloadAhead();
    return true;
  }

  const offline = navigator.onLine === false;
  if (current) {
    // Keep the page as it is and say why it didn't change.
    setNotice(t(offline ? "noticeOffline" : "noticeNewFailed"));
    announce(el("notice-text").textContent);
    return false;
  }
  const last = readLast();
  if (last && R.languageOf(last.url) === settings.language) show(last, { stale: true });
  else setStatus(offline ? "offline" : "failed");
  return false;
}

/* The full-size view is loaded on click and never before: no point spending
 * bandwidth on a large copy of an image most tabs are never asked about. */
function wireViewer() {
  const viewer = el("viewer");
  const viewerImg = el("viewer-img");

  el("plate-btn").addEventListener("click", () => {
    if (!current?.thumbnail) return;
    viewerImg.src = fullSrc(current);
    viewerImg.alt = current.description || current.title;
    viewer.showModal(); // <dialog> gives Escape and focus containment free
  });

  // Clicking the image or the backdrop closes it; the dialog fills its own
  // box, so any click landing on the element itself is a backdrop click.
  viewer.addEventListener("click", () => viewer.close());
  viewer.addEventListener("close", () => viewerImg.removeAttribute("src"));
}

async function searchCategories(query) {
  const status = el("category-search-status");
  const trimmed = query.trim();
  const seq = ++categorySearchSeq; // a slow earlier search must not overwrite a later one
  if (trimmed.length < 2) {
    status.textContent = trimmed ? t("typeTwoLetters") : "";
    document.querySelectorAll(".category-result").forEach((button) => { button.hidden = true; });
    return;
  }

  status.textContent = t("searching");
  try {
    // Always search English: custom categories are English titles and only
    // apply when language is "en" — a localized namespace (e.g. "Kategorie:")
    // would be filtered out below and the search would always come up empty.
    const data = await fetchJSON(window.WikipediaTopics.categorySearchURL(trimmed, 10, "en"));
    if (seq !== categorySearchSeq) return;
    const results = (data?.query?.search || [])
      .filter((item) => item.title?.startsWith("Category:"))
      .map((item) => ({ title: item.title, label: item.title.replace(/^Category:/, "") }));
    document.querySelectorAll(".category-result").forEach((button, index) => {
      const result = results[index];
      button.hidden = !result;
      if (result) {
        button.textContent = result.label;
        button.dataset.category = result.title;
        button.dataset.label = result.label;
      }
    });
    status.textContent = results.length ? t("selectSection") : t("noMatches");
  } catch {
    if (seq === categorySearchSeq) status.textContent = t("searchFailed");
  }
}

function addCustomCategory(title, label) {
  if (!draftSettings || draftSettings.customCategories.some((item) => item.title === title)) return;
  if (draftSettings.customCategories.length >= 8) return;
  draftSettings.customCategories.push({ title, label });
  refreshTopicInputs();
}

function removeCustomCategory(title) {
  if (!draftSettings) return;
  draftSettings.customCategories = draftSettings.customCategories.filter((item) => item.title !== title);
  refreshTopicInputs();
}

function syncPrefDraft(event) {
  if (!draftSettings) return;
  const input = event.target;
  if (input.name === "theme") {
    draftSettings.theme = input.value;
    applyTheme(input.value); // preview; reverts if the panel closes unapplied
  }
  else if (input.name === "length") draftSettings.entryLength = input.value;
  else if (input.name === "language") {
    draftSettings.language = input.value;
    syncLanguageControls(input.value);
  }
}

function syncTopicDraft(event) {
  if (!draftSettings) return;
  const input = event.target;
  if (input.value === "all") {
    if (input.checked) {
      draftSettings.topics = [];
      draftSettings.customCategories = [];
    }
  } else if (input.checked) {
    if (!draftSettings.topics.includes(input.value)) draftSettings.topics.push(input.value);
  } else {
    draftSettings.topics = draftSettings.topics.filter((id) => id !== input.value);
  }
  refreshTopicInputs();
}

function wireSettings() {
  el("settings-toggle").addEventListener("click", () => {
    setSettingsOpen(el("settings-panel").hidden);
  });
  el("settings-close").addEventListener("click", () => setSettingsOpen(false));

  document.querySelectorAll('input[name="topic"]').forEach((input) => {
    input.addEventListener("change", syncTopicDraft);
  });

  document.querySelectorAll('input[name="theme"], input[name="length"]').forEach((input) => {
    input.addEventListener("change", syncPrefDraft);
  });
  el("language-select").addEventListener("change", syncPrefDraft);

  el("more-toggle").addEventListener("click", () => setMoreOpen(el("more-categories-body").hidden));

  el("category-search").addEventListener("input", (event) => {
    clearTimeout(categorySearchTimer);
    categorySearchTimer = setTimeout(() => searchCategories(event.target.value), 250);
  });

  document.querySelectorAll(".category-result").forEach((button) => {
    button.addEventListener("click", () => {
      addCustomCategory(button.dataset.category, button.dataset.label);
    });
  });

  document.querySelectorAll(".selected-category").forEach((button) => {
    button.addEventListener("click", () => removeCustomCategory(button.dataset.category));
  });

  el("settings-form").addEventListener("submit", (event) => {
    event.preventDefault();
    const next = normalizeSettings(draftSettings || DEFAULT_SETTINGS);
    const previous = readSettings();
    writeSettings(next);
    setSettingsOpen(false);
    applyTheme(next.theme);
    if (next.entryLength !== previous.entryLength && current) {
      el("extract").textContent = trimExtract(current.extract);
    }

    // Only content settings invalidate the queue; a theme or length change
    // applies in place. A queue from another language never leaks through,
    // and any refill still in flight drops its batch (see R.refill).
    if (R.contentKey(previous) === R.contentKey(next)) return;
    writeQueue([]);
    localStorage.removeItem(LAST_KEY);
    // The current entry stays up until its replacement arrives.
    runColdStart();
  });
}

/* Shows the next queued entry. A double-click or key repeat within 350ms
 * would flash two entries past — eat it. While a cold-start fetch is in
 * flight, presses are ignored entirely rather than racing it. */
let refreshing = false;
let lastAdvanceAt = 0;

async function runColdStart() {
  refreshing = true;
  try {
    await coldStart();
  } finally {
    refreshing = false;
  }
  topUp();
}

function showNext() {
  if (refreshing) return;
  const now = Date.now();
  if (now - lastAdvanceAt < 350) return;
  lastAdvanceAt = now;
  if (advance()) {
    preloadAhead();
    topUp();
    return;
  }
  runColdStart();
}

/* Pull down at the top of the page for another entry: the trackpad's
 * two-finger pull, a wheel turned up, or a finger dragged down. The page
 * is usually shorter than the window, so these arrive as wheel or touch
 * events that scroll nothing. One pull is one entry: after it fires, the
 * gesture must go quiet (momentum included) before another can start. */
const PULL_DISTANCE = 160;
const PULL_IDLE_MS = 220;

function wirePull() {
  const pull = el("pull");
  const body = document.body;
  const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
  let distance = 0;
  let spent = false;
  let idle = 0;
  let touchY = null;
  let fromBelow = false; // this wheel gesture began below the top: its coasting never pulls

  const blocked = () =>
    fromBelow || window.scrollY > 0 || el("viewer").open || el("shelf").open || !el("settings-panel").hidden || !current;

  function paint() {
    const progress = Math.min(distance / PULL_DISTANCE, 1);
    body.style.setProperty("--pull-progress", reduceMotion.matches ? (progress > 0 ? 1 : 0) : progress.toFixed(3));
    body.classList.toggle("pulling", progress > 0 && !reduceMotion.matches);
    pull.classList.toggle("armed", progress >= 1);
  }

  function settle() {
    distance = 0;
    body.classList.add("pull-settle");
    paint();
    setTimeout(() => body.classList.remove("pull-settle"), 280);
  }

  function addPull(delta) {
    if (spent) return;
    body.classList.remove("pull-settle");
    // Resistance: each step counts for less as the pull lengthens.
    distance = Math.max(0, distance + delta * (1 - Math.min(distance / PULL_DISTANCE, 1) * 0.5));
    paint();
    if (distance >= PULL_DISTANCE) {
      spent = true;
      showNext();
      settle();
    }
  }

  window.addEventListener("wheel", (e) => {
    if (e.ctrlKey || Math.abs(e.deltaX) > Math.abs(e.deltaY)) return; // pinch zoom or a sideways swipe
    clearTimeout(idle);
    idle = setTimeout(() => { spent = false; fromBelow = false; if (distance) settle(); }, PULL_IDLE_MS);
    if (window.scrollY > 0) fromBelow = true;
    if (blocked() || e.deltaY >= 0) {
      if (distance && e.deltaY > 0) settle();
      return;
    }
    addPull(-e.deltaY * (e.deltaMode === 1 ? 16 : 1));
  }, { passive: true });

  window.addEventListener("touchstart", (e) => {
    touchY = blocked() || e.touches.length !== 1 ? null : e.touches[0].clientY;
    spent = false;
  }, { passive: true });
  window.addEventListener("touchmove", (e) => {
    if (touchY === null) return;
    const y = e.touches[0].clientY;
    addPull(y - touchY);
    touchY = y;
  }, { passive: true });
  window.addEventListener("touchend", () => {
    touchY = null;
    if (distance) settle();
  });
}

function trackLinkOpen() {
  incrementStat("links");
}

/* A brand-new install starts on the browser's language when it has a
 * Wikipedia edition, else English. Written once, before anything reads the
 * settings, so the queue, the page and later reads all agree; a saved choice
 * or an existing install is never touched. */
function seedSettings() {
  const preferred = navigator.languages?.length ? navigator.languages : [navigator.language];
  const language = R.freshInstallLanguage(
    localStorage, [QUEUE_KEY, LAST_KEY, STATS_KEY, SAVED_KEY, RECENT_KEY], SETTINGS_KEY, preferred, LANGUAGES);
  if (language) writeSettings({ ...DEFAULT_SETTINGS, language });
}

function boot() {
  seedSettings();
  window.WikipediaI18n.apply();
  el("read").closest("nav").setAttribute("aria-label", t("entryAria"));
  // Synchronous, before first paint: theme must be set before CSS resolves,
  // and a warm queue paints in this same turn. Nothing awaits before it.
  applyTheme(readSettings().theme);
  const last = readLast();
  if (last && !historyPaused() && R.languageOf(last.url) === readSettings().language) backStack.push(last);
  const warm = advance();

  wireViewer();
  wireSettings();
  wireLibrary();
  el("headword").addEventListener("click", trackLinkOpen);
  el("read").addEventListener("click", trackLinkOpen);
  el("explore").addEventListener("click", (event) => {
    if (event.target.closest(".explore-link")) trackLinkOpen();
  });
  el("explore-toggle").addEventListener("click", toggleExplore);
  el("another").addEventListener("click", showNext);
  el("status-retry").addEventListener("click", showNext);
  el("notice-retry").addEventListener("click", showNext);
  updateStatsUI();

  if (!warm && last && R.languageOf(last.url) === readSettings().language) {
    show(last, { stale: true });
    topUp().then(() => {
      if (currentStale && readQueue().length) setNotice("");
    });
  } else if (warm) {
    // Painted from cache. Refill in the background, off the critical path.
    preloadAhead();
    topUp();
  } else {
    runColdStart();
  }

  // Back online: an empty page retries at once; a page showing an old entry
  // just refills quietly rather than swapping text under the reader.
  window.addEventListener("online", () => {
    if (!current) showNext();
    else if (currentStale) topUp();
  });

  wirePull();

  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape" && !el("settings-panel").hidden && !el("shelf").open) {
      setSettingsOpen(false);
      return;
    }
    if (e.key !== "r" && e.key !== "R") return;
    if (e.repeat || e.metaKey || e.ctrlKey || e.altKey) return;
    if (el("viewer").open || el("shelf").open || !el("settings-panel").hidden) return; // R never acts behind a dialog
    if (/^(INPUT|TEXTAREA|SELECT)$/.test(e.target.tagName) || e.target.isContentEditable) return;
    e.preventDefault();
    showNext();
  });
}

boot();
