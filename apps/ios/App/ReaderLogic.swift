import Foundation

// Pure, Foundation-only logic behind discovery, the library and Explore.
// Kept free of SwiftUI/UIKit and of the shared Article type so
// apps/ios/Tests/Reader can compile it standalone.

/// Identity that survives across Wikipedia editions — pageIds are per-wiki.
protocol Keyed {
    var stableKey: String { get }
}

/// The settings that change what discovery returns. Sections only apply to
/// English (see WikipediaClient.fetchArticles), so they drop out elsewhere.
enum Edition {
    static func key(language: String, topics: [String], entryLength: String) -> String {
        let sections = language == "en" ? Set(topics).sorted() : []
        return "\(language)|\(sections.joined(separator: ","))|\(entryLength)"
    }
}

// MARK: - Discovery

/// Current article, back stack and per-edition candidate queues. Fetches
/// return a batch; the leftovers are banked here so the next ↻ — even after
/// a relaunch — is served instantly from the queue for the active edition.
struct DiscoveryState<Item: Keyed & Codable>: Codable {
    struct Entry: Codable {
        var item: Item
        var edition: String
    }

    struct Pool: Codable {
        var edition: String
        var items: [Item]
    }

    var current: Entry?
    var previous: [Entry] = []  // oldest first
    var pools: [Pool] = []      // most recently used edition first
    var seen: [String] = []     // oldest first

    static var poolLimit: Int { 36 }
    static var editionLimit: Int { 3 }
    static var previousLimit: Int { 30 }
    static var seenLimit: Int { 300 }

    var canGoBack: Bool { !previous.isEmpty }

    func count(for edition: String) -> Int {
        pools.first { $0.edition == edition }?.items.count ?? 0
    }

    /// Banks fresh candidates, skipping anything already queued, on screen
    /// or recently shown.
    mutating func add(_ items: [Item], to edition: String) {
        guard !items.isEmpty else { return }
        var pool = removePool(edition) ?? Pool(edition: edition, items: [])
        var known = Set(pool.items.map(\.stableKey)).union(seen)
        if let current { known.insert(current.item.stableKey) }
        for item in items where known.insert(item.stableKey).inserted {
            pool.items.append(item)
        }
        pool.items = Array(pool.items.prefix(Self.poolLimit))
        insertPool(pool)
    }

    mutating func take(from edition: String) -> Item? {
        guard var pool = removePool(edition) else { return nil }
        let next = pool.items.isEmpty ? nil : pool.items.removeFirst()
        insertPool(pool)
        return next
    }

    mutating func present(_ item: Item, edition: String, recordHistory: Bool = true) {
        guard recordHistory else {
            current = Entry(item: item, edition: edition)
            return
        }
        if let current {
            previous.append(current)
            previous = Array(previous.suffix(Self.previousLimit))
        }
        current = Entry(item: item, edition: edition)
        seen.removeAll { $0 == item.stableKey }
        seen.append(item.stableKey)
        seen = Array(seen.suffix(Self.seenLimit))
    }

    /// Steps back. The article left behind returns to the head of its
    /// edition's queue, so ↻ brings it straight back.
    mutating func goBack() -> Item? {
        guard let last = previous.popLast() else { return nil }
        if let current {
            var pool = removePool(current.edition) ?? Pool(edition: current.edition, items: [])
            pool.items.removeAll { $0.stableKey == current.item.stableKey }
            pool.items.insert(current.item, at: 0)
            insertPool(pool)
        }
        current = last
        return last.item
    }

    /// Clearing history also clears the trail discovery keeps.
    mutating func forgetPast() {
        previous.removeAll()
        seen.removeAll()
    }

    private mutating func removePool(_ edition: String) -> Pool? {
        guard let index = pools.firstIndex(where: { $0.edition == edition }) else { return nil }
        return pools.remove(at: index)
    }

    private mutating func insertPool(_ pool: Pool) {
        pools.insert(pool, at: 0)
        pools = Array(pools.prefix(Self.editionLimit))
    }
}

// MARK: - Library

