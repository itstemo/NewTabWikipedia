// Tests for the article-language default and the interface string catalogs.
// Run from the repo root with scripts/test-ios-logic.sh (the catalog checks
// read App/ and Widget/ relative to apps/ios, which the script cd's into).

import Foundation

var failures = 0
var checks = 0

func check(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    checks += 1
    if !condition() {
        failures += 1
        print("FAIL line \(line): \(message)")
    }
}

// MARK: Default article language

let supported = WikipediaClient.languages.map(\.code)
check(supported.contains("es") && supported.contains("en"), "supported editions include en and es")

func pick(_ preferred: [String]) -> String { ArticleLanguage.defaultCode(preferred: preferred) }

check(pick(["en-US"]) == "en", "English phone")
check(pick(["es-MX"]) == "es", "Mexican Spanish phone")
check(pick(["es"]) == "es", "bare es")
check(pick(["es-419", "en-US"]) == "es", "Latin American Spanish")
check(pick(["pt_BR"]) == "pt", "underscore identifiers")
check(pick(["ja-JP"]) == "ja", "Japanese")
check(pick(["DE-de"]) == "de", "case-insensitive")
check(pick(["sv-SE", "en"]) == "sv", "first preference wins")
check(pick(["ko-KR"]) == "en", "unsupported language falls back to en")
check(pick(["zh-Hans-CN"]) == "en", "Chinese is not an edition here")
check(pick(["ko-KR", "fr-FR"]) == "fr", "skips unsupported preferences")
check(pick([]) == "en", "no preferences")
check(pick([""]) == "en", "empty identifier")
check(pick(["es-MX"], ) == ArticleLanguage.defaultCode(preferred: ["es-MX"], supported: supported), "defaults to catalog")
check(ArticleLanguage.defaultCode(preferred: ["es-MX"], supported: ["en"]) == "en", "respects a narrower supported list")

check(SharedStore.freshSettings(preferredLanguages: ["es-MX"]).language == "es", "fresh settings follow the phone")
check(SharedStore.freshSettings(preferredLanguages: ["ko"]).language == "en", "fresh settings fall back")
let fresh = SharedStore.freshSettings(preferredLanguages: ["es"])
check(fresh.theme == "system" && fresh.topics.isEmpty && fresh.entryLength == "standard"
      && fresh.refreshMinutes == 360, "only the language differs from the defaults")

// Saved settings are decoded as written; the phone's language is not consulted.
let saved = #"{"theme":"dark","language":"en","topics":["physics"],"entryLength":"long","refreshMinutes":60}"#
let decoded = try! JSONDecoder().decode(SharedStore.Settings.self, from: Data(saved.utf8))
check(decoded.language == "en" && decoded.topics == ["physics"], "saved settings are untouched")
check(SharedStore.Settings().language == "en", "the struct default stays en for unreadable data")

// MARK: String catalogs

struct Catalog {
    let path: String
    let strings: [String: [String: Any]]
}

func loadCatalog(_ path: String) -> Catalog {
    guard let data = FileManager.default.contents(atPath: path),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let strings = root["strings"] as? [String: [String: Any]]
    else {
        check(false, "\(path) is readable")
        return Catalog(path: path, strings: [:])
    }
    check(root["sourceLanguage"] as? String == "en", "\(path) source language is en")
    return Catalog(path: path, strings: strings)
}

/// Every string unit under a localization (plain or inside plural variations).
func units(_ localization: [String: Any]) -> [[String: Any]] {
    if let unit = localization["stringUnit"] as? [String: Any] { return [unit] }
    if let plural = (localization["variations"] as? [String: Any])?["plural"] as? [String: [String: Any]] {
        return plural.values.compactMap { $0["stringUnit"] as? [String: Any] }
    }
    return []
}

