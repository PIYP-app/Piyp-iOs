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

    /// The first answer takes a moment to arrive, so ask for it early.
    static func start() { _ = monitor }
}
