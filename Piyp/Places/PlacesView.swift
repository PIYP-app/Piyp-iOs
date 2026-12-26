import MapKit
import Photos
import PiypCore
import SwiftUI

struct PlacesView: View {
    struct Selection: Identifiable {
        let id = UUID()
        let identifiers: [String]
        var timeline: PhotoTimeline
        var version = 0
        let title: String
    }

    @Environment(PhotoLibrary.self) private var library
    @Environment(RemoteLibrary.self) private var remote
    @Environment(BackupEngine.self) private var backup
    @State private var selection: Selection?

    var body: some View {
        PhotoMap(timeline: library.timeline, version: library.version, remote: remote) { identifiers, coordinate in
            Task {
                async let timeline = library.timeline.subset(withIdentifiers: identifiers)
                async let title = Self.placeName(at: coordinate)
                selection = await Selection(identifiers: identifiers, timeline: timeline, title: title ?? "Lieu")
            }
        }
        .ignoresSafeArea()
        .onChange(of: library.version) {
            // A photo opened from the list may have been deleted.
            guard let current = selection else { return }
            Task {
                let timeline = await library.timeline.subset(withIdentifiers: current.identifiers)
                guard selection?.id == current.id else { return }
                selection?.timeline = timeline
                selection?.version += 1
            }
        }
        .sheet(item: $selection) { selection in
            NavigationStack {
                PhotoGrid(timeline: selection.timeline, version: selection.version, backedUp: backup.backedUp, remote: remote)
                    .ignoresSafeArea()
                    .navigationTitle(selection.title)
                    .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium, .large])
        }
    }

    private static func placeName(at coordinate: CLLocationCoordinate2D) async -> String? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let item = try? await MKReverseGeocodingRequest(location: location)?.mapItems.first
        return item?.addressRepresentations?.cityWithContext ?? item?.name
    }
}

private struct LocatedPhoto: Sendable {
    let id: String
    let remotePhoto: RemotePhoto?
    let coordinate: CLLocationCoordinate2D
}

private final class PhotoAnnotation: NSObject, MKAnnotation {
    let photoIdentifier: String
    /// Set for a photo that is only on the server.
    let remotePhoto: RemotePhoto?
    let coordinate: CLLocationCoordinate2D
    let remote: RemoteLibrary

    init(_ photo: LocatedPhoto, remote: RemoteLibrary) {
        photoIdentifier = photo.id
        remotePhoto = photo.remotePhoto
        coordinate = photo.coordinate
        self.remote = remote
    }
}

private struct PhotoMap: UIViewRepresentable {
    let timeline: PhotoTimeline
    let version: Int
    let remote: RemoteLibrary
    let onSelect: ([String], CLLocationCoordinate2D) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        for identifier in [
            MKMapViewDefaultAnnotationViewReuseIdentifier, MKMapViewDefaultClusterAnnotationViewReuseIdentifier,
        ] {
            map.register(PhotoAnnotationView.self, forAnnotationViewWithReuseIdentifier: identifier)
        }
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.onSelect = onSelect
        context.coordinator.show(timeline, version: version, remote: remote, on: map)
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        var onSelect: ([String], CLLocationCoordinate2D) -> Void = { _, _ in }
        private var version: Int?
        private var loading: Task<Void, Never>?

        func show(_ timeline: PhotoTimeline, version: Int, remote: RemoteLibrary, on map: MKMapView) {
            guard self.version != version else { return }
            self.version = version
            loading?.cancel()
            loading = Task {
                let located = await Self.locatedPhotos(in: timeline)
                guard !Task.isCancelled else { return }
                let isFirstLoad = map.annotations.isEmpty
                map.removeAnnotations(map.annotations)
                map.addAnnotations(located.map { PhotoAnnotation($0, remote: remote) })
                // Starts around the latest photo: a whole life of travels does not fit on a phone screen.
                if isFirstLoad, let latest = located.first {
                    map.region = MKCoordinateRegion(
                        center: latest.coordinate, latitudinalMeters: 500_000, longitudinalMeters: 500_000)
                }
            }
        }

