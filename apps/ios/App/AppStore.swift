import SwiftUI
import WidgetKit

extension Article: Keyed {
    var stableKey: String { url.absoluteString }
}

@MainActor
final class AppStore: ObservableObject {
    @Published var article: Article?
    @Published var isLoading = true
    /// True while ↻ waits on the network. Queued candidates are served
    /// without it, so the button only dims when there is nothing banked.
    @Published var isFetching = false
    @Published var settings: SharedStore.Settings
    private var linkFetch: Task<Void, Never>?
    @Published var stats: SharedStore.Stats
    @Published private(set) var library: Library<Article>
    @Published private(set) var canGoBack: Bool

    private var discovery: DiscoveryState<Article>
    /// One in-flight batch at a time, tagged with the edition it fetches for.
    private var refill: (edition: String, task: Task<Void, Never>)?
    /// Bumped by every navigation; a fetch that returns to a stale request
    /// banks its batch but doesn't paint over what the user did since.
    private var request = 0
    private var settingsChange: Task<Void, Never>?
    private var bootstrapped = false

    private static let discoveryFile = "discovery.json"
    private static let libraryFile = "library.json"
    private static let lowWater = 3

    init() {
        settings = SharedStore.loadSettings()
        stats = SharedStore.loadStats()
        let discovery: DiscoveryState<Article> = LocalFile.load(Self.discoveryFile) ?? DiscoveryState()
        self.discovery = discovery
        library = LocalFile.load(Self.libraryFile) ?? Library()
        canGoBack = discovery.canGoBack
        SharedStore.persistFreshSettings(settings)
    }

    var theme: String {
        get { settings.theme }
        set { update { $0.theme = newValue } }
    }

    private var edition: String {
        Edition.key(language: settings.language, topics: settings.topics,
                    entryLength: settings.entryLength)
    }

