import Foundation
import Observation
import PiypCore

@MainActor
@Observable
final class BackupSettings {
    private enum Key {
        static let account = "webdavAccount"
        static let workFolder = "webdavWorkFolder"
        /// Written by version 2.0.0 (13), which always added "Piyp" to it.
        static let parentFolder = "webdavParentFolder"
        static let sourceFolders = "webdavSourceFolders"
        static let allowsCellular = "allowsCellular"
        static let includesVideos = "includesVideos"
        static let nightlyBackup = "nightlyBackup"
        static let backupWhenOpened = "backupWhenOpened"
        static let nightlyThumbnails = "nightlyThumbnails"
    }

    private(set) var account: WebDAVAccount?
    /// Where Piyp keeps its thumbnails and its backups, from the top of the server.
    private(set) var workFolder: [String]?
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

    var isBackupWhenOpenedEnabled: Bool {
        didSet { defaults.set(isBackupWhenOpenedEnabled, forKey: Key.backupWhenOpened) }
    }

    var isNightlyThumbnailsEnabled: Bool {
        didSet { defaults.set(isNightlyThumbnailsEnabled, forKey: Key.nightlyThumbnails) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [Key.includesVideos: true, Key.nightlyThumbnails: true])
        account = defaults.data(forKey: Key.account)
            .flatMap { try? JSONDecoder().decode(WebDAVAccount.self, from: $0) }
        workFolder = defaults.stringArray(forKey: Key.workFolder)
            ?? defaults.stringArray(forKey: Key.parentFolder).map { $0 + ["Piyp"] }
        sourceFolders = defaults.array(forKey: Key.sourceFolders) as? [[String]] ?? []
        allowsCellular = defaults.bool(forKey: Key.allowsCellular)
        includesVideos = defaults.bool(forKey: Key.includesVideos)
        isNightlyBackupEnabled = defaults.bool(forKey: Key.nightlyBackup)
        isBackupWhenOpenedEnabled = defaults.bool(forKey: Key.backupWhenOpened)
        isNightlyThumbnailsEnabled = defaults.bool(forKey: Key.nightlyThumbnails)
    }

    var isConfigured: Bool { account != nil && workFolder != nil }

    var isAutomaticBackupEnabled: Bool { isNightlyBackupEnabled || isBackupWhenOpenedEnabled }

    /// Nothing leaves the iPhone by itself unless the person has turned it on.
    var backsUpWhenOpened: Bool { isConfigured && isBackupWhenOpenedEnabled && PhotoLibrary.isReadable }
    var backsUpAtNight: Bool { isConfigured && isNightlyBackupEnabled && PhotoLibrary.isReadable }
    var preparesThumbnailsAtNight: Bool { isConfigured && isNightlyThumbnailsEnabled && !sourceFolders.isEmpty }

    var options: BackupEngine.Options {
        BackupEngine.Options(includesVideos: includesVideos, allowsCellular: allowsCellular)
    }

    func makeStore(allowsCellular: Bool) -> WebDAVStore? {
        guard let account, let workFolder, let password = Keychain.password(for: account) else { return nil }
        let client = WebDAVClient(
            account: account, password: password, transport: URLSessionTransport(allowsCellular: allowsCellular))
        return WebDAVStore(client: client, folder: workFolder)
    }

    func connect(_ account: WebDAVAccount, password: String, workFolder: [String]) throws {
        try Keychain.setPassword(password, for: account)
        defaults.set(try JSONEncoder().encode(account), forKey: Key.account)
        self.account = account
        moveWorkFolder(to: workFolder)
    }

    func moveWorkFolder(to folder: [String]) {
        defaults.set(folder, forKey: Key.workFolder)
        defaults.removeObject(forKey: Key.parentFolder)
        workFolder = folder
    }

    /// Forgets the account on this iPhone. Saved photos stay on the server.
    func disconnect() {
        if let account { Keychain.removePassword(for: account) }
        defaults.removeObject(forKey: Key.account)
        defaults.removeObject(forKey: Key.workFolder)
        defaults.removeObject(forKey: Key.parentFolder)
        sourceFolders = []
        account = nil
        workFolder = nil
    }
}
