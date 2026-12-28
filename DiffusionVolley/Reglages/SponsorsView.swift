import DiffusionCore
import SwiftUI

struct SponsorsView: View {
    let client: Base44Client
    @Environment(Account.self) private var account
    @State private var sponsors: [Sponsor] = []
    @State private var name = ""
    @State private var logo = ""
    @State private var isBusy = false
    @State private var problem = Problem()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nom", text: $name)
                    LogoPicker(logo: $logo, client: client)
                    Button("Ajouter le commanditaire", action: add).disabled(isBusy || logo.isEmpty || trimmedName.isEmpty)
                } footer: {
                    Text("Les logos activés défilent en bas à droite pendant le jeu et s'affichent ensemble pendant les pauses.")
                }
                Section {
                    ForEach(sponsors) { sponsor in
                        Toggle(isOn: Binding(get: { sponsor.active }, set: { set(sponsor, active: $0) })) {
                            HStack {
                                LogoImage(logo: sponsor.logo)
                                Text(sponsor.name)
                            }
                        }
                    }
                    .onDelete(perform: delete)
                }
            }
            .navigationTitle("Commanditaires")
            .refreshable { await load() }
        }
        .task { await load() }
        .alert(problem)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    private func load() async {
        await problem.catching(account) { sponsors = try await client.sponsors() }
    }

    private func add() {
        isBusy = true
        Task {
            await problem.catching(account) {
                sponsors.append(try await client.createSponsor(name: trimmedName, logo: logo))
                name = ""
                logo = ""
            }
            isBusy = false
        }
    }

    private func set(_ sponsor: Sponsor, active: Bool) {
        guard let index = sponsors.firstIndex(where: { $0.id == sponsor.id }) else { return }
        sponsors[index].active = active
        Task {
            await problem.catching(account) { _ = try await client.setSponsor(sponsor.id, active: active) }
            if problem.message != nil { await load() }
        }
    }

    private func delete(at offsets: IndexSet) {
        let removed = offsets.map { sponsors[$0] }
        sponsors.remove(atOffsets: offsets)
        Task {
            await problem.catching(account) {
                for sponsor in removed { try await client.deleteSponsor(sponsor.id) }
            }
            if problem.message != nil { await load() }
        }
    }
}
