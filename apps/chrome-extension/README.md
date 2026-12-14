# Curiosaria Chrome extension

This directory contains the dependency-free Chrome MV3 extension. It replaces
the new-tab page with one random Wikipedia entry at a time.

## Install locally

1. Open `chrome://extensions`.
2. Enable **Developer mode**.
3. Choose **Load unpacked**.
4. Select this directory.

The queue is stored in `localStorage`, so entries can be painted immediately
without waiting for an asynchronous storage API. The network refills the queue
in the background, and the previous entry is used when Wikipedia is unavailable.

## Settings and progress

The settings panel keeps curated sections visible and adds a **More sections**
search powered by Wikipedia's category search API. Users can select several
sections at once, including custom categories such as History + Archaeology +
Geography. The selection is stored in `localStorage` and category members are
combined before article details are fetched.

The panel also keeps local progress counters for articles encountered and full
Wikipedia entries opened. These counters never leave the browser.

## Reader tools

Use Previous to go back and Save to keep an entry locally. Saved holds up to 200 entries. Recent lets you pause or clear history. Pausing stops new Recent and Previous entries, while the last entry and unread queue remain available offline. Explore retrieves section headings from the current Wikipedia edition on demand.

On a first visit with no connection, choose Try again after reconnecting. With a cached entry the reader can display that entry immediately and refill in the background.

## Languages

The interface is English and Spanish and follows the browser UI language
(`chrome.i18n`; strings live in `_locales/<lang>/messages.json`, and
`newtab.html` marks its text with `data-i18n` attributes that `i18n.js`
applies before first paint). The Language setting is separate: it picks the
Wikipedia edition articles come from. A fresh install defaults it to the
browser language when that has an edition, else English; saved settings are
never changed. Add a language by adding a `_locales` folder with the same
keys; `npm test` checks the catalogs agree.
