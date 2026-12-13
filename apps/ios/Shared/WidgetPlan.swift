import Foundation

/// Pure selection and scheduling rules for the widget timeline. No I/O, so
/// they're covered by apps/ios/Tests/Widget/main.swift.
enum WidgetPlan {
    /// Random pages are mostly stubs and the filters reject many — ask for 12
    /// so roughly 4 survive.
    static let candidateCount = 12
    static let entryCount = 4
    /// Articles the widget keeps for taps, snapshots and offline display:
    /// the current batch plus earlier ones / other widget instances.
    static let snapshotLimit = 16
    static let minimumInterval: TimeInterval = 15 * 60
    /// A standard Wikimedia thumbnail step; enough for the 96×120 pt plate.
    static let thumbnailWidth = 500

    static func interval(refreshMinutes: Int) -> TimeInterval {
        max(TimeInterval(refreshMinutes) * 60, minimumInterval)
    }

    /// Up to `count` unique articles. Ones the widget showed recently go last
    /// (used only to fill a short batch); with `preferImages`, articles that
    /// have a plate go first.
    static func select(
        _ candidates: [Article],
        excluding recent: Set<String>,
        count: Int = entryCount,
        preferImages: Bool
    ) -> [Article] {
        var seen = Set<String>()
        let unique = candidates.filter { seen.insert($0.key).inserted }
        func rank(_ article: Article) -> Int {
            (recent.contains(article.key) ? 2 : 0) + (preferImages && article.imageURL == nil ? 1 : 0)
        }
        return unique.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .prefix(count)
            .map(\.element)
    }

    /// Entry dates one interval apart, and a reload one interval after the
    /// last entry — so the last article gets its full turn (`.atEnd` would
    /// replace it almost immediately).
    static func schedule(count: Int, from now: Date, interval: TimeInterval) -> (dates: [Date], reload: Date) {
        let n = max(count, 0)
        let dates = (0..<n).map { now.addingTimeInterval(interval * Double($0)) }
        return (dates, now.addingTimeInterval(interval * Double(max(n, 1))))
    }

    /// Backoff after consecutive failed fetches: 15, 30, 60, 120 min…,
    /// never longer than the user's refresh interval.
    static func retryDelay(failures: Int, interval: TimeInterval) -> TimeInterval {
        let step = min(max(failures, 1) - 1, 6)
        let backoff = minimumInterval * Double(1 << step)
        return max(minimumInterval, min(backoff, interval))
    }

    /// The new batch goes first in reverse schedule order — so the article
    /// on screen when the timeline ends leads the snapshot — then older
    /// entries, deduplicated and capped.
    static func mergeSnapshot(_ batch: [Article], into existing: [Article], limit: Int = snapshotLimit) -> [Article] {
        var seen = Set<String>()
        return Array((Array(batch.reversed()) + existing).filter { seen.insert($0.key).inserted }.prefix(limit))
    }

    /// Rewrites a Wikimedia thumbnail URL (`…/thumb/…/900px-Name.jpg`) to a
    /// smaller width. Non-thumbnail URLs and already-small thumbs pass through.
    static func thumbnailURL(_ url: URL, width: Int = thumbnailWidth) -> URL {
        let string = url.absoluteString
        guard string.contains("/thumb/"),
              let range = string.range(of: #"/\d+px-[^/]+$"#, options: .regularExpression)
        else { return url }
        let segment = string[range]
        let digits = segment.dropFirst().prefix { $0.isNumber }
        guard let current = Int(digits), current > width else { return url }
        let rest = String(segment.dropFirst(1 + digits.count)) // "px-Name.jpg"
        return URL(string: string.replacingCharacters(in: range, with: "/\(width)" + rest)) ?? url
    }

    /// Longest-side pixel size for downsampling so the image still fills
    /// (aspect-fill) the target. Never upscales; capped for widget memory.
    static func fillPixelSize(
        sourceWidth: Double, sourceHeight: Double,
        targetWidth: Double, targetHeight: Double,
        cap: Double = 1200
    ) -> Int {
        guard sourceWidth > 0, sourceHeight > 0 else { return Int(min(cap, max(targetWidth, targetHeight))) }
        let scale = min(1, max(targetWidth / sourceWidth, targetHeight / sourceHeight))
        return Int(min(cap, (max(sourceWidth, sourceHeight) * scale).rounded(.up)))
    }
}
