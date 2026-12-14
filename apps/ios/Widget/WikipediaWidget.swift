import AppIntents
import ImageIO
import SwiftUI
import WidgetKit

// MARK: - Configuration

/// Per-widget options. Random articles can carry images people may not want
/// on a shared or visible screen, so any widget can go text-only.
struct WidgetOptions: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Curiosaria" }
    static var description: IntentDescription { "Choose how articles appear in this widget." }

    @Parameter(title: "Show Images", default: true)
    var showImages: Bool

    @Parameter(title: "Use live articles on Lock Screen instead of English picks", default: false)
    var liveLockScreen: Bool
}

// MARK: - Timeline

struct ArticleEntry: TimelineEntry {
    let date: Date
    let article: Article
    let image: UIImage?

    static let sample = ArticleEntry(date: .now, article: WidgetPicks.articles[0], image: nil)
}

/// The widget feeds itself: when WidgetKit asks for a timeline, the provider
/// fetches a batch of candidates, keeps up to four and schedules them at the
/// configured interval. What it schedules is persisted in the widget
/// snapshot (SharedStore), so taps, gallery snapshots and offline retries
/// never depend on the app's evictable cache.
struct Provider: AppIntentTimelineProvider {
    private func usesPicks(_ configuration: WidgetOptions, _ context: Context) -> Bool {
        !configuration.liveLockScreen && (context.family == .accessoryInline || context.family == .accessoryRectangular)
    }

    func placeholder(in context: Context) -> ArticleEntry { .sample }

    /// Local state only — no network — so snapshots are instant and stable.
    func snapshot(for configuration: WidgetOptions, in context: Context) async -> ArticleEntry {
        if context.isPreview || usesPicks(configuration, context) { return .sample }
        let language = SharedStore.loadSettings().language
        let snapshot = SharedStore.loadWidgetSnapshot()
        guard let article = (snapshot + [SharedStore.loadLatest()].compactMap { $0 }).first(where: { $0.edition == language })
        else { return .sample }
        // Displaying the app's latest article: pin it so a tap resolves even
        // after the app moves on.
        if !snapshot.contains(where: { $0.key == article.key }) { SharedStore.recordWidgetBatch([article]) }
        let image = wantsImages(configuration, context) ? storedImage(article) : nil
        return ArticleEntry(date: .now, article: article, image: image)
    }

    func timeline(for configuration: WidgetOptions, in context: Context) async -> Timeline<ArticleEntry> {
        let settings = SharedStore.loadSettings()
        let interval = WidgetPlan.interval(refreshMinutes: settings.refreshMinutes)
        let now = Date()
        if usesPicks(configuration, context) {
            let picks = WidgetPicks.articles
            let start = Int(now.timeIntervalSince1970 / interval) % picks.count
            let plan = WidgetPlan.schedule(count: picks.count, from: now, interval: interval)
            let entries = plan.dates.enumerated().map { index, date in
                ArticleEntry(date: date, article: picks[(start + index) % picks.count], image: nil)
            }
            return Timeline(entries: entries, policy: .after(plan.reload))
        }
        let withImages = wantsImages(configuration, context)
        let snapshot = SharedStore.loadWidgetSnapshot().filter { $0.edition == settings.language }

        let candidates = (try? await WikipediaClient.fetchArticles(
            settings: settings, limit: WidgetPlan.candidateCount)) ?? []
        let batch = WidgetPlan.select(
            candidates, excluding: Set(snapshot.map(\.key)), preferImages: withImages)

        guard !batch.isEmpty else {
            return fallbackTimeline(snapshot: snapshot, now: now, interval: interval, withImages: withImages)
        }

        SharedStore.widgetFailures = 0
        SharedStore.recordWidgetBatch(batch)

        let images = withImages ? await loadImages(batch) : [:]
        let plan = WidgetPlan.schedule(count: batch.count, from: now, interval: interval)
        let entries = zip(plan.dates, batch).map { date, article in
            ArticleEntry(date: date, article: article, image: images[article.key])
        }
        return Timeline(entries: entries, policy: .after(plan.reload))
    }

