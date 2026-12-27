import BackgroundTasks

/// Long work that shows its progress and can be stopped at any time without losing what is done.
@MainActor
protocol BackgroundWork: AnyObject {
    var isRunning: Bool { get }
    var progress: Double { get }
    var completedCount: Int { get }
    var pendingCount: Int { get }
    /// Whether the last run went to its end.
    var isSuccessful: Bool { get }

    func start()
    func stop()
    func waitUntilFinished() async
}

/// Keeps work going outside the app, in the two ways iOS offers.
@MainActor
enum BackupScheduler {
    // These must match `BGTaskSchedulerPermittedIdentifiers` in Info.plist.
    private static let nightlyIdentifier = "app.piyp.ios.backup.nightly"
    private static let backupIdentifier = "app.piyp.ios.backup.manual"
    private static let thumbnailsIdentifier = "app.piyp.ios.thumbnails.manual"
    private static let verificationIdentifier = "app.piyp.ios.verification.manual"
    /// Once everything is saved, there is no point in running again the same night.
    private static let pauseAfterSuccess: TimeInterval = 6 * 60 * 60

    /// iOS kills an app that does not end its task soon after it expires, and then runs it less often.
    @MainActor
    private final class Completion {
        private var task: BGTask?

        init(_ task: BGTask) { self.task = task }

        var isPending: Bool { task != nil }

        func end(success: Bool) {
            task?.setTaskCompleted(success: success)
            task = nil
        }

        /// Leaves a moment to list what was sent. An export from iCloud may take much longer to stop.
        func endSoon() async {
            try? await Task.sleep(for: .seconds(5))
            end(success: false)
        }
    }

    static func registerTasks(
        backup: BackupEngine, remote: RemoteLibrary, space: SpaceSaver, settings: BackupSettings
    ) {
        register(nightlyIdentifier) { task in
            // A request is only good for one run. Without a new one, there would be no other night
            // until the person opens the app again.
            scheduleNightlyWork(settings: settings)
            var works: [any BackgroundWork] = []
            if settings.backsUpAtNight { works.append(backup) }
            if settings.preparesThumbnailsAtNight { works.append(remote) }
            runNightly(works, with: task) {
                scheduleNightlyWork(settings: settings, after: pauseAfterSuccess)
            }
        }
        register(backupIdentifier) { follow(backup, with: $0) }
        register(thumbnailsIdentifier) { follow(remote, with: $0) }
        register(verificationIdentifier) { follow(space, with: $0) }
    }

    /// Starts now. iOS then lets the work continue after the person leaves the app, with its
    /// progress shown in a Live Activity.
    static func startBackup(_ backup: BackupEngine) {
        start(backup, identifier: backupIdentifier, title: "Sauvegarde des photos")
    }

    static func startThumbnails(_ remote: RemoteLibrary) {
        start(remote, identifier: thumbnailsIdentifier, title: "Préparation des miniatures")
    }

    static func startVerification(_ space: SpaceSaver) {
        start(space, identifier: verificationIdentifier, title: "Vérification des copies")
    }

    /// Asks iOS for a run while the iPhone charges. The system picks the time, usually at night.
    static func scheduleNightlyWork(settings: BackupSettings, after delay: TimeInterval = 0) {
        guard settings.backsUpAtNight || settings.preparesThumbnailsAtNight else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: nightlyIdentifier)
            return
        }
        let request = BGProcessingTaskRequest(identifier: nightlyIdentifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = true
        if delay > 0 { request.earliestBeginDate = Date(timeIntervalSinceNow: delay) }
        // Fails in the simulator, and when Background App Refresh is turned off.
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func register(_ identifier: String, handler: @escaping @MainActor (BGTask) -> Void) {
        let isRegistered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated { handler(task) }
        }
        assert(isRegistered, "\(identifier) is missing from Info.plist")
    }

    private static func start(_ work: any BackgroundWork, identifier: String, title: String) {
        work.start()
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: "Préparation…")
        request.strategy = .fail
        // Refused when the system is busy. The work then simply runs while the app is open.
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func follow(_ work: any BackgroundWork, with task: BGTask) {
        let completion = Completion(task)
        task.expirationHandler = {
            Task { @MainActor in
                work.stop()
                await completion.endSoon()
            }
        }
        Task {
            if let task = task as? BGContinuedProcessingTask {
                // iOS ends tasks that do not report any progress.
                task.progress.totalUnitCount = 10_000
                while work.isRunning, completion.isPending {
                    task.progress.completedUnitCount = Int64(work.progress * 10_000)
                    task.updateTitle(task.title, subtitle: "\(work.completedCount) sur \(work.pendingCount)")
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            await work.waitUntilFinished()
            completion.end(success: work.isSuccessful)
        }
    }

    /// One after the other: saving new photos matters more than preparing thumbnails.
    private static func runNightly(_ works: [any BackgroundWork], with task: BGTask, onSuccess: @escaping @MainActor () -> Void) {
        let completion = Completion(task)
        let run = Task {
            for work in works where !Task.isCancelled {
                // Already started in the app, or still stopping since the last time.
                await work.waitUntilFinished()
                guard !Task.isCancelled else { break }
                work.start()
                await work.waitUntilFinished()
            }
            let isSuccessful = !Task.isCancelled && works.allSatisfy(\.isSuccessful)
            if isSuccessful { onSuccess() }
            completion.end(success: isSuccessful)
        }
        task.expirationHandler = {
            Task { @MainActor in
                run.cancel()
                for work in works { work.stop() }
                await completion.endSoon()
            }
        }
    }
}
