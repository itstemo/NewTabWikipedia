# Curiosaria architecture

Curiosaria ("An Atlas of Tangents") shows one random Wikipedia article at a
time, set like a page from a printed encyclopedia. This repository holds two
independent clients that share the idea, the design system and the filtering
rules, but no code and no server:

- a Chrome MV3 extension that replaces the new tab page (`apps/chrome-extension`)
- a native iOS app with a WidgetKit widget (`apps/ios`)

There is no backend. Both clients call Wikipedia and Wikimedia directly.

Related docs, not repeated here: [README](../README.md),
[extension rules](../apps/chrome-extension/CLAUDE.md),
[extension README](../apps/chrome-extension/README.md),
[iOS README](../apps/ios/README.md), [design system](design-system.md),
[privacy](privacy.md), [release checklist](release.md),
[launch tracker](launch-checklist.md).

## Components and data flow

```mermaid
flowchart LR
  subgraph Chrome["Chrome extension (no build, no dependencies)"]
    HTML["newtab.html / newtab.css<br/>static skeleton"]
    JS["newtab.js<br/>wiring, storage, fetch"]
    RJ["reader.js<br/>filters, queue, history logic"]
    TJ["topics.js<br/>topics, API URLs"]
    LS[("localStorage<br/>wnt.* keys")]
    HTML --- JS
    JS --> RJ
    JS --> TJ
    JS <--> LS
  end

  subgraph iOS["iOS app + widget (Shared/ compiled into both)"]
    App["App target<br/>SwiftUI reader, settings, library"]
    Widget["Widget target<br/>timeline provider"]
    WC["WikipediaClient<br/>+ WidgetPlan, TopicSampler"]
    SS[("App Group UserDefaults<br/>group.com.temo.wikipedia.newtab")]
    AS[("Application Support JSON<br/>discovery.json, library.json")]
    App --> WC
    Widget --> WC
    App <--> SS
    Widget <--> SS
    App <--> AS
  end

  WP["Wikipedia action API<br/>{lang}.wikipedia.org/w/api.php"]
  WM["Wikimedia image hosts<br/>upload.wikimedia.org"]

  JS -->|"random, category, lookup, parse"| WP
  WC -->|"random, category, lookup"| WP
  App -->|"sections (parse)"| WP
  JS -->|"plates (img tags)"| WM
  Widget -->|"thumbnails (medium widget)"| WM
  App -->|"plates"| WM
```

The two Wikipedia clients are deliberate parallel implementations: the
extension must stay dependency-free and read synchronously from
`localStorage`, while the iOS client is Swift. `Shared/WikipediaClient.swift`
says to keep reject patterns, extract limits and API parameters in step with
`reader.js` and `newtab.js`.

## Chrome extension (`apps/chrome-extension`)

### Manifest

`manifest.json`: Manifest V3, version `2.1.0`, `minimum_chrome_version` 108,
`default_locale` `en`, and `chrome_url_overrides.newtab = newtab.html`. It
declares **no permissions** and no host permissions. Requests use
`origin=*` (CORS), and `localStorage` needs no permission. There is no
service worker and no content script.

### Files

| File | Role |
| --- | --- |
| `newtab.html`, `newtab.css` | Complete static skeleton and styles. JS fills text and attributes only, so first paint has final geometry. Loads scripts in order: `credits.js`, `topics.js`, `reader.js`, `i18n.js`, `newtab.js`. |
| `newtab.js` | Wiring: boot, rendering, settings panel, queue read/write, fetching, saved/recent shelf, Explore panel, image-size selection, pull-down gesture. |
| `reader.js` | Pure logic with no DOM or storage (so it runs under `node:test`): `keepPage` filters, `toEntry`, queue merge and `refill`, history lists, topic member sampling, section picking. Exposed as `window.WikipediaReader`. |
| `topics.js` | The eight curated topics and the Wikipedia API URL builders (`randomURL`, `categoryMembersURL`, `pageLookupURL`, `categorySearchURL`, `sectionsURL`). Exposed as `window.WikipediaTopics`. |
| `i18n.js` | Translates `data-i18n` attributes from `chrome.i18n` before first paint; falls back to `_locales/en` when served outside the extension. |
| `credits.js` | Maps a Wikimedia thumbnail URL to its Commons file page for attribution. |
| `_locales/en`, `_locales/es` | Interface strings (English, Spanish; follows the browser UI language). |
| `fonts/`, `icons/` | Bundled Spectral and IBM Plex Mono (woff2, with OFL notices) and PNG icons. No CDN. |

