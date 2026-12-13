// Standalone tests for apps/ios/App/ReaderLogic.swift. No Xcode project or
// simulator needed — from the repo root:
//
//   xcrun swiftc apps/ios/App/ReaderLogic.swift apps/ios/Tests/Reader/main.swift -o /tmp/reader-tests && /tmp/reader-tests

import Foundation

struct Item: Keyed, Codable, Equatable {
    let id: String
    var stableKey: String { id }
}

func items(_ ids: String...) -> [Item] { ids.map(Item.init) }

var failures = 0
var checks = 0

func check(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    checks += 1
    if !condition() {
        failures += 1
        print("FAIL line \(line): \(message)")
    }
}

func test(_ name: String, _ body: () throws -> Void) {
    do { try body() } catch {
        failures += 1
        print("FAIL \(name): threw \(error)")
    }
}

// MARK: Edition

test("edition") {
    let a = Edition.key(language: "en", topics: ["music", "art"], entryLength: "brief")
    let b = Edition.key(language: "en", topics: ["art", "music", "art"], entryLength: "brief")
    check(a == b, "topic order and duplicates don't change the edition")
    check(a != Edition.key(language: "en", topics: ["art"], entryLength: "brief"), "topics matter in en")
    check(a != Edition.key(language: "en", topics: ["music", "art"], entryLength: "long"), "length matters")
    check(Edition.key(language: "de", topics: ["art"], entryLength: "standard")
          == Edition.key(language: "de", topics: [], entryLength: "standard"),
          "sections are ignored outside English")
}

// MARK: Discovery

test("queue serves leftovers per edition") {
    var state = DiscoveryState<Item>()
    state.add(items("a", "b", "c"), to: "en")
    state.add(items("x"), to: "de")
    check(state.count(for: "en") == 3, "en has 3")
    check(state.take(from: "en") == Item(id: "a"), "FIFO")
    check(state.take(from: "de") == Item(id: "x"), "edition-specific")
    check(state.take(from: "de") == nil, "de drained")
    check(state.take(from: "fr") == nil, "unknown edition is empty")
    check(!state.pools.contains { $0.edition == "fr" }, "take doesn't create pools")
}

test("dedupes queued, current and seen") {
    var state = DiscoveryState<Item>()
    state.present(Item(id: "a"), edition: "en")
    state.add(items("a", "b", "b", "c"), to: "en")
    check(state.pools.first?.items == items("b", "c"), "skips current and duplicates")
    let next = state.take(from: "en")!
    state.present(next, edition: "en")
    state.add(items("a", "b", "d"), to: "en")
    check(state.pools.first?.items == items("c", "d"), "skips seen")
}

test("present builds the back stack; goBack requeues") {
    var state = DiscoveryState<Item>()
    state.present(Item(id: "a"), edition: "en")
    check(!state.canGoBack, "nothing before the first")
    state.add(items("b", "c"), to: "en")
    let next = state.take(from: "en")!
    state.present(next, edition: "en")
    check(state.canGoBack, "a is behind b")
    check(state.goBack() == Item(id: "a"), "back to a")
    check(state.current?.item == Item(id: "a"), "a is current")
    check(state.take(from: "en") == Item(id: "b"), "b returns to the head of the queue")
    check(state.goBack() == nil, "stack empty")
}

test("goBack requeues into the left article's own edition") {
    var state = DiscoveryState<Item>()
    state.present(Item(id: "a"), edition: "en")
    state.present(Item(id: "z"), edition: "de")
    _ = state.goBack()
    check(state.count(for: "de") == 1 && state.count(for: "en") == 0, "z goes back to de")
}

