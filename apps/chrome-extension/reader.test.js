const test = require('node:test');
const assert = require('node:assert/strict');

const R = require('./reader.js');

const page = (overrides = {}) => ({
  pageid: 1,
  title: 'Antikythera mechanism',
  description: 'Ancient Greek analogue computer',
  extract: 'x'.repeat(R.MIN_EXTRACT + 10),
  fullurl: 'https://en.wikipedia.org/wiki/Antikythera_mechanism',
  ...overrides,
});

const entry = (n, lang = 'en') => ({ pageid: n, title: `T${n}`, url: `https://${lang}.wikipedia.org/wiki/T${n}`, extract: '' });

test('rejects disambiguation pages by pageprops presence, even with an empty value', () => {
  assert.equal(R.keepPage(page()), true);
  // formatversion=2 reports the flag as "", which is falsy.
  assert.equal(R.keepPage(page({ pageprops: { disambiguation: '' } })), false);
  assert.equal(R.keepPage(page({ pageprops: {} })), true);
});

test('still rejects stubs and blocklisted entries', () => {
  assert.equal(R.keepPage(page({ extract: 'short' })), false);
  assert.equal(R.keepPage(page({ title: 'List of lighthouses' })), false);
  assert.equal(R.keepPage(page({ description: 'English footballer' })), false);
});

test('identifies entries by URL so pageids from different languages do not collide', () => {
  assert.notEqual(R.idOf(entry(5, 'en')), R.idOf(entry(5, 'de')));
});

test('content key ignores English-only sections off English', () => {
  const en = { language: 'en', topics: ['physics'], customCategories: [] };
  assert.notEqual(R.contentKey(en), R.contentKey({ ...en, topics: [] }));
  assert.equal(R.contentKey({ ...en, language: 'de' }), R.contentKey({ language: 'de', topics: [], customCategories: [] }));
  assert.equal(
    R.contentKey({ language: 'en', topics: ['art', 'music'], customCategories: [] }),
    R.contentKey({ language: 'en', topics: ['music', 'art'], customCategories: [] }),
  );
});

test('mergeQueue keeps order, skips duplicates and excluded entries, and caps at target', () => {
  const next = R.mergeQueue([entry(1)], [entry(1), entry(2), entry(3), entry(4)], {
    exclude: [R.idOf(entry(3))],
    target: 3,
  });
  assert.deepEqual(next.map((e) => e.pageid), [1, 2, 4]);
});

test('refill does not resurrect entries consumed while the fetch was in flight', async () => {
  let stored = [entry(1), entry(2)];
  const consumed = [];
  await R.refill({
    settings: { language: 'en', topics: [], customCategories: [] },
    readQueue: () => stored,
    writeQueue: (queue) => { stored = queue; },
    fetchEntries: async () => {
      // Another tab (or this one) advances past entry 1 mid-fetch.
      stored = stored.slice(1);
      consumed.push(R.idOf(entry(1)));
      return [entry(1), entry(3)];
    },
    currentKey: () => R.contentKey({ language: 'en', topics: [], customCategories: [] }),
    consumed: () => consumed,
    min: 4,
    target: 8,
    attempts: 1,
  });
  assert.deepEqual(stored.map((e) => e.pageid), [2, 3]);
});

test('refill drops a batch fetched under settings that changed mid-flight', async () => {
  let settings = { language: 'en', topics: [], customCategories: [] };
  let stored = [];
  const wrote = await R.refill({
    settings,
    readQueue: () => stored,
    writeQueue: (queue) => { stored = queue; },
    fetchEntries: async () => {
      settings = { ...settings, language: 'fr' }; // Apply, here or in another tab
      return [entry(1)];
    },
    currentKey: () => R.contentKey(settings),
    min: 4,
    target: 8,
  });
  assert.equal(wrote, false);
  assert.deepEqual(stored, []);
});

test('refill leaves a healthy queue alone and propagates fetch failures', async () => {
  let fetched = 0;
  const base = {
    settings: { language: 'en' },
    writeQueue: () => {},
    currentKey: () => R.contentKey({ language: 'en' }),
    min: 2,
    target: 4,
  };
  await R.refill({ ...base, readQueue: () => [entry(1), entry(2)], fetchEntries: async () => { fetched++; return []; } });
  assert.equal(fetched, 0);
  await assert.rejects(R.refill({ ...base, readQueue: () => [], fetchEntries: async () => { throw new Error('offline'); } }));
});