    /// Offline or nothing usable: keep showing what the widget already had
    /// (the snapshot leads with the article on screen) and retry with
    /// backoff — soon at first, never later than the refresh interval.
    private func fallbackTimeline(snapshot: [Article], now: Date, interval: TimeInterval, withImages: Bool) -> Timeline<ArticleEntry> {
        let failures = SharedStore.widgetFailures + 1
        SharedStore.widgetFailures = failures
        let retry = now.addingTimeInterval(WidgetPlan.retryDelay(failures: failures, interval: interval))

        var articles = Array(snapshot.prefix(WidgetPlan.entryCount))
        if articles.isEmpty, let latest = SharedStore.loadLatest(), latest.edition == SharedStore.loadSettings().language {
            articles = [latest]
            SharedStore.recordWidgetBatch(articles) // pinned for taps; see snapshot(for:in:)
        }
        guard !articles.isEmpty else {
            return Timeline(entries: [.sample], policy: .after(retry))
        }
        let plan = WidgetPlan.schedule(count: articles.count, from: now, interval: interval)
        let entries = zip(plan.dates, articles).map { date, article in
            ArticleEntry(date: date, article: article, image: withImages ? storedImage(article) : nil)
        }
        return Timeline(entries: entries, policy: .after(retry))
    }

    /// Only the medium widget draws a plate; small and Lock Screen
    /// widgets skip the download entirely.
    private func wantsImages(_ configuration: WidgetOptions, _ context: Context) -> Bool {
        configuration.showImages && context.family == .systemMedium
    }

    private func storedImage(_ article: Article) -> UIImage? {
        SharedStore.widgetImageData(for: article).flatMap(UIImage.init(data:))
    }

    /// Concurrent — serial timeouts on top of the API call could exceed the
    /// timeline callback budget.
    private func loadImages(_ batch: [Article]) async -> [String: UIImage] {
        let data = await withTaskGroup(of: (String, Data?).self) { group in
            for article in batch {
                group.addTask { (article.key, await WidgetImageLoader.data(for: article)) }
            }
            var result: [String: Data] = [:]
            for await (key, data) in group {
                if let data { result[key] = data }
            }
            return result
        }
        return data.compactMapValues(UIImage.init(data:))
    }
}

// MARK: - Images

/// Fetches plates at a smaller thumbnail width, downsamples them to the
/// medium widget's frame and stores them with the snapshot. Widget
/// extensions have a tight memory limit; full-size decodes risk a blank
/// widget.
enum WidgetImageLoader {
    /// The medium plate is 96×120 pt; 3× covers every device.
    private static let target = (width: 288.0, height: 360.0)

    static func data(for article: Article) async -> Data? {
        if let stored = SharedStore.widgetImageData(for: article) { return stored }
        guard let url = article.imageURL else { return nil }
        let smaller = WidgetPlan.thumbnailURL(url)
        var raw = await download(smaller)
        if raw == nil, smaller != url { raw = await download(url) }
        guard let raw, let data = downsample(raw) else { return nil }
        SharedStore.saveWidgetImageData(data, for: article)
        return data
    }

    private static func download(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return data
    }

    private static func downsample(_ data: Data) -> Data? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        let maxPixel = WidgetPlan.fillPixelSize(
            sourceWidth: width, sourceHeight: height,
            targetWidth: target.width, targetHeight: target.height)
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as [CFString: Any] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        let image = UIImage(cgImage: cgImage)
        // Rendered SVGs are transparent PNGs; JPEG would paint them on black.
        switch cgImage.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image.jpegData(compressionQuality: 0.82)
        default: return image.pngData()
        }
    }
}

// MARK: - View

