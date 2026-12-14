import Foundation

/// Everything the app and the widget extension share, persisted in the App
/// Group container. The widget reads settings and the article cache; the app
/// writes both.
enum SharedStore {
    static let appGroup = "group.com.temo.wikipedia.newtab"

    private static var defaults: UserDefaults {
        guard let suite = UserDefaults(suiteName: appGroup) else {
            // Falling back to .standard keeps the app alive but silently
            // kills sharing — the widget sees nothing. Fail loudly in debug.
            assertionFailure("App Group \(appGroup) unavailable — check entitlements")
            return .standard
        }
        return suite
    }

    // MARK: Settings

    struct Settings: Codable {
        var theme: String = "system"        // system | light | dark
        var language: String = "en"
        var topics: [String] = []           // curated topic ids; en only
        var entryLength: String = "standard" // brief | standard | long
        var refreshMinutes: Int = 360       // widget cadence
    }

    /// Settings as saved. Only an install that has never stored anything
    /// gets the phone's language as its article edition; a saved choice,
    /// unreadable saved data, or a pre-settings install that already has
    /// content is never second-guessed.
    static func loadSettings() -> Settings {
        guard let data = defaults.data(forKey: "settings") else {
            return hasPriorUse ? Settings() : freshSettings()
        }
        return (try? JSONDecoder().decode(Settings.self, from: data)) ?? Settings()
    }

    static func freshSettings(preferredLanguages: [String] = Locale.preferredLanguages) -> Settings {
        var settings = Settings()
        settings.language = ArticleLanguage.defaultCode(preferred: preferredLanguages)
        return settings
    }

    /// Whether an earlier build already used this container without ever
    /// saving settings (its edition was the "en" default).
    private static var hasPriorUse: Bool {
        ["latestArticle", "articleCache", "stats"]
            .contains { defaults.object(forKey: $0) != nil }
    }

    /// Writes the first-run settings so the app and the widget agree on the
    /// edition from then on, whatever per-app language either one runs in.
    static func persistFreshSettings(_ settings: Settings) {
        guard defaults.data(forKey: "settings") == nil, !hasPriorUse else { return }
        saveSettings(settings)
    }

