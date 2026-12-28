import DiffusionCore
import SwiftUI

/// Le résultat du test et le choix de la qualité, avant le direct.
struct ConnectionSection: View {
    let test: ConnectionTest
    let camera: Camera
    let run: () async -> Void

    var body: some View {
        Section("Connexion") {
            if test.isRunning {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Test de la connexion en cours...")
                }
            } else {
                if let speed = test.speed, let verdict = test.verdict { result(speed, verdict) }
                if let failure = test.failure { Text(failure).foregroundStyle(.orange) }
                Button("Refaire le test", systemImage: "arrow.clockwise") { Task { await run() } }
            }
        }
        Section {
            Picker("Qualité", selection: Binding(get: { camera.quality }, set: { quality in Task { await camera.setQuality(quality) } })) {
                ForEach(VideoQuality.allCases) { quality in
                    Text(quality == test.verdict?.recommended ? "\(quality.label), conseillée" : quality.label).tag(quality)
                }
            }
            .disabled(camera.isRecording || test.isRunning)
        } footer: {
            if camera.isRecording { Text("Arrêtez l'enregistrement pour changer la qualité.") } else if let capacity { Text(capacity) }
        }
        if !test.checks.isEmpty {
            Section("Téléphone") { ForEach(test.checks) { CheckRow(check: $0) } }
        }
    }

    @ViewBuilder
    private func result(_ speed: Double, _ verdict: ConnectionVerdict) -> some View {
        let (title, color): (String, Color) = switch verdict.level {
        case .good: ("Bon", .green)
        case .limited: ("Limite", .orange)
        case .poor: ("Insuffisant", .red)
        }
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.title2.bold()).foregroundStyle(color)
                Spacer()
                Text("\((speed / 1_000_000).formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "fr_CA")))) Mbit/s").font(.title3.monospacedDigit())
            }
            Text("Vitesse d'envoi sur \(test.network)").font(.subheadline).foregroundStyle(.secondary)
            if let advice = test.advice { Text(advice).font(.subheadline) }
        }
    }

    private var capacity: String? {
        guard let speed = test.speed else { return nil }
        return switch camera.quality.destinations(at: speed) {
        case 0: "Ce réseau est trop lent pour cette qualité."
        case 1: "Assez pour une seule destination à la fois."
        case let count: "Assez pour \(min(count, 5)) destinations en même temps."
        }
    }
}

private struct CheckRow: View {
    let check: ConnectionTest.Check

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent {
                Text(check.value)
            } label: {
                Label(check.id, systemImage: check.icon)
            }
            if let advice = check.advice { Text(advice).font(.subheadline).foregroundStyle(.orange) }
        }
    }
}