test('withLock skips work when another tab holds the refill lock', async () => {
  let ran = 0;
  const busy = { request: (name, options, cb) => Promise.resolve(cb(null)) };
  const free = { request: (name, options, cb) => Promise.resolve(cb({ name })) };
  await R.withLock(busy, 'wnt.refill', () => { ran++; });
  assert.equal(ran, 0);
  await R.withLock(free, 'wnt.refill', () => { ran++; });
  assert.equal(ran, 1);
});

test('withLock without Web Locks still prevents overlapping runs in one tab', async () => {
  let release;
  let ran = 0;
  const first = R.withLock(undefined, 'k', () => new Promise((resolve) => { ran++; release = resolve; }));
  await R.withLock(undefined, 'k', () => { ran++; });
  assert.equal(ran, 1);
  release();
  await first;
  await R.withLock(undefined, 'k', () => { ran++; });
  assert.equal(ran, 2);
});

test('preloads only the next few plates, once each', () => {
  const queue = [1, 2, 3, 4, 5].map((n) => ({ ...entry(n), thumbnail: `https://upload.wikimedia.org/${n}.jpg` }));
  queue[1].thumbnail = null;
  const done = new Set([R.idOf(queue[0])]);
  assert.deepEqual(R.preloadTargets(queue, done, 3).map((e) => e.pageid), [3]);
});

test('history lists are newest-first, deduplicated and capped', () => {
  let list = [];
  list = R.remember(list, entry(1), 3);
  list = R.remember(list, entry(2), 3);
  list = R.remember(list, entry(1), 3);
  assert.deepEqual(list.map((e) => e.pageid), [1, 2]);
  list = R.remember(R.remember(list, entry(3), 3), entry(4), 3);
  assert.deepEqual(list.map((e) => e.pageid), [4, 3, 1]);
});

test('toggle saves and unsaves an entry', () => {
  const saved = R.toggle([], entry(7), 10);
  assert.equal(R.contains(saved, entry(7)), true);
  assert.equal(R.contains(R.toggle(saved, entry(7), 10), entry(7)), false);
});

test('plainText strips markup and decodes entities into inert text', () => {
  assert.equal(R.plainText('<i>Principia</i> &amp; later work'), 'Principia & later work');
  assert.equal(R.plainText('&lt;script&gt;alert(1)&lt;/script&gt;'), '<script>alert(1)</script>');
  assert.equal(R.plainText('<img src=x onerror=alert(1)>Caf&#233; &#x2014; 1900s'), 'Café — 1900s');
});

test('pickSections returns top-level, non-boilerplate sections in reading order', () => {
  const sections = [
    { toclevel: 1, line: 'History', anchor: 'History' },
    { toclevel: 2, line: 'Early period', anchor: 'Early_period' },
    { toclevel: 1, line: '<i>Design</i>', anchor: 'Design' },
    { toclevel: 1, line: 'Legacy', anchor: 'Legacy' },
    { toclevel: 1, line: 'See also', anchor: 'See_also' },
    { toclevel: 1, line: 'References', anchor: 'References' },
  ];
  assert.deepEqual(R.pickSections(sections, 2, () => 0), [
    { label: 'History', anchor: 'History' },
    { label: 'Design', anchor: 'Design' },
  ]);
  // Random choice, but always reading order and never more than asked.
  const picked = R.pickSections(sections, 2, () => 0.99);
  assert.equal(picked.length, 2);
  assert.deepEqual(picked.map((s) => s.label), ['Design', 'Legacy']);
  assert.deepEqual(R.pickSections(undefined, 2), []);
});

test('section links stay on the article and only Wikipedia URLs yield a language', () => {
  assert.equal(
    R.sectionLink('https://en.wikipedia.org/wiki/Moon', 'Formation and evolution'),
    'https://en.wikipedia.org/wiki/Moon#Formation%20and%20evolution',
  );
  assert.equal(R.languageOf('https://pt.wikipedia.org/wiki/Lua'), 'pt');
  assert.equal(R.languageOf('https://evil.example/wiki/Lua'), null);
  assert.equal(R.languageOf('http://en.wikipedia.org/wiki/Moon'), null);
  assert.equal(R.languageOf('not a url'), null);
});

