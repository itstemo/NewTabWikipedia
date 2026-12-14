const test = require('node:test');
const assert = require('node:assert/strict');

const { TOPICS, categoryMembersURL, categorySearchURL, pageLookupURL, randomURL, sectionsURL } = require('./topics.js');

test('defines sections backed by real Wikipedia category titles', () => {
  assert.equal(TOPICS.physics.category, 'Category:Physics');
  assert.equal(TOPICS.history.category, 'Category:History');
  assert.equal(TOPICS.technology.category, 'Category:Technology');
  assert.equal(TOPICS.mathematics.category, 'Category:Mathematics');
  assert.equal(TOPICS.all.category, null);
});

test('credits link to the original Commons file or skip unknown sources', () => {
  const credit = require('./credits.js');
  const base = 'https://upload.wikimedia.org/wikipedia/commons/';
  const page = 'https://commons.wikimedia.org/wiki/File:A%20map.svg';
  assert.equal(credit(base + 'thumb/a/af/A%20map.svg/330px-A.png'), page);
  assert.equal(credit(base + 'a/af/A%20map.svg'), page);
  for (const path of ['thumb/a/af/A.png', 'x/y/z', 'a/af/%']) {
    assert.equal(credit(base + path), null);
  }
  assert.equal(credit('https://example.com/wikipedia/commons/a/af/A.png'), null);
});

test('builds a category-members API request for article pages', () => {
  const url = new URL(categoryMembersURL('Category:Physics'));

  assert.equal(url.searchParams.get('list'), 'categorymembers');
  assert.equal(url.searchParams.get('cmtitle'), 'Category:Physics');
  assert.equal(url.searchParams.get('cmnamespace'), '0');
  assert.equal(url.searchParams.get('cmtype'), 'page');
  assert.equal(url.searchParams.get('cmprop'), 'ids');
  assert.equal(url.searchParams.has('cmcontinue'), false);
});

test('category-members requests carry continuation when given', () => {
  const url = new URL(categoryMembersURL('Category:History', 500, 'en', 'page|ABC|123'));
  assert.equal(url.searchParams.get('cmcontinue'), 'page|ABC|123');
});

test('builds a category search API request', () => {
  const url = new URL(categorySearchURL('archaeology'));

  assert.equal(url.searchParams.get('list'), 'search');
  assert.equal(url.searchParams.get('srnamespace'), '14');
  assert.equal(url.searchParams.get('srsearch'), 'archaeology');
});

test('builds a page lookup API request with image data', () => {
  const url = new URL(pageLookupURL([1, 2, 3]));

  assert.equal(url.searchParams.get('pageids'), '1|2|3');
  assert.equal(url.searchParams.get('prop'), 'extracts|pageimages|description|info|pageprops');
  assert.equal(url.searchParams.get('ppprop'), 'disambiguation');
  assert.equal(url.searchParams.get('exlimit'), 'max');
  assert.equal(url.searchParams.get('piprop'), 'thumbnail|original');
});

test('random batches request disambiguation pageprops in the chosen language', () => {
  const url = new URL(randomURL(12, 'de'));

  assert.equal(url.hostname, 'de.wikipedia.org');
  assert.equal(url.searchParams.get('generator'), 'random');
  assert.equal(url.searchParams.get('grnlimit'), '12');
  assert.ok(url.searchParams.get('prop').split('|').includes('pageprops'));
  assert.equal(url.searchParams.get('ppprop'), 'disambiguation');
  // Commons only serves standard thumbnail widths; anything else is a 400.
  assert.equal(url.searchParams.get('pithumbsize'), '330');
});

test('builds a sections request for an article by pageid', () => {
  const url = new URL(sectionsURL(736, 'fr'));

  assert.equal(url.hostname, 'fr.wikipedia.org');
  assert.equal(url.searchParams.get('action'), 'parse');
  assert.equal(url.searchParams.get('pageid'), '736');
  assert.equal(url.searchParams.get('prop'), 'sections');
  assert.equal(url.searchParams.get('origin'), '*');
});

test('credits accept Wikimedia thumbnail CDN derivatives only on the exact HTTPS origin', () => {
  const credit = require('./credits.js');
  const path = '/wikipedia/commons/thumb/0/00/Axolotl_ganz.jpg/330px-Axolotl_ganz.jpg?utm_source=en.wikipedia.org';
  assert.equal(credit('https://thumb.wikimedia.org' + path),
    'https://commons.wikimedia.org/wiki/File:Axolotl_ganz.jpg');
  for (const origin of ['http://thumb.wikimedia.org', 'https://thumb.wikimedia.org.example.com', 'https://thumb.wikimedia.org:8443']) {
    assert.equal(credit(origin + path), null);
  }
  assert.equal(credit('https://thumb.wikimedia.org/wikipedia/commons/0/00/Axolotl_ganz.jpg'), null);
  assert.equal(credit('https://thumb.wikimedia.org' + path.replace('/commons/', '/en/')), null);
});
