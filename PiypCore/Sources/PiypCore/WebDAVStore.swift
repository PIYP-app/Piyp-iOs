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
        <D:propfind xmlns:D="DAV:"><D:prop><D:resourcetype/><D:getcontentlength/></D:prop></D:propfind>
        """.utf8)

    public let account: WebDAVAccount
    private let authorization: String
    private let transport: any HTTPTransport

    public init(account: WebDAVAccount, password: String, transport: any HTTPTransport) {
        self.account = account
        self.transport = transport
        authorization = "Basic " + Data("\(account.username):\(password)".utf8).base64EncodedString()
    }

    /// Folders directly inside `folder`, sorted by name.
    public func subfolders(of folder: URL) async throws -> [WebDAVEntry] {
        guard let entries = try await propfind(folder, depth: 1) else { throw RemoteStoreError.server(status: 404) }
        // The folder lists itself too.
        let own = Self.normalizedPath(folder)
        return entries
            .filter { $0.isFolder && Self.normalizedPath($0.url) != own }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Size of a file, or nil when it does not exist or when the server does not report it.
    func size(of file: URL) async throws -> Int64? {
        try await propfind(file, depth: 0)?.first?.size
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

    func move(_ source: URL, to destination: URL) async throws {
        try Self.check(
            try await send(
                "MOVE", source, headers: ["Destination": destination.absoluteString, "Overwrite": "T"]))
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
    private let client: WebDAVClient
    private let root: URL
    private let backoff: Backoff
    private var knownFolders: Set<URL> = []

    /// - Parameter parent: existing folder in which Piyp creates its own.
    public init(client: WebDAVClient, parent: URL, backoff: Backoff = .exponential) {
        self.client = client
        self.backoff = backoff
        root = parent.appending(path: "Piyp", directoryHint: .isDirectory)
        destinationID = "webdav:\(client.account.username)@\(root.absoluteString)"
    }

    public func prepare() async throws {
        try await client.createFolder(root)
        knownFolders.insert(root)
    }

    /// WebDAV has no way to resume, so an interrupted file starts again. The whole sequence is
    /// retried rather than each request: a MOVE whose answer was lost is then seen as done.
    public func upload(
        _ file: BackupFile, progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> UploadOutcome {
        guard file.size > 0 else { throw RemoteStoreError.emptyFile }
        var failures = 0
        while true {
            do {
                return try await attemptUpload(file, progress: progress)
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
        var url = root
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
