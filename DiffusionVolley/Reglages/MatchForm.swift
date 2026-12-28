import DiffusionCore
import SwiftUI

struct MatchForm<Header: View, Footer: View>: View {
    let client: Base44Client
    let action: String
    let submit: (MatchSettings) async throws -> Void
    let header: Header
    let footer: Footer
    @Environment(Account.self) private var account
    @State private var settings: MatchSettings
    @State private var saved: MatchSettings
    @State private var problem = Problem()
    @State private var isBusy = false

    init(
        client: Base44Client,
        settings: MatchSettings,
        action: String,
        submit: @escaping (MatchSettings) async throws -> Void,
        @ViewBuilder header: () -> Header = { EmptyView() },
        @ViewBuilder footer: () -> Footer = { EmptyView() }
    ) {
        self.client = client
        self.action = action
        self.submit = submit
        self.header = header()
        self.footer = footer()
        _settings = State(initialValue: settings)
        _saved = State(initialValue: settings)
    }

    var body: some View {
        Form {
            header
            SideSection(title: "Équipe locale", side: $settings.home, client: client)
            SideSection(title: "Équipe visiteuse", side: $settings.away, client: client)
            Section("Match") {
                TextField("Titre (facultatif)", text: $settings.title)
                Picker("Format", selection: $settings.format.bestOf) {
                    Text("3 de 5").tag(5)
                    Text("2 de 3").tag(3)
                    Text("1 manche").tag(1)
                }
                Stepper("Points par manche : \(settings.format.points)", value: $settings.format.points, in: 1...99)
                if settings.format.bestOf > 1 {
                    Stepper("Manche décisive : \(settings.format.tiebreak)", value: $settings.format.tiebreak, in: 1...99)
                }
            }
            Section("Commanditaires") {
                Toggle("Afficher pendant le jeu", isOn: $settings.showSponsors)
                if settings.showSponsors {
                    Stepper("Changer toutes les \(settings.sponsorInterval) s", value: $settings.sponsorInterval, in: 3...120)
                }
            }
            Section {
                Toggle("Statistiques automatiques", isOn: $settings.showStats)
            } footer: {
                Text("Séries de points, balles de manche et de match, temps morts et fins de manche.")
            }
            Section("Tableau à l'écran") { PlacementFields(placement: $settings.board, scales: ScreenLayout.boardScales) }
            if settings.showSponsors {
                Section("Commanditaires à l'écran") { PlacementFields(placement: $settings.sponsor, scales: ScreenLayout.sponsorScales) }
            }
            footer
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(action, action: save).disabled(isBusy || !isValid || (action == "Enregistrer" && settings == saved))
            }
        }
        .alert(problem)
    }

    private var isValid: Bool {
        ![settings.home.name, settings.away.name].contains { $0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    private func save() {
        isBusy = true
        Task {
            await problem.catching(account) {
                try await submit(settings)
                saved = settings
            }
            isBusy = false
        }
    }
}

private struct SideSection: View {
    let title: String
    @Binding var side: Side
    let client: Base44Client

    var body: some View {
        Section(title) {
            TextField("Nom", text: $side.name)
            ColorPicker("Couleur", selection: Binding(get: { Color(hex: side.color) }, set: { side.color = $0.hex }), supportsOpacity: false)
            LogoPicker(logo: $side.logo, client: client)
        }
    }
}