    func update(_ mutate: (inout SharedStore.Settings) -> Void) {
        let previous = settings
        mutate(&settings)
        SharedStore.saveSettings(settings)
        WidgetCenter.shared.reloadAllTimelines()
        // Content settings change what discovery returns — refresh the
        // on-screen article too. Theme/refresh cadence apply in place.
        // Debounced so toggling several sections lands on the final edition
        // instead of painting each intermediate one; the latest change wins.
        let contentChanged = previous.language != settings.language
            || Set(previous.topics) != Set(settings.topics)
            || previous.entryLength != settings.entryLength
        guard contentChanged else { return }
        settingsChange?.cancel()
        settingsChange = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await advance(supersede: true, spinner: false)
        }
    }

    /// The restored article stays put across launches; only the queue for
    /// the current edition is topped up in the background.
    func bootstrap() async {
        guard !bootstrapped else { return }
        bootstrapped = true
        if discovery.current == nil, let saved = SharedStore.loadLatest(),
           saved.url.host == "\(settings.language).wikipedia.org" {
            discovery.current = .init(item: saved, edition: edition) // pre-queue installs
        }
        if let entry = discovery.current, entry.edition == edition {
            let restored = entry.item
            article = restored
            isLoading = false
            prefetch(edition)
        } else {
            await advance(supersede: false, spinner: true)
        }
    }

    func discover(quiet: Bool) async {
        await advance(supersede: false, spinner: !quiet)
    }

    /// Cache-first: serve the next banked candidate for the active edition,
    /// fetching only when the queue is empty.
    private func advance(supersede: Bool, spinner: Bool) async {
        guard supersede || !isFetching else { return }
        request &+= 1
        let token = request, edition = self.edition

        if let next = discovery.take(from: edition) {
            isFetching = false
            isLoading = false
            present(next, edition: edition)
            prefetch(edition)
            return
        }

        isFetching = true
        if spinner && article == nil { isLoading = true }
        await batch(for: edition).value
        guard token == request else { return } // superseded; the newer request owns the flags
        isFetching = false
        isLoading = false
        guard edition == self.edition, let next = discovery.take(from: edition) else { return }
        present(next, edition: edition)
        prefetch(edition)
    }

    private func prefetch(_ edition: String) {
        if discovery.count(for: edition) < Self.lowWater { batch(for: edition) }
    }

    /// Joins the in-flight fetch for this edition, or replaces a fetch for
    /// an outdated one.
    @discardableResult
    private func batch(for edition: String) -> Task<Void, Never> {
        if let refill, refill.edition == edition { return refill.task }
        refill?.task.cancel()
        let settings = self.settings
        let task = Task { [weak self] in
            // 20 is the extract cap per request; the leftovers bank in the queue.
            let fetched = (try? await WikipediaClient.fetchArticles(
                settings: settings, limit: TopicSampler.lookupLimit)) ?? []
            guard !Task.isCancelled, let self else { return }
            if self.refill?.edition == edition { self.refill = nil }
            guard !fetched.isEmpty else { return }
            self.discovery.add(fetched, to: edition)
            self.saveDiscovery()
        }
        refill = (edition, task)
        return task
    }

    /// Paint an article without a fetch — used by widget deep links.
    func show(_ next: Article) {
        request &+= 1
        present(next, edition: edition)
    }

    private func present(_ next: Article, edition: String) {
        discovery.present(next, edition: edition, recordHistory: !historyPaused)
        article = next
        canGoBack = discovery.canGoBack
        saveDiscovery()
        // One small shared write per shown article. The widget pins `latest`
        // into its own snapshot whenever it displays it, so taps resolve
        // without rewriting the shared article cache on every ↻.
        SharedStore.saveLatest(next)
        SharedStore.bumpStat(\.articles)
        stats = SharedStore.loadStats()
        recordVisit(next)
    }

    func goBack() {
        guard let previous = discovery.goBack() else { return }
        request &+= 1 // a pending ↻ must not land on top of this
        isFetching = false
        isLoading = false
        article = previous
        canGoBack = discovery.canGoBack
        saveDiscovery()
        SharedStore.saveLatest(previous)
    }

    func handleOpenURL(_ url: URL) {
        // wikipedia-newtab://article/<edition>/<pageId> (legacy: article/<pageId>)
        guard let route = ArticleRoute(url: url) else { return }
        linkFetch?.cancel()
        // The linked article becomes the one on the home screen, like a ↻
        // that lands on it: ← goes back to what was there before.
        if let found = SharedStore.resolveArticle(route, preferredEdition: settings.language) {
            openLinked(found)
            return
        }
        // Cache miss (evicted, or a link from an older widget): fetch the page.
        let language = route.edition ?? settings.language
        let entryLength = settings.entryLength
        linkFetch = Task {
            guard let fetched = try? await WikipediaClient.fetchArticle(
                pageId: route.pageId, language: language, entryLength: entryLength), !Task.isCancelled
            else { return }
            SharedStore.cacheArticle(fetched)
            openLinked(fetched)
        }
    }

    /// Bumped on every link that opens, so the home screen can close its
    /// sheets and return to the top.
    @Published private(set) var linkOpens = 0

    private func openLinked(_ linked: Article) {
        isFetching = false
        isLoading = false
        if article?.stableKey != linked.stableKey { show(linked) }
        linkOpens &+= 1
    }

    func markOpened() {
        SharedStore.bumpStat(\.opened)
        stats = SharedStore.loadStats()
    }

    // MARK: Library

    func isSaved(_ article: Article) -> Bool { library.isSaved(article) }

    func toggleSaved(_ article: Article) {
        library.toggleSaved(article)
        saveLibrary()
    }

    func removeSaved(at offsets: IndexSet) {
        library.saved.remove(atOffsets: offsets)
        saveLibrary()
    }

    func recordVisit(_ article: Article) {
        if library.record(article, at: .now) { saveLibrary() }
    }

    func removeVisits(at offsets: IndexSet) {
        library.history.remove(atOffsets: offsets)
        saveLibrary()
    }

    var historyPaused: Bool {
        get { library.historyPaused }
        set {
            library.historyPaused = newValue
            saveLibrary()
        }
    }

    /// Clears recent history and the back trail; the article on screen and
    /// saved articles stay.
    func clearHistory() {
        library.clearHistory()
        discovery.forgetPast()
        canGoBack = false
        saveLibrary()
        saveDiscovery()
    }

    private func saveDiscovery() { LocalFile.save(discovery, Self.discoveryFile) }
    private func saveLibrary() { LocalFile.save(library, Self.libraryFile) }
}
