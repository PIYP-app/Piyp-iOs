import SwiftUI

@main
struct PiypApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: AppModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        // iOS only accepts background task handlers registered before the end of launch.
        BackupScheduler.registerTasks(
            backup: model.backup, remote: model.remote, space: model.space, settings: model.settings)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model.library)
                .environment(model.remote)
                .environment(model.settings)
                .environment(model.backup)
                .environment(model.space)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                model.remote.saveLocalState()
                BackupScheduler.scheduleNightlyWork(settings: model.settings)
            case .active: Task { await model.remote.refresh() }
            default: break
            }
        }
    }
}

@MainActor
final class AppModel {
    let library = PhotoLibrary()
    let settings = BackupSettings()
    let remote: RemoteLibrary
    let backup: BackupEngine
    let space: SpaceSaver

    init() {
        let settings = settings
        let remote = RemoteLibrary(
            directory: .applicationSupportDirectory, cacheDirectory: .cachesDirectory,
            sourceFolders: { settings.sourceFolders.map { .server($0) } },
            allowsCellular: { settings.allowsCellular },
            // Looking at photos works on any network. Only backups wait for Wi-Fi.
            makeStore: { settings.makeStore(allowsCellular: true) })
        self.remote = remote
        backup = BackupEngine(
            ledgerURL: URL.applicationSupportDirectory.appending(path: "backup.sqlite"),
            options: { settings.options },
            existingFiles: { try await remote.existingFiles() },
            makeStore: { settings.makeStore(allowsCellular: settings.allowsCellular) })
        remote.backup = backup
        space = SpaceSaver(
            backup: backup, remote: remote, allowsCellular: { settings.allowsCellular },
            makeStore: { settings.makeStore(allowsCellular: settings.allowsCellular) })
    }
}
