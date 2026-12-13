import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @State private var showSettings = false
    @State private var showLibrary = false

    private var palette: Palette { Palette.forScheme(scheme) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                topBar
                if let article = store.article {
                    ArticleBody(article: article, palette: palette)
                } else if store.isLoading {
                    ProgressView().tint(palette.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 120)
                        .accessibilityLabel("Finding an article")
                } else {
                    emptyState
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 48)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .background(palette.paper)
        .refreshable { await store.discover(quiet: true) }
        .sheet(isPresented: $showSettings) {
            SettingsView().environmentObject(store)
        }
        .sheet(isPresented: $showLibrary) {
            LibraryView().environmentObject(store)
        }
        .sheet(item: $store.linkedArticle) { article in
            ArticleReaderSheet(article: article).environmentObject(store)
        }
        .task { await store.bootstrap() }
    }

    private var topBar: some View {
        HStack(spacing: 2) {
            Text("WIKIPEDIA")
                .font(.mono(11, weight: .medium))
                .tracking(2)
                .foregroundStyle(palette.muted)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            iconButton("books.vertical", label: "Library") { showLibrary = true }
            iconButton("gearshape", label: "Settings") { showSettings = true }
            Button { store.goBack() } label: {
                Text("←")
                    .font(.serif(24))
                    .foregroundStyle(palette.muted)
                    .opacity(store.canGoBack ? 1 : 0.3)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .disabled(!store.canGoBack)
            .accessibilityLabel("Previous article")
            Button { Task { await store.discover(quiet: true) } } label: {
                Text("↻")
                    .font(.serif(26))
                    .foregroundStyle(palette.accent)
                    .opacity(store.isFetching ? 0.35 : 1)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .disabled(store.isFetching)
            .accessibilityLabel(store.isFetching ? "Finding another article" : "Find another article")
        }
        .padding(.top, 12)
        .padding(.bottom, 40)
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .foregroundStyle(palette.muted)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(label)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("No article yet")
                .font(.serif(30, weight: .semibold))
                .foregroundStyle(palette.ink)
            Text("Connect to the internet to discover your first article.")
                .font(.serif(16))
                .foregroundStyle(palette.muted)
            Button("TRY AGAIN") {
                Task { await store.discover(quiet: false) }
            }
            .font(.mono(13, weight: .medium))
            .foregroundStyle(palette.paper)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(palette.accent)
            .padding(.top, 12)
        }
        .padding(.top, 40)
    }
}
