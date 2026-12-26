import PiypCore
import SwiftUI

/// Asks for the account, then lets the person pick a folder on the server.
struct ConnectionView: View {
    private struct Connection {
        let account: WebDAVAccount
        let password: String

        func store(parent: [String]) -> WebDAVStore {
            // The person is waiting in front of the screen, so any network will do.
            let transport = URLSessionTransport(allowsCellular: true)
            return WebDAVStore(
                client: WebDAVClient(account: account, password: password, transport: transport), parent: parent)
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
    @State private var path: [[String]] = []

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
            .navigationDestination(for: [String].self) { folder in
                if let connection {
                    FolderPicker(
                        folder: folder, store: connection.store(parent: []),
                        explanation: """
                            Piyp crée un dossier « Piyp » à l'endroit choisi et range les photos par année \
                            et par mois.
                            """
                    ) {
                        try await choose(folder, for: connection)
                    }
                }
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
            _ = try await connection.store(parent: []).contents(of: .server([]))
            message = nil
            self.connection = connection
            path = [[]]
        } catch {
            message = error.localizedDescription
        }
    }

    private func choose(_ folder: [String], for connection: Connection) async throws {
        // Creates the "Piyp" folder now, so that a read-only folder is refused here and not at night.
        try await connection.store(parent: folder).prepare()
        try settings.connect(connection.account, password: connection.password, parentFolder: folder)
        await engine.loadHistory()
        Task { await remote.refresh() }
        dismiss()
    }
}
