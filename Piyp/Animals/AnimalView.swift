import PiypCore
import SwiftUI

/// The photos of an animal that has a name.
struct AnimalView: View {
    let id: NamedAnimal.ID
    @Environment(AnimalLibrary.self) private var animals
    @Environment(PhotoLibrary.self) private var library
    @Environment(RemoteLibrary.self) private var remote
    @Environment(BackupEngine.self) private var backup
    @Environment(\.dismiss) private var dismiss
    @State private var timeline = PhotoTimeline.empty
    @State private var version = 0
    @State private var isRenaming = false
    @State private var isConfirmingDeletion = false
    @State private var isChecking = false
    @State private var isCorrecting = false
    @State private var name = ""

    private struct Content: Equatable {
        let photoIDs: Set<String>
        let libraryVersion: Int
    }

    var body: some View {
        let animal = animals.animal(id)
        let suggestionCount = animals.suggestions(for: id).count
        PhotoGrid(timeline: timeline, version: version, backedUp: backup.backedUp, remote: remote)
            .ignoresSafeArea()
            .overlay(alignment: .bottom) {
                if suggestionCount > 0 {
                    Button(suggestionCount == 1 ? "1 photo à vérifier" : "\(suggestionCount.formatted()) photos à vérifier") {
                        isChecking = true
                    }
                    .buttonStyle(.glassProminent)
                    .padding()
                }
            }
            .navigationTitle(animal?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let animal {
                    ToolbarItem(placement: .primaryAction) { menu(for: animal) }
                }
            }
            .task(id: Content(photoIDs: animal?.photoIDs ?? [], libraryVersion: library.version)) {
                let timeline = await library.timeline.subset(withIdentifiers: Array(animal?.photoIDs ?? []))
                guard !Task.isCancelled else { return }
                self.timeline = timeline
                version += 1
            }
            .alert("Renommer", isPresented: $isRenaming) {
                TextField("Nom", text: $name)
                Button("Annuler", role: .cancel) {}
                Button("Enregistrer") { Task { await animals.rename(id, to: name) } }
            }
            .alert("Oublier \(animal?.name ?? "") ?", isPresented: $isConfirmingDeletion) {
                Button("Oublier", role: .destructive) {
                    dismiss()
                    Task { await animals.delete(id) }
                }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Ses photos restent dans ta photothèque, et retournent parmi les animaux sans nom.")
            }
            .sheet(isPresented: $isChecking) { SuggestionsView(id: id) }
            .sheet(isPresented: $isCorrecting) { CorrectionView(id: id) }
    }

    private func menu(for animal: NamedAnimal) -> some View {
        Menu("Options", systemImage: "ellipsis") {
            Button("Renommer", systemImage: "pencil") {
                name = animal.name
                isRenaming = true
            }
            Button("Corriger les erreurs", systemImage: "xmark.circle") { isCorrecting = true }
            Button("Oublier cet animal", systemImage: "trash", role: .destructive) { isConfirmingDeletion = true }
        }
    }
}

/// Asks whether the animals that look like this one are this one, a few at a time: each answer makes the next
/// suggestions better.
private struct SuggestionsView: View {
    private static let batchSize = 30

    let id: NamedAnimal.ID
    @Environment(AnimalLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var shown: [SeenAnimal] = []
    @State private var selection: Set<SeenAnimal.ID> = []
    @State private var isSaving = false

    var body: some View {
        let name = library.animal(id)?.name ?? ""
        NavigationStack {
            ScrollView {
                Text("Touche les photos où ce n'est pas \(name).")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                AnimalPicker(animals: shown, selection: $selection)
            }
            .disabled(isSaving)
            .safeAreaInset(edge: .bottom) {
                Button(selection.isEmpty ? "Aucune n'est \(name)" : "C'est \(name) (\(selection.count))") { save() }
                    .buttonStyle(.glassProminent)
                    .disabled(isSaving || shown.isEmpty)
                    .padding()
            }
            .navigationTitle("C'est \(name) ?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } }
            }
            .onAppear { showNext() }
        }
    }

    private func save() {
        isSaving = true
        Task {
            await library.answer(
                for: id, confirmed: shown.filter { selection.contains($0.id) },
                refused: shown.filter { !selection.contains($0.id) })
            isSaving = false
            showNext()
            if shown.isEmpty { dismiss() }
        }
    }

    /// The list does not follow the analysis, so that nothing moves under the finger.
    private func showNext() {
        shown = Array(library.suggestions(for: id).prefix(Self.batchSize))
        selection = Set(shown.map(\.id))
    }
}

/// Takes pictures out of an animal.
private struct CorrectionView: View {
    let id: NamedAnimal.ID
    @Environment(AnimalLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<SeenAnimal.ID> = []

    var body: some View {
        let animal = library.animal(id)
        NavigationStack {
            ScrollView { AnimalPicker(animals: animal?.seen ?? [], selection: $selection) }
                .navigationTitle("Où n'est-ce pas \(animal?.name ?? "") ?")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Retirer") {
                            let refused = (animal?.seen ?? []).filter { selection.contains($0.id) }
                            Task { await library.answer(for: id, confirmed: [], refused: refused) }
                            dismiss()
                        }
                        .disabled(selection.isEmpty)
                    }
                }
        }
    }
}
