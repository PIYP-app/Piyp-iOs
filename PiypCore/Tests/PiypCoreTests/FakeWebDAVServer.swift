import Foundation

@testable import PiypCore

/// An in-memory WebDAV server that enforces the rules Piyp relies on.
actor FakeWebDAVServer: HTTPTransport {
    enum Fault {
        case status(Int)
        /// The server does the work, but the connection drops before its answer arrives.
        case lostResponse
        /// The server stores only part of the body and still answers 201.
        case truncated
    }

    private(set) var files: [String: Data] = [:]
    private(set) var folders: Set<String> = ["/", "/Private"]
    /// False stands for a server that ignores the `Range` header.
    var supportsRanges = true
    private(set) var bytesRead = 0
    private(set) var requests: [String] = []
    private var fixedName: String?
    private var faults: [String: [Fault]] = [:]
    private let authorization = "Basic " + Data("alex@example.com:secret".utf8).base64EncodedString()

    /// Applies `fault` to the next request that uses this method. Several faults are queued.
    func inject(_ fault: Fault, on method: String) {
        faults[method, default: []].append(fault)
    }

    func disableRanges() { supportsRanges = false }

    func resetCounters() { (requests, bytesRead) = ([], 0) }

    func download(_ request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let (data, response) = try await send(request, body: nil)
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try data.write(to: url)
        return (url, response)
    }

    /// Puts a file on the server without going through Piyp.
    func place(_ data: Data, at path: String) {
        files[path] = data
        var folder = (path as NSString).deletingLastPathComponent
        while folders.insert(folder).inserted { folder = (folder as NSString).deletingLastPathComponent }
    }

    /// Deletes a folder without going through Piyp.
    func removeFolder(_ path: String) {
        folders = folders.filter { $0 != path && !$0.hasPrefix(path + "/") }
        files = files.filter { !$0.key.hasPrefix(path + "/") }
    }

    /// Stands for a file that this account may read but not move.
    func refuseMoves(from name: String) { fixedName = name }

    func headers(for request: URLRequest) async throws -> HTTPURLResponse {
        try await send(request, body: nil).1
    }

    func count(_ method: String) -> Int {
        requests.filter { $0.hasPrefix(method + " ") }.count
    }

    func send(_ request: URLRequest, body: HTTPBody?) async throws -> (Data, HTTPURLResponse) {
        let method = request.httpMethod!
        let path = Self.path(request.url!)
        requests.append("\(method) \(path)")
        var fault: Fault?
        if faults[method]?.isEmpty == false { fault = faults[method]!.removeFirst() }

        if case .status(let status) = fault { return answer(request, status) }
        guard request.value(forHTTPHeaderField: "Authorization") == authorization else { return answer(request, 401) }
        let result = try handle(method, path, request, body, truncated: fault.isTruncated)
        if case .lostResponse = fault { throw URLError(.networkConnectionLost) }
        return result
    }

    private func handle(
        _ method: String, _ path: String, _ request: URLRequest, _ body: HTTPBody?, truncated: Bool
    ) throws -> (Data, HTTPURLResponse) {
        let parent = (path as NSString).deletingLastPathComponent
        switch method {
        case "PROPFIND":
            guard folders.contains(path) || files[path] != nil else { return answer(request, 404) }
            var paths = [path]
            if request.value(forHTTPHeaderField: "Depth") == "1" {
                paths += (Array(folders) + Array(files.keys)).filter {
                    $0 != path && ($0 as NSString).deletingLastPathComponent == path
                }
            }
            return answer(request, 207, Data(listing(paths).utf8))
        case "MKCOL":
            if folders.contains(path) { return answer(request, 405) }
            guard folders.contains(parent) else { return answer(request, 409) }
            // Like kDrive, the root itself is not writable.
            if parent == "/" { return answer(request, 403) }
            folders.insert(path)
            return answer(request, 201)
        case "GET":
            guard let data = files[path] else { return answer(request, 404) }
            guard supportsRanges, let range = request.value(forHTTPHeaderField: "Range") else {
                bytesRead += data.count
                return answer(request, 200, data)
            }
            let bounds = range.dropFirst("bytes=".count).split(separator: "-").map { Int($0)! }
            guard bounds[1] < data.count else { return answer(request, 416) }
            bytesRead += bounds[1] - bounds[0] + 1
            return answer(request, 206, data.subdata(in: bounds[0]..<(bounds[1] + 1)))
        case "PUT":
            guard folders.contains(parent) else { return answer(request, 409) }
            guard case .file(let url, let progress) = body else { return answer(request, 400) }
            let data = try Data(contentsOf: url)
            files[path] = truncated ? data.dropLast() : data
            progress(Int64(data.count))
            return answer(request, 201)
        case "MOVE":
            if (path as NSString).lastPathComponent == fixedName { return answer(request, 403) }
            let target = Self.path(URL(string: request.value(forHTTPHeaderField: "Destination")!)!)
            if request.value(forHTTPHeaderField: "Overwrite") == "F", folders.contains(target) || files[target] != nil {
                return answer(request, 412)
            }
            if folders.contains(path) {
                func moved(_ item: String) -> String {
                    item == path || item.hasPrefix(path + "/") ? target + item.dropFirst(path.count) : item
                }
                folders = Set(folders.map(moved))
                files = Dictionary(uniqueKeysWithValues: files.map { (moved($0.key), $0.value) })
                return answer(request, 201)
            }
            guard files[path] != nil else { return answer(request, 404) }
            guard folders.contains((target as NSString).deletingLastPathComponent) else { return answer(request, 409) }
            let data = files.removeValue(forKey: path)
            files[target] = data
            return answer(request, 201)
        case "DELETE":
            func isDeleted(_ item: String) -> Bool { item == path || item.hasPrefix(path + "/") }
            guard folders.contains(path) || files[path] != nil else { return answer(request, 404) }
            folders = folders.filter { !isDeleted($0) }
            files = files.filter { !isDeleted($0.key) }
            return answer(request, 204)
        default:
            return answer(request, 405)
        }
    }

    private func listing(_ paths: [String]) -> String {
        let responses = paths.map { path in
            let href = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!
            let isFolder = folders.contains(path)
            let properties = isFolder
                ? "<x:resourcetype><x:collection/></x:resourcetype>"
                : "<x:resourcetype/><x:getcontentlength>\(files[path]!.count)</x:getcontentlength><x:getlastmodified>Sat, 26 Dec 2026 06:43:28 GMT</x:getlastmodified>"
            return """
                <x:response><x:href>\(href)\(isFolder && path != "/" ? "/" : "")</x:href>
                <x:propstat><x:prop>\(properties)</x:prop><x:status>HTTP/1.1 200 OK</x:status></x:propstat>
                </x:response>
                """
        }
        return #"<?xml version="1.0"?><x:multistatus xmlns:x="DAV:">"# + responses.joined() + "</x:multistatus>"
    }

    private func answer(_ request: URLRequest, _ status: Int, _ data: Data = Data()) -> (Data, HTTPURLResponse) {
        (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
    }

    private static func path(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}

extension FakeWebDAVServer.Fault? {
    fileprivate var isTruncated: Bool {
        if case .truncated = self { true } else { false }
    }
}
