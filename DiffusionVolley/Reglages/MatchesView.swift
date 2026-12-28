import DiffusionCore
import SwiftUI

struct MatchesView: View {
    let client: Base44Client
    @Environment(Account.self) private var account
    @Environment(Channels.self) private var channels
    @State private var matches: [Match]?
    @State private var problem = Problem()
    @State private var isCreating = false
    @State private var path: [Match.ID] = []

    var body: some View {
        NavigationStack(path: $path) {
            List(matches ?? []) { match in
                NavigationLink(value: match.id) { MatchRow(match: match) }
            }
            .overlay {
                if let matches, matches.isEmpty {
                    ContentUnavailableView("Aucun match", systemImage: "volleyball", description: Text("Créez un match pour ouvrir la caméra."))
                } else if matches == nil, problem.message == nil {
                    ProgressView()
                }
            }
            .navigationTitle("Matchs")
            .navigationDestination(for: Match.ID.self) { id in
                if let match = matches?.first(where: { $0.id == id }) {
                    MatchView(client: client, match: match, onChange: load)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Déconnexion") {
                        channels.removeAll()
                        account.signOut()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Nouveau match", systemImage: "plus") { isCreating = true }
                }
            }
            .refreshable { await load() }
        }
        .task { await load() }
        .alert(problem)
        .sheet(isPresented: $isCreating) {
            NavigationStack {
                MatchForm(client: client, settings: MatchSettings(), action: "Créer") { settings in
                    let match = try await client.create(settings)
                    await load()
                    isCreating = false
                    path = [match.id]
                }
                .navigationTitle("Nouveau match")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Annuler") { isCreating = false } }
                }
            }
        }
    }

    private func load() async {
        await problem.catching(account) { matches = try await client.matches() }
    }
}

private struct MatchRow: View {
    let match: Match

    var body: some View {
        let won = match.live.setsWon
        VStack(alignment: .leading, spacing: 4) {
            Text("\(match.settings.home.name) contre \(match.settings.away.name)").font(.headline)
            HStack {
                if !match.settings.title.isEmpty { Text(match.settings.title) }
                Spacer()
                Text("\(won.home) - \(won.away)").monospacedDigit()
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }
}

struct MatchView: View {
    let client: Base44Client
    let match: Match
    let onChange: () async -> Void
    @Environment(Account.self) private var account
    @Environment(\.dismiss) private var dismiss
    @State private var problem = Problem()
    @State private var isFilming = false
    @State private var isDeleting = false

    var body: some View {
        MatchForm(client: client, settings: match.settings, action: "Enregistrer") { settings in
            _ = try await client.update(match.id, settings)
            await onChange()
        } header: {
            Section {
                Button { isFilming = true } label: {
                    Label("Ouvrir la caméra", systemImage: "video.fill").frame(maxWidth: .infinity).font(.headline)
                }
                if let key = match.scoreKey {
                    ShareLink(item: Base44Client.site.appending(path: "pointage/\(key)")) {
                        Label("Partager le pointage à distance", systemImage: "square.and.arrow.up")
                    }
                }
            } footer: {
                Text("La personne qui reçoit le lien tient le pointage sur son téléphone, sans compte.")
            }
        } footer: {
            Section {
                Button("Supprimer le match", role: .destructive) { isDeleting = true }
            }
        }
        .navigationTitle("Réglages du match")
        .navigationBarTitleDisplayMode(.inline)
        .alert(problem)
        .confirmationDialog("Supprimer ce match?", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Supprimer", role: .destructive, action: delete)
        } message: {
            Text("Le pointage et le lien partagé cesseront de fonctionner.")
        }
        .fullScreenCover(isPresented: $isFilming, onDismiss: { Task { await onChange() } }) {
            StudioView(match: match, client: client)
        }
    }

    private func delete() {
        Task {
            await problem.catching(account) {
                try await client.deleteMatch(match.id)
                dismiss()
                await onChange()
            }
        }
    }
}
