import Foundation

public enum HTTPBody: Sendable {
    case data(Data)
    /// - Parameter progress: receives the total number of bytes sent so far.
    case file(URL, progress: @Sendable (Int64) -> Void)
}

/// The network boundary, replaced by an in-memory server in tests.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest, body: HTTPBody?) async throws -> (Data, HTTPURLResponse)
    /// Saves the response body in a temporary file, which the caller has to move.
    func download(_ request: URLRequest) async throws -> (URL, HTTPURLResponse)
    /// Reads the response headers and gives up on the body.
    func headers(for request: URLRequest) async throws -> HTTPURLResponse
}

public struct URLSessionTransport: HTTPTransport {
    private final class ProgressDelegate: NSObject, URLSessionTaskDelegate {
        private let progress: @Sendable (Int64) -> Void

        init(progress: @escaping @Sendable (Int64) -> Void) {
            self.progress = progress
        }

        func urlSession(
            _ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
            totalBytesSent: Int64, totalBytesExpectedToSend: Int64
        ) {
            progress(totalBytesSent)
        }
    }

    // Shared by every store: a session keeps its connections open until the app ends.
    private static let anyNetwork = makeSession(allowsCellular: true)
    private static let wifiOnly = makeSession(allowsCellular: false)

    private let session: URLSession

    /// - Parameter allowsCellular: when false, requests fail on cellular and personal hotspots.
    public init(allowsCellular: Bool) {
        session = allowsCellular ? Self.anyNetwork : Self.wifiOnly
    }

    private static func makeSession(allowsCellular: Bool) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.allowsExpensiveNetworkAccess = allowsCellular
        // The app has its own caches. This one adds the conditions of a cached GET to the next requests
        // for the same file, and a server may then refuse to delete it with 412.
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        // Counted between two packets, and a server may take a while to store a large video.
        configuration.timeoutIntervalForRequest = 300
        configuration.timeoutIntervalForResource = 24 * 60 * 60
        return URLSession(configuration: configuration)
    }

    public func send(_ request: URLRequest, body: HTTPBody?) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = switch body {
        case .data(let data):
            try await session.upload(for: request, from: data)
        case .file(let url, let progress):
            try await session.upload(for: request, fromFile: url, delegate: ProgressDelegate(progress: progress))
        case nil:
            try await session.data(for: request)
        }
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }

    public func download(_ request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let (url, response) = try await session.download(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (url, response)
    }

    public func headers(for request: URLRequest) async throws -> HTTPURLResponse {
        let (bytes, response) = try await session.bytes(for: request)
        bytes.task.cancel()
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return response
    }
}

/// Waits between attempts. Injected so that tests do not sleep.
public struct Backoff: Sendable {
    public let maximumAttempts: Int
    private let sleep: @Sendable (Int) async throws -> Void

    public init(maximumAttempts: Int, sleep: @escaping @Sendable (Int) async throws -> Void) {
        self.maximumAttempts = maximumAttempts
        self.sleep = sleep
    }

    /// 1 s, 2 s, 4 s, plus up to one second of jitter.
    public static let exponential = Backoff(maximumAttempts: 4) { attempt in
        try await Task.sleep(for: .seconds(Double(1 << (attempt - 1)) + .random(in: 0...1)))
    }

    /// - Parameter attempt: the number of attempts that have failed so far, from 1.
    public func wait(afterAttempt attempt: Int) async throws {
        try await sleep(attempt)
    }
}
