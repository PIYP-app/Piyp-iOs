#if canImport(MediaIntelligence)
import PiypCore
import SwiftUI

/// Shows how iOS groups the faces of the thumbnails, then of the originals.
@available(iOS 27, *)
struct FaceTrialView: View {
    @State private var trial: FaceTrial
    @State private var showsOriginals = false
    @State private var openedGroup: FaceTrial.Group?
    private let remote: RemoteLibrary

    init(remote: RemoteLibrary, settings: BackupSettings) {
        self.remote = remote
        _trial = State(initialValue: FaceTrial(remote: remote, allowsCellular: { settings.allowsCellular }))
    }

    private var shown: FaceTrial.Result? { showsOriginals ? trial.originals : trial.thumbnails }

    var body: some View {
        Form {
            controlSection
            if let thumbnails = trial.thumbnails {
                resultSection(thumbnails)
                if let shown { groupsSection(shown) }
            }
        }
        .navigationTitle("Essai des visages")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { trial.stop() }
        // A sheet, because leaving this screen stops the analysis.
        .sheet(item: $openedGroup) { FaceGroupView(group: $0, photos: trial.sample, remote: remote) }
        .onChange(of: trial.originals == nil) { _, isMissing in if isMissing { showsOriginals = false } }
    }

    private var controlSection: some View {
        Section {
            if let message = trial.message {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            switch trial.step {
            case .loading(let done, let count):
                ProgressView(value: Double(done), total: Double(max(count, 1))) {
                    Text("Lecture : \(done) sur \(count)").monospacedDigit()
                }
            case .analyzing(let done, let count):
                ProgressView(value: Double(done), total: Double(max(count, 1))) {
                    Text("Recherche des visages : \(done) sur \(count)").monospacedDigit()
                }
            case .grouping:
                HStack {
                    Text("Regroupement…")
                    Spacer()
                    ProgressView()
                }
            case .idle:
                EmptyView()
            }
            if trial.isRunning {
                Button("Arrêter", role: .cancel) { trial.stop() }
            } else {
                Button(trial.thumbnails == nil ? "Analyser les miniatures" : "Recommencer") {
                    trial.analyzeThumbnails()
                }
                if trial.thumbnails != nil, trial.originals == nil {
                    Button("Comparer aux originaux (\(trial.originalsSize.formatted(.byteCount(style: .file))))") {
                        trial.analyzeOriginals()
                    }
                }
            }
        } footer: {
            Text(
                """
                Piyp cherche les visages dans un échantillon de tes photos, sur cet iPhone. Rien n'est envoyé ni \
                gardé. Reste sur cet écran pendant l'analyse.
                """)
        }
    }

    private func resultSection(_ thumbnails: FaceTrial.Result) -> some View {
        Section("Résultat") {
            let lines = lines(thumbnails)
            ForEach(lines, id: \.0) { LabeledContent($0.0, value: $0.1) }
            ShareLink("Partager ces chiffres", item: lines.map { "\($0.0) : \($0.1)" }.joined(separator: "\n"))
        }
    }

    private func lines(_ thumbnails: FaceTrial.Result) -> [(String, String)] {
        func describe(_ result: FaceTrial.Result) -> String {
            "\(result.faces.count) visages, \(result.groups.count) groupes"
        }
        func share(_ part: Int, _ whole: Int) -> String {
            whole == 0 ? "–" : (Double(part) / Double(whole)).formatted(.percent.precision(.fractionLength(0)))
        }
        var lines = [
            ("Photos", thumbnails.photoCount.formatted()),
            ("Miniatures", describe(thumbnails)),
            ("Largeur médiane d'un visage", "\(thumbnails.faceWidth) px"),
            ("Durée", "\(thumbnails.seconds.formatted(.number.precision(.fractionLength(1)))) s"),
        ]
        if thumbnails.unreadablePhotoCount > 0 {
            lines.append(("Miniatures illisibles", thumbnails.unreadablePhotoCount.formatted()))
        }
        if let originals = trial.originals, let comparison = trial.comparison {
            lines += [
                ("Originaux", describe(originals)),
                ("Visages vus aussi en miniature", share(comparison.foundCount, comparison.faceCount)),
                ("Paires regroupées pareil", share(comparison.keptPairCount, comparison.pairCount)),
                (
                    "Paires en trop en miniature",
                    share(comparison.addedPairCount, comparison.keptPairCount + comparison.addedPairCount)
                ),
            ]
        }
        return lines
    }

    @ViewBuilder
    private func groupsSection(_ result: FaceTrial.Result) -> some View {
        Section {
            if trial.originals != nil {
                Picker("Source", selection: $showsOriginals) {
                    Text("Miniatures").tag(false)
                    Text("Originaux").tag(true)
                }
                .pickerStyle(.segmented)
            }
            ForEach(result.groups) { group in
                Button {
                    openedGroup = group
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(group.photoCount == 1 ? "1 photo" : "\(group.photoCount) photos").font(.subheadline)
                            HStack {
                                ForEach(group.faces.prefix(4)) { face in
                                    Image(uiImage: face.image).resizable().scaledToFill()
                                        .frame(width: 60, height: 60).clipShape(.circle)
                                }
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("Groupes")
        } footer: {
            Text(
                """
                Touche un groupe pour voir tous ses visages : ce devrait être une seule personne. Les visages vus \
                une seule fois n'y sont pas.
                """)
        }
    }
}
#endif
