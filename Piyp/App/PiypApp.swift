import SwiftUI

@main
struct PiypApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: AppModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        // iOS only accepts background task handlers registered before the end of launch.
        BackupScheduler.registerTasks(engine: model.backup)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model.library)
                .environment(model.remote)
                .environment(model.settings)
                .environment(model.backup)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: BackupScheduler.scheduleNightlyBackup(settings: model.settings)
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

    init() {
        let settings = settings
        remote = RemoteLibrary(
            directory: .applicationSupportDirectory, cacheDirectory: .cachesDirectory,
            // Looking at photos works on any network. Only backups wait for Wi-Fi.
            makeStore: { settings.makeStore(allowsCellular: true) })
        backup = BackupEngine(
            ledgerURL: URL.applicationSupportDirectory.appending(path: "backup.sqlite"),
            options: { settings.options },
            makeStore: { settings.makeStore(allowsCellular: settings.allowsCellular) })
    }
}
