import SwiftUI

/// The article layout shared by the home feed and every reader sheet:
/// plate with zoom, extract, full entry, Save, Share and Explore.
struct ArticleBody: View {
    let article: Article
    let palette: Palette
    var titleSize: CGFloat = 38
    @EnvironmentObject private var store: AppStore
    @State private var zoomedArticle: Article?
    @State private var safariURL: URL?
    @State private var exploring = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeadlineText(
                text: article.title,
                font: UIFont(name: "Spectral-SemiBold", size: titleSize)
                    ?? .systemFont(ofSize: titleSize, weight: .semibold),
                color: palette.ink,
                lineHeight: 1.1,
                tracking: -0.012
            )
            .padding(.bottom, article.description.isEmpty ? 22 : 10)

            if !article.description.isEmpty {
                Text(article.description)
                    .font(Font.serifItalic(16))
                    .tracking(0.1)
                    .lineSpacing(2)
                    .foregroundStyle(palette.secondary)
                    .padding(.bottom, 22)
            }

            Rectangle()
                .fill(palette.rule)
                .frame(height: 1)
                .padding(.bottom, 20)
                .accessibilityHidden(true)

            // No plate when there is no plate — an empty frame or a monogram
            // reads as a bug, not a quieter variant.
            if article.imageURL != nil {
                PlateView(article: article, palette: palette) {
                    zoomedArticle = article
                }
            }

            Text(article.extract)
                .font(.serif(17.5))
                .lineSpacing(1.5)
                .tracking(0.1)
                .foregroundStyle(palette.text)
                .textSelection(.enabled)

            // Explore sits between the entry and the way out of it, so the
            // sections it opens read as part of the page, not a footer.
            exploreToggle
                .padding(.top, 10)

            if exploring {
                SectionList(article: article, palette: palette) { open($0) }
                    .id(article.stableKey)
                    .padding(.top, 8)
            }

            actions
                .padding(.top, 36)
        }
        .onChange(of: article.stableKey) { exploring = false }
        .fullScreenCover(item: $zoomedArticle) { article in
            PlateViewer(article: article)
        }
        .sheet(isPresented: Binding(
            get: { safariURL != nil },
            set: { if !$0 { safariURL = nil } }
        )) {
            if let url = safariURL { SafariView(url: url).ignoresSafeArea() }
        }
    }

    private var exploreToggle: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { exploring.toggle() }
        } label: {
            label("EXPLORE MORE", arrow: exploring ? "↑" : "↓", color: palette.muted)
        }
        .accessibilityLabel("Explore more")
        .accessibilityValue(exploring ? LocalizedStringKey("Expanded") : LocalizedStringKey("Collapsed"))
    }

    private var actions: some View {
        let saved = store.isSaved(article)
        return HStack(spacing: 0) {
            Button { open(article.url) } label: {
                label("READ ON WIKIPEDIA", arrow: "→", color: palette.accent, underline: true)
            }
            .accessibilityLabel("Read on Wikipedia")
            .accessibilityHint("Opens the article on Wikipedia")
            .layoutPriority(1)

            Spacer(minLength: 8)

            Button { store.toggleSaved(article) } label: {
                icon(saved ? "bookmark.fill" : "bookmark", color: saved ? palette.accent : palette.muted)
            }
            .accessibilityLabel(saved ? LocalizedStringKey("Saved") : LocalizedStringKey("Save"))
            .accessibilityHint(saved ? LocalizedStringKey("Removes this article from Saved") : LocalizedStringKey("Keeps this article in your library"))
            .accessibilityAddTraits(saved ? .isSelected : [])

            ShareLink(item: article.url, subject: Text(article.title)) {
                icon("square.and.arrow.up", color: palette.muted)
            }
            .accessibilityLabel("Share")
        }
    }

    /// The top bar's 15 pt symbols. Right-aligned in the hit area so the
    /// share glyph lands on the measure's right edge, under the rule's end.
    private func icon(_ symbol: String, color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15))
            .foregroundStyle(color)
            .frame(width: 44, height: 44, alignment: .trailing)
            .contentShape(Rectangle())
    }

    /// The arrow is kept out of the translated key so it stays one glyph in
    /// every language.
    private func label(_ text: LocalizedStringKey, arrow: String, color: Color, underline: Bool = false) -> some View {
        (Text(text) + Text("  \(arrow)"))
            .underline(underline)
            .font(.mono(11, weight: .medium))
            .tracking(1.3)
            .foregroundStyle(color)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }

    private func open(_ url: URL) {
        store.markOpened()
        safariURL = url
    }
}

// MARK: - Plate

