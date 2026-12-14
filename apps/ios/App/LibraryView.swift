import SwiftUI

/// Saved articles and recent history, kept on this device only.
struct LibraryView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = .saved
    @State private var confirmClear = false

    private enum Tab: String, CaseIterable, Identifiable {
        case saved, recent
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .saved: "Saved"
            case .recent: "Recent"
            }
        }
    }

    private var palette: Palette { Palette.forScheme(scheme) }

    var body: some View {
        NavigationStack {
            List {
                Picker("Library section", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

                switch tab {
                case .saved: savedRows
                case .recent: recentRows
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(palette.paper)
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.mono(13))
                        .foregroundStyle(palette.accent)
                }
            }
            .confirmationDialog("Clear recent history?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear History", role: .destructive) { store.clearHistory() }
            } message: {
                Text("Saved articles are kept.")
            }
        }
    }

    @ViewBuilder private var savedRows: some View {
        if store.library.saved.isEmpty {
            empty("Nothing saved yet", "Tap SAVE on any article to keep it here.")
        } else {
            ForEach(store.library.saved, id: \.stableKey) { article in
                link(article, detail: article.description)
            }
            .onDelete { store.removeSaved(at: $0) }
        }
    }

    @ViewBuilder private var recentRows: some View {
        Toggle(isOn: Binding(get: { store.historyPaused }, set: { store.historyPaused = $0 })) {
            Text("Pause history")
                .font(.mono(13))
                .foregroundStyle(palette.ink)
        }
        .tint(palette.accent)
        .accessibilityHint("While paused, articles you read aren't recorded")
        .listRowBackground(Color.clear)

        if !store.library.history.isEmpty {
            Button("Clear history…", role: .destructive) { confirmClear = true }
                .font(.mono(13))
                .listRowBackground(Color.clear)
        }

        if store.library.history.isEmpty {
            if store.historyPaused {
                empty("History is paused", "Articles you read aren't being recorded.")
            } else {
                empty("No recent articles", "Articles you read will appear here.")
            }
        } else {
            ForEach(store.library.history) { visit in
                link(visit.item, detail: visit.date.formatted(.relative(presentation: .named)))
            }
            .onDelete { store.removeVisits(at: $0) }
        }
    }

    private func link(_ article: Article, detail: String) -> some View {
        NavigationLink {
            ArticleReader(article: article, recordsVisit: false)
                .navigationTitle(article.title)
                .navigationBarTitleDisplayMode(.inline)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(article.title)
                    .font(.serif(19, weight: .semibold))
                    .foregroundStyle(palette.ink)
                if !detail.isEmpty {
                    Text(detail)
                        .font(Font.serifItalic(14))
                        .foregroundStyle(palette.muted)
                        .lineLimit(2)
                }
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)
        }
        .listRowBackground(Color.clear)
    }

    private func empty(_ title: LocalizedStringKey, _ message: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.serif(22, weight: .semibold))
                .foregroundStyle(palette.ink)
            Text(message)
                .font(.serif(15))
                .foregroundStyle(palette.muted)
        }
        .padding(.vertical, 24)
        .accessibilityElement(children: .combine)
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }
}
