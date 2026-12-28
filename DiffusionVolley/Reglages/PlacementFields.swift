import DiffusionCore
import SwiftUI

/// Le choix de l'emplacement et de la taille d'un élément affiché sur la vidéo.
struct PlacementFields: View {
    @Binding var placement: Placement
    let scales: ClosedRange<Int>

    var body: some View {
        Picker("Emplacement", selection: $placement.position) {
            ForEach(ScreenPosition.allCases) { Text($0.label).tag($0) }
        }
        Stepper("Taille : \(placement.scale) %", value: $placement.scale, in: scales, step: 10)
    }
}
