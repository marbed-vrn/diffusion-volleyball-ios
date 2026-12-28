import DiffusionCore
import SwiftUI

struct DestinationsView: View {
    let client: Base44Client
    @Environment(Account.self) private var account
    @Environment(Channels.self) private var channels
    @State private var destinations: [Destination] = []
    @State private var draft = NewDestination(platform: .youtube)
    @State private var isBusy = false
    @State private var problem = Problem()

    var body: some View {
        NavigationStack {
            Form {
                if channels.hasGoogle || channels.hasFacebook { ChannelsSection(client: client, problem: problem) }
                Section {
                    Picker("Plateforme", selection: Binding(get: { draft.platform }, set: { draft = NewDestination(platform: $0) })) {
                        ForEach(Platform.allCases) { Text($0.label).tag($0) }
                    }
                    TextField("Nom", text: $draft.name)
                    TextField("Adresse du serveur", text: $draft.url, prompt: Text(verbatim: "rtmp://"))
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Clé de diffusion", text: $draft.streamKey)
                    Button("Ajouter la destination", action: add).disabled(isBusy || !isComplete)
                } header: {
                    Text("Avec une clé de diffusion")
                } footer: {
                    Text(draft.platform.help)
                }
                Section {
                    ForEach(destinations) { destination in
                        VStack(alignment: .leading) {
                            Text(destination.name)
                            Text("\(destination.platform.label), clé finissant par \(String(destination.streamKey.suffix(4)))")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onDelete(perform: delete)
                } footer: {
                    if !destinations.isEmpty { Text("Vous seul avez accès à vos clés. Glissez vers la gauche pour supprimer.") }
                }
            }
            .navigationTitle("Destinations")
            .refreshable { await load() }
        }
        .task { await load() }
        .alert(problem)
    }

    private var isComplete: Bool {
        let draft = draft.trimmed
        return !draft.name.isEmpty && !draft.streamKey.isEmpty && !draft.url.isEmpty
    }

    private func load() async {
        await problem.catching(account) { destinations = try await client.destinations() }
    }

    private func add() {
        let new = draft.trimmed
        guard new.isServerValid else {
            problem.message = "L'adresse du serveur doit commencer par rtmp:// ou rtmps://."
            return
        }
        isBusy = true
        Task {
            await problem.catching(account) {
                destinations.append(try await client.create(new))
                draft = NewDestination(platform: new.platform)
            }
            isBusy = false
        }
    }

    private func delete(at offsets: IndexSet) {
        let removed = offsets.map { destinations[$0] }
        destinations.remove(atOffsets: offsets)
        Task {
            await problem.catching(account) {
                for destination in removed { try await client.deleteDestination(destination.id) }
            }
            if problem.message != nil { await load() }
        }
    }
}
