import Foundation

/// Un temps fort gardé sur l'iPhone, avec le pointage au moment où il a été demandé.
public struct Clip: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let matchId: String
    /// « Titans contre Phénix ».
    public let match: String
    public let date: Date
    public let set: Int
    public let home: Int
    public let away: Int

    public init(match id: String, settings: MatchSettings, live: Live, date: Date = .now) {
        self.id = UUID()
        matchId = id
        match = "\(settings.home.name) contre \(settings.away.name)"
        self.date = date
        // Juste après la fin d'une manche, le dernier point appartient à celle-ci.
        if live.home + live.away == 0 || live.finished, let last = live.sets.last {
            (set, home, away) = (live.sets.count, last.home, last.away)
        } else {
            (set, home, away) = (live.set, live.home, live.away)
        }
    }

    public var score: String { "manche \(set), \(home)-\(away)" }
}

/// Les temps forts d'un dossier : une vidéo et sa fiche par extrait.
public struct ClipLibrary: Sendable {
    public struct MatchClips: Identifiable, Hashable, Sendable {
        public let id: String
        public let name: String
        public let clips: [Clip]
        /// Espace pris par les vidéos, en octets.
        public let bytes: Int
    }

    let folder: URL

    public init(folder: URL) { self.folder = folder }

    public func video(_ clip: Clip) -> URL { folder.appending(path: "\(clip.id.uuidString).mp4") }
    private func card(_ clip: Clip) -> URL { folder.appending(path: "\(clip.id.uuidString).json") }

    public func prepare() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// À appeler une fois la vidéo écrite.
    public func add(_ clip: Clip) throws {
        try JSONEncoder().encode(clip).write(to: card(clip), options: .atomic)
    }

    public func remove(_ clip: Clip) throws {
        try FileManager.default.removeItem(at: card(clip))
        try FileManager.default.removeItem(at: video(clip))
    }

    private func size(_ clip: Clip) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: video(clip).path)[.size] as? NSNumber)?.intValue ?? 0
    }

    /// Du match le plus récent au plus ancien ; dans un match, le dernier extrait en premier.
    public func matches() -> [MatchClips] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let clips = files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Clip.self, from: Data(contentsOf: $0)) }
            .sorted { $0.date > $1.date }
        return Dictionary(grouping: clips, by: \.matchId)
            .map { MatchClips(id: $0.key, name: $0.value[0].match, clips: $0.value, bytes: $0.value.reduce(0) { $0 + size($1) }) }
            .sorted { $0.clips[0].date > $1.clips[0].date }
    }
}
