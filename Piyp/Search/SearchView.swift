import PiypCore
import SwiftUI

/// Finds photos from a few words: a thing, a city, a country, a date...
struct SearchView: View {
    private struct Query: Equatable {
        let text: String
        let version: Int
    }

    @Environment(PhotoSearcher.self) private var search
    @Environment(PhotoAnalysis.self) private var analysis
    @Environment(PlaceNames.self) private var places
    @Environment(RemoteLibrary.self) private var remote
    @Environment(BackupEngine.self) private var backup
    @State private var text = ""
    @State private var results: PhotoSearcher.Results?
    @State private var version = 0

    var body: some View {
        NavigationStack {
            Group {
                if let results, results.timeline.count > 0 {
                    PhotoGrid(timeline: results.timeline, version: version, backedUp: backup.backedUp, remote: remote)
                        .ignoresSafeArea()
                } else if let results {
                    empty(results)
                } else {
                    suggestions
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
        .searchable(text: $text, prompt: "Objet, ville, pays, date…")
        .autocorrectionDisabled()
        .task { search.open() }
        .onChange(of: search.content, initial: true) { search.contentChanged() }
        .task(id: Query(text: text, version: search.version)) {
            // Not at each letter.
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let results = await search.photos(matching: text)
            guard !Task.isCancelled else { return }
            // Showing the same photos again would interrupt a scroll.
            if let results, let current = self.results, results.isSame(as: current) { return }
            self.results = results
            version += 1
        }
    }

    private var title: String {
        guard let count = results?.timeline.count, count > 0 else { return "Rechercher" }
        return count == 1 ? "1 photo" : "\(count.formatted()) photos"
    }

    private var suggestions: some View {
        List {
            if isWorking || analysis.waitingCount > 0 || analysis.message != nil { Section { status } }
            section("Lieux", symbol: "mappin.and.ellipse", search.placeSuggestions)
            section("Dans tes photos", symbol: "sparkle.magnifyingglass", search.subjectSuggestions)
            Section {
            } footer: {
                Text(
                    """
                    Tu peux combiner les mots, par exemple « plage Nice 2024 ». Les photos sont analysées sur cet iPhone. \
                    Pour trouver le nom des lieux, seules leurs coordonnées sont envoyées à Apple.
                    """)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, symbol: String, _ suggestions: [PhotoSearcher.Suggestion]) -> some View {
        if !suggestions.isEmpty {
            Section(title) {
                ForEach(suggestions) { suggestion in
                    Button { text = suggestion.title } label: {
                        LabeledContent {
                            Text(suggestion.count.formatted())
                        } label: {
                            Label(suggestion.title, systemImage: symbol)
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
        }
    }

    private var isWorking: Bool { analysis.pendingCount > 0 || places.waitingCount > 0 }

    /// Tells why a photo may be missing from the results.
    @ViewBuilder
    private var status: some View {
        if let message = analysis.message {
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        if analysis.pendingCount > 0 {
            ProgressView(value: Double(analysis.completedCount), total: Double(analysis.pendingCount)) {
                Text("Analyse des photos : \(analysis.completedCount) sur \(analysis.pendingCount)").monospacedDigit()
            }
        }
        if places.waitingCount > 0 {
            Text("Lieux à nommer : \(places.waitingCount.formatted())").foregroundStyle(.secondary)
        }
        if analysis.waitingCount > 0 {
            Text(
                analysis.waitingCount == 1
                    ? "1 photo attend le Wi-Fi." : "\(analysis.waitingCount.formatted()) photos attendent le Wi-Fi.")
                .foregroundStyle(.secondary)
        }
    }

    private func empty(_ results: PhotoSearcher.Results) -> some View {
        ContentUnavailableView {
            Label("Aucune photo", systemImage: "magnifyingglass")
        } description: {
            if !results.unknownWords.isEmpty {
                Text("Piyp ne connaît pas « \(results.unknownWords.joined(separator: " ")) ».")
            } else if isWorking {
                Text("L'analyse de tes photos n'est pas finie.")
            } else {
                Text("Essaie avec moins de mots.")
            }
        }
    }
}
