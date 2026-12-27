import SwiftUI

/// Everything that sorts the library: albums, favourites, media types, trash.
struct CollectionsView: View {
    private enum Route: Hashable {
        case photos(CollectionStore.Source)
        case albums
        case trips
        case trash
    }

    @Environment(CollectionStore.self) private var collections
    @Environment(BackupSettings.self) private var settings
    @State private var path: [Route] = []
    @State private var isNaming = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                albumsSection
                PeopleLink()
                NavigationLink { AnimalsView() } label: { Label("Animaux", systemImage: "pawprint") }
                phoneAlbumsSection
                tripsSection
                categoriesSection
                if settings.isConfigured {
                    Section("Utilitaires") {
                        NavigationLink(value: Route.trash) { Label("Corbeille du stockage", systemImage: "trash") }
                    }
                }
            }
            .task { await collections.refreshPhoneAlbums() }
            .navigationTitle("Collections")
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .photos(let source): CollectionDetailView(source: source)
                case .albums: AlbumsView { path.append(.photos(.album($0))) }
                case .trips: TripsView { path.append(.photos(.trip($0.id))) }
                case .trash: TrashView()
                }
            }
            .albumNameAlert("Nouvel album", action: "Créer", isPresented: $isNaming) { name in
                path.append(.photos(.album(collections.createAlbum(named: name))))
            }
        }
    }

    private var albumsSection: some View {
        Section {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    if !collections.favorites.isEmpty {
                        card(.favorites, title: "Favoris", symbol: "heart")
                    }
                    ForEach(collections.albums) { album in
                        card(.album(album.id), title: album.name, symbol: "photo.on.rectangle")
                    }
                    Button { isNaming = true } label: {
                        CollectionCard(title: "Nouvel album", item: nil, symbol: "plus")
                    }
                    .buttonStyle(.plain)
                }
                .frame(height: 190)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            if !collections.albums.isEmpty {
                NavigationLink(value: Route.albums) {
                    LabeledContent("Tous les albums", value: collections.albums.count.formatted())
                }
            }
        } header: {
            Text("Albums")
        } footer: {
            if !settings.isConfigured {
                Text("Tes albums restent sur cet iPhone tant qu'aucun stockage n'est connecté.")
            } else if let message = collections.message, collections.isWaitingForServer {
                Text("Tes derniers changements ne sont pas encore copiés sur ton stockage. \(message)")
            }
        }
    }

    /// A button, because a row of a list only follows a single link.
    private func card(_ source: CollectionStore.Source, title: String, symbol: String) -> some View {
        Button { path.append(.photos(source)) } label: {
            CollectionCard(
                title: title, subtitle: collections.positions(of: source).count.formatted(), item: collections.cover(of: source),
                symbol: symbol)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var phoneAlbumsSection: some View {
        let albums = collections.phoneAlbums
        if !albums.isEmpty {
            Section {
                ForEach(albums) { album in
                    NavigationLink(value: Route.photos(.phoneAlbum(album.id))) {
                        LabeledContent(album.name, value: album.positions.count.formatted())
                    }
                }
                Button("Copier dans Piyp", systemImage: "square.on.square") { collections.copy(albums) }
            } header: {
                Text("Albums de l'app Photos")
            } footer: {
                Text(
                    """
                    iOS retire de ces albums les photos que tu effaces de l'iPhone. Une fois copiés dans Piyp, ils \
                    gardent aussi celles qui sont sur ton stockage. Aucune photo n'est envoyée.
                    """)
            }
        }
    }

    @ViewBuilder
    private var tripsSection: some View {
        let trips = collections.index.trips
        if !trips.isEmpty {
            Section("Voyages") {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(trips.prefix(10)) { trip in
                            Button { path.append(.photos(.trip(trip.id))) } label: { TripCard(trip: trip) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("trip")
                        }
                    }
                    .frame(height: 270)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                NavigationLink(value: Route.trips) {
                    LabeledContent("Tous les voyages", value: trips.count.formatted())
                }
            }
        }
    }

    @ViewBuilder
    private var categoriesSection: some View {
        let categories = MediaCategory.allCases.filter { !collections.positions(of: .category($0)).isEmpty }
        if !categories.isEmpty {
            Section("Types de médias") {
                ForEach(categories) { category in
                    NavigationLink(value: Route.photos(.category(category))) {
                        LabeledContent {
                            Text(collections.positions(of: .category(category)).count.formatted())
                        } label: {
                            Label(category.title, systemImage: category.symbol)
                        }
                    }
                }
            }
        }
    }
}

struct CollectionCard: View {
    let title: String
    var subtitle: String?
    let item: PhotoItem?
    let symbol: String
    var side: CGFloat? = 140

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            CoverImage(item: item, symbol: symbol)
            Text(title).font(.subheadline).lineLimit(1).padding(.top, 4)
            if let subtitle {
                Text(subtitle).lineLimit(1).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(width: side)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct AlbumsView: View {
    let onOpen: (CollectionStore.Album.ID) -> Void
    @Environment(CollectionStore.self) private var collections
    @State private var isNaming = false

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 16) {
                ForEach(collections.albums) { album in
                    Button { onOpen(album.id) } label: {
                        CollectionCard(
                            title: album.name, subtitle: album.positions.count.formatted(), item: collections.cover(of: .album(album.id)),
                            symbol: "photo.on.rectangle", side: nil)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .navigationTitle("Albums")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Nouvel album", systemImage: "plus") { isNaming = true }
            }
        }
        .albumNameAlert("Nouvel album", action: "Créer", isPresented: $isNaming) { name in
            onOpen(collections.createAlbum(named: name))
        }
    }
}
