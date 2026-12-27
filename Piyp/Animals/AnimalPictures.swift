import PiypCore
import SwiftUI

/// An animal cut out of its photo.
struct AnimalPicture: View {
    let animal: SeenAnimal?
    let kind: AnimalSighting.Kind
    @Environment(AnimalLibrary.self) private var library
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .background(.quaternary)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: kind.symbol).font(.largeTitle).foregroundStyle(.secondary)
                }
            }
            .clipped()
            .task(id: animal?.id) {
                if let animal { image = await library.picture(of: animal) }
            }
    }
}

/// Pictures of animals to choose from. A tap selects or deselects.
struct AnimalPicker: View {
    let animals: [SeenAnimal]
    @Binding var selection: Set<SeenAnimal.ID>

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 4)], spacing: 4) {
            ForEach(animals) { animal in
                let isSelected = selection.contains(animal.id)
                Button {
                    selection.formSymmetricDifference([animal.id])
                } label: {
                    AnimalPicture(animal: animal, kind: animal.sighting.kind)
                        .opacity(isSelected ? 1 : 0.6)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, isSelected ? Color.accentColor : .white)
                                .shadow(radius: 2)
                                .padding(6)
                        }
                        .clipShape(.rect(cornerRadius: 8))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(animal.sighting.kind.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("animal")
            }
        }
        .padding(4)
    }
}
