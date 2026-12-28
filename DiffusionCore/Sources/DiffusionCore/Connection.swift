import Foundation

/// La qualité envoyée aux plateformes, à 30 images par seconde.
/// Les débits dépassent les minimums de YouTube : 5 Mbit/s en 1080p, 3 en 720p, 0,4 en 480p.
public enum VideoQuality: String, CaseIterable, Identifiable, Sendable {
    case hd1080, hd720, sd480

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .hd1080: "1080p"
        case .hd720: "720p"
        case .sd480: "480p"
        }
    }

    public var width: Int {
        switch self {
        case .hd1080: 1920
        case .hd720: 1280
        case .sd480: 854
        }
    }

    public var height: Int {
        switch self {
        case .hd1080: 1080
        case .hd720: 720
        case .sd480: 480
        }
    }

    public var videoBitRate: Int {
        switch self {
        case .hd1080: 6_000_000
        case .hd720: 4_000_000
        case .sd480: 1_500_000
        }
    }

    public static let audioBitRate = 128_000

    /// Débit à avoir par destination, avec une marge : un réseau de gymnase varie beaucoup.
    var neededBitRate: Double { Double(videoBitRate + Self.audioBitRate) * 1.5 }

    /// Combien de destinations ce débit d'envoi peut servir en même temps.
    public func destinations(at uploadBitRate: Double) -> Int { Int(uploadBitRate / neededBitRate) }
}

/// Le résultat du test avant le direct.
public struct ConnectionVerdict: Equatable, Sendable {
    public enum Level: Sendable { case good, limited, poor }

    public let level: Level
    public let recommended: VideoQuality

    public init(uploadBitRate: Double) {
        let enough = VideoQuality.allCases.first { $0.destinations(at: uploadBitRate) >= 1 }
        recommended = enough ?? .sd480
        switch enough {
        case .hd1080, .hd720: level = .good
        case .sd480: level = .limited
        case nil: level = .poor
        }
    }
}

/// Mesure la vitesse d'envoi : trois envois en parallèle pendant quelques secondes.
public enum SpeedTest {
    private struct Sample {
        let finished: Double
        let bytes: Int
    }

    private actor Results {
        private(set) var samples: [Sample] = []
        private(set) var total = 0

        func add(_ bytes: Int, at time: Double) {
            samples.append(Sample(finished: time, bytes: bytes))
            total += bytes
        }
    }

    static let maxChunk = 3_000_000

    /// En bits par seconde. `send` envoie ce nombre d'octets et attend la réponse du serveur.
    public static func run(seconds: Double = 6, maxBytes: Int = 25_000_000, send: @escaping @Sendable (Int) async throws -> Void) async throws -> Double {
        let results = Results()
        let start = ContinuousClock.now
        @Sendable func elapsed() -> Double {
            let duration = (ContinuousClock.now - start).components
            return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<3 {
                group.addTask {
                    var size = 64_000
                    while elapsed() < seconds, await results.total < maxBytes {
                        let began = elapsed()
                        try await send(size)
                        let now = elapsed()
                        await results.add(size, at: now)
                        // Des envois plus gros quand le réseau est rapide : l'attente des réponses compte moins.
                        if now - began < 0.6 { size = min(maxChunk, size * 2) }
                    }
                }
            }
            // Un réseau presque arrêté ne doit pas bloquer le test.
            group.addTask {
                try await Task.sleep(for: .seconds(seconds * 2))
                throw CancellationError()
            }
            do {
                for _ in 0..<3 { try await group.next() }
            } catch is CancellationError {
                try Task.checkCancellation()
            } catch {
                // Une erreur après des envois réussis laisse une mesure utilisable.
                if await results.samples.isEmpty { throw error }
            }
            group.cancelAll()
        }
        return rate(await results.samples)
    }

    /// La première seconde sert à lancer les connexions et ne compte pas.
    private static func rate(_ samples: [Sample]) -> Double {
        guard let last = samples.map(\.finished).max() else { return 0 }
        let warm = samples.map(\.finished).filter { $0 <= 1 && $0 < last / 2 }.max() ?? 0
        let bytes = samples.filter { $0.finished > warm }.reduce(0) { $0 + $1.bytes }
        return Double(bytes * 8) / (last - warm)
    }
}

/// Baisse le débit vidéo quand le réseau faiblit, avant que l'image se coupe, puis le remonte doucement.
/// À appeler chaque seconde.
public struct BitRateController: Sendable {
    public enum Link: Sendable { case good, reduced, weak }

    public let maximum: Int
    public private(set) var bitRate: Int
    private let minimum: Int
    /// Secondes de vidéo en attente d'envoi.
    private var backlog = 0.0
    private var calmSeconds = 0
    private var waitSeconds = 0

    public init(maximum: Int) {
        self.maximum = maximum
        bitRate = maximum
        minimum = max(300_000, maximum / 10)
    }

    public var link: Link {
        if backlog > 3 || bitRate * 5 < maximum * 2 { return .weak }
        return bitRate * 5 < maximum * 4 ? .reduced : .good
    }

    /// `queued` : octets qui attendent. `sent` : octets partis dans la dernière seconde.
    public mutating func update(queued: Int, sent: Int) {
        let previous = backlog
        backlog = Double(queued * 8) / Double(bitRate + VideoQuality.audioBitRate)
        waitSeconds = max(0, waitSeconds - 1)
        if backlog > 1, backlog >= previous || backlog > 3, waitSeconds == 0 {
            // Un peu moins que ce que le réseau accepte, pour vider la file.
            let accepted = Double(sent * 8) * 0.8 - Double(VideoQuality.audioBitRate)
            bitRate = max(minimum, Int(min(Double(bitRate) * 0.7, accepted)))
            waitSeconds = 3
            calmSeconds = 0
        } else if backlog < 0.5 {
            calmSeconds += 1
            if calmSeconds >= 8, bitRate < maximum {
                bitRate = min(maximum, bitRate + maximum / 10)
                calmSeconds = 0
            }
        } else {
            calmSeconds = 0
        }
    }
}
