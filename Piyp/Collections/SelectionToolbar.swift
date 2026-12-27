import PiypCore
import SwiftUI

/// The button that starts a selection, then the ones that end it and that use it.
struct SelectionToolbar<Action: View>: ToolbarContent {
    @Binding var selection: [PhotoReference]?
    @ViewBuilder let action: Action

    var body: some ToolbarContent {
        if selection == nil {
            ToolbarItem(placement: .primaryAction) {
                Button("Sélectionner") { selection = [] }
            }
        } else {
            ToolbarItem(placement: .cancellationAction) {
                Button("Annuler", role: .cancel) { selection = nil }
            }
            ToolbarItem(placement: .primaryAction) { action }
        }
    }
}

extension [PhotoReference] {
    var selectionTitle: String {
        switch count {
        case 0: "Sélectionne des photos"
        case 1: "1 sélectionnée"
        default: "\(count.formatted()) sélectionnées"
        }
    }
}