/* ---------------------------------------------------- topic sampling -- */

const members = (ids, cont) => ({
  query: { categorymembers: ids.map((pageid) => ({ pageid })) },
  ...(cont ? { continue: { cmcontinue: cont } } : {}),
});

test('loadMembers follows continuation up to the page cap and dedupes', async () => {
  const pages = { undefined: members([1, 2], 'b'), b: members([2, 3], 'c'), c: members([4], 'd'), d: members([5]) };
  const asked = [];
  const ids = await R.loadMembers(async (cont) => { asked.push(cont); return pages[cont]; }, 3);
  assert.deepEqual(ids, [1, 2, 3, 4]);
  assert.deepEqual(asked, [undefined, 'b', 'c']);
});

test('topicMembers serves a fresh cache, refetches when expired, falls back to stale on failure', async () => {
  const cache = { k: { ids: [7], at: 1000 } };
  let calls = 0;
  const ok = async () => { calls++; return members([8, 9]); };
  assert.deepEqual(await R.topicMembers({ cache, key: 'k', now: 1000 + 10, fetchPage: ok, ttl: 100 }), [7]);
  assert.equal(calls, 0);
  assert.deepEqual(await R.topicMembers({ cache, key: 'k', now: 1000 + 200, fetchPage: ok, ttl: 100 }), [8, 9]);
  assert.deepEqual(cache.k, { ids: [8, 9], at: 1200 });

  const fail = async () => { throw new Error('offline'); };
  assert.deepEqual(await R.topicMembers({ cache, key: 'k', now: 1500, fetchPage: fail, ttl: 100, stale: 1000 }), [8, 9]);
  await assert.rejects(R.topicMembers({ cache, key: 'k', now: 5000, fetchPage: fail, ttl: 100, stale: 1000 }));
  await assert.rejects(R.topicMembers({ cache: {}, key: 'k', now: 0, fetchPage: fail }));
});

test('pruneMembers drops expired lists and keeps the newest few', () => {
  const cache = { a: { ids: [1], at: 100 }, b: { ids: [2], at: 900 }, c: { ids: [3], at: 950 }, bad: { at: 990 } };
  assert.deepEqual(Object.keys(R.pruneMembers(cache, 1000, { stale: 500, limit: 1 })), ['c']);
  assert.deepEqual(Object.keys(R.pruneMembers(cache, 1000, { stale: 500 })).sort(), ['b', 'c']);
});

test('sampleAcrossTopics gives a small topic the same share as a huge one', () => {
  const huge = Array.from({ length: 5000 }, (_, i) => i + 1);
  const small = [100001, 100002, 100003, 100004, 100005];
  let seed = 1;
  const random = () => ((seed = (seed * 16807) % 2147483647) - 1) / 2147483646;
  const ids = R.sampleAcrossTopics([huge, small], 10, random);
  assert.equal(ids.length, 10);
  assert.equal(ids.filter((id) => id > 100000).length, 5);
  assert.equal(new Set(ids).size, 10);
  // Interleaved, not clustered.
  assert.ok(ids.slice(0, 4).some((id) => id > 100000));
});

test('sampleAcrossTopics skips failed or empty topics and dedupes overlap', () => {
  assert.deepEqual(R.sampleAcrossTopics([null, [], [1, 2]], 5).sort(), [1, 2]);
  assert.deepEqual(R.sampleAcrossTopics([[1, 2], [2, 1]], 5).sort(), [1, 2]);
  assert.deepEqual(R.sampleAcrossTopics([null], 5), []);
  assert.equal(R.sampleAcrossTopics([[1, 2, 3], [4, 5, 6]], 4).length, 4);
});

test('orderBy restores the sampled order and drops pages not asked for', () => {
  const pages = [{ pageid: 1 }, { pageid: 2 }, { pageid: 3 }, { pageid: 9 }];
  assert.deepEqual(R.orderBy(pages, [3, 1, 2]).map((p) => p.pageid), [3, 1, 2]);
});

