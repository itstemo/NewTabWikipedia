# Curiosaria release checklist

Use **Curiosaria** on the Home Screen and widget. Proposed App Store name — **Curiosaria — Wikipedia™ Reader** (30 characters). Subtitle — **An Atlas of Tangents**. Keep **Curiosaria** as the fallback listing name. Include the Wikimedia guidelines in review notes and be ready to document permission under [Apple sections 5.2.1 and 5.2.2](https://developer.apple.com/app-store/review/guidelines/#intellectual-property). Chrome uses **Curiosaria — Wikipedia™ New Tab**. The [Wikimedia app guidelines](https://foundation.wikimedia.org/wiki/Legal:Wikimedia_Developer_App_Guidelines) allow descriptive use of the content source. Keep Curiosaria first, use the trademark symbol on first mention and avoid any suggestion of endorsement. Keep the existing URL scheme, bundle IDs and widget kind.

## Local checks

- [ ] Run `scripts/package-chrome.sh` with Node, zip and unzip installed. Inspect the ZIP in `dist/`, extract into a fresh directory, and load that directory in Chrome. Verify new tab override, keyboard controls, category search, offline start, multiple tabs and uninstall. Check for tests, source notes or private files in the archive.
- [ ] Run `scripts/check-ios-release.sh` on macOS with Xcode and XcodeGen. This makes a temporary unsigned archive, checks both privacy manifests, matching versions and font notices, and removes the temporary build. The App Group uses 1C8F.1 and the app-local standard defaults fallback uses CA92.1. Review the [declared reasons](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype) whenever storage changes.
- [ ] Test the oldest supported OS and a current device, iPad, VoiceOver, large type, dark mode, offline launch and widget taps from cold and warm app states. Include English and Spanish, images and text-only examples.
- [ ] Review excerpts, file-specific attribution, font notices and [Wikimedia guidance](https://foundation.wikimedia.org/wiki/Legal:Wikimedia_Developer_App_Guidelines). Exclude images with unresolved reuse terms. Review sensitive content on ambient surfaces before enabling public distribution.
- [ ] Verify the live [privacy and support page](privacy.md) after merge. Compare network traffic with the text and store disclosures. Check the public issues link while signed out. Supply any required private contact details in the store dashboards only.

## Individual developer enrollment

- [ ] Register for the [Chrome Web Store](https://developer.chrome.com/docs/webstore/register) using an account you will retain. Complete verification and payment. Upload the reviewed ZIP, confirm the single purpose, publisher identity and data disclosures, and test via restricted distribution before publishing.
- [ ] Enroll as an [individual with Apple](https://developer.apple.com/programs/enroll/). Apple displays the individual’s legal name as seller. Register the app, widget and shared App Group from [project.yml](../apps/ios/project.yml). Assign the same team to both targets and enable the group for both. Keep credentials and signing files outside Git.
- [ ] Increase the build number for each upload. Create a signed archive, inspect the privacy report and entitlements, validate in Organizer and test via TestFlight. Verify widget access to shared data on a device.
- [ ] Complete support and privacy links, age ratings, rights, distribution regions and any applicable trader declarations. Capture current screenshots with cleared content. Submit each store build only after approval from the publisher.