        @concurrent
        private nonisolated static func locatedPhotos(in timeline: PhotoTimeline) async -> [LocatedPhoto] {
            (0..<timeline.count).compactMap { index in
                autoreleasepool {
                    let item = timeline.item(at: index)
                    guard let coordinate = item.coordinate, CLLocationCoordinate2DIsValid(coordinate) else { return nil }
                    var remotePhoto: RemotePhoto?
                    if case .remote(let photo) = item { remotePhoto = photo }
                    return LocatedPhoto(id: item.id, remotePhoto: remotePhoto, coordinate: coordinate)
                }
            }
        }

        func mapView(_ map: MKMapView, didSelect annotation: any MKAnnotation) {
            map.deselectAnnotation(annotation, animated: false)
            let members = (annotation as? MKClusterAnnotation)?.memberAnnotations ?? [annotation]
            let identifiers = members.compactMap { ($0 as? PhotoAnnotation)?.photoIdentifier }
            if !identifiers.isEmpty { onSelect(identifiers, annotation.coordinate) }
        }
    }
}

/// A square thumbnail, with the number of photos when it stands for several.
private final class PhotoAnnotationView: MKAnnotationView {
    private static let side: CGFloat = 56

    private let imageView = UIImageView()
    private let countLabel = UILabel()
    private var request: PHImageRequestID?
    private var loading: Task<Void, Never>?

    override var annotation: (any MKAnnotation)? {
        didSet { showAnnotation() }
    }

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame.size = CGSize(width: Self.side, height: Self.side)
        collisionMode = .rectangle

        imageView.frame = bounds
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .secondarySystemBackground
        imageView.layer.cornerRadius = 10
        imageView.layer.borderWidth = 2
        imageView.layer.borderColor = UIColor.white.cgColor
        addSubview(imageView)

        countLabel.font = .preferredFont(forTextStyle: .caption2)
        countLabel.textColor = .white
        countLabel.backgroundColor = .systemBlue
        countLabel.textAlignment = .center
        countLabel.layer.cornerRadius = 9
        countLabel.clipsToBounds = true
        addSubview(countLabel)

        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = "map-photo"
        showAnnotation()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used with storyboards") }

    private func showAnnotation() {
        if let request { PHImageManager.default().cancelImageRequest(request) }
        request = nil
        loading?.cancel()
        imageView.image = nil

        let cluster = annotation as? MKClusterAnnotation
        clusteringIdentifier = cluster == nil ? "photo" : nil
        countLabel.isHidden = cluster == nil
        accessibilityLabel = cluster.map { "\($0.memberAnnotations.count.formatted()) photos" } ?? "Photo"
        if let cluster {
            countLabel.text = cluster.memberAnnotations.count.formatted()
            let width = countLabel.intrinsicContentSize.width + 12
            countLabel.frame = CGRect(x: Self.side - width + 6, y: -6, width: width, height: 18)
        }

        guard let photo = (cluster?.memberAnnotations.first ?? annotation) as? PhotoAnnotation else { return }
        if let remotePhoto = photo.remotePhoto {
            loading = Task { [weak self] in
                let image = await photo.remote.thumbnail(for: remotePhoto)
                if !Task.isCancelled { self?.imageView.image = image }
            }
            return
        }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [photo.photoIdentifier], options: nil).firstObject
        else { return }
        let side = Self.side * traitCollection.displayScale
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        request = PHImageManager.default().requestImage(
            for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill, options: options
        ) { [weak self] image, _ in
            guard let self, let image else { return }
            let current = (annotation as? MKClusterAnnotation)?.memberAnnotations.first ?? annotation
            if (current as? PhotoAnnotation) === photo { imageView.image = image }
        }
    }
}