### Fetching entries

All calls go to `https://{lang}.wikipedia.org/w/api.php` via `fetchJSON`
(`cache: "no-store"`, 12 second timeout).

- **Pure random** (default): one `generator=random` request returns 12
  entries (`FETCH_COUNT`) with extract, description, thumbnail, original
  dimensions, page id and URL.
- **Sections**: for English only, selected topics and custom categories
  (`Category:` titles) are resolved to member ids via `categorymembers`
  (500 per page, following continuation). Member lists are cached under
  `wnt.members` and sampled fairly one topic at a time, then up to 20 ids
  (`LOOKUP_COUNT`) are looked up in one request. Other languages fall back to
  pure random.
- **Custom category search** (settings panel): searches English Wikipedia
  while the user types (minimum two characters).
- **Explore**: on demand only, one `action=parse` request for the current
  article's section headings (up to three shown).

### Filtering and trimming

Filters run at write time, as entries enter the queue (`R.keepPage`): extract
shorter than 300 characters (`MIN_EXTRACT`), disambiguation pages, titles
matching `REJECT_TITLE` (for example "List of ...", season titles), and
descriptions matching `REJECT_DESCRIPTION` (sports seasons, athletes,
elections, stub place and species descriptions). Extracts are trimmed at a
sentence boundary to the entry length setting: brief 340, standard 640, long
1100 characters.

### Storage, queue and preload

All state is in `localStorage` (synchronous reads so the first script turn can
paint). Keys: `wnt.queue`, `wnt.last`, `wnt.settings`, `wnt.stats`,
`wnt.saved`, `wnt.recent`, `wnt.recent.paused`, `wnt.consumed`, `wnt.members`.

- Queue: target 8 entries, refilled in the background when it drops below 4.
  A Web Locks lock (`wnt.refill`) lets one tab refill at a time. `boot()`
  paints from the queue first; only `coldStart()` (first install or empty
  queue) waits on the network. On failure it falls back to the queue, then the
  last entry with a quiet notice.
- Consumed ids (last 100) stop refills from re-queueing read entries.
- History: Previous (back stack of 50), Recent (30, can be paused or cleared),
  Saved (up to 200).
- Preload: plates for the next two queued entries are warmed
  (`PRELOAD_AHEAD`). Image widths snap to the eleven Commons thumbnail widths
  (`STEPS`, 20 to 3840), capped by the original width except for SVGs.
- Settings (`DEFAULT_SETTINGS`): theme (system, light, dark), Wikipedia
  language, entry length, topics and custom categories. Stats count articles
  seen and links opened and stay local.
- Languages: `en, es, de, fr, it, pt, nl, pl, sv, ja`. A fresh install uses
  the browser language when it is in this list.

## iOS app (`apps/ios`)

`project.yml` (XcodeGen) is the source of truth; the `.xcodeproj` is
generated and gitignored. iOS 17.0 minimum, SwiftUI, no third-party
dependencies, English and Spanish string catalogs.

| Target | Bundle id | Sources |
| --- | --- | --- |
| `WikipediaNewTab` (app) | `com.temo.wikipedia.newtab` | `App/`, `Shared/`, `Resources/` |
| `WikipediaWidget` (app extension, embedded in the app) | `com.temo.wikipedia.newtab.widget` | `Widget/`, `Shared/`, `Resources/Fonts` |

Both targets carry the App Group `group.com.temo.wikipedia.newtab`, and the
app registers the URL scheme `wikipedia-newtab`.

### Shared code (`Shared/`, compiled into both targets)

- `WikipediaClient`: API URL builders, filters (same regexes and 300 character
  minimum as the extension), trimming, `fetchArticles` for random or
  category-based selection. Sends a `User-Agent` of `Curiosaria/1.0` with the
  repository URL. Ten languages and the same eight English topics.
