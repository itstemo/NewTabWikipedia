import Foundation

/// Pure rules for drawing articles from the curated sections. Mirrors the
/// Chrome helpers in apps/chrome-extension/reader.js (`topicMembers`,
/// `sampleAcrossTopics`): member ids are cached per edition and category,
/// and ids are drawn one topic at a time so a category with thousands of
/// pages gets the same share as one with forty. Covered by
/// apps/ios/Tests/Topics/main.swift.
enum TopicSampler {
    /// Member lists change slowly; refetch after a few hours.
    static let freshFor: TimeInterval = 6 * 60 * 60
    /// A stale list still serves when its refetch fails (offline).
    static let usableFor: TimeInterval = 7 * 24 * 60 * 60
    /// 500 ids a page — enough to sample, bounded for huge categories.
    static let maxPages = 4
    /// TextExtracts returns at most 20 intro extracts per request.
    static let lookupLimit = 20
    static let cacheLimit = 24

    struct MemberList: Codable, Equatable {
        var ids: [Int]
        var fetchedAt: Date
    }

    static func cacheKey(language: String, category: String) -> String {
        "\(language)|\(category)"
    }

    static func isFresh(_ list: MemberList?, now: Date) -> Bool {
        guard let list else { return false }
        let age = now.timeIntervalSince(list.fetchedAt)
        return age >= 0 && age < freshFor
    }

    static func isUsable(_ list: MemberList?, now: Date) -> Bool {
        guard let list else { return false }
        let age = now.timeIntervalSince(list.fetchedAt)
        return age >= 0 && age < usableFor
    }

    /// Drops unusable lists and keeps the most recently fetched few.
    static func prune(_ cache: [String: MemberList], now: Date) -> [String: MemberList] {
        let kept = cache.filter { isUsable($0.value, now: now) }
            .sorted { $0.value.fetchedAt > $1.value.fetchedAt }
            .prefix(cacheLimit)
        return Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }

    /// Combines two writers' caches (app and widget share one), newest list
    /// per key wins.
    static func merge(_ mine: [String: MemberList], into stored: [String: MemberList]) -> [String: MemberList] {
        stored.merging(mine) { old, new in new.fetchedAt >= old.fetchedAt ? new : old }
    }

    /// Up to `count` ids, one at random from each topic in turn. A nil
    /// (failed) or empty list sits out and the others fill its share.
    /// Duplicates across topics count once.
    static func sample<R: RandomNumberGenerator>(_ lists: [[Int]?], count: Int, using rng: inout R) -> [Int] {
        var pools = lists.compactMap { $0 }.filter { !$0.isEmpty }
        var picked: [Int] = []
        var seen = Set<Int>()
        while picked.count < count, pools.contains(where: { !$0.isEmpty }) {
            for index in pools.indices {
                guard picked.count < count else { break }
                while !pools[index].isEmpty {
                    let id = pools[index].remove(at: Int.random(in: 0..<pools[index].count, using: &rng))
                    if seen.insert(id).inserted {
                        picked.append(id)
                        break
                    }
                }
            }
        }
        return picked
    }

    static func sample(_ lists: [[Int]?], count: Int) -> [Int] {
        var rng = SystemRandomNumberGenerator()
        return sample(lists, count: count, using: &rng)
    }

    /// Lookups return pages in page-id order; restore the sampled
    /// (topic-interleaved) order and drop anything not asked for.
    static func ordered<T>(_ items: [T], by ids: [Int], id: (T) -> Int?) -> [T] {
        let rank = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return items
            .compactMap { item in id(item).flatMap { rank[$0] }.map { (item, $0) } }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }
}
