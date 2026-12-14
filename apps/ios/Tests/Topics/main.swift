// Pure-logic tests for fair section sampling and the member-id cache.
// Run with scripts/test-ios-logic.sh.

import Foundation

var failures = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    if !condition() {
        failures += 1
        print("FAIL line \(line): \(message)")
    }
}

/// Deterministic generator so sampling assertions are stable.
struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: Sampling

var rng = Seeded(state: 42)
let huge = Array(1...5000)
let small = Array(100_001...100_005)
let drawn = TopicSampler.sample([huge, small], count: 10, using: &rng)
check(drawn.count == 10, "fills the requested count")
check(drawn.filter { $0 > 100_000 }.count == 5, "small topic gets an equal share")
check(Set(drawn).count == 10, "no duplicates")
check(drawn.prefix(4).contains { $0 > 100_000 }, "topics are interleaved, not clustered")

check(Set(TopicSampler.sample([nil, [], [1, 2]], count: 5, using: &rng)) == [1, 2],
      "failed and empty topics sit out")
check(Set(TopicSampler.sample([[1, 2], [2, 1]], count: 5, using: &rng)) == [1, 2],
      "overlap counts once")
check(TopicSampler.sample([nil], count: 5, using: &rng).isEmpty, "nothing to draw")
check(TopicSampler.sample([[1, 2, 3], [4, 5, 6]], count: 4, using: &rng).count == 4, "respects count")

let three = TopicSampler.sample([Array(1...100), Array(201...300), Array(401...500)], count: 12, using: &rng)
check([1...100, 201...300, 401...500].allSatisfy { range in three.filter(range.contains).count == 4 },
      "three topics share twelve evenly")

check(TopicSampler.ordered([1, 2, 3, 9], by: [3, 1, 2], id: { $0 }) == [3, 1, 2],
      "restores sampled order and drops extras")

// MARK: Cache

let now = Date(timeIntervalSince1970: 1_000_000)
let fresh = TopicSampler.MemberList(ids: [1], fetchedAt: now.addingTimeInterval(-60))
let old = TopicSampler.MemberList(ids: [2], fetchedAt: now.addingTimeInterval(-TopicSampler.freshFor - 1))
let expired = TopicSampler.MemberList(ids: [3], fetchedAt: now.addingTimeInterval(-TopicSampler.usableFor - 1))
let future = TopicSampler.MemberList(ids: [4], fetchedAt: now.addingTimeInterval(3600))
check(TopicSampler.isFresh(fresh, now: now), "recent list is fresh")
check(!TopicSampler.isFresh(old, now: now) && TopicSampler.isUsable(old, now: now), "old list is stale but usable")
check(!TopicSampler.isUsable(expired, now: now), "expired list is unusable")
check(!TopicSampler.isFresh(future, now: now), "clock skew forces a refetch")
check(!TopicSampler.isFresh(nil, now: now), "missing list is not fresh")

let pruned = TopicSampler.prune(["a": fresh, "b": old, "c": expired], now: now)
check(Set(pruned.keys) == ["a", "b"], "prune drops expired lists")
var many: [String: TopicSampler.MemberList] = [:]
for i in 0..<40 { many["k\(i)"] = .init(ids: [i], fetchedAt: now.addingTimeInterval(-Double(i))) }
let capped = TopicSampler.prune(many, now: now)
check(capped.count == TopicSampler.cacheLimit && capped["k0"] != nil && capped["k39"] == nil,
      "prune keeps the newest lists")

let merged = TopicSampler.merge(["a": old, "b": fresh], into: ["a": fresh, "c": old])
check(merged["a"] == fresh && merged["b"] == fresh && merged["c"] == old, "merge keeps the newest per key")
check(TopicSampler.cacheKey(language: "en", category: "Category:Art") == "en|Category:Art", "key format")

// MARK: Requests

let membersURL = WikipediaClient.categoryMembersURL(category: "Category:History", language: "en", continuation: "page|AB|12")
let items = URLComponents(url: membersURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
check(items.contains(URLQueryItem(name: "cmcontinue", value: "page|AB|12")), "continuation is sent")
check(items.contains(URLQueryItem(name: "cmprop", value: "ids")), "ids only")
let firstPage = WikipediaClient.categoryMembersURL(category: "Category:History", language: "en")
check(!(URLComponents(url: firstPage, resolvingAgainstBaseURL: false)?.queryItems ?? []).contains { $0.name == "cmcontinue" },
      "first page has no continuation")

let continued = #"{"continue":{"cmcontinue":"page|X|9","continue":"-||"},"query":{"categorymembers":[{"pageid":5},{"pageid":6}]}}"#
let decoded = try? JSONDecoder().decode(WikiQueryResponse.self, from: Data(continued.utf8))
check(decoded?.continue?.cmcontinue == "page|X|9", "decodes continuation")
check(decoded?.query?.categorymembers?.compactMap(\.pageid) == [5, 6], "decodes ids")

if failures > 0 {
    print("\(failures) failure(s)")
    exit(1)
}
print("Topic tests passed")
