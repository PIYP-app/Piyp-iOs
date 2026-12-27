import SwiftUI

/// A trip and the name of its place, which is looked up when the trip comes on screen.
struct TripCard: View {
    let trip: CollectionIndex.Trip
    var side: CGFloat? = 220
    @Environment(CollectionStore.self) private var collections
    @Environment(PlaceNames.self) private var places

    var body: some View {
        CollectionCard(
            title: places.name(at: trip.coordinate) ?? "Voyage", subtitle: trip.dates,
            item: collections.cover(of: .trip(trip.id)), symbol: "suitcase", side: side)
            .task(id: trip.id) { await places.load([trip.coordinate]) }
    }
}

struct TripsView: View {
    let onOpen: (CollectionIndex.Trip) -> Void
    @Environment(CollectionStore.self) private var collections

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 16) {
                ForEach(collections.index.trips) { trip in
                    Button { onOpen(trip) } label: { TripCard(trip: trip, side: nil) }
                        .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .navigationTitle("Voyages")
        .navigationBarTitleDisplayMode(.inline)
    }
}
