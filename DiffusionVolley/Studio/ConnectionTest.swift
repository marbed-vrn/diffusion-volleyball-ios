import DiffusionCore
import Network
import Observation
import UIKit

/// Les vérifications avant le direct : réseau, pile, espace libre et micro.
@MainActor
@Observable
final class ConnectionTest {
    struct Check: Identifiable {
        let id: String
        let icon: String
        let value: String
        /// Quoi faire, si quelque chose ne va pas.
        let advice: String?
    }

    private(set) var isRunning = false
    /// Vitesse d'envoi, en bits par seconde.
    private(set) var speed: Double?
    private(set) var failure: String?
    private(set) var checks: [Check] = []
    private var isWifi = false

    var verdict: ConnectionVerdict? { speed.map { ConnectionVerdict(uploadBitRate: $0) } }

    var network: String { isWifi ? "Wi-Fi" : "réseau cellulaire" }

    var advice: String? {
        let change = isWifi ? "Essayez le réseau cellulaire en désactivant le Wi-Fi, puis refaites le test." : "Essayez un réseau Wi-Fi ou un autre endroit, puis refaites le test."
        return switch verdict?.level {
        case .limited: "Votre réseau suffit pour le 480p. \(change)"
        case .poor: "La diffusion risque de couper. \(change)"
        case .good, nil: nil
        }
    }

    func run(microphone: MicrophoneMeter, isMuted: Bool, send: @escaping @Sendable (Int) async throws -> Void) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        failure = nil
        speed = nil
        microphone.reset()
        isWifi = await Self.usesWifi()
        do {
            speed = try await SpeedTest.run(send: send)
        } catch {
            guard !Task.isCancelled else { return }
            failure = "Le test n'a pas fonctionné. \(error.localizedDescription)"
        }
        checks = [battery, space, Self.microphone(microphone, isMuted: isMuted)]
    }

    private static func usesWifi() async -> Bool {
        let monitor = NWPathMonitor()
        for await path in monitor { return path.usesInterfaceType(.wifi) }
        return false
    }

    private var battery: Check {
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        let level = device.batteryLevel
        let isCharging = device.batteryState == .charging || device.batteryState == .full
        // Négatif quand l'appareil ne donne pas son niveau, comme dans le simulateur.
        let percent = level < 0 ? "Inconnue" : "\(Int((level * 100).rounded())) %"
        let isLow = level >= 0 && level < 0.5 && !isCharging
        return Check(id: "Pile", icon: isCharging ? "battery.100percent.bolt" : isLow ? "battery.25percent" : "battery.100percent", value: percent, advice: isLow ? "Branchez l'iPhone : un match complet use beaucoup la pile." : nil)
    }

    private var space: Check {
        let values = try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let bytes = values?.volumeAvailableCapacityForImportantUsage else { return Check(id: "Espace libre", icon: "internaldrive", value: "Inconnu", advice: nil) }
        // Environ 4 Go pour deux heures d'enregistrement en 720p.
        let isLow = bytes < 5_000_000_000
        return Check(id: "Espace libre", icon: "internaldrive", value: bytes.formatted(.byteCount(style: .file).locale(Locale(identifier: "fr_CA"))), advice: isLow ? "Libérez de l'espace si vous voulez aussi enregistrer le match." : nil)
    }

    private static func microphone(_ meter: MicrophoneMeter, isMuted: Bool) -> Check {
        if isMuted { return Check(id: "Micro", icon: "mic.slash", value: "Coupé", advice: "Ouvrez le micro pour diffuser le son.") }
        let hasSound = meter.hasSound
        return Check(id: "Micro", icon: "mic", value: hasSound ? "Capte du son" : "Aucun son", advice: hasSound ? nil : "Vérifiez qu'aucun appareil Bluetooth ou étui ne bloque le micro.")
    }
}
