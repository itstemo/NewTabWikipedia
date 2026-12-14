const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const read = (file) => fs.readFileSync(path.join(__dirname, file), 'utf8');
const catalog = (lang) => JSON.parse(read(`_locales/${lang}/messages.json`));
const en = catalog('en');
const es = catalog('es');

const placeholdersOf = (entry) => [...entry.message.matchAll(/\$([A-Za-z0-9_@]+)\$/g)]
  .map((match) => match[1].toLowerCase()).sort();

/* Loads i18n.js afresh against the globals the test has set up. */
function loadI18n() {
  const file = require.resolve('./i18n.js');
  Reflect.deleteProperty(require.cache, file);
  require(file);
  return globalThis.WikipediaI18n;
}

test('English and Spanish define the same keys', () => {
  assert.deepEqual(Object.keys(es).sort(), Object.keys(en).sort());
});

test('every message is non-empty and keeps its placeholders', () => {
  for (const [key, entry] of Object.entries(en)) {
    assert.ok(entry.message.trim(), `${key} (en) is empty`);
    assert.ok(es[key].message.trim(), `${key} (es) is empty`);
    assert.deepEqual(placeholdersOf(es[key]), placeholdersOf(entry), `${key}: placeholders differ`);
    assert.deepEqual(Object.keys(es[key].placeholders || {}).sort(),
      Object.keys(entry.placeholders || {}).sort(), `${key}: placeholder definitions differ`);
    for (const name of placeholdersOf(entry)) {
      assert.ok(entry.placeholders?.[name], `${key}: $${name}$ is not defined`);
    }
  }
});

test('Spanish is actually translated', () => {
  const same = Object.keys(en).filter((key) => es[key].message === en[key].message);
  assert.deepEqual(same, [], 'untranslated keys');
});

test('the manifest uses messages that exist and fit the store limits', () => {
  const manifest = JSON.parse(read('manifest.json'));
  assert.equal(manifest.default_locale, 'en');
  for (const field of ['name', 'description']) {
    const key = manifest[field].match(/^__MSG_(\w+)__$/)?.[1];
    assert.ok(key, `${field} should be a __MSG_ reference`);
    for (const messages of [en, es]) assert.ok(messages[key], `${key} is missing`);
  }
  for (const messages of [en, es]) {
    assert.ok(messages.extName.message.length <= 75, 'name is at most 75 characters');
    assert.ok(messages.extDescription.message.length <= 132, 'description is at most 132 characters');
  }
});

test('every key the page and script use is in the catalog', () => {
  const used = new Set();
  for (const match of read('newtab.html').matchAll(/data-i18n(?:-[a-z-]+)?="(\w+)"/g)) used.add(match[1]);
  const script = read('newtab.js');
  for (const match of script.matchAll(/\bt\(\s*"(\w+)"/g)) used.add(match[1]);
  for (const match of script.matchAll(/\bt\([^"()]*\?\s*"(\w+)"\s*:\s*"(\w+)"/g)) {
    used.add(match[1]);
    used.add(match[2]);
  }
  for (const match of script.matchAll(/\bkey: "(\w+)"/g)) used.add(match[1]);
  assert.ok(used.size > 50, 'found the keys in use');
  for (const key of used) assert.ok(en[key], `${key} is not in the English catalog`);
});

test('the applier translates text, nested text and attributes', () => {
  // A minimal DOM: just what apply() touches.
  const makeNode = (dataset, children = [], text = '') => ({
    dataset, children, attributes: {}, textContent: text,
    childNodes: [{ nodeType: 3, data: text }, ...children],
    getAttribute(name) { return this.attrs?.[name] ?? null; },
    setAttribute(name, value) { this.attributes[name] = value; },
  });
  const plain = makeNode({ i18n: 'save' }, [], 'Save');
  const nested = makeNode({ i18n: 'allSections' }, [makeNode({}, [], 'x')], ' All sections ');
  const labelled = makeNode({}, [], '');
  labelled.attrs = { 'data-i18n-aria-label': 'closeSettings' };
  globalThis.document = {
    documentElement: {},
    querySelectorAll(selector) {
      if (selector === '[data-i18n]') return [plain, nested];
      if (selector === '[data-i18n-aria-label]') return [labelled];
      return [];
    },
  };
  globalThis.chrome = { i18n: { getMessage: (key) => es[key]?.message || '', getUILanguage: () => 'es-419' } };
  loadI18n().apply();
  assert.equal(plain.textContent, 'Guardar');
  assert.equal(nested.childNodes[0].data, ' Todas las secciones ');
  assert.equal(labelled.attributes['aria-label'], 'Cerrar la configuración');
  assert.equal(globalThis.document.documentElement.lang, 'es-419');
  globalThis.chrome = undefined;
  globalThis.document = undefined;
});

test('the development fallback expands placeholders like chrome.i18n', () => {
  globalThis.chrome = undefined;
  globalThis.XMLHttpRequest = class {
    open() {}
    send() {
      this.status = 200;
      this.responseText = read('_locales/en/messages.json');
    }
  };
  const { t } = loadI18n();
  assert.equal(t('saved'), 'Saved');
  assert.equal(t('announceSaved', 'Axolotl'), 'Saved Axolotl.');
  assert.equal(t('sectionsCountOther', 4), '4 sections to explore.');
  assert.equal(t('noSuchKey'), '');
  globalThis.XMLHttpRequest = undefined;
});