struct WikipediaWidgetView: View {
    let entry: ArticleEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    private var palette: Palette {
        // The app's theme setting applies to the widget too; "system" defers
        // to the environment scheme.
        switch SharedStore.loadSettings().theme {
        case "dark": return .forScheme(.dark)
        case "light": return .forScheme(.light)
        default: return .forScheme(scheme)
        }
    }
    private var isSmall: Bool { family == .systemSmall }
    private var titleSize: CGFloat { isSmall ? 19 : 21 }
    private var subtitle: String {
        entry.article.description.isEmpty ? entry.article.extract : entry.article.description
    }

    var body: some View {
        content.widgetURL(ArticleRoute(article: entry.article).url)
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryInline:
            Label(entry.article.title, systemImage: "text.book.closed")
                .containerBackground(Color.clear, for: .widget)
        case .accessoryRectangular:
            rectangular
                .containerBackground(Color.clear, for: .widget)
        default:
            home
                .containerBackground(palette.paper, for: .widget)
        }
    }

    // MARK: Lock Screen

    /// Header, title, and a one-line description when the title leaves room.
    private var rectangular: some View {
        ViewThatFits(in: .vertical) {
            rectangularStack(showDetail: true)
            rectangularStack(showDetail: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rectangularStack(showDetail: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Label("CURIOSARIA", systemImage: "text.book.closed")
                .font(.caption2.weight(.semibold))
                .widgetAccentable()
            Text(entry.article.title)
                .font(.headline)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
            if showDetail, !entry.article.description.isEmpty {
                Text(entry.article.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: Home Screen

    private var home: some View {
        HStack(alignment: .top, spacing: isSmall ? 0 : 14) {
            VStack(alignment: .leading, spacing: isSmall ? 6 : 8) {
                HStack {
                    Text("CURIOSARIA")
                        .font(.mono(10, weight: .medium))
                        .tracking(1.6)
                        .foregroundStyle(palette.muted)
                    Spacer(minLength: 0)
                    Text("↗")
                        .font(.mono(10))
                        .foregroundStyle(palette.muted)
                }

                // Set solid, like the app's headline: tight leading and a
                // touch of negative tracking. The title gets first claim on
                // the height, so a two-line title never loses its second
                // line to the subtitle.
                Text(entry.article.title)
                    .font(.serif(titleSize, weight: .semibold))
                    .tracking(-0.012 * titleSize)
                    .tightLeading(titleSize * 1.08)
                    .foregroundStyle(palette.ink)
                    .lineLimit(isSmall ? 3 : 2)
                    .minimumScaleFactor(0.8)
                    .layoutPriority(1)

                Spacer(minLength: 0)

                // The short description on both sizes, as in the app; the
                // extract only stands in when an article has none.
                Text(subtitle)
                    .font(Font.serifItalic(isSmall ? 12.5 : 13))
                    .foregroundStyle(palette.secondary)
                    .lineLimit(isSmall ? 2 : 3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            if !isSmall, let image = entry.image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 96, height: 120)
                    .clipped()
                    .overlay(Rectangle().stroke(palette.rule, lineWidth: 1))
            }
        }
        .padding(14)
    }
}

private extension View {
    /// Line height in points where the OS sets it (iOS 26); Spectral's
    /// default leading is too open for a two- or three-line headline.
    @ViewBuilder func tightLeading(_ points: CGFloat) -> some View {
        if #available(iOS 26.0, *) {
            lineHeight(.exact(points: points))
        } else {
            self
        }
    }
}

// MARK: - Widget

struct WikipediaWidget: Widget {
    let kind = "WikipediaWidget" // unchanged, so installed widgets carry over

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: WidgetOptions.self, provider: Provider()) { entry in
            WikipediaWidgetView(entry: entry)
        }
        .configurationDisplayName("Curiosaria")
        .description("An Atlas of Tangents. Explore Wikipedia™ on your Home Screen. Lock Screen widgets start with eight offline English picks. Edit to use live articles.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

@main
struct WikipediaWidgets: WidgetBundle {
    var body: some Widget {
        WikipediaWidget()
    }
}
