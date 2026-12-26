import PiypCore
import SwiftUI

/// Asks for the account, then where the photos are, then where Piyp may keep its own files.
struct ConnectionView: View {
    private enum Step: Hashable {
        case photos([String])
        case workFolder
        case parent([String])
    }

    private struct Connection {
        let account: WebDAVAccount
        let password: String

        func store(folder: [String]) -> WebDAVStore {
            // The person is waiting in front of the screen, so any network will do.
            let transport = URLSessionTransport(allowsCellular: true)
            return WebDAVStore(
                client: WebDAVClient(account: account, password: password, transport: transport), folder: folder)
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(BackupSettings.self) private var settings
    @Environment(BackupEngine.self) private var engine
    @Environment(RemoteLibrary.self) private var remote
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var message: String?
    @State private var isBusy = false
    @State private var connection: Connection?
    @State private var path: [Step] = []
    @State private var photosFolder: [String]?
    @State private var workFolder = WorkFolder()

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                Section {
                    TextField("ID kDrive ou adresse https://", text: $address)
                        .keyboardType(.URL)
                    TextField("E-mail ou identifiant", text: $username)
                        .keyboardType(.emailAddress)
                        .textContentType(.username)
                    SecureField("Mot de passe d'application", text: $password)
                        .textContentType(.password)
                } footer: {
                    Text(
                        """
                        L'ID kDrive est le nombre qui suit « /drive/ » dans l'adresse de ton kDrive. \
                        Crée un mot de passe d'application dans ton compte Infomaniak : \
                        il se révoque sans changer ton mot de passe principal.
                        """)
                }
                if let message {
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .navigationTitle("Connexion")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isBusy {
                        ProgressView()
                    } else {
                        Button("Continuer") { Task { await signIn() } }
                            .disabled(address.isEmpty || username.isEmpty || password.isEmpty)
                    }
                }
            }
            .navigationDestination(for: Step.self) { step in
                if let connection { destination(step, connection) }
            }
        }
    }

    @ViewBuilder
    private func destination(_ step: Step, _ connection: Connection) -> some View {
        switch step {
        case .photos(let folder):
            FolderPicker(
                folder: folder, store: connection.store(folder: []),
                explanation: "Choisis le dossier qui contient déjà tes photos. Piyp les affiche sans rien y changer.",
                step: { Step.photos($0) }
            ) {
                photosFolder = folder
                path.append(.workFolder)
            }
            .safeAreaInset(edge: .bottom) {
                Button("Je n'ai pas encore de photos ici") {
                    photosFolder = nil
                    path.append(.workFolder)
                }
                .buttonStyle(.glass)
                .padding()
            }
        case .workFolder:
            WorkFolderForm(workFolder: $workFolder, parentStep: Step.parent([]), actionTitle: "Terminer") {
                try await finish(connection)
            }
        case .parent(let folder):
            FolderPicker(
                folder: folder, store: connection.store(folder: []),
                explanation: "Piyp créera son dossier de travail à l'intérieur de celui que tu choisis.",
                step: { Step.parent($0) }
            ) {
                workFolder.parent = folder
                path.removeAll { if case .parent = $0 { true } else { false } }
            }
        }
    }

    private func signIn() async {
        guard let account = WebDAVAccount(address: address, username: username) else {
            message = "Entre l'ID de ton kDrive, ou une adresse qui commence par https://."
            return
        }
        isBusy = true
        defer { isBusy = false }
        let connection = Connection(account: account, password: password)
        do {
            let entries = try await connection.store(folder: []).contents(of: .server([]))
            // The personal folder of a kDrive. Its top level is not a place to create folders.
            workFolder.parent = entries.contains { $0.isFolder && $0.name == "Private" } ? ["Private"] : []
            message = nil
            self.connection = connection
            path = [.photos([])]
        } catch {
            message = error.localizedDescription
        }
    }

    private func finish(_ connection: Connection) async throws {
        // Creates the folder now, so that a read-only place is refused here and not at night.
        try await connection.store(folder: workFolder.path).adopt()
        try settings.connect(connection.account, password: connection.password, workFolder: workFolder.path)
        settings.sourceFolders = photosFolder.map { [$0] } ?? []
        await engine.loadHistory()
        Task { await remote.refresh() }
        dismiss()
    }
}
