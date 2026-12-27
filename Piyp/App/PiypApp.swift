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
                .environment(model.collections)
                .people(model.people)
                .environment(model.places)
                .environment(model.analysis)
                .environment(model.search)
                .environment(model.animals)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                model.remote.saveLocalState()
                BackupScheduler.scheduleNightlyWork(settings: model.settings)
                model.collections.finishSync()
                model.search.stop()
                finishUploads()
            case .active:
                model.search.resume()
                Task { await model.collections.sync() }
                Task {
                    await model.remote.refresh()
                    if model.settings.backsUpWhenOpened { model.backup.startByItself() }
                }
            default: break
            }
        }
    }

    /// Uses the seconds that iOS leaves to an app that goes away. A small backup ends there.
    private func finishUploads() {
        guard model.backup.isRunning else { return }
        let time = BackgroundTime()
        Task {
            await model.backup.waitUntilFinished()
            time.end()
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
    let collections: CollectionStore
    /// A `PeopleLibrary`, which only exists since iOS 27.
    let people: AnyObject?
    let places = PlaceNames(directory: .applicationSupportDirectory)
    let analysis: PhotoAnalysis
    let search: PhotoSearcher
    let animals: AnimalLibrary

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
            onSuccess: { BackupReminder.reset(settings: settings) },
            makeStore: { settings.makeStore(allowsCellular: settings.allowsCellular) })
        remote.backup = backup
        // A few kilobytes, which are worth sending on any network.
        collections = CollectionStore(
            directory: .applicationSupportDirectory, makeStore: { settings.makeStore(allowsCellular: true) })
        space = SpaceSaver(
            backup: backup, remote: remote, allowsCellular: { settings.allowsCellular },
            makeStore: { settings.makeStore(allowsCellular: settings.allowsCellular) })
        #if canImport(MediaIntelligence)
        if #available(iOS 27, *) {
            people = PeopleLibrary(
                directory: .applicationSupportDirectory, remote: remote,
                allowsCellular: { settings.allowsCellular })
        } else {
            people = nil
        }
        #else
        people = nil
        #endif
        analysis = PhotoAnalysis(
            directory: .applicationSupportDirectory, remote: remote, allowsCellular: { settings.allowsCellular })
        animals = AnimalLibrary(directory: .applicationSupportDirectory, analysis: analysis, collections: collections)
        search = PhotoSearcher(
            collections: collections, analysis: analysis, places: places, people: people, remote: remote,
            animals: animals)
    }
}
