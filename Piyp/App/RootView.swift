import SwiftUI

struct RootView: View {
    private enum Tab: Hashable { case library, collections, places, backup, search }

    @Environment(PhotoLibrary.self) private var library
    @Environment(RemoteLibrary.self) private var remote
    @Environment(BackupEngine.self) private var backup
    @Environment(BackupSettings.self) private var settings
    @Environment(CollectionStore.self) private var collections
    @Environment(PhotoSearcher.self) private var search
    @State private var tab = Tab.library

    var body: some View {
        TabView(selection: $tab) {
            SwiftUI.Tab("Photos", systemImage: "photo.on.rectangle.angled", value: Tab.library) {
                LibraryView()
            }
            SwiftUI.Tab("Collections", systemImage: "rectangle.stack", value: Tab.collections) {
                CollectionsView()
            }
            SwiftUI.Tab("Lieux", systemImage: "map", value: Tab.places) {
                PlacesView()
            }
            SwiftUI.Tab("Sauvegarde", systemImage: "externaldrive.badge.icloud", value: Tab.backup) {
                BackupView()
            }
            SwiftUI.Tab("Rechercher", systemImage: "magnifyingglass", value: Tab.search, role: .search) {
                SearchView()
            }
        }
        .task {
            await backup.loadHistory()
            await library.start()
            await remote.trimCache()
        }
        .onChange(of: remote.photos) { _, photos in
            Task { await library.show(remote: photos) }
        }
        .onChange(of: library.version) {
            Task {
                await collections.show(library.timeline)
                search.resume()
            }
        }
        .onChange(of: settings.workFolder) {
            // Another storage, or the same one at another place.
            Task { await collections.sync() }
        }
        .onChange(of: backup.isRunning) { _, isRunning in
            if !isRunning { Task { await remote.refresh() } }
        }
    }
}
