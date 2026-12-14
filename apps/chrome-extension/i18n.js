/* Interface strings. chrome.i18n.getMessage is synchronous, so the static
 * skeleton in newtab.html can be translated before first paint without any
 * storage or network round trip. The language follows the browser UI
 * language; it is unrelated to the Wikipedia edition setting.
 *
 * The HTML keeps its English text as the source of truth for layout, and
 * these attributes say what to swap in:
 *   data-i18n="key"                 element text (the first text node when
 *                                   the element also holds child elements)
 *   data-i18n-aria-label="key"      likewise for aria-label, placeholder, title
 *
 * Outside the extension (python3 -m http.server during development) there is
 * no chrome.i18n, so the English catalog is read from _locales/en. */
(function (global) {
  let devCatalog = null;

  function loadDevCatalog() {
    if (devCatalog) return devCatalog;
    devCatalog = {};
    try {
      const request = new XMLHttpRequest();
      request.open('GET', '_locales/en/messages.json', false);
      request.send();
      if (request.status === 200 || request.status === 0) devCatalog = JSON.parse(request.responseText);
    } catch {
      // No catalog: callers get an empty string and the HTML keeps its English.
    }
    return devCatalog;
  }

  /* chrome.i18n's substitution rules, for the development fallback: $NAME$
   * expands to the placeholder's content, whose $1 is the first argument. */
  function expand(entry, subs) {
    if (!entry) return '';
    return entry.message.replace(/\$([A-Za-z0-9_@]+)\$/g, (whole, name) => {
      const found = entry.placeholders && Object.keys(entry.placeholders)
        .find((candidate) => candidate.toLowerCase() === name.toLowerCase());
      if (!found) return whole;
      return entry.placeholders[found].content.replace(/\$(\d)/g, (_, n) => subs[Number(n) - 1] ?? '');
    });
  }

  function t(key, ...subs) {
    const api = global.chrome && global.chrome.i18n;
    if (api && api.getMessage) {
      const message = api.getMessage(key, subs.map(String));
      if (message) return message;
    }
    return expand(loadDevCatalog()[key], subs);
  }

  function setText(node, message) {
    if (!node.children.length) {
      node.textContent = message;
      return;
    }
    for (const child of node.childNodes) {
      if (child.nodeType === 3 && child.data.trim()) {
        const text = child.data.trim();
        child.data = child.data.replace(text, () => message);
        return;
      }
    }
  }

  const ATTRIBUTES = ['aria-label', 'placeholder', 'title'];

  function apply(root) {
    const scope = root || document;
    scope.querySelectorAll('[data-i18n]').forEach((node) => {
      const message = t(node.dataset.i18n);
      if (message) setText(node, message);
    });
    for (const attribute of ATTRIBUTES) {
      scope.querySelectorAll(`[data-i18n-${attribute}]`).forEach((node) => {
        const message = t(node.getAttribute(`data-i18n-${attribute}`));
        if (message) node.setAttribute(attribute, message);
      });
    }
    const api = global.chrome && global.chrome.i18n;
    if (api && api.getUILanguage) document.documentElement.lang = api.getUILanguage();
  }

  global.WikipediaI18n = { t, apply };
})(typeof globalThis !== 'undefined' ? globalThis : window);
