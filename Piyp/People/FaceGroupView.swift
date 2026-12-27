#if canImport(MediaIntelligence)
import PiypCore
import SwiftUI

/// Every face of a group. A tap opens the whole photo, with the face framed.
@available(iOS 27, *)
struct FaceGroupView: View {
    let group: FaceTrial.Group
    let photos: [RemotePhoto]
    let remote: RemoteLibrary
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                    ForEach(group.faces) { face in
                        NavigationLink {
                            destination(of: face)
                        } label: {
                            Color.clear.aspectRatio(1, contentMode: .fit)
                                .overlay { Image(uiImage: face.image).resizable().scaledToFill() }
                                .clipShape(.rect(cornerRadius: 12))
                        }
                        .accessibilityLabel("Visage")
                    }
                }
                .padding()
            }
            .navigationTitle(group.faces.count == 1 ? "1 visage" : "\(group.faces.count) visages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Terminé") { dismiss() } }
            }
        }
    }

    @ViewBuilder
    private func destination(of face: FaceTrial.Portrait) -> some View {
        if let photo = photos.first(where: { $0.id == face.photoID }) {
            FramedPhoto(photo: photo, bounds: face.bounds, remote: remote)
                .ignoresSafeArea()
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct FramedPhoto: UIViewControllerRepresentable {
    let photo: RemotePhoto
    let bounds: CGRect
    let remote: RemoteLibrary

    func makeUIViewController(context: Context) -> PhotoPageController {
        PhotoPageController(item: .remote(photo), remote: remote, highlight: bounds, onTap: {})
    }

    func updateUIViewController(_ controller: PhotoPageController, context: Context) {}
}
#endif
