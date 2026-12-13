/* Pure reader logic: entry filtering, queue refills, history lists and
 * section picking. No DOM and no storage access, so it runs under node:test
 * as well as in the page. newtab.js owns the wiring. */
(function (global) {
  const MIN_EXTRACT = 300; // shorter than this is a stub, not an entry

  /* Random Wikipedia skews hard toward sports seasons, squad lists, election
   * tables and one-line athlete stubs — the length filter alone doesn't catch
   * them (a group-stage results table clears 500 characters easily). This is
   * the single knob for entry quality; widen it as you notice repeat offenders. */
  const REJECT_DESCRIPTION = /\b(sports? season|football season|association football|footballer|cricketer|baseball player|basketball player|ice hockey player|rugby|olympic|election|census-designated|unincorporated community|village in|commune in|genus of|species of (moth|fly|beetle|snail))\b/i;

  const REJECT_TITLE = /^(List of|\d{4}[–-]\d{2,4} |\d{4} (FIFA|UEFA|NCAA|Summer|Winter))/i;

  /* Requested with `ppprop=disambiguation`, so pageprops only carries the key
   * on disambiguation pages — and with formatversion=2 its value is "", so
   * presence is the signal, never truthiness. Works in every language, unlike
   * matching "may refer to:" in the extract. */
  function isDisambiguation(page) {
    return Boolean(page?.pageprops) && Object.prototype.hasOwnProperty.call(page.pageprops, 'disambiguation');
  }

  function keepPage(page) {
    if (!page?.extract || page.extract.length < MIN_EXTRACT) return false;
    if (isDisambiguation(page)) return false;
    if (REJECT_TITLE.test(page.title)) return false;
    if (page.description && REJECT_DESCRIPTION.test(page.description)) return false;
    return true;
  }

  function toEntry(page) {
    // Stored unresized. The size is chosen at render time, when the device
    // pixel ratio is actually known.
    return {
      pageid: page.pageid,
      title: page.title,
      width: page.original?.width || 0,
      // An SVG's nominal width is not a resolution limit; it rasterises at any
      // size, so it must not be capped by it.
      vector: /\.svg$/i.test(page.original?.source || ''),
      description: page.description || '',
      extract: page.extract,
      thumbnail: page.thumbnail?.source || null,
      url: page.fullurl,
    };
  }

  // The canonical URL, not the pageid: pageids collide across languages.
  const idOf = (entry) => entry?.url || String(entry?.pageid ?? '');

  /* What the queue's contents depend on. Sections are English categories and
   * are ignored elsewhere, so off English only the language matters. */
  function contentKey(settings) {
    const language = settings?.language || 'en';
    if (language !== 'en') return language;
    const topics = [...(settings.topics || [])].sort();
    const custom = (settings.customCategories || []).map((item) => item?.title ?? item).sort();
    return JSON.stringify([language, topics, custom]);
  }

  /* Appends fresh entries to the queue, skipping anything already queued or
   * excluded (consumed), up to `target`. Never reorders or drops the queue. */
  function mergeQueue(queue, fresh, { exclude = [], target = Infinity } = {}) {
    const seen = new Set([...exclude, ...queue.map(idOf)]);
    const next = [...queue];
    for (const entry of fresh) {
      if (next.length >= target) break;
      const id = idOf(entry);
      if (!id || seen.has(id)) continue;
      seen.add(id);
      next.push(entry);
    }
    return next;
  }

  /* Tops the queue up. Two rules make it safe to race other tabs and the
   * reader: the queue is re-read *after* the fetch, so entries consumed in the
   * meantime are not written back, and a batch fetched under settings that
   * have since changed is dropped rather than leaking into the new queue.
   * Fetch errors propagate to the caller. Returns whether anything was written. */
  async function refill({ settings, readQueue, writeQueue, fetchEntries, currentKey, consumed = () => [], min, target, attempts = 2 }) {
    if (readQueue().length >= min) return false;
    const key = contentKey(settings);
    let wrote = false;
    // Two passes at most: filters are aggressive, one batch may not be enough.
    for (let attempt = 0; attempt < attempts; attempt++) {
      const fresh = await fetchEntries(settings);
      if (currentKey() !== key) return wrote;
      const next = mergeQueue(readQueue(), fresh, { exclude: consumed(), target });
      writeQueue(next);
      wrote = true;
      if (next.length >= target) break;
    }
    return wrote;
  }

  /* One refill at a time across every open tab. Web Locks are released when
   * a tab closes, so a crashed refill can never wedge the others. */
  const heldLocally = new Set();
  async function withLock(locks, name, fn) {
    if (locks?.request) {
      return locks.request(name, { ifAvailable: true }, (lock) => (lock ? fn() : undefined));
    }
    if (heldLocally.has(name)) return undefined;
    heldLocally.add(name);
    try {
      return await fn();
    } finally {
      heldLocally.delete(name);
    }
  }

  /* Only the next few plates are worth warming; the rest of the queue may sit
   * for days and its images would be evicted before they were ever shown. */
  function preloadTargets(queue, done, limit) {
    return queue.slice(0, limit).filter((entry) => entry?.thumbnail && !done.has(idOf(entry)));
  }

  /* -------------------------------------------------------- history -- */

  const contains = (list, entry) => list.some((item) => idOf(item) === idOf(entry));
  const forget = (list, entry) => list.filter((item) => idOf(item) !== idOf(entry));
  // Newest first, deduplicated, capped.
  const remember = (list, entry, limit) => [entry, ...forget(list, entry)].slice(0, limit);
  const toggle = (list, entry, limit) => (contains(list, entry) ? forget(list, entry) : remember(list, entry, limit));

  /* -------------------------------------------------------- explore -- */

  const ENTITIES = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ' };

  /* Section headings arrive as HTML fragments (`<i>Title</i>`). Tags are
   * dropped and entities decoded into plain text, which is only ever assigned
   * through textContent — a decoded `<script>` is just characters. */
  function plainText(html) {
    return String(html ?? '')
      .replace(/<[^>]*>/g, '')
      .replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (match, code) => {
        if (code[0] !== '#') return ENTITIES[code.toLowerCase()] ?? match;
        const n = /^#x/i.test(code) ? parseInt(code.slice(2), 16) : parseInt(code.slice(1), 10);
        return n > 0 && n <= 0x10ffff ? String.fromCodePoint(n) : match;
      })
      .replace(/\s+/g, ' ')
      .trim();
  }

  const BOILERPLATE = /^(see also|references|notes|footnotes|citations|sources|bibliography|further reading|external links|gallery|works cited|notes and references|references and notes|explanatory notes)$/i;

  /* A few top-level sections, chosen at random but kept in reading order. */
  function pickSections(sections, count, random = Math.random) {
    const candidates = (Array.isArray(sections) ? sections : [])
      .filter((section) => Number(section?.toclevel) === 1 && section.anchor)
      .map((section) => ({ label: plainText(section.line), anchor: String(section.anchor) }))
      .filter((section) => section.label && !BOILERPLATE.test(section.label));
    const pool = candidates.map((_, index) => index);
    const chosen = new Set();
    while (chosen.size < Math.min(count, candidates.length)) {
      chosen.add(pool.splice(Math.floor(random() * pool.length), 1)[0]);
    }
    return candidates.filter((_, index) => chosen.has(index));
  }

  // Only Wikipedia article URLs: the language is the subdomain.
  function languageOf(url) {
    try {
      const { protocol, hostname } = new URL(url);
      const match = protocol === 'https:' && hostname.match(/^([a-z][a-z0-9-]*)\.wikipedia\.org$/i);
      return match ? match[1].toLowerCase() : null;
    } catch {
      return null;
    }
  }

  function sectionLink(url, anchor) {
    const link = new URL(url);
    link.hash = anchor;
    return link.toString();
  }

  const api = {
    MIN_EXTRACT, isDisambiguation, keepPage, toEntry, idOf, contentKey, mergeQueue, refill,
    withLock, preloadTargets, contains, forget, remember, toggle, plainText, pickSections,
    languageOf, sectionLink,
  };
  global.WikipediaReader = api;
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
})(typeof globalThis !== 'undefined' ? globalThis : window);