for catalog in [loadCatalog("App/Localizable.xcstrings"), loadCatalog("Widget/Localizable.xcstrings")] {
    check(!catalog.strings.isEmpty, "\(catalog.path) has strings")
    for (key, entry) in catalog.strings {
        let localizations = entry["localizations"] as? [String: [String: Any]] ?? [:]
        guard let es = localizations["es"] else {
            check(false, "\(catalog.path): \"\(key)\" has no es translation")
            continue
        }
        let found = units(es)
        check(!found.isEmpty, "\(catalog.path): \"\(key)\" es has no string unit")
        for unit in found {
            check(unit["state"] as? String == "translated", "\(catalog.path): \"\(key)\" es is not marked translated")
            check(!((unit["value"] as? String) ?? "").isEmpty, "\(catalog.path): \"\(key)\" es is empty")
        }
        if let plural = (es["variations"] as? [String: Any])?["plural"] as? [String: Any] {
            check(plural["one"] != nil && plural["other"] != nil, "\(catalog.path): \"\(key)\" es needs one and other")
        }
        // Placeholders must survive translation.
        if !key.contains("%"), let value = found.first?["value"] as? String {
            check(!value.contains("%"), "\(catalog.path): \"\(key)\" es adds a placeholder")
        }
        if key.contains("%@"), let value = found.first?["value"] as? String {
            check(value.contains("%@"), "\(catalog.path): \"\(key)\" es drops %@")
        }
    }
}

// Visible strings must be in the catalog: scan the Swift sources for literal
// keys passed to the SwiftUI views and modifiers that localize them.
let appCatalog = loadCatalog("App/Localizable.xcstrings")
let widgetCatalog = loadCatalog("Widget/Localizable.xcstrings")

func literals(in path: String, pattern: String) -> [String] {
    guard let source = try? String(contentsOfFile: path, encoding: .utf8),
          let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    let range = NSRange(source.startIndex..., in: source)
    return regex.matches(in: source, range: range).compactMap { match in
        Range(match.range(at: 1), in: source).map { String(source[$0]) }
    }
}

let callers = #"(?:Text|Button|Picker|Link|DisclosureGroup|Toggle|\.navigationTitle|\.accessibilityLabel|\.accessibilityHint|\.accessibilityValue|LocalizedStringKey|String\(localized:|heading|empty|stat|label|iconButton\([^)]*label:|note|one:|other:|\.configurationDisplayName|\.description|@Parameter\(title:|IntentDescription)\(?\s*"((?:[^"\\]|\\.)*)""#
let interpolation = try! NSRegularExpression(pattern: #"\\\([^)]*\)"#)

func normalize(_ literal: String) -> [String] {
    guard literal.contains("\\(") else { return [literal] }
    let range = NSRange(literal.startIndex..., in: literal)
    return ["%@", "%lld"].map { interpolation.stringByReplacingMatches(in: literal, range: range, withTemplate: $0) }
}

let sources = (try? FileManager.default.contentsOfDirectory(atPath: "App"))?
    .filter { $0.hasSuffix(".swift") }.map { "App/\($0)" } ?? []
var scanned = 0
for path in sources + ["Widget/WikipediaWidget.swift"] {
    let catalog = path.hasPrefix("Widget") ? widgetCatalog : appCatalog
    for literal in literals(in: path, pattern: callers) {
        // Glyphs (→ ×) and bare interpolations carry nothing to translate.
        let bare = interpolation.stringByReplacingMatches(
            in: literal, range: NSRange(literal.startIndex..., in: literal), withTemplate: "")
        guard bare.contains(where: \.isLetter) else { continue }
        scanned += 1
        let keys = normalize(literal)
        check(keys.contains { catalog.strings[$0] != nil } || catalog.strings[literal] != nil,
              "\(path): \"\(literal)\" is not in the catalog")
    }
}
check(scanned > 40, "the source scan found the interface strings (\(scanned))")

// Section labels are looked up by their English name.
for topic in WikipediaClient.topics {
    check(appCatalog.strings[topic.label] != nil, "topic \"\(topic.label)\" is in the catalog")
}

print(failures == 0 ? "Language tests passed — \(checks) checks" : "\(failures) failure(s) in \(checks) checks")
exit(failures == 0 ? 0 : 1)
