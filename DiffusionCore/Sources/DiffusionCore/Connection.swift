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

/// Mesure la vitesse d'envoi. Six envois en parallèle gardent le réseau occupé pendant que d'autres
/// attendent la réponse du serveur. On compte les octets partis entre la fin du démarrage et l'arrêt :
/// ni la mise en route, ni l'attente, ni les derniers envois isolés ne baissent le résultat.
public enum SpeedTest {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        func add(_ bytes: Int) { lock.withLock { value += bytes } }
        var total: Int { lock.withLock { value } }
    }

    static let workers = 6
    private static let warmUp = 1.5

    /// En bits par seconde. `send` fait un gros envoi pour ce numéro de connexion et annonce les octets à mesure qu'ils partent.
    static func run(
        seconds: Double = 6,
        maxBytes: Int = 45_000_000,
        send: @escaping @Sendable (_ worker: Int, _ onSent: @escaping @Sendable (Int) -> Void) async throws -> Void
    ) async throws -> Double {
        let counter = Counter()
        return try await withThrowingTaskGroup(of: Double?.self) { group in
            for worker in 0..<workers {
                group.addTask {
                    while true {
                        try Task.checkCancellation()
                        try await send(worker) { counter.add($0) }
                    }
                }
            }
            group.addTask {
                let start = ContinuousClock.now
                var samples = [(time: 0.0, total: 0)]
                while samples[samples.count - 1].time < seconds, counter.total < maxBytes, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(50))
                    let duration = (ContinuousClock.now - start).components
                    samples.append((Double(duration.seconds) + Double(duration.attoseconds) / 1e18, counter.total))
                }
                let last = samples[samples.count - 1]
                // Arrêté par une erreur : une mesure assez longue reste utilisable.
                if Task.isCancelled, last.time < warmUp * 2 { return nil }
                let first = samples.first { $0.time >= min(warmUp, last.time / 2) } ?? samples[0]
                return Double((last.total - first.total) * 8) / (last.time - first.time)
            }
            defer { group.cancelAll() }
            var failure: (any Error)?
            while true {
                do {
                    guard let next = try await group.next() else { throw failure ?? CancellationError() }
                    if let speed = next {
                        try Task.checkCancellation()
                        return speed
                    }
                } catch {
                    guard failure == nil else {
                        if group.isEmpty { throw failure ?? error }
                        continue
                    }
                    failure = error
                    group.cancelAll()
                }
            }
        }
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
