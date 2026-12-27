import Foundation

public struct WebDAVAccount: Codable, Sendable, Equatable {
    public let serverURL: URL
    public let username: String

    /// Accepts a full HTTPS address, or a bare kDrive identifier such as `123456`.
    ///
    /// Plain HTTP is refused: Basic authentication sends the password with each request.
    public init?(address: String, username: String) {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let isKDriveID = !address.isEmpty && address.allSatisfy { $0.isASCII && $0.isNumber }
        let text = isKDriveID ? "https://\(address).connect.kdrive.infomaniak.com/" : address
        guard let url = URL(string: text), url.scheme?.lowercased() == "https", url.host() != nil else { return nil }
        self.init(serverURL: url, username: username.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    init(serverURL: URL, username: String) {
        self.serverURL = serverURL
        self.username = username
    }
}

/// The few WebDAV requests that Piyp needs.
public struct WebDAVClient: Sendable {
    private static let properties = Data(
        """
        <?xml version="1.0" encoding="utf-8"?>
        <D:propfind xmlns:D="DAV:"><D:prop><D:resourcetype/><D:getcontentlength/>\
        <D:getlastmodified/></D:prop></D:propfind>
        """.utf8)

    public let account: WebDAVAccount
    private let authorization: String
    private let transport: any HTTPTransport

    public init(account: WebDAVAccount, password: String, transport: any HTTPTransport) {
        self.account = account
        self.transport = transport
        authorization = "Basic " + Data("\(account.username):\(password)".utf8).base64EncodedString()
    }

    /// Nil when the folder does not exist.
    func children(of folder: URL) async throws -> [WebDAVEntry]? {
        // The folder lists itself too.
        let own = Self.normalizedPath(folder)
        return try await propfind(folder, depth: 1)?.filter { Self.normalizedPath($0.url) != own }
    }

    func read(_ url: URL, range: Range<Int64>?) async throws -> Data {
        var request = request("GET", url)
        if let range {
            request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        }
        let (data, response) = try await transport.send(request, body: nil)
        try Self.check(response)
        // A server is free to ignore the range and to answer 200 with the whole file.
        guard let range, response.statusCode != 206 else { return data }
        guard range.upperBound <= data.count else { throw URLError(.cannotDecodeContentData) }
        return data.subdata(in: Int(range.lowerBound)..<Int(range.upperBound))
    }

    func supportsPartialReads(of url: URL) async throws -> Bool {
        var request = request("GET", url)
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let response = try await transport.headers(for: request)
        try Self.check(response)
        return response.statusCode == 206
    }

    func download(_ url: URL, to destination: URL) async throws {
        let (file, response) = try await transport.download(request("GET", url))
        defer { try? FileManager.default.removeItem(at: file) }
        try Self.check(response)
        try FileManager.default.moveItem(at: file, to: destination)
    }

    /// Size of a file, or nil when it does not exist or when the server does not report it.
    func size(of file: URL) async throws -> Int64? {
        try await propfind(file, depth: 0)?.first?.size
    }

    /// Nil when nothing exists at this address.
    func entry(at url: URL) async throws -> WebDAVEntry? {
        try await propfind(url, depth: 0)?.first
    }

    /// Creates a folder whose parent exists. Succeeds when the folder is already there.
    func createFolder(_ url: URL) async throws {
        // Some servers refuse MKCOL on an existing folder with 403 rather than 405, so look first.
        if try await propfind(url, depth: 0)?.first?.isFolder == true { return }
        let response = try await send("MKCOL", url)
        // 405: another upload has just created it.
        guard response.statusCode != 405 else { return }
        try Self.check(response)
    }

    func put(
        _ file: URL, at url: URL, mimeType: String, progress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        try Self.check(
            try await send("PUT", url, headers: ["Content-Type": mimeType], body: .file(file, progress: progress)))
    }

    func move(_ source: URL, to destination: URL, overwrites: Bool = true) async throws {
        try Self.check(
            try await send(
                "MOVE", source,
                headers: ["Destination": destination.absoluteString, "Overwrite": overwrites ? "T" : "F"]))
    }

    func delete(_ url: URL) async throws {
        try Self.check(try await send("DELETE", url))
    }

    /// Nil when nothing exists at this address.
    private func propfind(_ url: URL, depth: Int) async throws -> [WebDAVEntry]? {
        var request = request("PROPFIND", url)
        request.setValue(String(depth), forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await transport.send(request, body: .data(Self.properties))
        if response.statusCode == 404 { return nil }
        try Self.check(response)
        guard response.statusCode == 207 else { throw RemoteStoreError.notWebDAV }
        return try WebDAVListingParser.parse(data, baseURL: url)
    }

    private func send(
        _ method: String, _ url: URL, headers: [String: String] = [:], body: HTTPBody? = nil
    ) async throws -> HTTPURLResponse {
        var request = request(method, url)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return try await transport.send(request, body: body).1
    }

    private func request(_ method: String, _ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        return request
    }

    private static func check(_ response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 200..<300: return
        case 401: throw RemoteStoreError.notSignedIn
        case 403: throw RemoteStoreError.accessDenied
        case 405, 501: throw RemoteStoreError.notWebDAV
        case 412: throw RemoteStoreError.folderInUse
        case 507: throw RemoteStoreError.storageFull
        default: throw RemoteStoreError.server(status: response.statusCode)
        }
    }

    private static func normalizedPath(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}

/// Backs up to any standard WebDAV server: kDrive, Nextcloud, a NAS.
public actor WebDAVStore: RemoteStore {
    public nonisolated let destinationID: String
    public nonisolated let backupFolder: [String]
    private let client: WebDAVClient
    private let backoff: Backoff
    private var knownFolders: Set<URL> = []
    private var hasPartialReads: Bool?

    /// - Parameter folder: where Piyp keeps its files, from the top of the server. Its parent must exist.
    public init(client: WebDAVClient, folder: [String], backoff: Backoff = .exponential) {
        self.client = client
        self.backoff = backoff
        backupFolder = folder
        let root = Self.url(of: backupFolder, from: client.account.serverURL, isFolder: true)
        destinationID = "webdav:\(client.account.username)@\(root.absoluteString)"
    }

    public func prepare() async throws {
        let url = url(of: .backup([]), isFolder: true)
        try await client.createFolder(url)
        knownFolders.insert(url)
    }

    /// Like `prepare()`, but refuses a folder that is already used for something else.
    public func adopt() async throws {
        let entries = try await contents(of: .backup([]))
        let isOurs = entries.allSatisfy { $0.isFolder && $0.name.wholeMatch(of: #/[0-9]{4}|_index|_trash|_collections/#) != nil }
        guard isOurs else { throw RemoteStoreError.folderInUse }
        try await prepare()
    }

    /// Moves the folder and all it contains, on the server itself. Every path that Piyp has saved
    /// starts from this folder, so nothing has to be sent or read again.
    /// - Returns: the store to use from now on.
    public func moving(to folder: [String]) async throws -> WebDAVStore {
        let store = WebDAVStore(client: client, folder: folder, backoff: backoff)
        let source = url(of: .backup([]), isFolder: true)
        let target = store.url(of: .backup([]), isFolder: true)
        if try await client.children(of: source) == nil {
            // Already moved by an attempt whose answer was lost, or never created.
            try await store.adopt()
            return store
        }
        guard try await client.children(of: target) == nil else { throw RemoteStoreError.folderInUse }
        try await client.move(source, to: target, overwrites: false)
        return store
    }

    /// WebDAV has no way to resume, so an interrupted file starts again. The whole sequence is
    /// retried rather than each request: a MOVE whose answer was lost is then seen as done.
    public func upload(
        _ file: BackupFile, progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> UploadOutcome {
        guard file.size > 0 else { throw RemoteStoreError.emptyFile }
        return try await retrying { try await self.attemptUpload(file, progress: progress) }
    }

    public func contents(of folder: RemotePath) async throws -> [RemoteEntry] {
        let url = url(of: folder, isFolder: true)
        let entries = try await retrying { try await self.client.children(of: url) } ?? []
        return entries.map {
            RemoteEntry(name: $0.url.lastPathComponent, isFolder: $0.isFolder, size: $0.size, modified: $0.modified)
        }
    }

    public func read(_ path: RemotePath, range: Range<Int64>?) async throws -> Data {
        let url = url(of: path, isFolder: false)
        return try await retrying { try await self.client.read(url, range: range) }
    }

    public func supportsPartialReads(of path: RemotePath) async throws -> Bool {
        if let hasPartialReads { return hasPartialReads }
        let url = url(of: path, isFolder: false)
        let isSupported = try await retrying { try await self.client.supportsPartialReads(of: url) }
        hasPartialReads = isSupported
        return isSupported
    }

    public func download(_ path: RemotePath, to destination: URL) async throws {
        let url = url(of: path, isFolder: false)
        try await retrying { try await self.client.download(url, to: destination) }
    }

    public func entry(at path: RemotePath) async throws -> RemoteEntry? {
        let url = url(of: path, isFolder: false)
        return try await retrying { try await self.client.entry(at: url) }.map {
            RemoteEntry(name: path.name, isFolder: $0.isFolder, size: $0.size, modified: $0.modified)
        }
    }

    public func move(_ source: RemotePath, to destination: RemotePath) async throws {
        let from = url(of: source, isFolder: false), to = url(of: destination, isFolder: false)
        try await retrying {
            if try await self.client.entry(at: to) != nil {
                // Moved by an attempt whose answer was lost.
                if try await self.client.entry(at: from) == nil { return }
                throw RemoteStoreError.fileExists(name: destination.name)
            }
            try await self.createParent(of: destination)
            try await self.client.move(from, to: to, overwrites: false)
        }
    }

    public func remove(_ path: RemotePath) async throws {
        guard path.isRemovable else { throw RemoteStoreError.accessDenied }
        let url = url(of: path, isFolder: path.components.count == 2 && !path.name.hasSuffix(".json"))
        try await retrying {
            guard try await self.client.entry(at: url) != nil else { return }
            try await self.client.delete(url)
            // A folder can be deleted in part, which WebDAV reports as a success.
            if try await self.client.entry(at: url) != nil { throw RemoteStoreError.server(status: 500) }
        }
    }

    /// Starts from the folder itself, because a kDrive refuses to create anything at its top.
    private func createParent(of path: RemotePath) async throws {
        let components = (path.base == .backup ? backupFolder : []) + path.components.dropLast()
        var missing: [URL] = []
        for count in stride(from: components.count, to: 0, by: -1) {
            let url = Self.url(of: Array(components.prefix(count)), from: client.account.serverURL, isFolder: true)
            if try await client.entry(at: url) != nil { break }
            missing.append(url)
        }
        for url in missing.reversed() { try await client.createFolder(url) }
    }

    private nonisolated func url(of path: RemotePath, isFolder: Bool) -> URL {
        let components = path.base == .backup ? backupFolder + path.components : path.components
        return Self.url(of: components, from: client.account.serverURL, isFolder: isFolder)
    }

    private static func url(of components: [String], from server: URL, isFolder: Bool) -> URL {
        components.enumerated().reduce(server) { url, component in
            let isLast = component.offset == components.count - 1
            return url.appending(
                path: component.element, directoryHint: isLast && !isFolder ? .notDirectory : .isDirectory)
        }
    }

    private func retrying<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        var failures = 0
        while true {
            do {
                return try await operation()
            } catch let error where Self.isTransient(error) {
                failures += 1
                guard failures < backoff.maximumAttempts else { throw error }
                try await backoff.wait(afterAttempt: failures)
            }
        }
    }

    private func attemptUpload(
        _ file: BackupFile, progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> UploadOutcome {
        let folder = try await folder(file.folder)

        // The name contains the content hash, so the same name and size means the same file.
        let target = folder.appending(path: file.name, directoryHint: .notDirectory)
        if try await client.size(of: target) == file.size { return .alreadyPresent }

        // Under a temporary name, so that an interrupted transfer never looks like a finished one.
        let partial = folder.appending(path: file.name + ".part", directoryHint: .notDirectory)
        try await client.put(file.localURL, at: partial, mimeType: file.mimeType, progress: progress)
        guard try await client.size(of: partial) == file.size else {
            try? await client.delete(partial)
            throw RemoteStoreError.verificationFailed(name: file.name)
        }
        try await client.move(partial, to: target)
        return .uploaded
    }

    /// Creates the missing folders on the way.
    private func folder(_ path: [String]) async throws -> URL {
        var url = url(of: .backup([]), isFolder: true)
        if !knownFolders.contains(url) { try await prepare() }
        for component in path {
            url = url.appending(path: component, directoryHint: .isDirectory)
            if knownFolders.contains(url) { continue }
            try await client.createFolder(url)
            knownFolders.insert(url)
        }
        return url
    }

    private static func isTransient(_ error: any Error) -> Bool {
        if case RemoteStoreError.server(let status) = error {
            return [408, 423, 429].contains(status) || status >= 500
        }
        guard let error = error as? URLError else { return false }
        return [.timedOut, .networkConnectionLost, .cannotConnectToHost, .badServerResponse].contains(error.code)
    }
}
