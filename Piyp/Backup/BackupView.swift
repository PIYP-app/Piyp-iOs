import PiypCore
import SwiftUI

struct BackupView: View {
    @Environment(BackupSettings.self) private var settings
    @Environment(BackupEngine.self) private var engine
    @Environment(RemoteLibrary.self) private var remote
    @Environment(PhotoLibrary.self) private var library
    @State private var isConnecting = false
    @State private var isAddingFolder = false
    @State private var isConfirmingDisconnection = false
    @State private var isMovingFolder = false

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                if settings.isConfigured {
                    if library.access == .granted {
                        statusSection
                        failuresSection
                        Section {
                            NavigationLink("Libérer de l'espace sur l'iPhone") { FreeSpaceView() }
                        }
                    } else {
                        accessSection
                    }
                    if library.access == .granted { automaticSection }
                    existingPhotosSection
                    Section("Options") {
                        if library.access == .granted {
                            Toggle("Inclure les vidéos", isOn: $settings.includesVideos)
                        }
                        Toggle("Utiliser les données cellulaires", isOn: $settings.allowsCellular)
                    }
                    .disabled(engine.isRunning)
                    faceTrialSection
                    destinationSection
                } else {
                    introduction
                }
            }
            .navigationTitle("Sauvegarde")
        }
        .sheet(isPresented: $isConnecting) { ConnectionView() }
        .sheet(isPresented: $isAddingFolder) { SourceFolderView() }
        .sheet(isPresented: $isMovingFolder) { MoveFolderView() }
    }

    private var introduction: some View {
        Section {
            ContentUnavailableView {
                Label("Aucun stockage connecté", systemImage: "externaldrive.badge.plus")
            } description: {
                Text("Connecte ton kDrive, ou tout autre serveur WebDAV, pour voir les photos qui y sont et y copier celles de ton iPhone.")
            } actions: {
                Button("Connecter un stockage") { isConnecting = true }
                    .buttonStyle(.glassProminent)
            }
        }
    }

    private var accessSection: some View {
        Section {
            PhotoAccessButton()
        } footer: {
            Text("Piyp n'a pas accès aux photos de cet iPhone : il n'en affiche et n'en sauvegarde aucune.")
        }
    }

    private var statusSection: some View {
        Section {
            switch engine.status {
            case .idle:
                VStack(alignment: .leading) {
                    Text(savedSummary)
                    if let date = engine.lastRun?.completed {
                        Text("Dernière sauvegarde complète : \(Self.format(date))")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if let problem = engine.lastRun?.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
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
            case .waitingForNetwork:
                HStack {
                    Text("Connexion perdue. La sauvegarde reprendra dès son retour.")
                    Spacer()
                    ProgressView()
                }
            case .finished(let date):
                Label {
                    VStack(alignment: .leading) {
                        Text(engine.failures.isEmpty ? "Tout est sauvegardé" : "Sauvegarde incomplète")
                        Text("\(savedSummary), \(Self.format(date))")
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
                Button("Arrêter", role: .cancel) { engine.pause() }
            } else {
                Button("Sauvegarder maintenant") { BackupScheduler.startBackup(engine) }
            }
        } footer: {
            Text("La sauvegarde copie tes originaux. Elle ne supprime jamais rien, ni sur l'iPhone ni sur le serveur.")
        }
    }

    private static func format(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    private var automaticSection: some View {
        @Bindable var settings = settings
        return Section {
            Toggle("Pendant la charge", isOn: $settings.isNightlyBackupEnabled)
            Toggle("À l'ouverture de Piyp", isOn: $settings.isBackupWhenOpenedEnabled)
        } header: {
            Text("Sauvegarde automatique")
        } footer: {
            Text(
                """
                Tant que ces options sont éteintes, rien n'est sauvegardé sans que tu le demandes. Pendant la \
                charge, iOS choisit le moment, souvent la nuit. Si rien n'aboutit pendant 7 jours, Piyp t'envoie une notification.
                """)
        }
        .onChange(of: settings.isAutomaticBackupEnabled) { _, isEnabled in
            BackupReminder.reset(settings: settings)
            BackupScheduler.scheduleNightlyWork(settings: settings)
            if isEnabled { Task { await BackupReminder.askForPermission() } }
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

    private var existingPhotosSection: some View {
        Section {
            ForEach(settings.sourceFolders, id: \.self) { folder in
                Label(folder.isEmpty ? "Tout le stockage" : folder.joined(separator: "/"), systemImage: "folder")
            }
            .onDelete { offsets in
                settings.sourceFolders.remove(atOffsets: offsets)
                Task { await remote.refresh(rescans: true) }
            }
            Button("Ajouter un dossier") { isAddingFolder = true }
            if !settings.sourceFolders.isEmpty {
                @Bindable var settings = settings
                Toggle("Préparer pendant la charge", isOn: $settings.isNightlyThumbnailsEnabled)
            }

            if remote.isRunning {
                ProgressView(value: remote.progress) {
                    Text("Miniatures : \(remote.completedCount) sur \(remote.pendingCount)").monospacedDigit()
                }
                Button("Arrêter", role: .cancel) { remote.stop() }
            } else if remote.unreadCount > 0 {
                let count = remote.unreadCount
                Button(count == 1 ? "Préparer 1 miniature" : "Préparer \(count.formatted()) miniatures") {
                    BackupScheduler.startThumbnails(remote)
                }
            }
        } header: {
            Text("Photos déjà sur le stockage")
        } footer: {
            Text(
                """
                Une photo que Piyp n'a pas envoyée est téléchargée une fois pour créer sa miniature : \
                quand tu la fais défiler, ou d'avance si tu le demandes.
                """)
        }
    }

    @ViewBuilder
    private var faceTrialSection: some View {
        #if canImport(MediaIntelligence)
        if #available(iOS 27, *) {
            Section {
                PeopleLink()
                NavigationLink("Essai : regrouper les visages") { FaceTrialView(remote: remote, settings: settings) }
            }
        }
        #endif
    }

    private var destinationSection: some View {
        Section("Stockage") {
            LabeledContent("Compte", value: settings.account?.username ?? "")
            LabeledContent("Serveur", value: settings.account?.serverURL.host() ?? "")
            if let folder = settings.workFolder {
                LabeledContent("Dossier de travail", value: folder.joined(separator: "/"))
                Button("Renommer ou déplacer ce dossier") { isMovingFolder = true }
                    .disabled(engine.isRunning || remote.isRunning)
            }
            if remote.isSyncing {
                LabeledContent("Photos sur le serveur") { ProgressView() }
            } else if let message = remote.message {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else {
                LabeledContent("Photos sur le serveur", value: remote.photos.count.formatted())
            }
            NavigationLink("Corbeille") { TrashView() }
            Button("Déconnecter", role: .destructive) { isConfirmingDisconnection = true }
                .disabled(engine.isRunning)
                .confirmationDialog(
                    "Déconnecter ce stockage ?", isPresented: $isConfirmingDisconnection, titleVisibility: .visible
                ) {
                    Button("Déconnecter", role: .destructive) {
                        settings.disconnect()
                        BackupReminder.reset(settings: settings)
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
