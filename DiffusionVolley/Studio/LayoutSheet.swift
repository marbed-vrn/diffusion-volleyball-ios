import DiffusionCore
import SwiftUI

/// Change la disposition pendant le match. La moitié de l'écran reste libre pour voir le résultat.
struct LayoutSheet: View {
    @Binding var settings: MatchSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Tableau") { PlacementFields(placement: $settings.board, scales: ScreenLayout.boardScales) }
                if settings.showSponsors {
                    Section("Commanditaires") { PlacementFields(placement: $settings.sponsor, scales: ScreenLayout.sponsorScales) }
                }
                Section { Toggle("Statistiques automatiques", isOn: $settings.showStats) }
            }
            .navigationTitle("Affichage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
        }
    }
}
