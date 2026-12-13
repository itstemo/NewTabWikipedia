#!/bin/bash
# Build without credentials. Inspect the actual packaged resources of both targets.
set -euo pipefail
cd "$(dirname "$0")/../apps/ios"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcodegen generate
xcodebuild -quiet -scheme WikipediaNewTab -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$work/build" \
  -archivePath "$work/Curiosaria.xcarchive" CODE_SIGNING_ALLOWED=NO archive
app="$work/Curiosaria.xcarchive/Products/Applications/WikipediaNewTab.app"
for bundle in "$app" "$app/PlugIns/WikipediaWidget.appex"; do
  [[ "$(plutil -extract CFBundleDisplayName raw "$bundle/Info.plist")" == Curiosaria ]]
  plutil -lint "$bundle/PrivacyInfo.xcprivacy"
  plutil -convert xml1 -o "$work/manifest.plist" "$bundle/PrivacyInfo.xcprivacy"
  for reason in 1C8F.1 CA92.1; do
    grep -Fq "<string>$reason</string>" "$work/manifest.plist"
  done
  for key in CFBundleShortVersionString CFBundleVersion; do
    actual=$(plutil -extract "$key" raw "$bundle/Info.plist")
    [[ "$actual" == "$(plutil -extract "$key" raw "$app/Info.plist")" ]]
    echo "$key $actual"
  done
  for file in Resources/Fonts/*-OFL.txt; do
    cmp "$file" "$bundle/$(basename "$file")"
  done
done
