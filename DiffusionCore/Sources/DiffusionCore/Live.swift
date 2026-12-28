import Foundation

public enum Team: String, Codable, Sendable, CaseIterable {
    case home, away
    public var other: Team { self == .home ? .away : .home }
    /// Sa lettre dans le journal des points.
    var letter: Character { self == .home ? "h" : "a" }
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

/// Une manche terminée.
public struct PlayedSet: Codable, Hashable, Sendable {
    public var home: Int
    public var away: Int
    /// Durée depuis le premier point, si elle est connue.
    public var seconds: Int?

    public subscript(team: Team) -> Int { team == .home ? home : away }
}

/// Ce que montre la diffusion : le match, ou un écran plein avant le match et pendant les pauses.
public enum Display: String, Codable, Sendable {
    case match, start, pause
}

public struct Timeout: Codable, Hashable, Sendable {
    public var team: Team
    /// Début, en millisecondes depuis 1970.
    public var at: Double?
    /// Fin du temps mort, en millisecondes depuis 1970.
    public var until: Double
}

/// La partie de l'état que « Annuler » restaure.
public struct Play: Codable, Hashable, Sendable {
    public var set = 1
    public var home = 0
    public var away = 0
    public var serving: Team?
    public var sets: [PlayedSet] = []
    public var swapped = false
    public var finished = false
    public var timeouts = Tally()
    /// Points de la manche dans l'ordre : « h » ou « a ».
    public var log = ""
    /// Heure du premier point de la manche, en millisecondes depuis 1970.
    public var started: Double?

    public init() {}

    public var points: Tally {
        get { Tally(home: home, away: away) }
        set { home = newValue.home; away = newValue.away }
    }
}

extension Play {
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        set = try values.decode(Int.self, forKey: .set)
        home = try values.decode(Int.self, forKey: .home)
        away = try values.decode(Int.self, forKey: .away)
        serving = try values.decodeIfPresent(Team.self, forKey: .serving)
        sets = try values.decode([PlayedSet].self, forKey: .sets)
        swapped = try values.decode(Bool.self, forKey: .swapped)
        finished = try values.decode(Bool.self, forKey: .finished)
        timeouts = try values.decode(Tally.self, forKey: .timeouts)
        // Absents d'un match commencé avant l'ajout des statistiques.
        log = try values.decodeIfPresent(String.self, forKey: .log) ?? ""
        started = try values.decodeIfPresent(Double.self, forKey: .started)
    }
}

/// Le dernier point ou la dernière fin de manche, pour les bandeaux de statistiques.
public struct Moment: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case point, set }
    public var type: Kind
    public var at: Double
}

/// État en direct d'un match. Même format JSON que le champ `live` de Base44.
@dynamicMemberLookup
public struct Live: Hashable, Sendable {
    public var play = Play()
    public var timeout: Timeout?
    public var moment: Moment?
    /// Heure du dernier temps fort demandé, en millisecondes depuis 1970.
    public var clip: Double?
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
    private enum CodingKeys: String, CodingKey { case timeout, moment, clip, scene, history, seen }

    public init(from decoder: Decoder) throws {
        play = try Play(from: decoder)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        timeout = try values.decodeIfPresent(Timeout.self, forKey: .timeout)
        moment = try values.decodeIfPresent(Moment.self, forKey: .moment)
        clip = try values.decodeIfPresent(Double.self, forKey: .clip)
        scene = try values.decode(Display.self, forKey: .scene)
        history = try values.decode([Play].self, forKey: .history)
        seen = try values.decode([String].self, forKey: .seen)
    }

    public func encode(to encoder: Encoder) throws {
        try play.encode(to: encoder)
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(timeout, forKey: .timeout)
        try values.encode(moment, forKey: .moment)
        try values.encode(clip, forKey: .clip)
        try values.encode(scene, forKey: .scene)
        try values.encode(history, forKey: .history)
        try values.encode(seen, forKey: .seen)
    }
}
