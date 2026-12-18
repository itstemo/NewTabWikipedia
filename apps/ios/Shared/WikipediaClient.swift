import Foundation

/// Port of the filter and request logic shared with the Chrome extension
/// (apps/chrome-extension/newtab.js). Keep the reject patterns and extract
/// limits in step — they exist to keep sports seasons, election tables and
/// one-line stubs out of the feed.
enum WikipediaClient {
    static let minExtract = 300

    static let entryLengths: [String: Int] = [
        "brief": 340, "standard": 640, "long": 1100,
    ]

    /// Curated sections — real English Wikipedia category titles.
    static let topics: [(id: String, label: String, category: String)] = [
        ("physics", "Physics", "Category:Physics"),
        ("history", "History", "Category:History"),
        ("mathematics", "Mathematics", "Category:Mathematics"),
        ("technology", "Technology", "Category:Technology"),
        ("geography", "Geography", "Category:Geography"),
        ("art", "Art", "Category:Art"),
        ("music", "Music", "Category:Music"),
        ("literature", "Literature", "Category:Literature"),
    ]

    static let languages: [(code: String, label: String)] = [
        ("en", "English"), ("es", "Español"), ("de", "Deutsch"),
        ("fr", "Français"), ("it", "Italiano"), ("pt", "Português"),
        ("nl", "Nederlands"), ("pl", "Polski"), ("sv", "Svenska"),
        ("ja", "日本語"),
    ]

    static let rejectDescription = try! NSRegularExpression(
        pattern: #"\b(sports? season|football season|association football|footballer|cricketer|baseball player|basketball player|ice hockey player|rugby|olympic|election|census-designated|unincorporated community|village in|commune in|genus of|species of (moth|fly|beetle|snail))\b"#,
        options: .caseInsensitive)

    static let rejectTitle = try! NSRegularExpression(
        pattern: #"^(List of|\d{4}[–-]\d{2,4} |\d{4} (FIFA|UEFA|NCAA|Summer|Winter))"#,
        options: .caseInsensitive)

    static func apiBase(language: String) -> String {
        "https://\(language).wikipedia.org/w/api.php"
    }

    static func randomURL(language: String, limit: Int = 12) -> URL {
        components(language: language, query: [
            "action": "query", "format": "json", "formatversion": "2", "origin": "*",
            "generator": "random", "grnnamespace": "0", "grnlimit": "\(limit)",
            "prop": "extracts|pageimages|description|info|pageprops", "ppprop": "disambiguation",
            "exintro": "1", "explaintext": "1", "exsentences": "5", "exlimit": "max",
            "piprop": "thumbnail|original", "pithumbsize": "900", "inprop": "url",
        ])
    }

    /// Direct article members of one category, ids only. Pass the previous
    /// response's `continue.cmcontinue` to read the next page.
    static func categoryMembersURL(category: String, language: String, limit: Int = 500, continuation: String? = nil) -> URL {
        var query = [
            "action": "query", "format": "json", "formatversion": "2", "origin": "*",
            "list": "categorymembers", "cmtitle": category,
            "cmnamespace": "0", "cmtype": "page", "cmprop": "ids", "cmlimit": "\(limit)",
        ]
        if let continuation { query["cmcontinue"] = continuation }
        return components(language: language, query: query)
    }

    static func pageLookupURL(pageIds: [Int], language: String) -> URL {
        components(language: language, query: [
            "action": "query", "format": "json", "formatversion": "2", "origin": "*",
            "pageids": pageIds.map(String.init).joined(separator: "|"),
            "prop": "extracts|pageimages|description|info|pageprops", "ppprop": "disambiguation",
            "exintro": "1", "explaintext": "1", "exsentences": "5", "exlimit": "max",
            "piprop": "thumbnail|original", "pithumbsize": "900", "inprop": "url",
        ])
    }

    private static func components(language: String, query: [String: String]) -> URL {
        var c = URLComponents(string: apiBase(language: language))!
        c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c.url!
    }

