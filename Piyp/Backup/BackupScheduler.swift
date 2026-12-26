import BackgroundTasks

/// Keeps a backup going outside the app, in the two ways iOS offers.
@MainActor
enum BackupScheduler {
    /// Must match `BGTaskSchedulerPermittedIdentifiers` in Info.plist.
    private static let nightlyIdentifier = "app.piyp.ios.backup.nightly"
    private static let manualIdentifier = "app.piyp.ios.backup.manual"

    static func registerTasks(engine: BackupEngine) {
        for identifier in [nightlyIdentifier, manualIdentifier] {
            let isRegistered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
                MainActor.assumeIsolated { follow(engine, with: task) }
            }
            assert(isRegistered, "\(identifier) is missing from Info.plist")
        }
    }

    /// Starts now. iOS then lets the backup continue after the person leaves the app, with its
    /// progress shown in a Live Activity.
    static func startManualBackup(engine: BackupEngine) {
        engine.start()
        let request = BGContinuedProcessingTaskRequest(
            identifier: manualIdentifier, title: "Sauvegarde des photos", subtitle: "Préparation…")
        request.strategy = .fail
        // Refused when the system is busy. The backup then simply runs while the app is open.
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Asks iOS for a run while the iPhone charges. The system picks the time, usually at night.
    static func scheduleNightlyBackup(settings: BackupSettings) {
        guard settings.isNightlyBackupEnabled, settings.isConfigured else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: nightlyIdentifier)
            return
        }
        let request = BGProcessingTaskRequest(identifier: nightlyIdentifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = true
        // Fails in the simulator, and when Background App Refresh is turned off.
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func follow(_ engine: BackupEngine, with task: BGTask) {
        if task.identifier == nightlyIdentifier { engine.start() }
        task.expirationHandler = {
            Task { @MainActor in engine.stop() }
        }
        Task {
            if let task = task as? BGContinuedProcessingTask {
                // iOS ends tasks that do not report any progress.
                task.progress.totalUnitCount = 10_000
                while engine.isRunning {
                    task.progress.completedUnitCount = Int64(engine.progress * 10_000)
                    task.updateTitle(
                        task.title, subtitle: "\(engine.completedCount) sur \(engine.pendingCount)")
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            await engine.waitUntilFinished()
            if case .finished = engine.status {
                task.setTaskCompleted(success: true)
            } else {
                task.setTaskCompleted(success: false)
            }
        }
    }
}
