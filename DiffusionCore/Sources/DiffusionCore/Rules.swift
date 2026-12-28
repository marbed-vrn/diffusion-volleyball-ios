import Foundation

// Mêmes règles que src/lib/volleyball.js dans l'application Base44. Le serveur fait foi ;
// cette copie sert à l'affichage immédiat et au pointage pendant une coupure réseau.
// Les tests rejouent des parties produites par la version JavaScript.

public struct MatchFormat: Codable, Hashable, Sendable {
    public var bestOf: Int
    public var points: Int
    public var tiebreak: Int

    public init(bestOf: Int = 5, points: Int = 25, tiebreak: Int = 15) {
        self.bestOf = bestOf
        self.points = points
        self.tiebreak = tiebreak
    }

    private enum CodingKeys: String, CodingKey { case bestOf = "best_of", points, tiebreak }

    public func target(set: Int) -> Int { bestOf > 1 && set == bestOf ? tiebreak : points }
}

public enum Action: Hashable, Sendable {
    case point(Team), minus(Team), serve(Team), timeout(Team)
    case endSet, swap, undo, reset, clip
    case scene(Display)
}

extension Action: Codable {
    private enum CodingKeys: String, CodingKey { case type, team, scene }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func team() throws -> Team { try values.decode(Team.self, forKey: .team) }
        switch try values.decode(String.self, forKey: .type) {
        case "point": self = .point(try team())
        case "minus": self = .minus(try team())
        case "serve": self = .serve(try team())
        case "timeout": self = .timeout(try team())
        case "endSet": self = .endSet
        case "swap": self = .swap
        case "undo": self = .undo
        case "reset": self = .reset
        case "clip": self = .clip
        case "scene": self = .scene(try values.decode(Display.self, forKey: .scene))
        case let type:
            throw DecodingError.dataCorruptedError(forKey: .type, in: values, debugDescription: "Action inconnue : \(type)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        func write(_ type: String, _ team: Team? = nil) throws {
            try values.encode(type, forKey: .type)
            try values.encodeIfPresent(team, forKey: .team)
        }
        switch self {
        case .point(let team): try write("point", team)
        case .minus(let team): try write("minus", team)
        case .serve(let team): try write("serve", team)
        case .timeout(let team): try write("timeout", team)
        case .endSet: try write("endSet")
        case .swap: try write("swap")
        case .undo: try write("undo")
        case .reset: try write("reset")
        case .clip: try write("clip")
        case .scene(let scene):
            try write("scene")
            try values.encode(scene, forKey: .scene)
        }
    }
}

extension Live {
    static let maxHistory = 40
    static let maxSeen = 30
    public static let timeoutSeconds = 30.0

    public func isSetOver(_ format: MatchFormat) -> Bool {
        !play.finished && max(play.home, play.away) >= format.target(set: play.set) && abs(play.home - play.away) >= 2
    }

    /// `now` (ms) sert au temps mort, à la durée des manches et aux bandeaux.
    public func applying(_ action: Action, format: MatchFormat, now: Double) -> Live {
        var next = self
        switch action {
        case .point(let team):
            guard !play.finished, !isSetOver(format) else { return self }
            next.remember()
            next.play.points[team] += 1
            next.play.serving = team
            next.play.log.append(team.letter)
            next.play.started = play.started ?? now
            next.moment = Moment(type: .point, at: now)
            next.timeout = nil
        case .minus(let team):
            guard !play.finished, play.points[team] > 0 else { return self }
            next.remember()
            next.play.points[team] -= 1
            if let last = play.log.lastIndex(of: team.letter) { next.play.log.remove(at: last) }
            next.moment = nil
        case .serve(let team):
            guard !play.finished else { return self }
            next.remember()
            next.play.serving = team
        case .timeout(let team):
            guard !play.finished else { return self }
            if timeout != nil {
                next.timeout = nil
            } else {
                next.remember()
                next.play.timeouts[team] += 1
                next.timeout = Timeout(team: team, at: now, until: now + Self.timeoutSeconds * 1000)
            }
        case .endSet:
            guard !play.finished, play.home != play.away else { return self }
            next.endSet(format, now: now)
        case .swap:
            next.play.swapped.toggle()
        case .clip:
            next.clip = now
        case .scene(let scene):
            next.scene = scene
        case .reset:
            next = Live()
            next.seen = seen
        case .undo:
            guard let last = next.history.popLast() else { return self }
            next.play = last
            next.timeout = nil
            next.moment = nil
        }
        return next
    }

    public func applyingOnce(_ action: Action, id: String, format: MatchFormat, now: Double) -> Live {
        guard !seen.contains(id) else { return self }
        var next = applying(action, format: format, now: now)
        next.seen = Array((seen + [id]).suffix(Self.maxSeen))
        return next
    }

    private mutating func remember() {
        history = Array((history + [play]).suffix(Self.maxHistory))
    }

    private mutating func endSet(_ format: MatchFormat, now: Double) {
        remember()
        timeout = nil
        moment = Moment(type: .set, at: now)
        let seconds = play.started.map { Int(((now - $0) / 1000).rounded()) }
        play.sets.append(PlayedSet(home: play.home, away: play.away, seconds: seconds))
        play.serving = nil
        if max(setsWon.home, setsWon.away) * 2 > format.bestOf {
            play.finished = true
            return
        }
        play.set += 1
        play.points = Tally()
        play.swapped.toggle()
        play.timeouts = Tally()
        play.log = ""
        play.started = nil
    }
}
