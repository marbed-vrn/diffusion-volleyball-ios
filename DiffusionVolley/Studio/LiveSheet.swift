import DiffusionCore
import SwiftUI

/// Démarrer et arrêter la diffusion vers chaque destination.
struct LiveSheet: View {
    let camera: Camera
    let client: Base44Client?
    @Environment(\.dismiss) private var dismiss
    @Environment(Channels.self) private var channels
    @State private var test = ConnectionTest()

    var body: some View {
        NavigationStack {
            List {
                if !camera.isLive { ConnectionSection(test: test, camera: camera) { await run() } }
                if !channels.all.isEmpty, !camera.isLive { LiveDetailsSection(channels: channels) }
                Section {
                    ForEach(camera.outputs) { OutputRow(output: $0, quality: camera.quality) }
                } footer: {
                    if camera.outputs.isEmpty {
                        Text("Aucune destination. Ajoutez YouTube, Facebook ou un serveur RTMP dans l'onglet Destinations.")
                    } else {
                        Text("Chaque destination envoie sa propre vidéo. Avec un réseau lent, choisissez-en une seule.")
                    }
                }
            }
            .navigationTitle("Diffuser")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
            .task { if !camera.isLive { await run() } }
        }
    }

    /// Mesure, puis choisit la qualité conseillée. La personne peut la changer ensuite.
    private func run() async {
        guard let client else { return }
        await test.run(microphone: camera.microphone, isMuted: camera.isMuted) { try await client.measureUpload() }
        if let verdict = test.verdict, !camera.isLive { await camera.setQuality(verdict.recommended) }
    }
}

private struct OutputRow: View {
    let output: LiveOutput
    let quality: VideoQuality

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(output.name)
                Text(status).font(.subheadline).foregroundStyle(output.state == .live ? .red : .secondary)
            }
            Spacer()
            if output.isActive, let page = output.page {
                ShareLink(item: page) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Partager le direct")
            }
            if output.isActive {
                Button("Arrêter", role: .destructive) { output.stop() }
            } else {
                Button("Diffuser") { output.start(quality: quality) }
            }
        }
        .buttonStyle(.bordered)
    }

    private var status: String {
        switch output.state {
        case .idle: output.platform.label
        case .connecting: "Connexion..."
        case .live: output.link == .good ? "En direct" : "En direct, qualité réduite"
        case .reconnecting: "Connexion perdue, reprise en cours..."
        case .failed(let message): message
        }
    }
}
