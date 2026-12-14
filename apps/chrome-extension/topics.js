(function (global) {
  // Category titles are English — curated sections only apply when the
  // language setting is English. Everything else parameterizes cleanly.
  function apiBase(language) {
    const lang = /^[a-z][a-z0-9-]*$/i.test(language || '') ? language.toLowerCase() : 'en';
    return `https://${lang}.wikipedia.org/w/api.php`;
  }

  // These are real Wikipedia category titles, not UI-only labels.
  const TOPICS = Object.freeze({
    all: { label: 'All sections', category: null },
    physics: { label: 'Physics', category: 'Category:Physics' },
    history: { label: 'History', category: 'Category:History' },
    mathematics: { label: 'Mathematics', category: 'Category:Mathematics' },
    technology: { label: 'Technology', category: 'Category:Technology' },
    geography: { label: 'Geography', category: 'Category:Geography' },
    art: { label: 'Art', category: 'Category:Art' },
    music: { label: 'Music', category: 'Category:Music' },
    literature: { label: 'Literature', category: 'Category:Literature' },
  });

  /* Direct article members of one category, ids only. Pass the previous
   * response's `continue.cmcontinue` to read the next page. */
  function categoryMembersURL(category, limit = 500, language, cmcontinue) {
    const url = new URL(apiBase(language));
    const params = {
      action: 'query',
      format: 'json',
      formatversion: '2',
      origin: '*',
      list: 'categorymembers',
      cmtitle: category,
      cmnamespace: '0',
      cmtype: 'page',
      cmprop: 'ids',
      cmlimit: String(limit),
    };
    if (cmcontinue) params.cmcontinue = String(cmcontinue);
    Object.entries(params).forEach(([key, value]) => url.searchParams.set(key, value));
    return url.toString();
  }

  // `ppprop=disambiguation` makes pageprops present only on disambiguation
  // pages, so the filter can test for presence alone.
  const ENTRY_PROPS = 'extracts|pageimages|description|info|pageprops';

  function build(language, params) {
    const url = new URL(apiBase(language));
    Object.entries(params).forEach(([key, value]) => url.searchParams.set(key, value));
    return url.toString();
  }

  /* One request for a dozen entries. The per-article random/summary endpoint
   * would cost one round trip each to refill the queue. */
  function randomURL(count, language) {
    return build(language, {
      action: 'query',
      format: 'json',
      formatversion: '2',
      origin: '*',
      generator: 'random',
      grnnamespace: '0',
      grnlimit: String(count),
      prop: ENTRY_PROPS,
      ppprop: 'disambiguation',
      exintro: '1',
      explaintext: '1',
      exlimit: 'max',
      // `original` comes back in the same request, so the full-size view costs
      // no extra round trip — only its dimensions, which cap what we ask for.
      piprop: 'thumbnail|original',
      pithumbsize: '330', // a standard Commons step; see STEPS in newtab.js
      inprop: 'url',
    });
  }

  function pageLookupURL(pageIds, language) {
    return build(language, {
      action: 'query',
      format: 'json',
      formatversion: '2',
      origin: '*',
      pageids: pageIds.join('|'),
      prop: ENTRY_PROPS,
      ppprop: 'disambiguation',
      exintro: '1',
      explaintext: '1',
      exsentences: '5',
      exlimit: 'max',
      piprop: 'thumbnail|original',
      pithumbsize: '900',
      inprop: 'url',
    });
  }

  // Section headings of one article, for Explore. Fetched on demand only.
  function sectionsURL(pageid, language) {
    return build(language, {
      action: 'parse',
      format: 'json',
      formatversion: '2',
      origin: '*',
      pageid: String(pageid),
      prop: 'sections',
    });
  }

  function categorySearchURL(query, limit = 10, language) {
    const url = new URL(apiBase(language));
    const params = {
      action: 'query',
      format: 'json',
      formatversion: '2',
      origin: '*',
      list: 'search',
      srnamespace: '14',
      srsearch: query,
      srlimit: String(limit),
    };
    Object.entries(params).forEach(([key, value]) => url.searchParams.set(key, value));
    return url.toString();
  }

  const api = { TOPICS, apiBase, categoryMembersURL, categorySearchURL, pageLookupURL, randomURL, sectionsURL };
  global.WikipediaTopics = api;
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
})(typeof globalThis !== 'undefined' ? globalThis : window);
