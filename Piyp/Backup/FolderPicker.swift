import PiypCore
import SwiftUI

/// Shows the subfolders of one folder of the server, inside a `NavigationStack`.
struct FolderPicker<Step: Hashable>: View {
    /// From the top of the server.
    let folder: [String]
    let store: any RemoteStore
    let explanation: String
    /// The step of the `NavigationStack` that shows a subfolder.
    let step: ([String]) -> Step
    let choose: () async throws -> Void

    @State private var subfolders: [String]?
    @State private var message: String?
    @State private var isBusy = false

    var body: some View {
        List {
            if let message {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            if let subfolders {
                Section {
                    ForEach(subfolders, id: \.self) { name in
                        NavigationLink(value: step(folder + [name])) {
                            Label(name, systemImage: "folder")
                        }
                    }
                } footer: {
                    Text(explanation)
                }
            } else if message == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(folder.last ?? "Choisir un dossier")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if isBusy {
                    ProgressView()
                } else {
                    Button("Choisir") { Task { await confirm() } }
                }
            }
        }
        .task {
            do {
                subfolders = try await store.contents(of: .server(folder))
                    .filter { $0.isFolder && !$0.name.hasPrefix(".") }
                    .map(\.name)
                    .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func confirm() async {
        isBusy = true
        defer { isBusy = false }
        do {
            try await choose()
        } catch {
            message = error.localizedDescription
        }
    }
}

/// Adds a folder of photos that Piyp did not send.
struct SourceFolderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(BackupSettings.self) private var settings
    @Environment(RemoteLibrary.self) private var remote
    @State private var path: [[String]] = []

    var body: some View {
        if let store = settings.makeStore(allowsCellular: true) {
            NavigationStack(path: $path) {
                picker([], store)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Annuler", role: .cancel) { dismiss() }
                        }
                    }
                    .navigationDestination(for: [String].self) { picker($0, store) }
            }
        }
    }

    private func picker(_ folder: [String], _ store: any RemoteStore) -> some View {
        FolderPicker(
            folder: folder, store: store,
            explanation: "Les photos de ce dossier et de ses sous-dossiers s'afficheront dans Piyp. Rien n'est déplacé.",
            step: { $0 }
        ) {
            if !settings.sourceFolders.contains(folder) { settings.sourceFolders.append(folder) }
            Task { await remote.refresh(rescans: true) }
            dismiss()
        }
    }
}
