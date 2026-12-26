import Foundation
import Observation
import PiypCore

@MainActor
@Observable
final class BackupSettings {
    private enum Key {
        static let account = "webdavAccount"
        static let parentFolder = "webdavParentFolder"
        static let sourceFolders = "webdavSourceFolders"
        static let allowsCellular = "allowsCellular"
        static let includesVideos = "includesVideos"
        static let nightlyBackup = "nightlyBackup"
    }

    private(set) var account: WebDAVAccount?
    /// Folder that contains the "Piyp" folder, from the top of the server.
    private(set) var parentFolder: [String]?
    /// Folders whose photos are shown although Piyp did not send them.
    var sourceFolders: [[String]] {
        didSet { defaults.set(sourceFolders, forKey: Key.sourceFolders) }
    }

    var allowsCellular: Bool {
        didSet { defaults.set(allowsCellular, forKey: Key.allowsCellular) }
    }
    var includesVideos: Bool {
        didSet { defaults.set(includesVideos, forKey: Key.includesVideos) }
    }
    var isNightlyBackupEnabled: Bool {
        didSet { defaults.set(isNightlyBackupEnabled, forKey: Key.nightlyBackup) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [Key.includesVideos: true, Key.nightlyBackup: true])
        account = defaults.data(forKey: Key.account)
            .flatMap { try? JSONDecoder().decode(WebDAVAccount.self, from: $0) }
        parentFolder = defaults.stringArray(forKey: Key.parentFolder)
        sourceFolders = defaults.array(forKey: Key.sourceFolders) as? [[String]] ?? []
        allowsCellular = defaults.bool(forKey: Key.allowsCellular)
        includesVideos = defaults.bool(forKey: Key.includesVideos)
        isNightlyBackupEnabled = defaults.bool(forKey: Key.nightlyBackup)
    }

    var isConfigured: Bool { account != nil && parentFolder != nil }

    var options: BackupEngine.Options {
        BackupEngine.Options(includesVideos: includesVideos, allowsCellular: allowsCellular)
    }

    func makeStore(allowsCellular: Bool) -> (any RemoteStore)? {
        guard let account, let parentFolder, let password = Keychain.password(for: account) else { return nil }
        let client = WebDAVClient(
            account: account, password: password, transport: URLSessionTransport(allowsCellular: allowsCellular))
        return WebDAVStore(client: client, parent: parentFolder)
    }

    func connect(_ account: WebDAVAccount, password: String, parentFolder: [String]) throws {
        try Keychain.setPassword(password, for: account)
        defaults.set(try JSONEncoder().encode(account), forKey: Key.account)
        defaults.set(parentFolder, forKey: Key.parentFolder)
        self.account = account
        self.parentFolder = parentFolder
    }

    /// Forgets the account on this iPhone. Saved photos stay on the server.
    func disconnect() {
        if let account { Keychain.removePassword(for: account) }
        defaults.removeObject(forKey: Key.account)
        defaults.removeObject(forKey: Key.parentFolder)
        sourceFolders = []
        account = nil
        parentFolder = nil
    }
}
