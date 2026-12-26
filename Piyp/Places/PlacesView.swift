import MapKit
import Photos
import SwiftUI

struct PlacesView: View {
    struct Selection: Identifiable {
        let id = UUID()
        let timeline: PhotoTimeline
        let title: String
    }

    @Environment(PhotoLibrary.self) private var library
    @Environment(BackupEngine.self) private var backup
    @State private var selection: Selection?

    var body: some View {
        if library.access == .denied {
            PhotoAccessView()
        } else {
            PhotoMap(timeline: library.timeline, version: library.version) { identifiers, coordinate in
                Task {
                    async let timeline = PhotoTimeline.make(withIdentifiers: identifiers)
                    async let title = Self.placeName(at: coordinate)
                    selection = await Selection(timeline: timeline, title: title ?? "Lieu")
                }
            }
            .ignoresSafeArea()
            .sheet(item: $selection) { selection in
                NavigationStack {
                    PhotoGrid(timeline: selection.timeline, version: 0, backedUp: backup.backedUp)
                        .ignoresSafeArea()
                        .navigationTitle(selection.title)
                        .navigationBarTitleDisplayMode(.inline)
                }
                .presentationDetents([.medium, .large])
            }
        }
    }

    private static func placeName(at coordinate: CLLocationCoordinate2D) async -> String? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let item = try? await MKReverseGeocodingRequest(location: location)?.mapItems.first
        return item?.addressRepresentations?.cityWithContext ?? item?.name
    }
}

private final class PhotoAnnotation: NSObject, MKAnnotation {
    let assetIdentifier: String
    let coordinate: CLLocationCoordinate2D

    init(assetIdentifier: String, coordinate: CLLocationCoordinate2D) {
        self.assetIdentifier = assetIdentifier
        self.coordinate = coordinate
    }
}

private struct PhotoMap: UIViewRepresentable {
    let timeline: PhotoTimeline
    let version: Int
    let onSelect: ([String], CLLocationCoordinate2D) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.accessibilityIdentifier = "map"
        for identifier in [
            MKMapViewDefaultAnnotationViewReuseIdentifier, MKMapViewDefaultClusterAnnotationViewReuseIdentifier,
        ] {
            map.register(PhotoAnnotationView.self, forAnnotationViewWithReuseIdentifier: identifier)
        }
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.onSelect = onSelect
        context.coordinator.show(timeline, version: version, on: map)
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        var onSelect: ([String], CLLocationCoordinate2D) -> Void = { _, _ in }
        private var version: Int?
        private var loading: Task<Void, Never>?

        func show(_ timeline: PhotoTimeline, version: Int, on map: MKMapView) {
            guard self.version != version else { return }
            self.version = version
            loading?.cancel()
            loading = Task {
                let located = await Self.locatedAssets(in: timeline)
                guard !Task.isCancelled else { return }
                let isFirstLoad = map.annotations.isEmpty
                map.removeAnnotations(map.annotations)
                map.addAnnotations(located.map { PhotoAnnotation(assetIdentifier: $0.id, coordinate: $0.coordinate) })
                if isFirstLoad { map.showAnnotations(map.annotations, animated: false) }
            }
        }

        private struct LocatedAsset: Sendable {
            let id: String
            let coordinate: CLLocationCoordinate2D
        }

        @concurrent
        private nonisolated static func locatedAssets(in timeline: PhotoTimeline) async -> [LocatedAsset] {
            var result: [LocatedAsset] = []
            timeline.assets.enumerateObjects { asset, _, _ in
                guard let coordinate = asset.location?.coordinate, CLLocationCoordinate2DIsValid(coordinate) else { return }
                result.append(LocatedAsset(id: asset.localIdentifier, coordinate: coordinate))
            }
            return result
        }

        func mapView(_ map: MKMapView, didSelect annotation: any MKAnnotation) {
            map.deselectAnnotation(annotation, animated: false)
            let members = (annotation as? MKClusterAnnotation)?.memberAnnotations ?? [annotation]
            let identifiers = members.compactMap { ($0 as? PhotoAnnotation)?.assetIdentifier }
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
        showAnnotation()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used with storyboards") }

    private func showAnnotation() {
        if let request { PHImageManager.default().cancelImageRequest(request) }
        request = nil
        imageView.image = nil

        let cluster = annotation as? MKClusterAnnotation
        clusteringIdentifier = cluster == nil ? "photo" : nil
        countLabel.isHidden = cluster == nil
        if let cluster {
            countLabel.text = cluster.memberAnnotations.count.formatted()
            let width = countLabel.intrinsicContentSize.width + 12
            countLabel.frame = CGRect(x: Self.side - width + 6, y: -6, width: width, height: 18)
        }

        guard let photo = (cluster?.memberAnnotations.first ?? annotation) as? PhotoAnnotation,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [photo.assetIdentifier], options: nil).firstObject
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
