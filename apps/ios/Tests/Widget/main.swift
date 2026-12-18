// Pure-logic tests for widget routing, selection and scheduling.
// Build and run from apps/ios:
//
//   swiftc $(find Shared -name "*.swift" ! -name Palette.swift) Tests/Widget/main.swift -o /tmp/widget-tests && /tmp/widget-tests

import Foundation

var failures = 0
check(WidgetPicks.articles.first?.pageId == 3973, "Bicycle resolves to its actual English page")
check(Set(WidgetPicks.articles.map(\.key)).count == 8, "eight distinct picks")
check(WidgetPicks.articles.allSatisfy { $0.imageURL == nil }, "offline picks need no media")
func check(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    if !condition() {
        failures += 1
        print("FAIL line \(line): \(message)")
    }
}

func article(_ id: Int, edition: String = "en", image: Bool = false) -> Article {
    Article(
        pageId: id, title: "Page \(id)", description: "", extract: "",
        url: URL(string: "https://\(edition).wikipedia.org/wiki/Page_\(id)")!,
        imageURL: image ? URL(string: "https://upload.wikimedia.org/x.jpg") : nil)
}

// MARK: Article identity

check(article(819).edition == "en", "edition from host")
check(article(819, edition: "de").key == "de:819", "key combines edition and page id")
check(article(819).id != article(819, edition: "de").id, "same pageId differs across editions")
let mobile = Article(pageId: 1, title: "", description: "", extract: "",
                     url: URL(string: "https://fr.m.wikipedia.org/wiki/X")!, imageURL: nil)
check(mobile.edition == "fr", "mobile host edition")

// Legacy cached JSON (no edition field) still decodes.
let legacyJSON = #"{"pageId":5,"title":"T","description":"","extract":"","url":"https:\/\/es.wikipedia.org\/wiki\/T"}"#
let legacy = try? JSONDecoder().decode(Article.self, from: Data(legacyJSON.utf8))
check(legacy?.key == "es:5", "legacy article decodes with derived edition")

// MARK: Routes

let newRoute = ArticleRoute(url: URL(string: "wikipedia-newtab://article/de/819")!)
check(newRoute == ArticleRoute(edition: "de", pageId: 819), "edition route parses")
let legacyRoute = ArticleRoute(url: URL(string: "wikipedia-newtab://article/819")!)
check(legacyRoute == ArticleRoute(edition: nil, pageId: 819), "legacy route parses")
check(ArticleRoute(url: URL(string: "wikipedia-newtab://article/zh-min-nan/3")!)?.edition == "zh-min-nan",
      "hyphenated edition")
for bad in [
    "https://article/en/819", "wikipedia-newtab://other/819", "wikipedia-newtab://article/",
    "wikipedia-newtab://article/0", "wikipedia-newtab://article/abc",
    "wikipedia-newtab://article/../819", "wikipedia-newtab://article/e/819",
    "wikipedia-newtab://article/en.evil.com/819", "wikipedia-newtab://article/en/819/x",
] {
    check(ArticleRoute(url: URL(string: bad)!) == nil, "rejects \(bad)")
}
check(ArticleRoute(article: article(42, edition: "ja")).url.absoluteString == "wikipedia-newtab://article/ja/42",
      "route url format")
check(ArticleRoute(edition: nil, pageId: 42).url.absoluteString == "wikipedia-newtab://article/42",
      "legacy url format")
let roundTrip = ArticleRoute(article: article(7, edition: "pt"))
check(ArticleRoute(url: roundTrip.url) == roundTrip, "route round-trips")
check(ArticleRoute(edition: "EN/../x", pageId: 1).edition == nil, "invalid edition dropped")

let pool = [article(1, edition: "de"), article(1, edition: "en"), article(2)]
check(ArticleRoute(edition: "de", pageId: 1).match(in: pool, preferredEdition: "en")?.key == "de:1",
      "edition route matches exact edition")
check(ArticleRoute(edition: "fr", pageId: 1).match(in: pool, preferredEdition: "en") == nil,
      "edition route does not cross editions")