const LANGS = ['en', 'es', 'de', 'fr', 'it', 'pt', 'nl', 'pl', 'sv', 'ja'];

test('defaultLanguage picks the first supported browser language', () => {
  assert.equal(R.defaultLanguage(['es-MX', 'en-US'], LANGS), 'es');
  assert.equal(R.defaultLanguage(['es'], LANGS), 'es');
  assert.equal(R.defaultLanguage(['pt_BR'], LANGS), 'pt');
  assert.equal(R.defaultLanguage(['DE-at'], LANGS), 'de');
  assert.equal(R.defaultLanguage(['ko-KR', 'fr-FR'], LANGS), 'fr');
  assert.equal(R.defaultLanguage(['sv-SE', 'en'], LANGS), 'sv');
});

test('defaultLanguage falls back to English', () => {
  assert.equal(R.defaultLanguage(['ko-KR'], LANGS), 'en');
  assert.equal(R.defaultLanguage(['zh-Hans-CN'], LANGS), 'en');
  assert.equal(R.defaultLanguage([], LANGS), 'en');
  assert.equal(R.defaultLanguage(undefined, LANGS), 'en');
  assert.equal(R.defaultLanguage(['', null], LANGS), 'en');
  assert.equal(R.defaultLanguage(['es'], ['en']), 'en');
});

test('freshInstallLanguage seeds only a brand-new install', () => {
  const store = (data) => ({ getItem: (key) => (key in data ? data[key] : null) });
  const content = ['wnt.queue', 'wnt.last', 'wnt.stats'];
  assert.equal(R.freshInstallLanguage(store({}), content, 'wnt.settings', ['es-MX'], LANGS), 'es');
  assert.equal(R.freshInstallLanguage(store({}), content, 'wnt.settings', ['ko'], LANGS), 'en');
  // Saved settings win, whatever the browser says.
  assert.equal(R.freshInstallLanguage(store({ 'wnt.settings': '{"language":"en"}' }), content, 'wnt.settings', ['es'], LANGS), null);
  // An install from before settings were saved already has content, and was English.
  assert.equal(R.freshInstallLanguage(store({ 'wnt.last': '{}' }), content, 'wnt.settings', ['es'], LANGS), null);
  assert.equal(R.freshInstallLanguage(store({ 'wnt.stats': '{}' }), content, 'wnt.settings', ['es'], LANGS), null);
  // Unreadable storage is left alone.
  const broken = { getItem() { throw new Error('denied'); } };
  assert.equal(R.freshInstallLanguage(broken, content, 'wnt.settings', ['es'], LANGS), null);
});

test('trimExtract cuts at the last sentence end inside the limit', () => {
  const text = 'The mechanism is an ancient Greek device. '.repeat(20);
  const out = R.trimExtract(text, 340);
  assert.ok(out.length <= 340);
  assert.ok(out.endsWith('device.'));
  assert.equal(R.trimExtract('Short entry.  ', 340), 'Short entry.');
  // No sentence end in the second half: cut and mark it.
  assert.equal(R.trimExtract('word '.repeat(100), 40), `${'word '.repeat(8).trim()}…`);
});

test('trimExtract keeps a sentence that ends right at the limit', () => {
  const sentence = 'The mechanism is an ancient Greek device. ';
  // The eighth full stop is the last character that fits; its space does not.
  const limit = sentence.length * 8 - 1;
  assert.equal(R.trimExtract(sentence.repeat(20), limit), sentence.repeat(8).trim());
});

test('trimExtract ends Japanese entries on 。！？ instead of mid-sentence', () => {
  const text = '富士山は静岡県と山梨県にまたがる活火山で、日本で最も高い山である。'.repeat(20);
  const out = R.trimExtract(text, 340);
  assert.ok(out.length <= 340);
  assert.ok(out.endsWith('ある。'), out.slice(-10));
  assert.ok(!out.endsWith('…'));
  assert.ok(R.trimExtract('本当にそうなのか？'.repeat(60), 340).endsWith('か？'));
  assert.ok(R.trimExtract('すごい！'.repeat(120), 340).endsWith('い！'));
});
