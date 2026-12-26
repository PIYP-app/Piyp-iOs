import SwiftUI

/// Removes from the iPhone the photos whose copy on the server has been verified.
struct FreeSpaceView: View {
    @Environment(SpaceSaver.self) private var space
    @Environment(BackupEngine.self) private var engine
    @Environment(RemoteLibrary.self) private var remote
    @AppStorage("keptPeriod") private var keptPeriod = SpaceSaver.KeptPeriod.month

    private struct Source: Equatable {
        let period: SpaceSaver.KeptPeriod
        let backedUp: [String: Double]
        let photoCount: Int
    }

    var body: some View {
        Form {
            if let freed = space.freed { freedSection(freed) }
            periodSection
            verificationSection
            if space.readyCount > 0, !space.isRunning { deletionSection }
            failuresSection
        }
        .navigationTitle("Libérer de l'espace")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: Source(period: keptPeriod, backedUp: engine.backedUp, photoCount: remote.photos.count)) {
            space.keptPeriod = keptPeriod
            await space.findCandidates()
        }
    }

    private var periodSection: some View {
        Section {
            Picker("Garder sur l'iPhone", selection: $keptPeriod) {
                Text("Le dernier mois").tag(SpaceSaver.KeptPeriod.month)
                Text("Les 3 derniers mois").tag(SpaceSaver.KeptPeriod.quarter)
                Text("La dernière année").tag(SpaceSaver.KeptPeriod.year)
                Text("Rien").tag(SpaceSaver.KeptPeriod.nothing)
            }
            .disabled(space.isRunning || space.isDeleting)
        } footer: {
            Text("Les favoris et les rafales restent toujours sur l'iPhone.")
        }
    }

    private var verificationSection: some View {
        Section {
            if let message = space.message {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            if space.isRunning {
                if space.pendingCount == 0 {
                    HStack {
                        Text("Préparation…")
                        Spacer()
                        ProgressView()
                    }
                } else {
                    ProgressView(value: space.progress) {
                        Text("Vérification : \(space.completedCount) sur \(space.pendingCount)").monospacedDigit()
                    }
                }
                Button("Arrêter", role: .cancel) { space.stop() }
            } else {
                LabeledContent("Déjà sauvegardés", value: space.candidateCount.formatted())
                if space.unsavedCount > 0 {
                    LabeledContent("Pas encore sauvegardés", value: space.unsavedCount.formatted())
                }
                if space.readyCount < space.candidateCount {
                    Button("Vérifier les copies") { BackupScheduler.startVerification(space) }
                        .disabled(engine.isRunning || space.isDeleting)
                }
            }
        } footer: {
            Text(
                """
                Piyp retélécharge chaque copie et la compare à l'original, octet par octet. Rien n'est effacé \
                à cette étape. Tu peux l'arrêter et effacer ce qui est déjà vérifié.
                """)
        }
    }

    private var deletionSection: some View {
        Section {
            LabeledContent("Copies vérifiées", value: space.readyCount.formatted())
            Button(role: .destructive) {
                Task { await space.deleteVerified() }
            } label: {
                HStack {
                    Text("Effacer de l'iPhone (\(size(space.readySize)))")
                    if space.isDeleting {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(space.isDeleting)
        } footer: {
            Text(
                """
                Ces photos restent visibles dans Piyp, depuis ton stockage. Si Photos iCloud est activé, elles \
                disparaissent aussi d'iCloud et de tes autres appareils.
                """)
        }
    }

    private func freedSection(_ freed: SpaceSaver.Freed) -> some View {
        Section {
            Label {
                Text(
                    freed.count == 1
                        ? "1 élément effacé (\(size(freed.size)))"
                        : "\(freed.count.formatted()) éléments effacés (\(size(freed.size)))")
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        } footer: {
            Text(
                """
                iOS les garde 30 jours. Pour récupérer la place tout de suite, vide « Supprimés récemment » \
                dans l'app Photos.
                """)
        }
    }

    @ViewBuilder
    private var failuresSection: some View {
        if !space.failures.isEmpty {
            Section {
                ForEach(space.failures.prefix(20)) { failure in
                    Text(failure.message).font(.subheadline)
                }
            } header: {
                Text("\(space.failures.count) en échec")
            } footer: {
                Text("Ces photos restent sur l'iPhone.")
            }
        }
    }

    private func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }
}
