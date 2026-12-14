# Curiosaria for iOS

Native SwiftUI app + WidgetKit extension. No third-party dependencies.

```text
App/        SwiftUI app — article view, plate zoom, in-app Safari, settings, stats
Widget/     WidgetKit extension — Home Screen and Lock Screen widgets
Shared/     Wikipedia client, filters, App Group store (compiled into both targets)
Resources/  Spectral + IBM Plex Mono (TTF), asset catalog
project.yml XcodeGen spec — the source of truth for the project
```

Feature map, matching the extension: refresh is the ↻ button or
pull-to-refresh; the plate zooms full-screen on tap (pinch + double-tap);
"Read the full entry" opens in an in-app Safari sheet with reader mode;
settings control appearance, language, sections, entry length and widget
cadence; progress counters live at the bottom of Settings.

## Setup

The `.xcodeproj` is generated and gitignored:

```bash
brew install xcodegen
xcodegen generate
open WikipediaNewTab.xcodeproj
```

Build and run the `WikipediaNewTab` scheme in a simulator or on a device.
The `WikipediaWidget` scheme runs the extension directly (choose the widget
host when prompted) if you want to iterate on the widget alone.

Requires Xcode 16+ and iOS 17+. Simulator builds need no signing; device and
App Store builds need a development team set on both targets
(`DEVELOPMENT_TEAM` in `project.yml` or Signing in Xcode).

## How the widget stays fresh

The Home Screen widget requests 12 random candidates and schedules up to four eligible articles, allowing the last article a full interval. The system controls actual refresh timing. On failure a cached article can cover a retry with bounded backoff. Only the medium widget downloads pictures. Turn off Show Images in Edit Widget to disable these.

The rectangular and inline Lock Screen widgets rotate eight bundled English picks by default. Enable live articles in Edit Widget to follow the app's edition and topics. Live content may contain sensitive subjects.

The app and widget share preferences and article snapshots through `group.com.temo.wikipedia.newtab`. Taps use `wikipedia-newtab://article/<edition>/<pageId>`. The reader accepts older ID-only URLs and can fetch missing entries. The widget snapshot is separate from the 60-item app cache.

Run the pure widget tests from this folder on macOS.

```sh
swiftc $(find Shared -name "*.swift" ! -name Palette.swift) Tests/Widget/main.swift -o /tmp/widget-tests && /tmp/widget-tests
```

## Design

Barbechero tokens (see `docs/design-system.md`): paper `#F7F5EE`, ink
`#211D17` carried by alpha, a single terracotta accent `#9D5035`, Spectral
for text and IBM Plex Mono for labels. `Shared/Palette.swift` holds both
schemes; dark is a derived relationship since the manual is print-only.

## Languages

The interface is English (base) and Spanish, in String Catalogs:
`App/Localizable.xcstrings` and `Widget/Localizable.xcstrings`. iOS picks
the language from the phone or the per-app Language row in Settings. The
in-app "Article language" picker is separate; a fresh install defaults it to
the phone's language when that is one of `WikipediaClient.languages`
(`Shared/ArticleLanguage.swift`). `scripts/test-ios-logic.sh` checks every
catalog key has a Spanish translation. App Store text for Spanish lives in
`fastlane/metadata/es-MX`.
