import PiypCore
import SwiftUI

/// Photos deleted from the server. They stay there until someone deletes them for good.
struct TrashView: View {
    @Environment(RemoteLibrary.self) private var remote
    @State private var isLoading = true
    @State private var isBusy = false
    @State private var message: String?
    @State private var selected: RemoteTrash.Item?
    @State private var isConfirmingDeletion = false
    @State private var isConfirmingEmptying = false

    var body: some View {
        List {
            if let message {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            if !remote.trash.isEmpty {
                Section {
                    ForEach(remote.trash) { item in row(item) }
                } footer: {
                    Text(
                        """
                        \(size) sur ton stockage. Ces photos y restent jusqu'à ce que tu les supprimes \
                        définitivement.
                        """)
                }
            }
        }
        .disabled(isBusy)
        .overlay {
            if remote.trash.isEmpty {
                if isLoading {
                    ProgressView()
                } else if message == nil {
                    ContentUnavailableView(
                        "Corbeille vide", systemImage: "trash",
                        description: Text("Les photos que tu supprimes du stockage arrivent ici."))
                }
            }
        }
        .navigationTitle("Corbeille")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if isBusy {
                    ProgressView()
                } else {
                    Button("Vider") { isConfirmingEmptying = true }
                        .disabled(remote.trash.isEmpty)
                }
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .alert("Vider la corbeille ?", isPresented: $isConfirmingEmptying) {
            Button("Tout supprimer", role: .destructive) {
                // What is on screen, and nothing that arrives in the meantime.
                let items = remote.trash
                run { for item in items { try await remote.deleteForGood(item) } }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            let count = remote.trash.count
            Text(
                count == 1
                    ? "1 élément sera supprimé définitivement du stockage."
                    : "\(count.formatted()) éléments seront supprimés définitivement du stockage.")
        }
        .alert("Supprimer définitivement ?", isPresented: $isConfirmingDeletion, presenting: selected) { item in
            Button("Supprimer", role: .destructive) { run { try await remote.deleteForGood(item) } }
            Button("Annuler", role: .cancel) {}
        } message: { _ in
            Text("Tu ne pourras plus restaurer cet élément.")
        }
    }

    private var size: String {
        remote.trash.reduce(0) { $0 + $1.size }.formatted(.byteCount(style: .file))
    }

    private func row(_ item: RemoteTrash.Item) -> some View {
        Menu {
            Button("Restaurer", systemImage: "arrow.uturn.backward") { run { try await remote.restore(item) } }
            Button("Supprimer définitivement", systemImage: "trash", role: .destructive) {
                selected = item
                isConfirmingDeletion = true
            }
        } label: {
            HStack(spacing: 12) {
                TrashThumbnail(data: item.thumbnail)
                VStack(alignment: .leading) {
                    Text(item.photo.date?.formatted(date: .long, time: .shortened) ?? "Sans date")
                    Text("Supprimée le \(item.deleted.formatted(date: .abbreviated, time: .shortened))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "ellipsis").foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("trashed-photo")
    }

    private func load() async {
        do {
            try await remote.loadTrash()
            message = nil
        } catch {
            message = error.localizedDescription
        }
        isLoading = false
    }

    private func run(_ action: @escaping () async throws -> Void) {
        isBusy = true
        message = nil
        Task {
            do {
                try await action()
            } catch {
                message = error.localizedDescription
            }
            isBusy = false
        }
    }
}

private struct TrashThumbnail: View {
    let data: Data?
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(.rect(cornerRadius: 8))
            .task { image = await data.flatMap(UIImage.init(data:))?.byPreparingForDisplay() }
    }
}
