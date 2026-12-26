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
                .environment(model.settings)
                .environment(model.backup)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { BackupScheduler.scheduleNightlyBackup(settings: model.settings) }
        }
    }
}

@MainActor
final class AppModel {
    let library = PhotoLibrary()
    let settings = BackupSettings()
    let backup: BackupEngine

    init() {
        let settings = settings
        backup = BackupEngine(
            ledgerURL: URL.applicationSupportDirectory.appending(path: "backup.sqlite"),
            options: { settings.options },
            makeStore: { settings.makeStore() })
    }
}
