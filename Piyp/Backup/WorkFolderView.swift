import PiypCore
import SwiftUI

/// Where Piyp keeps its own files on the server.
struct WorkFolder: Equatable {
    var name = "Piyp"
    /// Existing folder, from the top of the server.
    var parent: [String] = []

    var path: [String] { parent + [name.trimmingCharacters(in: .whitespaces)] }

    var isValid: Bool {
        let name = path.last ?? ""
        return !name.isEmpty && !name.hasPrefix(".") && !name.contains("/")
    }
}

/// Asks for the name and the place of that folder, and says what it is for.
struct WorkFolderForm<Step: Hashable>: View {
    @Binding var workFolder: WorkFolder
    /// The step of the `NavigationStack` that picks the parent folder.
    let parentStep: Step
    let actionTitle: String
    let action: () async throws -> Void

    @State private var message: String?
    @State private var isBusy = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Nom") {
                    TextField("Nom", text: $workFolder.name)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                }
                NavigationLink(value: parentStep) {
                    LabeledContent(
                        "Rangé dans",
                        value: workFolder.parent.isEmpty ? "Tout en haut" : workFolder.parent.joined(separator: "/"))
                }
            } footer: {
                Text(
                    """
                    Piyp y met ses miniatures et, si tu actives la sauvegarde, les photos de ton iPhone. \
                    Tes photos déjà en ligne restent où elles sont.

                    Dossier : \(workFolder.path.joined(separator: "/"))
                    """)
            }
            if let message {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
        .navigationTitle("Dossier de travail")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if isBusy {
                    ProgressView()
                } else {
                    Button(actionTitle) { Task { await confirm() } }
                        .disabled(!workFolder.isValid)
                }
            }
        }
        .onChange(of: workFolder) { message = nil }
        .disabled(isBusy)
    }

    private func confirm() async {
        isBusy = true
        defer { isBusy = false }
        do {
            try await action()
        } catch {
            message = error.localizedDescription
        }
    }
}

/// Renames or moves the folder on the server, with everything it contains.
struct MoveFolderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(BackupSettings.self) private var settings
    @Environment(BackupEngine.self) private var engine
    @Environment(RemoteLibrary.self) private var remote
    /// Made once: a new one for each letter typed would read the keychain and open a session every time.
    @State private var store: WebDAVStore?
    @State private var workFolder = WorkFolder()
    @State private var path: [[String]] = []

    var body: some View {
        NavigationStack(path: $path) {
            WorkFolderForm(workFolder: $workFolder, parentStep: [String](), actionTitle: "Déplacer") {
                if let store { try await move(store) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler", role: .cancel) { dismiss() }
                }
            }
            .navigationDestination(for: [String].self) { folder in
                if let store {
                    FolderPicker(
                        folder: folder, store: store,
                        explanation: "Le dossier de travail sera déplacé à l'intérieur de celui que tu choisis.",
                        step: { $0 }
                    ) {
                        workFolder.parent = folder
                        path = []
                    }
                }
            }
        }
        .onAppear {
            guard store == nil, let current = settings.workFolder, let name = current.last else { return }
            store = settings.makeStore(allowsCellular: true)
            workFolder = WorkFolder(name: name, parent: current.dropLast())
        }
    }

    private func move(_ store: WebDAVStore) async throws {
        if workFolder.path != settings.workFolder {
            // It may have started by itself since this screen was opened.
            engine.stop()
            await engine.waitUntilFinished()
            let moved = try await store.moving(to: workFolder.path)
            settings.moveWorkFolder(to: workFolder.path)
            // Losing the history would only cost a new comparison.
            try? await engine.moveHistory(from: store.destinationID, to: moved.destinationID)
            Task { await remote.refresh() }
        }
        dismiss()
    }
}