- `SharedStore`: App Group `UserDefaults`: settings, a 60-article cache,
  latest article, widget snapshot, widget image files, topic member cache and
  stats.
- `TopicSampler`: category member caching and fair sampling.
- `WidgetPlan`: pure selection and scheduling (12 candidates, up to 4 shown,
  16-article snapshot, 15 minute minimum interval, retry backoff).
- `WidgetPicks`: eight bundled English articles for Lock Screen widgets.
- `Article`, `ArticleSummary`, `ArticleLanguage`, `ArticleRoute`
  (`wikipedia-newtab://article/<edition>/<pageId>` links), `MediaCredit`,
  `Palette` (colors; excluded from logic tests), `PrivacyInfo.xcprivacy`.

### App (`App/`)

`AppStore` is the observable state. `ContentView`, `ArticleReader`,
`PlateViewer` (full-screen image zoom), `LibraryView` (saved and recent),
`SettingsView` and `SafariView` (in-app reading of the full article) are the
screens. `ReaderLogic` holds testable pure logic: discovery pool, library, and
section lookup, persisted as `discovery.json` and `library.json` in
Application Support. Settings and article snapshots go through `SharedStore`.

### Widget (`Widget/`)

An `AppIntentTimelineProvider` with two options: Show Images, and live
articles on the Lock Screen. For Home Screen widgets, each timeline request
fetches candidates itself (no app launch needed), picks up to four, saves them
as the widget snapshot, and reloads after the last entry's interval. Only the
medium widget downloads thumbnails (500 px). On failure it shows the snapshot
and retries with backoff. Rectangular and inline Lock Screen widgets rotate
the bundled picks unless live articles are enabled. Actual refresh times are
controlled by iOS. Settings (language, topics, cadence) are read from the App
Group.

## Data and privacy

- **No backend, accounts, analytics or ads.**
- **Stored locally only**: settings, queue and caches, saved and recent
  entries, and counters. Chrome: `localStorage`. iOS: App Group
  `UserDefaults` and Application Support files (plus widget image files).
- **Network**: only Wikipedia language editions (`*.wikipedia.org` action
  API) and Wikimedia image hosts. Opening an article or the privacy page
  follows normal links to Wikipedia or GitHub. The iOS Settings screen also
  links to the CC BY-SA license page. Requests can reveal language, selected
  topics, article ids and the IP address; custom category search sends typed
  text. See [privacy](privacy.md).
- iOS declares no tracking and no collected data types in its privacy
  manifest (`UserDefaults` access reasons only).

## Testing

| Suite | Command | Notes |
| --- | --- | --- |
| Extension | `npm test` (runs `node --test apps/chrome-extension/*.test.js`) | Covers `reader.js`, `topics.js`, `i18n.js` and locale catalogs. Needs Node only. |
| iOS logic | `scripts/test-ios-logic.sh` | Compiles each `apps/ios/Tests/<Suite>/main.swift` (Language, Media, Reader, Topics, Widget) with `swiftc` against `Shared/*.swift` (minus `Palette.swift`), or `App/ReaderLogic.swift` for Reader. No simulator or signing. Also checks that each catalog key has a Spanish translation. |
| Widget only | the `swiftc` one-liner in the [iOS README](../apps/ios/README.md) | Fast loop for the widget plan tests. |

## Release

There is no `.github/workflows` directory, so no CI runs in this repository;
all checks are run locally. There is also no fastlane lane or Fastfile: the
`apps/ios/fastlane/metadata` folder only holds App Store name and subtitle
text (en-US, es-MX).

- **Chrome Web Store**: `scripts/package-chrome.sh` runs `npm test`,
  syntax-checks the scripts, and zips the runtime files (manifest, HTML, CSS,
  non-test JS, locales, fonts, icons) to `dist/curiosaria-<version>.zip`. The
  ZIP is uploaded manually in the Web Store dashboard.
- **iOS**: `scripts/check-ios-release.sh` makes an unsigned Release archive
  and checks display name, privacy manifests, matching versions and font
  notices. Signed archives, validation and TestFlight upload are manual steps
  in Xcode (Organizer), with the build number raised for each upload (it is
  `CURRENT_PROJECT_VERSION` in `project.yml`). The full steps are in the
  [release checklist](release.md).