test("limits") {
    var state = DiscoveryState<Item>()
    state.add((0..<100).map { Item(id: "p\($0)") }, to: "en")
    check(state.count(for: "en") == DiscoveryState<Item>.poolLimit, "pool capped")
    for e in ["a", "b", "c", "d"] { state.add(items(e + "1"), to: e) }
    check(state.pools.count == DiscoveryState<Item>.editionLimit, "edition count capped")
    check(state.pools.map(\.edition) == ["d", "c", "b"], "most recent editions win")
    for i in 0..<50 { state.present(Item(id: "s\(i)"), edition: "en") }
    check(state.previous.count == DiscoveryState<Item>.previousLimit, "back stack capped")
    check(state.previous.last?.item == Item(id: "s48"), "newest kept")
}

test("forgetPast keeps current and queue") {
    var state = DiscoveryState<Item>()
    state.present(Item(id: "a"), edition: "en")
    state.present(Item(id: "b"), edition: "en")
    state.add(items("c"), to: "en")
    state.forgetPast()
    check(!state.canGoBack && state.seen.isEmpty, "trail cleared")
    check(state.current?.item == Item(id: "b") && state.count(for: "en") == 1, "rest kept")
    state.add(items("a"), to: "en")
    check(state.count(for: "en") == 2, "a can come round again")
}

test("discovery state round-trips across relaunch") {
    var state = DiscoveryState<Item>()
    state.present(Item(id: "a"), edition: "en")
    state.add(items("b", "c"), to: "en")
    let data = try JSONEncoder().encode(state)
    var restored = try JSONDecoder().decode(DiscoveryState<Item>.self, from: data)
    check(restored.current?.item == Item(id: "a"), "current restored")
    check(restored.take(from: "en") == Item(id: "b"), "leftovers restored in order")
}

// MARK: Library

test("bookmarks") {
    var library = Library<Item>()
    library.toggleSaved(Item(id: "a"))
    library.toggleSaved(Item(id: "b"))
    check(library.saved == items("b", "a"), "newest first")
    check(library.isSaved(Item(id: "a")), "saved")
    library.toggleSaved(Item(id: "a"))
    check(!library.isSaved(Item(id: "a")) && library.saved.count == 1, "toggled off")
}

test("paused discovery keeps only the current item") {
    var state = DiscoveryState<Item>()
    state.present(Item(id: "a"), edition: "en", recordHistory: false)
    state.present(Item(id: "b"), edition: "en", recordHistory: false)
    check(!state.canGoBack && state.seen.isEmpty, "no trail while paused")
    check(state.current?.item.id == "b", "offline resume still works")
}

test("history records, dedupes, pauses, clears") {
    var library = Library<Item>()
    let t0 = Date(timeIntervalSince1970: 0)
    check(library.record(Item(id: "a"), at: t0), "recorded")
    library.record(Item(id: "b"), at: t0.addingTimeInterval(1))
    library.record(Item(id: "a"), at: t0.addingTimeInterval(2))
    check(library.history.map(\.item) == items("a", "b"), "revisit moves to top")
    check(library.history.first?.date == t0.addingTimeInterval(2), "date refreshed")
    library.historyPaused = true
    check(!library.record(Item(id: "c"), at: t0), "paused reports no change")
    check(library.history.count == 2, "paused records nothing")
    library.historyPaused = false
    for i in 0..<300 { library.record(Item(id: "h\(i)"), at: t0) }
    check(library.history.count == Library<Item>.historyLimit, "capped")
    library.toggleSaved(Item(id: "keep"))
    library.clearHistory()
    check(library.history.isEmpty && library.saved.count == 1, "clear keeps bookmarks")
}

// MARK: Explore

test("section request targets the article's own wiki") {
    let url = SectionLinks.requestURL(articleURL: URL(string: "https://de.wikipedia.org/wiki/Fahrrad")!, pageId: 42)!
    let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
    check(url.host == "de.wikipedia.org" && url.path == "/w/api.php", "host and path")
    check(query.contains(URLQueryItem(name: "pageid", value: "42")), "pageid")
    check(query.contains(URLQueryItem(name: "prop", value: "sections")), "sections")
    check(SectionLinks.requestURL(articleURL: URL(string: "https://example.com/wiki/X")!, pageId: 1) == nil,
          "non-Wikipedia hosts are refused")
    check(SectionLinks.requestURL(articleURL: URL(string: "http://en.wikipedia.org/wiki/X")!, pageId: 1) == nil,
          "https only")
}

