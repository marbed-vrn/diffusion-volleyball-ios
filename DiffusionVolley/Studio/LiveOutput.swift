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

    let id: String
    let name: String
    let platform: Platform
    /// Adresse publique du direct, si la plateforme la donne.
    private(set) var page: URL?
    private(set) var state = State.idle
    /// Ce que le réseau accepte pendant le direct.
    private(set) var link = BitRateController.Link.good
    private var quality = VideoQuality.hd720
    private let source: any LiveSource
    private let mixer: MediaMixer
    private var task: Task<Void, Never>?

    var isActive: Bool { [.connecting, .live, .reconnecting].contains(state) }

    init(id: String, name: String, platform: Platform, source: any LiveSource, mixer: MediaMixer) {
        self.id = id
        self.name = name
        self.platform = platform
        self.source = source
        self.mixer = mixer
    }

    convenience init(destination: Destination, mixer: MediaMixer) {
        self.init(id: destination.id, name: destination.name, platform: destination.platform, source: KeySource(destination: destination), mixer: mixer)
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
            // Une tâche à part : celle-ci est annulée quand la personne arrête, et les demandes échoueraient.
            let source = source
            await Task { await source.close() }.value
        }
    }

    func stop() {
        task?.cancel()
        state = .idle
    }

    private func run() async {
        let target: LiveTarget
        do {
            target = try await source.open()
        } catch {
            if !Task.isCancelled { state = .failed(error.localizedDescription) }
            return
        }
        page = target.page
        var hasBeenLive = false
        var attempt = 0
        while !Task.isCancelled {
            let began = ContinuousClock.now
            var isEstablished = false
            var problem: any Error = Drop()
            do {
                try await broadcast(to: target) {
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
            guard !Task.isCancelled else { return }
            guard await source.isOpen() else {
                if !Task.isCancelled { state = .failed("Le direct a été terminé par la plateforme. Touchez Diffuser pour en commencer un autre.") }
                return
            }
        }
    }

    private struct Drop: Error {}

    /// Diffuse jusqu'à une coupure ou l'annulation de la tâche.
    private func broadcast(to target: LiveTarget, onLive: () -> Void) async throws {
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
            _ = try await connection.connect(target.url)
            try Task.checkCancellation()
            await feed.waitForTracks()
            feed.hold()
            _ = try await stream.publish(target.streamKey)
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