    static func saveSettings(_ settings: Settings) {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: "settings")
        }
    }

    // MARK: Article cache

    /// Articles keyed by edition + pageId ("en:819"; older builds wrote bare
    /// "819") so a tap can resolve its article later. Capped — the cache is a
    /// lookup table, not a history. `articleCacheOrder` tracks recency;
    /// dictionary order is arbitrary. The widget keeps its own snapshot
    /// (below), so eviction here never strands a live widget.
    static func cacheArticle(_ article: Article) {
        var cache = articleCache()
        var order = defaults.stringArray(forKey: "articleCacheOrder") ?? []
        let key = article.key
        cache.removeValue(forKey: String(article.pageId)) // superseded legacy key
        cache[key] = article
        order.removeAll { $0 == key }
        order.append(key)
        while cache.count > 60, let oldest = order.first {
            cache.removeValue(forKey: oldest)
            order.removeFirst()
        }
        while cache.count > 60 {
            // Entries written before the order list existed
            guard let orphan = cache.keys.first(where: { !order.contains($0) }) else { break }
            cache.removeValue(forKey: orphan)
        }
        if let data = try? JSONEncoder().encode(cache) {
            defaults.set(data, forKey: "articleCache")
            defaults.set(order, forKey: "articleCacheOrder")
        }
    }

    /// Any edition — prefer `cachedArticle(edition:pageId:)` or `resolveArticle`.
    static func cachedArticle(pageId: Int) -> Article? {
        let cache = articleCache()
        return cache[String(pageId)] ?? cache.values.first { $0.pageId == pageId }
    }

    static func cachedArticle(edition: String, pageId: Int) -> Article? {
        ArticleRoute(edition: edition, pageId: pageId)
            .match(in: Array(articleCache().values), preferredEdition: edition)
    }

    /// Resolves a deep link from everything stored locally: the widget
    /// snapshot first (it's what widgets display), then the app cache, then
    /// the latest article. Nil means the caller should fetch.
    static func resolveArticle(_ route: ArticleRoute, preferredEdition: String) -> Article? {
        let pool = loadWidgetSnapshot() + Array(articleCache().values) + [loadLatest()].compactMap { $0 }
        return route.match(in: pool + WidgetPicks.articles, preferredEdition: preferredEdition)
    }

    private static func articleCache() -> [String: Article] {
        guard let data = defaults.data(forKey: "articleCache"),
              let cache = try? JSONDecoder().decode([String: Article].self, from: data)
        else { return [:] }
        return cache
    }

    /// The most recent article, for cold starts and offline fallback.
    static func loadLatest() -> Article? {
        guard let data = defaults.data(forKey: "latestArticle") else { return nil }
        return try? JSONDecoder().decode(Article.self, from: data)
    }

    static func saveLatest(_ article: Article) {
        if let data = try? JSONEncoder().encode(article) {
            defaults.set(data, forKey: "latestArticle")
        }
    }

    // MARK: Widget snapshot

    /// The widget's own record of what it scheduled — independent of the
    /// app's evictable cache — used for taps, gallery snapshots and offline
    /// fallback. Most relevant first (see `WidgetPlan.mergeSnapshot`).
    static func loadWidgetSnapshot() -> [Article] {
        guard let data = defaults.data(forKey: "widgetSnapshot"),
              let articles = try? JSONDecoder().decode([Article].self, from: data)
        else { return [] }
        return articles
    }

    /// Records a freshly scheduled batch and prunes plate images for
    /// articles that fell out of the snapshot.
    static func recordWidgetBatch(_ batch: [Article]) {
        let snapshot = WidgetPlan.mergeSnapshot(batch, into: loadWidgetSnapshot())
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: "widgetSnapshot")

        guard let directory = widgetImageDirectory,
              let files = try? FileManager.default.contentsOfDirectory(atPath: directory.path)
        else { return }
        let keep = Set(snapshot.map { imageFileName($0.key) })
        for name in files where !keep.contains(name) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// Downsampled plate image stored alongside the snapshot.
    static func widgetImageData(for article: Article) -> Data? {
        guard let file = widgetImageDirectory?.appendingPathComponent(imageFileName(article.key))
        else { return nil }
        return try? Data(contentsOf: file)
    }

    static func saveWidgetImageData(_ data: Data, for article: Article) {
        guard let file = widgetImageDirectory?.appendingPathComponent(imageFileName(article.key))
        else { return }
        try? data.write(to: file, options: .atomic)
    }

    /// Consecutive failed widget fetches, for retry backoff.
    static var widgetFailures: Int {
        get { defaults.integer(forKey: "widgetFailures") }
        set { defaults.set(newValue, forKey: "widgetFailures") }
    }

    private static var widgetImageDirectory: URL? {
        guard let container = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)
        else { return nil }
        let directory = container.appendingPathComponent("WidgetImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func imageFileName(_ key: String) -> String {
        key.replacingOccurrences(of: ":", with: "_")
    }

    // MARK: Section members

    /// Member page ids per edition and category (see `TopicSampler`), shared
    /// so the app and the widget refetch a category at most every few hours.
    static func loadTopicMembers() -> [String: TopicSampler.MemberList] {
        guard let data = defaults.data(forKey: "topicMembers"),
              let cache = try? JSONDecoder().decode([String: TopicSampler.MemberList].self, from: data)
        else { return [:] }
        return cache
    }

    /// Merges freshly fetched lists over what is stored now (the other
    /// process may have written since this one read) and prunes.
    static func saveTopicMembers(_ fetched: [String: TopicSampler.MemberList], now: Date = .now) {
        let merged = TopicSampler.prune(TopicSampler.merge(fetched, into: loadTopicMembers()), now: now)
        if let data = try? JSONEncoder().encode(merged) {
            defaults.set(data, forKey: "topicMembers")
        }
    }

    // MARK: Stats

    struct Stats: Codable {
        var articles: Int = 0
        var opened: Int = 0
    }

    static func loadStats() -> Stats {
        guard let data = defaults.data(forKey: "stats"),
              let stats = try? JSONDecoder().decode(Stats.self, from: data)
        else { return Stats() }
        return stats
    }

    static func bumpStat(_ keyPath: WritableKeyPath<Stats, Int>) {
        var stats = loadStats()
        stats[keyPath: keyPath] += 1
        if let data = try? JSONEncoder().encode(stats) {
            defaults.set(data, forKey: "stats")
        }
    }
}
