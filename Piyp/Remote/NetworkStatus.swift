import Network

/// Tells whether the iPhone is on cellular or on a personal hotspot.
enum NetworkStatus {
    private static let monitor: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.start(queue: .global(qos: .utility))
        return monitor
    }()

    static var isCellular: Bool {
        let path = monitor.currentPath
        return path.status == .satisfied && path.isExpensive
    }

    static func isUsable(allowsCellular: Bool) -> Bool {
        let path = monitor.currentPath
        return path.status == .satisfied && (allowsCellular || !path.isExpensive)
    }

    /// Gives the network, or the server, some time to come back. False when it did not.
    static func waitUntilUsable(allowsCellular: Bool) async throws -> Bool {
        for _ in 0..<60 {
            try await Task.sleep(for: .seconds(5))
            if isUsable(allowsCellular: allowsCellular) { return true }
        }
        return false
    }

    /// The first answer takes a moment to arrive, so ask for it early.
    static func start() { _ = monitor }
}
