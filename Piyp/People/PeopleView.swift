import PiypCore
import SwiftUI

/// Opens the people, from a list. Shows nothing where iOS cannot group faces.
struct PeopleLink: View {
    var body: some View {
        #if canImport(MediaIntelligence)
        if #available(iOS 27, *) {
            NavigationLink {
                PeopleView()
            } label: {
                Label("Personnes", systemImage: "person.2")
            }
        }
        #endif
    }
}

extension View {
    /// Gives the people to the screens that show them. Nil where iOS cannot group faces.
    @ViewBuilder
    func people(_ library: AnyObject?) -> some View {
        #if canImport(MediaIntelligence)
        if #available(iOS 27, *), let library = library as? PeopleLibrary {
            environment(library)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if canImport(MediaIntelligence)
/// Everyone who is in several photos.
@available(iOS 27, *)
struct PeopleView: View {
    /// Below that, a group without a name is most often a passer-by.
    private static let minimumPhotoCount = 3

    @Environment(PeopleLibrary.self) private var library
    @Environment(RemoteLibrary.self) private var remote
    @Environment(\.scenePhase) private var scenePhase
    @State private var showsEveryone = false

    private var shown: [Person] {
        showsEveryone
            ? library.people
            : library.people.filter { $0.name != nil || $0.photoIDs.count >= Self.minimumPhotoCount }
    }

    var body: some View {
        let shown = shown
        ScrollView {
            status
            PeopleGrid(people: shown) { person, label in
                NavigationLink { PersonView(id: person.id) } label: { label }
            }
            if !showsEveryone, shown.count < library.people.count {
                Button("Voir aussi les visages rares") { showsEveryone = true }.padding()
            }
        }
        .overlay { if shown.isEmpty, !library.isRunning { empty } }
        .navigationTitle("Personnes")
        .navigationBarTitleDisplayMode(.inline)
        // Also when photos arrive while this screen is open.
        .task(id: remote.photos.count) { library.start() }
        .onChange(of: scenePhase) { _, phase in
            // iOS does not let an app look for faces in the background.
            switch phase {
            case .background: library.stop()
            case .active: library.start()
            default: break
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        VStack(alignment: .leading) {
            if let message = library.message {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            if library.isRunning, library.pendingCount > 0 {
                ProgressView(value: Double(library.completedCount), total: Double(library.pendingCount)) {
                    Text("Recherche des visages : \(library.completedCount) sur \(library.pendingCount)")
                        .monospacedDigit()
                }
            } else if library.isRunning, !library.isLoaded {
                ProgressView().frame(maxWidth: .infinity)
            }
            if library.waitingCount > 0 {
                Text(
                    library.waitingCount == 1
                        ? "1 photo attend le Wi-Fi." : "\(library.waitingCount.formatted()) photos attendent le Wi-Fi.")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .padding(.horizontal)
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("Personne pour l'instant", systemImage: "person.2")
        } description: {
            Text(
                """
                Piyp cherche les visages dans les miniatures de ton stockage, sur cet iPhone. Il montre ceux qui \
                reviennent dans au moins \(Self.minimumPhotoCount) photos.
                """)
        }
    }
}

/// Portraits with a name or a number of photos.
@available(iOS 27, *)
private struct PeopleGrid<Cell: View>: View {
    let people: [Person]
    @ViewBuilder let cell: (Person, PersonLabel) -> Cell

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 16)], spacing: 16) {
            ForEach(people) { person in
                cell(person, PersonLabel(person: person)).buttonStyle(.plain)
            }
        }
        .padding()
    }
}

@available(iOS 27, *)
private struct PersonLabel: View {
    let person: Person
    @Environment(PeopleLibrary.self) private var library
    @State private var portrait: UIImage?

    init(person: Person) { self.person = person }

    private var count: String {
        let count = person.photoIDs.count
        return count == 1 ? "1 photo" : "\(count.formatted()) photos"
    }

    var body: some View {
        VStack {
            Circle().fill(.quaternary)
                .overlay {
                    if let portrait {
                        Image(uiImage: portrait).resizable().scaledToFill()
                    } else {
                        Image(systemName: "person.fill").font(.largeTitle).foregroundStyle(.secondary)
                    }
                }
                .clipShape(.circle)
                .aspectRatio(1, contentMode: .fit)
            if let name = person.name { Text(name).font(.subheadline).lineLimit(1) }
            Text(count).font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .task(id: person.id) { portrait = await library.portrait(of: person) }
    }
}

/// The photos of someone.
@available(iOS 27, *)
struct PersonView: View {
    @State private var id: String
    @Environment(PeopleLibrary.self) private var people
    @Environment(PhotoLibrary.self) private var library
    @Environment(RemoteLibrary.self) private var remote
    @Environment(BackupEngine.self) private var backup
    @State private var timeline = PhotoTimeline.empty
    @State private var version = 0
    @State private var isNaming = false
    @State private var isMerging = false
    @State private var name = ""

    init(id: String) { _id = State(initialValue: id) }

    private struct Content: Equatable {
        let photoIDs: Set<String>
        let libraryVersion: Int
    }

    var body: some View {
        let person = people.person(id)
        PhotoGrid(timeline: timeline, version: version, backedUp: backup.backedUp, remote: remote)
            .ignoresSafeArea()
            .navigationTitle(person?.name ?? "Sans nom")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let person {
                    ToolbarItem(placement: .primaryAction) { menu(for: person) }
                }
            }
            .task(id: Content(photoIDs: person?.photoIDs ?? [], libraryVersion: library.version)) {
                let timeline = await library.timeline.subset(withIdentifiers: Array(person?.photoIDs ?? []))
                guard !Task.isCancelled else { return }
                self.timeline = timeline
                version += 1
            }
            .alert("Qui est-ce ?", isPresented: $isNaming) {
                TextField("Nom", text: $name)
                Button("Annuler", role: .cancel) {}
                Button("Enregistrer") {
                    if let person = people.person(id) { id = people.rename(person, to: name) }
                }
            }
            .sheet(isPresented: $isMerging) {
                if let person = people.person(id) {
                    MergeView(person: person) { other in id = people.merge(person, with: other) }
                }
            }
    }

    private func menu(for person: Person) -> some View {
        Menu("Options", systemImage: "ellipsis") {
            Button(person.name == nil ? "Nommer" : "Renommer", systemImage: "pencil") {
                name = person.name ?? ""
                isNaming = true
            }
            Button("Fusionner avec…", systemImage: "person.2") { isMerging = true }
            if person.groups.count > 1 {
                Button("Séparer les groupes fusionnés", systemImage: "arrow.triangle.branch") { people.split(person) }
            }
        }
    }
}

/// Chooses the other half of someone that iOS took for two people.
@available(iOS 27, *)
private struct MergeView: View {
    let person: Person
    let onChoice: (Person) -> Void
    @Environment(PeopleLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                PeopleGrid(people: library.people.filter { $0.id != person.id }) { other, label in
                    Button {
                        onChoice(other)
                        dismiss()
                    } label: {
                        label
                    }
                }
            }
            .navigationTitle("C'est la même personne que…")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
            }
        }
    }
}
#endif