check(ArticleRoute(edition: nil, pageId: 1).match(in: pool, preferredEdition: "en")?.key == "en:1",
      "legacy route prefers user language")
check(ArticleRoute(edition: nil, pageId: 1).match(in: pool, preferredEdition: "ja")?.key == "de:1",
      "legacy route falls back to any edition")

// MARK: Selection

let candidates = (1...12).map { article($0, image: $0 % 3 == 0) } + [article(1)]
let picked = WidgetPlan.select(candidates, excluding: [], preferImages: false)
check(picked.map(\.pageId) == [1, 2, 3, 4], "takes first four in order")
let withImages = WidgetPlan.select(candidates, excluding: [], preferImages: true)
check(withImages.map(\.pageId) == [3, 6, 9, 12], "prefers articles with images")
let fresh = WidgetPlan.select(candidates, excluding: ["en:1", "en:2"], preferImages: false)
check(fresh.map(\.pageId) == [3, 4, 5, 6], "skips recently shown")
let short = WidgetPlan.select([article(1), article(2), article(2)], excluding: ["en:1"], preferImages: false)
check(short.map(\.pageId) == [2, 1], "dedupes and refills with recent when short")
check(WidgetPlan.select([], excluding: [], preferImages: true).isEmpty, "empty in, empty out")

// MARK: Scheduling

let now = Date(timeIntervalSince1970: 1_000_000)
let plan = WidgetPlan.schedule(count: 4, from: now, interval: 3600)
check(plan.dates.map { $0.timeIntervalSince(now) } == [0, 3600, 7200, 10800], "entries one interval apart")
check(plan.reload.timeIntervalSince(now) == 14400, "last entry gets a full interval")
check(WidgetPlan.schedule(count: 0, from: now, interval: 3600).reload.timeIntervalSince(now) == 3600,
      "empty schedule still reloads")
check(WidgetPlan.interval(refreshMinutes: 5) == 900, "interval floor is 15 minutes")
check(WidgetPlan.interval(refreshMinutes: 360) == 21600, "interval from minutes")

check((1...5).map { WidgetPlan.retryDelay(failures: $0, interval: 21600) } == [900, 1800, 3600, 7200, 14400],
      "retry backs off")
check(WidgetPlan.retryDelay(failures: 10, interval: 21600) == 21600, "retry capped at interval")
check(WidgetPlan.retryDelay(failures: 3, interval: 900) == 900, "retry never below 15 minutes")
check(WidgetPlan.retryDelay(failures: 0, interval: 21600) == 900, "zero failures treated as first")

// MARK: Snapshot

let merged = WidgetPlan.mergeSnapshot([article(5), article(6)], into: [article(1), article(6), article(2)])
check(merged.map(\.pageId) == [6, 5, 1, 2], "batch reversed first, deduped")
let capped = WidgetPlan.mergeSnapshot((1...4).map { article($0) }, into: (10...30).map { article($0) })
check(capped.count == WidgetPlan.snapshotLimit && capped.first?.pageId == 4, "snapshot capped")

// MARK: Images

let thumb = URL(string: "https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Bike.jpg/900px-Bike.jpg")!
check(WidgetPlan.thumbnailURL(thumb).absoluteString
      == "https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Bike.jpg/500px-Bike.jpg",
      "thumbnail rewritten to 500px")
let svg = URL(string: "https://upload.wikimedia.org/wikipedia/commons/thumb/1/1a/Map.svg/900px-Map.svg.png")!
check(WidgetPlan.thumbnailURL(svg).absoluteString.hasSuffix("/Map.svg/500px-Map.svg.png"), "svg thumbnail")
let small = URL(string: "https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/B.jpg/330px-B.jpg")!
check(WidgetPlan.thumbnailURL(small) == small, "small thumbnail untouched")
let original = URL(string: "https://upload.wikimedia.org/wikipedia/commons/a/ab/900px-B.jpg")!
check(WidgetPlan.thumbnailURL(original) == original, "non-thumb url untouched")