/// Shared in-memory image cache so the zoom viewer reuses the plate's bytes.
enum PlateImages {
    private static let cache = NSCache<NSURL, UIImage>()

    static func cached(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    static func load(_ url: URL) async throws -> UIImage {
        if let hit = cached(url) { return hit }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        guard let image = UIImage(data: data) else { throw URLError(.cannotDecodeContentData) }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}

/// The plate. A failed fetch collapses the frame instead of leaving an empty
/// bordered box. Failure is remembered per URL and the loading task lives on
/// an always-present container, so one bad image never hides later plates,
/// and a cancelled load (article changed mid-flight) is not a failure.
private struct PlateView: View {
    let article: Article
    let palette: Palette
    let open: () -> Void
    @State private var image: UIImage?
    @State private var failedURL: URL?

    var body: some View {
        VStack(spacing: 0) {
            if let url = article.imageURL, failedURL != url {
                Button(action: open) {
                    // The box sets the size and the photo fills it from an
                    // overlay. A filled image laid out directly would report
                    // its own width (a panorama is far wider than the phone),
                    // widening the whole column past the screen's margins.
                    palette.paperDeep
                        .frame(maxWidth: .infinity)
                        .frame(height: 220)
                        .overlay {
                            if let image {
                                Image(uiImage: image)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                            }
                        }
                        .clipped()
                    .overlay(Rectangle().stroke(palette.rule, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Image for \(article.title)")
                .accessibilityHint("Opens the image at full size")
                .padding(.bottom, 24)
            }
        }
        .task(id: article.imageURL) { await load(article.imageURL) }
    }

    private func load(_ url: URL?) async {
        image = url.flatMap(PlateImages.cached)
        guard let url, image == nil else { return }
        do {
            let loaded = try await PlateImages.load(url)
            guard !Task.isCancelled else { return }
            image = loaded
        } catch {
            guard !Task.isCancelled, !LoadFailure.isCancellation(error) else { return }
            failedURL = url
        }
    }
}

// MARK: - Explore

/// On-demand list of the entry's real sections; each opens the full article
/// at that section.
private struct SectionList: View {
    let article: Article
    let palette: Palette
    let open: (URL) -> Void
    @State private var phase: Phase = .loading
    @State private var attempt = 0

    private enum Phase {
        case loading, failed
        case loaded([SectionLinks.Section])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch phase {
            case .loading:
                ProgressView().tint(palette.accent)
                    .accessibilityLabel("Loading sections")
            case .failed:
                note("Sections couldn't be loaded.")
                Button("TRY AGAIN") { attempt += 1 }
                    .font(.mono(11, weight: .medium))
                    .foregroundStyle(palette.accent)
                    .frame(minHeight: 44)
            case .loaded(let sections) where sections.isEmpty:
                note("This entry has no further sections.")
            case .loaded(let sections):
                ForEach(sections) { section in
                    Button { open(section.url) } label: {
                        HStack {
                            Text(section.title)
                                .font(.serif(17))
                                .foregroundStyle(palette.ink)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 12)
                            Text("→").font(.mono(12)).foregroundStyle(palette.muted)
                        }
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens this section of the full entry")
                    Rectangle().fill(palette.rule).frame(height: 1).accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: attempt) { await load() }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.serif(15)).foregroundStyle(palette.muted)
    }

    private func load() async {
        phase = .loading
        guard let url = SectionLinks.requestURL(articleURL: article.url, pageId: article.pageId) else {
            phase = .loaded([])
            return
        }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let sections = try SectionLinks.sections(from: data, articleURL: article.url)
            guard !Task.isCancelled else { return }
            phase = .loaded(sections)
        } catch {
            guard !Task.isCancelled, !LoadFailure.isCancellation(error) else { return }
            phase = .failed
        }
    }
}

// MARK: - Reader

/// Scrollable reader for any article outside the home feed — widget taps,
/// Saved and Recent.
struct ArticleReader: View {
    let article: Article
    var recordsVisit = true
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var scheme

    private var palette: Palette { Palette.forScheme(scheme) }

    var body: some View {
        ScrollView {
            ArticleBody(article: article, palette: palette, titleSize: 34)
                .padding(24)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
        }
        .background(palette.paper)
        .task(id: article.stableKey) {
            if recordsVisit { store.recordVisit(article) }
        }
    }
}

/// The reader as a dismissible sheet.
struct ArticleReaderSheet: View {
    let article: Article
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    private var palette: Palette { Palette.forScheme(scheme) }

    var body: some View {
        NavigationStack {
            ArticleReader(article: article)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(palette.paper, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { dismiss() }
                            .font(.mono(13))
                            .foregroundStyle(palette.accent)
                    }
                }
        }
    }
}
