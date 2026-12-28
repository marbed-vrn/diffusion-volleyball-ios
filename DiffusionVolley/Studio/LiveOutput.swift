import DiffusionCore
import Foundation
import HaishinKit
import Observation
import RTMPHaishinKit
import VideoToolbox

/// La diffusion vers une destination : connexion, surveillance et reprise après une coupure.
@MainActor
@Observable
final class LiveOutput: Identifiable {
    enum State: Equatable {
        case idle, connecting, live, reconnecting
        case failed(String)
    }

    let destination: Destination
    private(set) var state = State.idle
    private let mixer: MediaMixer
    private var task: Task<Void, Never>?

    nonisolated var id: String { destination.id }

    var isActive: Bool { [.connecting, .live, .reconnecting].contains(state) }

    init(destination: Destination, mixer: MediaMixer) {
        self.destination = destination
        self.mixer = mixer
    }

    func start() {
        guard !isActive else { return }
        state = .connecting
        let previous = task
        task = Task {
            await previous?.value
            await run()
        }
    }

    func stop() {
        task?.cancel()
        state = .idle
    }

    private func run() async {
        var hasBeenLive = false
        var attempt = 0
        while !Task.isCancelled {
            let began = ContinuousClock.now
            var isEstablished = false
            var problem: any Error = Drop()
            do {
                try await broadcast {
                    isEstablished = true
                    state = .live
                }
            } catch {
                problem = error
            }
            guard !Task.isCancelled else { return }

            let lasted = ContinuousClock.now - began
            if !hasBeenLive, !isEstablished || lasted < .seconds(15) {
                // Un refus dès le départ vient presque toujours de la clé ou de l'adresse.
                state = .failed(Self.explain(problem, wasEstablished: isEstablished))
                return
            }
            hasBeenLive = true
            attempt = isEstablished ? 1 : attempt + 1
            state = .reconnecting
            try? await Task.sleep(for: .seconds(min(15, attempt * 2)))
        }
    }

    private struct Drop: Error {}

    /// Diffuse jusqu'à une coupure ou l'annulation de la tâche.
    private func broadcast(onLive: () -> Void) async throws {
        let connection = RTMPConnection()
        let stream = RTMPStream(connection: connection)
        let monitor = LinkMonitor(maximum: Self.videoBitRate)
        do {
            try await stream.setVideoSettings(VideoCodecSettings(
                videoSize: Overlay.size,
                bitRate: Self.videoBitRate,
                profileLevel: kVTProfileLevel_H264_High_AutoLevel as String,
                maxKeyFrameIntervalDuration: 2,
                expectedFrameRate: 30
            ))
            try await stream.setAudioSettings(AudioCodecSettings(bitRate: 128_000))
            await stream.setBitRateStrategy(monitor)
            // RTMPStream s'inscrit à la connexion dans une tâche à part.
            try await Task.sleep(for: .milliseconds(200))
            _ = try await connection.connect(destination.url)
            try Task.checkCancellation()
            _ = try await stream.publish(destination.streamKey)
            await mixer.addOutput(stream)
            onLive()
            while await connection.connected, await !monitor.isStalled {
                try await Task.sleep(for: .seconds(1))
            }
        } catch {
            await close(stream, connection)
            throw error
        }
        await close(stream, connection)
        throw Drop()
    }

    private func close(_ stream: RTMPStream, _ connection: RTMPConnection) async {
        await mixer.removeOutput(stream)
        _ = try? await stream.close()
        try? await connection.close()
    }

    private static let videoBitRate = 4_000_000

    private static func explain(_ error: any Error, wasEstablished: Bool) -> String {
        if wasEstablished { return "La plateforme a coupé la diffusion. Vérifiez la clé et que le direct est prêt." }
        switch error {
        case RTMPConnection.Error.unsupportedCommand: return "L'adresse du serveur n'est pas valide."
        case RTMPConnection.Error.connectionTimedOut, RTMPConnection.Error.socketErrorOccurred:
            return "Le serveur ne répond pas. Vérifiez la connexion Internet et l'adresse."
        default: return "La plateforme a refusé la diffusion. Vérifiez l'adresse et la clé."
        }
    }
}

/// Adapte la qualité au réseau et repère une connexion qui n'envoie plus rien.
private actor LinkMonitor: StreamBitRateStrategy {
    let mamimumVideoBitRate: Int
    let mamimumAudioBitRate = 0
    private let adaptive: StreamVideoAdaptiveBitRateStrategy
    private var silentSeconds = 0

    /// Aucune donnée partie depuis 10 secondes : mieux vaut se reconnecter.
    var isStalled: Bool { silentSeconds >= 10 }

    init(maximum: Int) {
        mamimumVideoBitRate = maximum
        adaptive = StreamVideoAdaptiveBitRateStrategy(mamimumVideoBitrate: maximum)
    }

    func adjustBitrate(_ event: NetworkMonitorEvent, stream: some StreamConvertible) async {
        switch event {
        case .status(let report), .publishInsufficientBWOccured(let report):
            silentSeconds = report.currentBytesOutPerSecond > 0 ? 0 : silentSeconds + 1
        case .reset:
            silentSeconds = 0
        }
        await adaptive.adjustBitrate(event, stream: stream)
    }
}