check(WidgetPlan.fillPixelSize(sourceWidth: 900, sourceHeight: 600, targetWidth: 288, targetHeight: 360) == 540,
      "landscape fills height")
check(WidgetPlan.fillPixelSize(sourceWidth: 600, sourceHeight: 900, targetWidth: 288, targetHeight: 360) == 432,
      "portrait fills width")
check(WidgetPlan.fillPixelSize(sourceWidth: 200, sourceHeight: 100, targetWidth: 288, targetHeight: 360) == 200,
      "never upscales")
check(WidgetPlan.fillPixelSize(sourceWidth: 20000, sourceHeight: 1000, targetWidth: 288, targetHeight: 360) == 1200,
      "panoramas capped")
check(WidgetPlan.fillPixelSize(sourceWidth: 0, sourceHeight: 0, targetWidth: 288, targetHeight: 360) == 360,
      "unknown size uses target")

// MARK: Deep-link recovery parsing

let pageJSON = #"{"pageid":9,"title":"Stub","extract":"Short.","fullurl":"https://it.wikipedia.org/wiki/Stub"}"#
if let page = try? JSONDecoder().decode(WikiQueryResponse.Page.self, from: Data(pageJSON.utf8)) {
    check(WikipediaClient.toArticle(page) == nil, "feed filter rejects stubs")
    check(WikipediaClient.toArticle(page, filtered: false)?.key == "it:9", "deep-link lookup keeps stubs")
} else {
    check(false, "page JSON decodes")
}

// MARK: Extract trimming

let englishTrim = WikipediaClient.trim(String(repeating: "The mechanism is an ancient Greek device. ", count: 20), to: 340)
check(englishTrim.count <= 340 && englishTrim.hasSuffix("device."), "English cut at the last sentence end")
let japaneseTrim = WikipediaClient.trim(String(repeating: "富士山は静岡県と山梨県にまたがる活火山で、日本で最も高い山である。", count: 20), to: 340)
check(japaneseTrim.count <= 340 && japaneseTrim.hasSuffix("ある。"), "Japanese cut at 。, not mid-sentence")
check(WikipediaClient.trim(String(repeating: "本当にそうなのか？", count: 60), to: 340).hasSuffix("か？"), "Japanese cut at ？")
let sentence = "The mechanism is an ancient Greek device. "
check(WikipediaClient.trim(String(repeating: sentence, count: 20), to: sentence.count * 8 - 1)
      == String(repeating: sentence, count: 8).trimmingCharacters(in: .whitespaces), "sentence ending right at the limit kept")

// MARK: Summary fallback

func summary(_ extract: String, description: String = "") -> String {
    Article(pageId: 1, title: "", description: description, extract: extract,
            url: URL(string: "https://en.wikipedia.org/wiki/X")!, imageURL: nil).summary
}
check(summary("Body. More.", description: "Short line") == "Short line", "description wins")
check(summary("El Seijin no Hi (成人の日, Seijin no Hi?) es el día en que los japoneses celebran su mayoría de edad. Traducido literalmente.")
      == "El Seijin no Hi es el día en que los japoneses celebran su mayoría de edad.", "lead parenthetical dropped, first sentence kept")
check(summary("Qaa (o Qa'a) fue el último faraón de la dinastía I de Egipto, c. 2895-2890 a. C. Según Manetón reinó 26 años.")
      == "Qaa fue el último faraón de la dinastía I de Egipto, c. 2895-2890 a. C. Según Manetón reinó 26 años.", "abbreviations do not end the sentence early")
check(summary("Paris (French pronunciation: [paʁi]), is the capital of France. It is big.")
      == "Paris, is the capital of France.", "comma after the parenthetical stays tight")
check(summary("A very small cat sat down. Then (later) it left.") == "A very small cat sat down.", "parenthetical after a sentence end is not touched")
check(summary("No sentence end here") == "No sentence end here", "text without a stop returns whole")
check(summary("") == "", "empty extract")

if failures == 0 {
    print("All widget tests passed.")
} else {
    print("\(failures) widget test(s) failed.")
    exit(1)
}
