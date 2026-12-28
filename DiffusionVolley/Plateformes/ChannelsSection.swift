import AuthenticationServices
import DiffusionCore
import SwiftUI

/// Se connecter à YouTube et à Facebook, avec autant de comptes que voulu.
struct ChannelsSection: View {
    let client: Base44Client
    let problem: Problem
    @Environment(Channels.self) private var channels
    @Environment(\.webAuthenticationSession) private var web
    @State private var isBusy = false

    var body: some View {
        Section {
            ForEach(channels.all) { channel in
                VStack(alignment: .leading) {
                    Text(channel.title)
                    Text(channel.platform.label).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .onDelete { offsets in
                for channel in offsets.map({ channels.all[$0] }) { channels.remove(channel) }
            }
            if channels.hasGoogle {
                Button("Se connecter à YouTube", systemImage: "play.rectangle.fill") {
                    connect {
                        try await channels.connectYouTube { page, scheme in
                            try await web.authenticate(using: page, callbackURLScheme: scheme)
                        }
                    }
                }
            }
            if channels.hasFacebook {
                Button("Se connecter à Facebook", systemImage: "person.2.fill") {
                    connect {
                        // Session privée : Facebook redemande le compte, ce qui permet d'en ajouter plusieurs.
                        try await channels.connectFacebook(client: client) { page, scheme in
                            try await web.authenticate(using: page, callbackURLScheme: scheme, preferredBrowserSession: .ephemeral)
                        }
                    }
                }
            }
        } header: {
            Text("Vos chaînes et vos pages")
        } footer: {
            Text("Recommencez pour ajouter une autre chaîne ou un autre compte. Les accès restent sur cet iPhone. Glissez vers la gauche pour déconnecter.")
        }
        .disabled(isBusy)
    }

    private func connect(_ work: @escaping () async throws -> Void) {
        isBusy = true
        Task {
            do {
                try await work()
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            } catch {
                problem.message = error.localizedDescription
            }
            isBusy = false
        }
    }
}

/// Titre et visibilité du prochain direct sur une chaîne connectée.
struct LiveDetailsSection: View {
    @Bindable var channels: Channels

    var body: some View {
        Section {
            TextField("Titre du direct", text: $channels.title)
            if channels.all.contains(where: { $0.platform == .youtube }) {
                Picker("Visibilité sur YouTube", selection: $channels.privacy) {
                    ForEach(LivePrivacy.allCases) { Text($0.label).tag($0) }
                }
            }
        } header: {
            Text("Votre direct")
        } footer: {
            if channels.all.contains(where: { $0.platform == .facebook }) { Text("Sur une page Facebook, le direct est toujours public.") }
        }
    }
}
