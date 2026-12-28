import Foundation

public enum Team: String, Codable, Sendable, CaseIterable {
    case home, away
    public var other: Team { self == .home ? .away : .home }
}

/// Une valeur par équipe : points d'une manche, manches gagnées, temps morts.
public struct Tally: Codable, Hashable, Sendable {
    public var home: Int
    public var away: Int

    public init(home: Int = 0, away: Int = 0) {
        self.home = home
        self.away = away
    }

    public subscript(team: Team) -> Int {
        get { team == .home ? home : away }
        set { if team == .home { home = newValue } else { away = newValue } }
    }

    public var total: Int { home + away }
}

/// Ce que montre la diffusion : le match, ou un écran plein avant le match et pendant les pauses.
public enum Display: String, Codable, Sendable {
    case match, start, pause
}

public struct Timeout: Codable, Hashable, Sendable {
    public var team: Team
    /// Fin du temps mort, en millisecondes depuis 1970.
    public var until: Double
}

/// La partie de l'état que « Annuler » restaure.
public struct Play: Codable, Hashable, Sendable {
    public var set = 1
    public var home = 0
    public var away = 0
    public var serving: Team?
    public var sets: [Tally] = []
    public var swapped = false
    public var finished = false
    public var timeouts = Tally()

    public init() {}

    public var points: Tally {
        get { Tally(home: home, away: away) }
        set { home = newValue.home; away = newValue.away }
    }
}

/// État en direct d'un match. Même format JSON que le champ `live` de Base44.
@dynamicMemberLookup
public struct Live: Hashable, Sendable {
    public var play = Play()
    public var timeout: Timeout?
    public var scene = Display.match
    public var history: [Play] = []
    /// Identifiants des dernières actions reçues : une action renvoyée ne compte qu'une fois.
    public var seen: [String] = []

    public init() {}

    public subscript<Value>(dynamicMember path: KeyPath<Play, Value>) -> Value { play[keyPath: path] }

    public var setsWon: Tally {
        play.sets.reduce(into: Tally()) { won, set in won[set.home > set.away ? .home : .away] += 1 }
    }
}

extension Live: Codable {
    private enum CodingKeys: String, CodingKey { case timeout, scene, history, seen }

    public init(from decoder: Decoder) throws {
        play = try Play(from: decoder)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        timeout = try values.decodeIfPresent(Timeout.self, forKey: .timeout)
        scene = try values.decode(Display.self, forKey: .scene)
        history = try values.decode([Play].self, forKey: .history)
        seen = try values.decode([String].self, forKey: .seen)
    }

    public func encode(to encoder: Encoder) throws {
        try play.encode(to: encoder)
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(timeout, forKey: .timeout)
        try values.encode(scene, forKey: .scene)
        try values.encode(history, forKey: .history)
        try values.encode(seen, forKey: .seen)
    }
}
