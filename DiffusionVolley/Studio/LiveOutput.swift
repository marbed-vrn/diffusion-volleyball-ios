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
    /// Ce que le réseau accepte pendant le direct.
    private(set) var link = BitRateController.Link.good
    private var quality = VideoQuality.hd720
    private let mixer: MediaMixer
    private var task: Task<Void, Never>?

    nonisolated var id: String { destination.id }

    var isActive: Bool { [.connecting, .live, .reconnecting].contains(state) }

    init(destination: Destination, mixer: MediaMixer) {
        self.destination = destination
        self.mixer = mixer
    }

    func start(quality: VideoQuality = .hd720) {
        guard !isActive else { return }
        self.quality = quality
        link = .good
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
            #if DEBUG
            print("Diffusion interrompue : \(problem)")
            #endif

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
        // HaishinKit abandonne après 3 secondes sans réponse : trop court sur un réseau lent.
        let connection = RTMPConnection(requestTimeout: 8000)
        let stream = RTMPStream(connection: connection)
        let feed = LiveFeed(stream: stream)
        let monitor = LinkMonitor(maximum: quality.videoBitRate) { [weak self] in await self?.update($0) }
        do {
            try await stream.setVideoSettings(VideoCodecSettings(
                videoSize: CGSize(width: quality.width, height: quality.height),
                bitRate: quality.videoBitRate,
                profileLevel: kVTProfileLevel_H264_High_AutoLevel as String,
                maxKeyFrameIntervalDuration: 2,
                expectedFrameRate: 30
            ))
            try await stream.setAudioSettings(AudioCodecSettings(bitRate: VideoQuality.audioBitRate))
            await stream.setBitRateStrategy(monitor)
            await mixer.addOutput(feed)
            // RTMPStream s'inscrit à la connexion dans une tâche à part.
            try await Task.sleep(for: .milliseconds(200))
            _ = try await connection.connect(destination.url)
            try Task.checkCancellation()
            await feed.waitForTracks()
            feed.hold()
            _ = try await stream.publish(destination.streamKey)
            // HaishinKit ouvre l'entrée de la vidéo dans une tâche lancée par publish.
            try await Task.sleep(for: .milliseconds(100))
            feed.open()
            onLive()
            while await connection.connected, await !monitor.isStalled {
                try await Task.sleep(for: .seconds(1))
            }
        } catch {
            await close(feed, stream, connection)
            throw error
        }
        await close(feed, stream, connection)
        throw Drop()
    }

    private func close(_ feed: LiveFeed, _ stream: RTMPStream, _ connection: RTMPConnection) async {
        await mixer.removeOutput(feed)
        _ = try? await stream.close()
        try? await connection.close()
    }

    private func update(_ link: BitRateController.Link) {
        if self.link != link { self.link = link }
    }

    private static func explain(_ error: any Error, wasEstablished: Bool) -> String {
        if wasEstablished { return "La plateforme a coupé la diffusion. Vérifiez la clé et que le direct est prêt." }
        switch error {
        case RTMPConnection.Error.unsupportedCommand: return "L'adresse du serveur n'est pas valide."
        case RTMPConnection.Error.connectionTimedOut, RTMPConnection.Error.requestTimedOut, RTMPConnection.Error.socketErrorOccurred, RTMPStream.Error.requestTimedOut:
            return "Le serveur ne répond pas. Vérifiez la connexion Internet et l'adresse."
        default: return "La plateforme a refusé la diffusion. Vérifiez l'adresse et la clé."
        }
    }
}

/// Baisse le débit quand le réseau faiblit et repère une connexion qui n'envoie plus rien.
/// La stratégie fournie par HaishinKit 2.3.2 calcule la baisse sans l'appliquer, d'où celle-ci.
private actor LinkMonitor: StreamBitRateStrategy {
    let mamimumVideoBitRate: Int
    let mamimumAudioBitRate = 0
    private let onChange: @Sendable (BitRateController.Link) async -> Void
    private var controller: BitRateController
    private var silentSeconds = 0

    /// Aucune donnée partie depuis 10 secondes : mieux vaut se reconnecter.
    var isStalled: Bool { silentSeconds >= 10 }

    init(maximum: Int, onChange: @escaping @Sendable (BitRateController.Link) async -> Void) {
        mamimumVideoBitRate = maximum
        controller = BitRateController(maximum: maximum)
        self.onChange = onChange
    }

    func adjustBitrate(_ event: NetworkMonitorEvent, stream: some StreamConvertible) async {
        switch event {
        case .status(let report), .publishInsufficientBWOccured(let report):
            silentSeconds = report.currentBytesOutPerSecond > 0 ? 0 : silentSeconds + 1
            controller.update(queued: report.currentQueueBytesOut, sent: report.currentBytesOutPerSecond)
        case .reset:
            silentSeconds = 0
            controller = BitRateController(maximum: mamimumVideoBitRate)
        }
        var settings = await stream.videoSettings
        if settings.bitRate != controller.bitRate {
            settings.bitRate = controller.bitRate
            try? await stream.setVideoSettings(settings)
        }
        await onChange(controller.link)
    }
}
