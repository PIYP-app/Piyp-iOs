import PiypCore
import SwiftUI

/// Asks for the account, then lets the person pick a folder on the server.
struct ConnectionView: View {
    private struct Connection: Hashable {
        let account: WebDAVAccount
        let password: String

        var client: WebDAVClient {
            // The person is waiting in front of the screen, so any network will do.
            WebDAVClient(account: account, password: password, transport: URLSessionTransport(allowsCellular: true))
        }

        static func == (left: Connection, right: Connection) -> Bool {
            left.account == right.account && left.password == right.password
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(account.serverURL)
            hasher.combine(account.username)
        }
    }

    private struct Folder: Hashable {
        let connection: Connection
        let url: URL
        let name: String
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
    @State private var path: [Folder] = []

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
            .navigationDestination(for: Folder.self) { folder in
                FolderPicker(
                    title: folder.name,
                    load: { try await folder.connection.client.subfolders(of: folder.url) },
                    open: { path.append(Folder(connection: folder.connection, url: $0.url, name: $0.name)) },
                    choose: { try await choose(folder) })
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
            _ = try await connection.client.subfolders(of: account.serverURL)
            message = nil
            path = [Folder(connection: connection, url: account.serverURL, name: "Choisir un dossier")]
        } catch {
            message = error.localizedDescription
        }
    }

    private func choose(_ folder: Folder) async throws {
        // Creates the "Piyp" folder now, so that a read-only folder is refused here and not at night.
        try await WebDAVStore(client: folder.connection.client, parent: folder.url).prepare()
        try settings.connect(
            folder.connection.account, password: folder.connection.password, parentFolder: folder.url)
        await engine.loadHistory()
        Task { await remote.refresh() }
        dismiss()
    }
}

private struct FolderPicker: View {
    let title: String
    let load: () async throws -> [WebDAVEntry]
    let open: (WebDAVEntry) -> Void
    let choose: () async throws -> Void

    @State private var folders: [WebDAVEntry]?
    @State private var message: String?
    @State private var isBusy = false

    var body: some View {
        List {
            if let message {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            if let folders {
                Section {
                    ForEach(folders) { folder in
                        Button { open(folder) } label: {
                            HStack {
                                Label(folder.name, systemImage: "folder")
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                } footer: {
                    Text("Piyp crée un dossier « Piyp » à l'endroit choisi et range les photos par année et par mois.")
                }
            } else if message == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(title)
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
                folders = try await load()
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
