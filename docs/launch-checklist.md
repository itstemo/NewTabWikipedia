# Curiosaria launch tracker

A checked box records work verified on the linked draft branch. Public release still requires merging and testing the combined build. See [store and device checks](release.md) for the full procedure.

PRs #14–16 have merged. The remaining drafts target master directly. The combined checkout used for testing is local.

## 1. Release setup · [PR #13](https://github.com/itstemo/NewTabWikipedia/pull/13)

- [x] Use Curiosaria and the subtitle An Atlas of Tangents and preserve installed identifiers.
- [x] Include privacy manifests and font licenses in both native bundles.
- [x] Inspect an unsigned device archive for matching versions and resources.
- [x] Build a Chrome ZIP, run helper tests and validate ZIP integrity.
- [x] Draft privacy, support and individual enrollment guidance.
- [ ] Confirm name availability and verify the public privacy URL after merge.

## Image sources · [PR #14](https://github.com/itstemo/NewTabWikipedia/pull/14)

- [x] Link Chrome plates and the native zoom viewer to Commons file credits.
- [x] Check thumbnail and original URL handling with Swift and Node fixtures.
- [ ] Confirm credit requirements for each supported license, including widgets.

## 2. Chrome · [PR #17](https://github.com/itstemo/NewTabWikipedia/pull/17)

- [x] Handle offline startup, retries, overlapping refills and settings changes.
- [x] Add local saves, recent entries, Previous and section discovery.
- [x] Exercise the unpacked extension in a clean browser profile.

## 3. iOS reader · [PR #16](https://github.com/itstemo/NewTabWikipedia/pull/16)

- [x] Keep the restored article stable and reuse fetched candidates offline.
- [x] Add local saves, history and consistent actions from widget links.
- [x] Add image retry handling and verify the reader on a simulator.
- [ ] Exercise failed and cancelled image downloads on a device.

## 4. Widget · [PR #15](https://github.com/itstemo/NewTabWikipedia/pull/15)

- [x] Resolve exact articles across editions and cache eviction.
- [x] Test timeline scheduling, retry backoff and thumbnail sizing in Swift.
- [x] Add rectangular and inline Lock Screen discovery with offline English picks.
- [ ] Test gallery layouts and migration from the old static widget on a device.

## 5. Combined build and publishing

- [x] Test the combined branches, including both packaged products.
- [ ] Review content suitability, image rights and final disclosures.
- [ ] Enroll as an individual with Apple and the Chrome Web Store.
- [ ] Check real device signing, App Group sharing, widget interactions, accessibility and offline behavior.
- [ ] Prepare screenshots, complete store forms, test via limited distribution and obtain publisher sign-off.

## Verification record

- The combined ZIP passed integrity checks and 23 Node tests. A clean Chromium profile with mocked responses exercised empty offline startup, retry, R, Previous, Save, Recent, Explore and saved-item persistence.
- The combined unsigned archive contained both privacy manifests and both font notices, with matching app and widget versions.
- The reader suite passed 60 checks. Swift widget and media fixtures passed. A temporary XCUITest on an iPhone 17 Pro simulator running iOS 26.5 opened the Bicycle widget URL, saved it and found it in Library. This exercises the URL handoff only. Widget gallery placement and physical device checks remain open.
- Run `scripts/package-chrome.sh`, `scripts/test-ios-logic.sh` and `scripts/check-ios-release.sh` from the combined checkout to repeat the package and logic checks.

## After launch

- [ ] Compare illustrated layouts and curated topic suggestions with the default feed.
- [ ] Test an optional on-device explanation against source section links, including unsupported languages and devices.