test("sections parse into anchored links") {
    let json = """
    {"parse":{"title":"Bicycle","pageid":3967,"sections":[
      {"toclevel":1,"level":"2","line":"History","number":"1","index":"1","fromtitle":"Bicycle","byteoffset":100,"anchor":"History","linkAnchor":"History"},
      {"toclevel":2,"level":"3","line":"Early days","number":"1.1","index":"2","fromtitle":"Bicycle","byteoffset":200,"anchor":"Early_days","linkAnchor":"Early_days"},
      {"toclevel":1,"level":"2","line":"<i>Vélo</i> &amp; culture","number":"2","index":"3","fromtitle":false,"byteoffset":null,"anchor":"Vélo_&_culture","linkAnchor":"Vélo_&_culture"},
      {"toclevel":1,"level":"2","line":"References","number":"3","index":"4","fromtitle":"Bicycle","byteoffset":300,"anchor":"References","linkAnchor":"References"}
    ]}}
    """
    let article = URL(string: "https://en.wikipedia.org/wiki/Bicycle")!
    let sections = try SectionLinks.sections(from: Data(json.utf8), articleURL: article)
    check(sections.map(\.title) == ["History", "Vélo & culture"], "top level, markup stripped, apparatus skipped")
    check(sections.first?.url.absoluteString == "https://en.wikipedia.org/wiki/Bicycle#History", "anchor link")
    let fragment = sections.last.flatMap { URLComponents(url: $0.url, resolvingAgainstBaseURL: false)?.fragment }
    check(fragment == "Vélo_&_culture", "non-ASCII anchors survive encoding")
}

test("parse API errors throw") {
    let json = #"{"error":{"code":"nosuchpageid","info":"There is no page with ID 1."}}"#
    var threw = false
    do { _ = try SectionLinks.sections(from: Data(json.utf8), articleURL: URL(string: "https://en.wikipedia.org/wiki/X")!) }
    catch { threw = true }
    check(threw, "error payload throws so the UI can offer a retry")
}

test("plainText") {
    check(SectionLinks.plainText(" <span>A</span> &lt;b&gt; &quot;c&quot; ") == "A <b> \"c\"", "entities")
    check(SectionLinks.plainText("&amp;lt;") == "&lt;", "ampersand decoded last")
}

// MARK: Loading

test("cancellation") {
    check(LoadFailure.isCancellation(CancellationError()), "CancellationError")
    check(LoadFailure.isCancellation(URLError(.cancelled)), "URLError.cancelled")
    check(!LoadFailure.isCancellation(URLError(.timedOut)), "timeout is a failure")
    check(!LoadFailure.isCancellation(URLError(.cannotDecodeContentData)), "bad image is a failure")
}

// MARK: Persistence

test("local files round-trip and set aside unreadable data") {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("reader-tests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    var library = Library<Item>()
    library.toggleSaved(Item(id: "a"))
    LocalFile.save(library, "library.json", in: dir)
    let loaded: Library<Item>? = LocalFile.load("library.json", in: dir)
    check(loaded?.saved == items("a"), "round-trip")

    try Data("not json".utf8).write(to: dir.appendingPathComponent("bad.json"))
    let bad: Library<Item>? = LocalFile.load("bad.json", in: dir)
    check(bad == nil, "unreadable returns nil")
    check(FileManager.default.fileExists(atPath: dir.appendingPathComponent("bad.json.unreadable").path),
          "unreadable data kept aside")
    let missing: Library<Item>? = LocalFile.load("missing.json", in: dir)
    check(missing == nil, "missing returns nil")
}

print(failures == 0 ? "OK — \(checks) checks passed" : "\(failures) failure(s) in \(checks) checks")
exit(failures == 0 ? 0 : 1)