/// Local bookmarks and recent history. Never leaves the device.
struct Library<Item: Keyed & Codable>: Codable {
    struct Visit: Codable, Identifiable {
        var item: Item
        var date: Date
        var id: String { item.stableKey }
    }

    var saved: [Item] = []    // newest first
    var history: [Visit] = [] // newest first
    var historyPaused = false

    static var historyLimit: Int { 200 }

    func isSaved(_ item: Item) -> Bool {
        saved.contains { $0.stableKey == item.stableKey }
    }

    mutating func toggleSaved(_ item: Item) {
        if isSaved(item) {
            saved.removeAll { $0.stableKey == item.stableKey }
        } else {
            saved.insert(item, at: 0)
        }
    }

    /// Returns false when nothing changed (history paused).
    @discardableResult
    mutating func record(_ item: Item, at date: Date) -> Bool {
        guard !historyPaused else { return false }
        history.removeAll { $0.item.stableKey == item.stableKey }
        history.insert(Visit(item: item, date: date), at: 0)
        history = Array(history.prefix(Self.historyLimit))
        return true
    }

    mutating func clearHistory() {
        history.removeAll()
    }
}

// MARK: - Explore

/// The real sections of an entry, from the parse API, as deep links into
/// the full article. Fetched only when the reader asks to explore.
enum SectionLinks {
    struct Section: Equatable, Identifiable {
        let title: String
        let url: URL
        var id: URL { url }
    }

    /// Apparatus, not reading — skipped where the English names are used.
    static let skipped: Set<String> = [
        "references", "notes", "external links", "further reading",
        "bibliography", "sources", "citations", "footnotes",
    ]

    /// The article URL's host carries the edition, so the request goes to
    /// the same wiki the pageId belongs to.
    static func requestURL(articleURL: URL, pageId: Int) -> URL? {
        guard articleURL.scheme == "https",
              let host = articleURL.host, host.hasSuffix(".wikipedia.org")
        else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/w/api.php"
        components.queryItems = [
            URLQueryItem(name: "action", value: "parse"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "formatversion", value: "2"),
            URLQueryItem(name: "pageid", value: String(pageId)),
            URLQueryItem(name: "prop", value: "sections"),
        ]
        return components.url
    }

    private struct Response: Decodable {
        struct Parse: Decodable { let sections: [Raw] }
        struct Raw: Decodable {
            let toclevel: Int
            let line: String
            let anchor: String
        }
        let parse: Parse?
    }

    /// Top-level sections only. Throws on API errors so the UI can retry.
    static func sections(from data: Data, articleURL: URL) throws -> [Section] {
        guard let raw = try JSONDecoder().decode(Response.self, from: data).parse?.sections
        else { throw URLError(.cannotParseResponse) }
        return raw.compactMap { section in
            guard section.toclevel == 1, !section.anchor.isEmpty else { return nil }
            let title = plainText(section.line)
            guard !title.isEmpty, !skipped.contains(title.lowercased()) else { return nil }
            var components = URLComponents(url: articleURL, resolvingAgainstBaseURL: false)
            components?.fragment = section.anchor
            return components?.url.map { Section(title: title, url: $0) }
        }
    }

    /// Section titles can carry inline markup (<i>, <sup>) and entities.
    static func plainText(_ html: String) -> String {
        var text = html.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        for (entity, character) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
                                    ("&#39;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Loading

enum LoadFailure {
    /// Cancellation is not failure — a superseded load must not mark the
    /// image or section list as broken.
    static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}

// MARK: - Persistence

/// App-local JSON files in Application Support. Deliberately not the App
/// Group: the widget keeps its own storage and never reads these.
enum LocalFile {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static func load<T: Decodable>(_ name: String, in directory: URL = directory) -> T? {
        let url = directory.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            // Keep unreadable data (e.g. after a model change) aside rather
            // than letting the next save overwrite someone's bookmarks.
            let aside = directory.appendingPathComponent(name + ".unreadable")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: url, to: aside)
            return nil
        }
    }

    static func save<T: Encodable>(_ value: T, _ name: String, in directory: URL = directory) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appendingPathComponent(name), options: .atomic)
    }
}