    private static func fetch(_ url: URL) async throws -> WikiQueryResponse {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Curiosaria/1.0 (https://github.com/itstemo/NewTabWikipedia)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(WikiQueryResponse.self, from: data)
    }

    static func keep(_ page: WikiQueryResponse.Page) -> Bool {
        guard page.pageprops?.disambiguation == nil, let title = page.title, let extract = page.extract,
              extract.trimmingCharacters(in: .whitespaces).count >= minExtract,
              page.fullurl != nil else { return false }
        if matches(rejectTitle, in: title) { return false }
        if let description = page.description, matches(rejectDescription, in: description) {
            return false
        }
        return true
    }

    private static func matches(_ regex: NSRegularExpression, in text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    static func trim(_ text: String, to maxLength: Int) -> String {
        let clean = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard clean.count > maxLength else { return clean }
        let cut = String(clean.prefix(maxLength))
        // One character past the cut, so a full stop that just fits still
        // counts when the limit falls on the space after it.
        let ahead = String(clean.prefix(maxLength + 1))
        let spaced = [". ", "? ", "! "].compactMap { ahead.range(of: $0, options: .backwards)?.lowerBound }
            .map { ahead.distance(from: ahead.startIndex, to: $0) }
        // Japanese ends sentences with 。！？ and no space after them.
        let japanese = ["。", "！", "？"].compactMap { cut.range(of: $0, options: .backwards)?.lowerBound }
            .map { cut.distance(from: cut.startIndex, to: $0) }
        if let stop = (spaced + japanese).max(), stop > Int(Double(maxLength) * 0.5) {
            return String(cut.prefix(stop + 1))
        }
        return cut.trimmingCharacters(in: .whitespaces) + "…"
    }

    /// `filtered: false` skips the feed filters — for resolving a specific
    /// page the user already chose (a deep link), not for discovery.
    static func toArticle(_ page: WikiQueryResponse.Page, entryLength: String = "standard", filtered: Bool = true) -> Article? {
        guard !filtered || keep(page),
              let pageId = page.pageid,
              let title = page.title?.trimmingCharacters(in: .whitespaces),
              let urlString = page.fullurl, let url = URL(string: urlString)
        else { return nil }
        return Article(
            pageId: pageId,
            title: title,
            description: page.description?.trimmingCharacters(in: .whitespaces) ?? "",
            extract: trim(page.extract ?? "", to: entryLengths[entryLength] ?? 640),
            url: url,
            imageURL: imageSource(page).flatMap(URL.init(string:)).flatMap {
                MediaCredit.filePage(for: $0) == nil ? nil : $0
            }
        )
    }

    /// Originals can be multi-megapixel scans — only fall back to one when
    /// it's a sane size; the thumbnail (a capped derivative) is preferred.
    private static func imageSource(_ page: WikiQueryResponse.Page) -> String? {
        if let source = page.thumbnail?.source { return source }
        guard let original = page.original, (original.width ?? .max) <= 1600
        else { return nil }
        return original.source
    }

    /// One known page — recovers deep links whose article is no longer cached.
    static func fetchArticle(pageId: Int, language: String, entryLength: String = "standard") async throws -> Article? {
        guard ArticleRoute.isValidEdition(language) else { return nil }
        let pages = try await fetch(pageLookupURL(pageIds: [pageId], language: language)).query?.pages ?? []
        return pages.first { $0.pageid == pageId }
            .flatMap { toArticle($0, entryLength: entryLength, filtered: false) }
    }

    /// One batch of usable articles honoring the user's settings. Curated
    /// sections are English categories, so other languages draw pure random.
    /// With sections, `limit` ids (at most 20, the extract cap) are sampled
    /// fairly across the chosen topics from cached member lists; a topic whose
    /// request fails sits out instead of failing the batch.
    static func fetchArticles(settings: SharedStore.Settings, limit: Int = 12) async throws -> [Article] {
        let language = settings.language
        let categories = language == "en"
            ? settings.topics.compactMap { id in topics.first { $0.id == id }?.category }
            : []

        let pages: [WikiQueryResponse.Page]
        if categories.isEmpty {
            pages = try await fetch(randomURL(language: language, limit: limit)).query?.pages ?? []
        } else {
            let lists = await topicMembers(categories: categories, language: language)
            guard lists.contains(where: { $0 != nil }) else { throw URLError(.cannotLoadFromNetwork) }
            let ids = TopicSampler.sample(lists, count: min(limit, TopicSampler.lookupLimit))
            guard !ids.isEmpty else { return [] }
            let found = try await fetch(pageLookupURL(pageIds: ids, language: language)).query?.pages ?? []
            pages = TopicSampler.ordered(found, by: ids, id: \.pageid)
        }
        return pages.compactMap { toArticle($0, entryLength: settings.entryLength) }
    }

    /// Member ids per category, in order: cached while fresh, otherwise
    /// fetched (following continuation); a failed fetch falls back to a
    /// stale list, else nil. The cache is shared with the widget.
    static func topicMembers(categories: [String], language: String, now: Date = .now) async -> [[Int]?] {
        let cache = SharedStore.loadTopicMembers()
        let results = await withTaskGroup(of: (Int, TopicSampler.MemberList?, Bool).self) { group in
            for (index, category) in categories.enumerated() {
                let cached = cache[TopicSampler.cacheKey(language: language, category: category)]
                group.addTask {
                    if TopicSampler.isFresh(cached, now: now) { return (index, cached, false) }
                    if let ids = try? await loadMembers(category: category, language: language) {
                        return (index, .init(ids: ids, fetchedAt: now), true)
                    }
                    return (index, TopicSampler.isUsable(cached, now: now) ? cached : nil, false)
                }
            }
            var lists = [TopicSampler.MemberList?](repeating: nil, count: categories.count)
            var fetched: [String: TopicSampler.MemberList] = [:]
            for await (index, list, isNew) in group {
                lists[index] = list
                if isNew, let list {
                    fetched[TopicSampler.cacheKey(language: language, category: categories[index])] = list
                }
            }
            return (lists, fetched)
        }
        if !results.1.isEmpty { SharedStore.saveTopicMembers(results.1, now: now) }
        return results.0.map { $0?.ids }
    }

    private static func loadMembers(category: String, language: String) async throws -> [Int] {
        var ids: [Int] = []
        var continuation: String?
        for _ in 0..<TopicSampler.maxPages {
            let response = try await fetch(categoryMembersURL(
                category: category, language: language, continuation: continuation))
            ids += response.query?.categorymembers?.compactMap(\.pageid).filter { $0 > 0 } ?? []
            continuation = response.continue?.cmcontinue
            if continuation == nil { break }
        }
        var seen = Set<Int>()
        return ids.filter { seen.insert($0).inserted }
    }
}
