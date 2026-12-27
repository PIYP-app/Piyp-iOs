import PiypCore
import SwiftUI

/// The animals that have a name, then the cats and dogs that wait for one.
struct AnimalsView: View {
    @Environment(AnimalLibrary.self) private var library
    @Environment(PhotoAnalysis.self) private var analysis
    @Environment(CollectionStore.self) private var collections
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let content = library.content
        ScrollView {
            status
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 16)], spacing: 16) {
                ForEach(content.animals) { animal in
                    NavigationLink { AnimalView(id: animal.id) } label: {
                        AnimalLabel(
                            title: animal.name, count: animal.photoIDs.count, picture: animal.seen.first, kind: animal.kind,
                            suggestionCount: library.suggestions(for: animal.id).count)
                    }
                }
                ForEach(AnimalSighting.Kind.allCases, id: \.self) { kind in
                    let unnamed = library.unnamed(kind)
                    if !unnamed.isEmpty {
                        NavigationLink { UnnamedAnimalsView(kind: kind) } label: {
                            AnimalLabel(
                                title: "\(kind.pluralTitle) sans nom", count: Set(unnamed.map(\.photoID)).count,
                                picture: unnamed.first, kind: kind)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .padding()
        }
        .overlay {
            if library.isLoaded, !analysis.isRunning, content.animals.isEmpty, content.unnamed.isEmpty { empty }
        }
        .navigationTitle("Animaux")
        .navigationBarTitleDisplayMode(.inline)
        // Also when photos arrive while this screen is open.
        .task(id: collections.version) { library.start() }
        .task(id: library.source) { await library.refresh() }
        .onChange(of: scenePhase) { _, phase in
            // The analysis stops when the app goes away.
            if phase == .active { library.start() }
        }
    }

    private var status: some View {
        VStack(alignment: .leading) {
            if let message = library.message ?? analysis.message {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            if analysis.isRunning, analysis.pendingCount > 0 {
                ProgressView(value: Double(analysis.completedCount), total: Double(analysis.pendingCount)) {
                    Text("Recherche des animaux : \(analysis.completedCount) sur \(analysis.pendingCount)")
                        .monospacedDigit()
                }
            } else if !library.isLoaded {
                ProgressView().frame(maxWidth: .infinity)
            }
            if analysis.waitingCount > 0 {
                Text(
                    analysis.waitingCount == 1
                        ? "1 photo attend le Wi-Fi." : "\(analysis.waitingCount.formatted()) photos attendent le Wi-Fi.")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .padding(.horizontal)
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("Aucun animal", systemImage: "pawprint")
        } description: {
            Text("Piyp cherche les chats et les chiens dans tes miniatures, sur cet iPhone. iOS ne reconnaît pas les autres.")
        }
    }
}

private struct AnimalLabel: View {
    let title: String
    let count: Int
    let picture: SeenAnimal?
    let kind: AnimalSighting.Kind
    var suggestionCount = 0

    var body: some View {
        VStack {
            AnimalPicture(animal: picture, kind: kind).clipShape(.circle)
            Text(title).font(.subheadline).lineLimit(1)
            Text(count == 1 ? "1 photo" : "\(count.formatted()) photos").font(.caption).foregroundStyle(.secondary)
            if suggestionCount > 0 {
                Text("\(suggestionCount.formatted()) à vérifier").font(.caption).foregroundStyle(.tint)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Cats, or dogs, among which someone recognises theirs.
private struct UnnamedAnimalsView: View {
    let kind: AnimalSighting.Kind
    @Environment(AnimalLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<SeenAnimal.ID> = []
    @State private var isNaming = false
    @State private var name = ""

    var body: some View {
        let animals = library.unnamed(kind)
        ScrollView {
            Text("Touche quelques photos du même animal, de face et de côté, puis donne-lui un nom. Piyp proposera les autres.")
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
            AnimalPicker(animals: animals, selection: $selection)
        }
        .navigationTitle(selection.isEmpty ? "\(kind.pluralTitle) sans nom" : selection.count.formatted())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                Button("Tout sélectionner", systemImage: "checkmark.circle") { selection = Set(animals.map(\.id)) }
            }
            ToolbarItem(placement: .primaryAction) { naming }
        }
        .alert("Comment s'appelle-t-il ?", isPresented: $isNaming) {
            TextField("Nom", text: $name)
            Button("Annuler", role: .cancel) {}
            Button("Enregistrer") { save(as: name) }
        }
    }

    @ViewBuilder
    private var naming: some View {
        let known = library.content.animals.filter { $0.kind == kind }
        Group {
            if known.isEmpty {
                Button("Nommer") { startNaming() }
            } else {
                Menu("Nommer") {
                    ForEach(known) { animal in Button(animal.name) { save(as: animal.name) } }
                    Button("Nouveau nom…", systemImage: "plus") { startNaming() }
                }
            }
        }
        .disabled(selection.isEmpty)
    }

    private func startNaming() {
        name = ""
        isNaming = true
    }

    private func save(as name: String) {
        let selected = library.unnamed(kind).filter { selection.contains($0.id) }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !selected.isEmpty else { return }
        Task {
            await library.name(selected, name, kind: kind)
            // The list of animals shows what looks like this one.
            dismiss()
        }
    }
}
