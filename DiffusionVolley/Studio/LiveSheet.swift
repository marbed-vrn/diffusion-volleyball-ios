import SwiftUI

/// Démarrer et arrêter la diffusion vers chaque destination.
struct LiveSheet: View {
    let camera: Camera
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(camera.outputs) { OutputRow(output: $0) }
                } footer: {
                    if !camera.outputs.isEmpty {
                        Text("Chaque destination envoie sa propre vidéo, jusqu'à 4 Mbit/s. Avec un réseau lent, choisissez-en une seule.")
                    }
                }
            }
            .overlay {
                if camera.outputs.isEmpty {
                    ContentUnavailableView("Aucune destination", systemImage: "antenna.radiowaves.left.and.right", description: Text("Ajoutez YouTube, Facebook ou un serveur RTMP dans l'onglet Destinations."))
                }
            }
            .navigationTitle("Diffuser")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
        }
    }
}

private struct OutputRow: View {
    let output: LiveOutput

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(output.destination.name)
                Text(status).font(.subheadline).foregroundStyle(output.state == .live ? .red : .secondary)
            }
            Spacer()
            if output.isActive {
                Button("Arrêter", role: .destructive) { output.stop() }
            } else {
                Button("Diffuser") { output.start() }
            }
        }
        .buttonStyle(.bordered)
    }

    private var status: String {
        switch output.state {
        case .idle: output.destination.platform.label
        case .connecting: "Connexion..."
        case .live: "En direct"
        case .reconnecting: "Connexion perdue, reprise en cours..."
        case .failed(let message): message
        }
    }
}
