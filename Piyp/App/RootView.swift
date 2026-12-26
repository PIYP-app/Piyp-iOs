import SwiftUI

struct RootView: View {
    private enum Tab: Hashable { case library, places, backup }

    @Environment(PhotoLibrary.self) private var library
    @Environment(RemoteLibrary.self) private var remote
    @Environment(BackupEngine.self) private var backup
    @State private var tab = Tab.library

    var body: some View {
        TabView(selection: $tab) {
            SwiftUI.Tab("Photos", systemImage: "photo.on.rectangle.angled", value: Tab.library) {
                LibraryView()
            }
            SwiftUI.Tab("Lieux", systemImage: "map", value: Tab.places) {
                PlacesView()
            }
            SwiftUI.Tab("Sauvegarde", systemImage: "externaldrive.badge.icloud", value: Tab.backup) {
                BackupView()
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
        .onChange(of: backup.isRunning) { _, isRunning in
            if !isRunning { Task { await remote.refresh() } }
        }
    }
}
