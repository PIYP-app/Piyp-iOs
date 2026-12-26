import PiypCore
import SwiftUI

struct BackupView: View {
    @Environment(BackupSettings.self) private var settings
    @Environment(BackupEngine.self) private var engine
    @Environment(RemoteLibrary.self) private var remote
    @State private var isConnecting = false
    @State private var isConfirmingDisconnection = false

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                if settings.isConfigured {
                    statusSection
                    failuresSection
                    Section("Options") {
                        Toggle("Inclure les vidéos", isOn: $settings.includesVideos)
                        Toggle("Utiliser les données cellulaires", isOn: $settings.allowsCellular)
                        Toggle("Sauvegarder pendant la charge", isOn: $settings.isNightlyBackupEnabled)
                    }
                    .disabled(engine.isRunning)
                    destinationSection
                } else {
                    introduction
                }
            }
            .navigationTitle("Sauvegarde")
        }
        .sheet(isPresented: $isConnecting) { ConnectionView() }
    }

    private var introduction: some View {
        Section {
            ContentUnavailableView {
                Label("Aucun stockage connecté", systemImage: "externaldrive.badge.plus")
            } description: {
                Text("Connecte ton kDrive, ou tout autre serveur WebDAV, pour y copier tes photos originales.")
            } actions: {
                Button("Connecter un stockage") { isConnecting = true }
                    .buttonStyle(.glassProminent)
            }
        }
    }

    private var statusSection: some View {
        Section {
            switch engine.status {
            case .idle:
                Text(savedSummary)
            case .preparing:
                HStack {
                    Text("Comparaison avec la photothèque…")
                    Spacer()
                    ProgressView()
                }
            case .running:
                ProgressView(value: engine.progress) {
                    Text("\(engine.completedCount) sur \(engine.pendingCount)").monospacedDigit()
                }
            case .finished(let date):
                Label {
                    VStack(alignment: .leading) {
                        Text(engine.failures.isEmpty ? "Tout est sauvegardé" : "Sauvegarde incomplète")
                        Text("\(savedSummary), \(date.formatted(date: .omitted, time: .shortened))")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: engine.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(engine.failures.isEmpty ? .green : .orange)
                }
            case .stopped(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }

            if engine.isRunning {
                Button("Arrêter", role: .cancel) { engine.stop() }
            } else {
                Button("Sauvegarder maintenant") { BackupScheduler.startManualBackup(engine: engine) }
            }
        } footer: {
            Text("Piyp copie tes originaux. Il ne supprime jamais rien, ni sur l'iPhone ni sur le serveur.")
        }
    }

    private var savedSummary: String {
        let count = engine.backedUp.count
        return switch count {
        case 0: "Aucune photo sauvegardée"
        case 1: "1 élément sauvegardé"
        default: "\(count.formatted()) éléments sauvegardés"
        }
    }

    @ViewBuilder
    private var failuresSection: some View {
        if !engine.failures.isEmpty {
            Section("\(engine.failures.count) en échec") {
                ForEach(engine.failures.prefix(20)) { failure in
                    Text(failure.message).font(.subheadline)
                }
            }
        }
    }

    private var destinationSection: some View {
        Section("Stockage") {
            LabeledContent("Compte", value: settings.account?.username ?? "")
            LabeledContent("Serveur", value: settings.account?.serverURL.host() ?? "")
            if let folder = settings.parentFolder {
                LabeledContent(
                    "Dossier", value: folder.appending(path: "Piyp").path(percentEncoded: false))
            }
            if remote.isSyncing {
                LabeledContent("Photos sur le serveur") { ProgressView() }
            } else if let message = remote.message {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else {
                LabeledContent("Photos sur le serveur", value: remote.photos.count.formatted())
            }
            Button("Déconnecter", role: .destructive) { isConfirmingDisconnection = true }
                .disabled(engine.isRunning)
                .confirmationDialog(
                    "Déconnecter ce stockage ?", isPresented: $isConfirmingDisconnection, titleVisibility: .visible
                ) {
                    Button("Déconnecter", role: .destructive) {
                        settings.disconnect()
                        Task {
                            await engine.loadHistory()
                            await remote.refresh()
                        }
                    }
                } message: {
                    Text("Les photos déjà envoyées restent sur le serveur.")
                }
        }
    }
}
