import Foundation

// Les données gardées dans Base44. Les champs facultatifs peuvent manquer dans les réponses.

public struct Side: Hashable, Sendable {
    public var name: String
    /// Couleur #rrggbb.
    public var color: String
    /// Adresse du logo, vide s'il n'y en a pas.
    public var logo: String

    public init(name: String = "", color: String, logo: String = "") {
        self.name = name
        self.color = color
        self.logo = logo
    }
}

/// Ce que la personne règle pour un match.
public struct MatchSettings: Hashable, Sendable {
    public var title = ""
    public var home = Side(color: "#1d4ed8")
    public var away = Side(color: "#dc2626")
    public var format = MatchFormat()
    public var sponsorInterval = 10
    public var showSponsors = true
    public var board = Placement(.topLeft)
    public var sponsor = Placement(.bottomRight)
    public var showStats = true

    public init() {}

    public subscript(team: Team) -> Side { team == .home ? home : away }
}

extension MatchSettings: Codable {
    enum CodingKeys: String, CodingKey {
        case title
        case homeName = "home_name", homeColor = "home_color", homeLogo = "home_logo"
        case awayName = "away_name", awayColor = "away_color", awayLogo = "away_logo"
        case sponsorInterval = "sponsor_interval", showSponsors = "show_sponsors"
        case bestOf = "best_of", points, tiebreak
        case boardPosition = "board_position", boardScale = "board_scale"
        case sponsorPosition = "sponsor_position", sponsorScale = "sponsor_scale"
        case showStats = "show_stats"
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, into target: inout T) throws {
            if let value = try values.decodeIfPresent(T.self, forKey: key) { target = value }
        }
        try read(.title, into: &title)
        try read(.homeName, into: &home.name)
        try read(.homeColor, into: &home.color)
        try read(.homeLogo, into: &home.logo)
        try read(.awayName, into: &away.name)
        try read(.awayColor, into: &away.color)
        try read(.awayLogo, into: &away.logo)
        try read(.bestOf, into: &format.bestOf)
        try read(.points, into: &format.points)
        try read(.tiebreak, into: &format.tiebreak)
        try read(.sponsorInterval, into: &sponsorInterval)
        try read(.showSponsors, into: &showSponsors)
        try read(.boardPosition, into: &board.position)
        try read(.boardScale, into: &board.scale)
        try read(.sponsorPosition, into: &sponsor.position)
        try read(.sponsorScale, into: &sponsor.scale)
        try read(.showStats, into: &showStats)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(title, forKey: .title)
        try values.encode(home.name, forKey: .homeName)
        try values.encode(home.color, forKey: .homeColor)
        try values.encode(home.logo, forKey: .homeLogo)
        try values.encode(away.name, forKey: .awayName)
        try values.encode(away.color, forKey: .awayColor)
        try values.encode(away.logo, forKey: .awayLogo)
        try values.encode(format.bestOf, forKey: .bestOf)
        try values.encode(format.points, forKey: .points)
        try values.encode(format.tiebreak, forKey: .tiebreak)
        try values.encode(sponsorInterval, forKey: .sponsorInterval)
        try values.encode(showSponsors, forKey: .showSponsors)
        try values.encode(board.position, forKey: .boardPosition)
        try values.encode(board.scale, forKey: .boardScale)
        try values.encode(sponsor.position, forKey: .sponsorPosition)
        try values.encode(sponsor.scale, forKey: .sponsorScale)
        try values.encode(showStats, forKey: .showStats)
    }
}

public struct Match: Identifiable, Hashable, Sendable, Decodable {
    public let id: String
    public var settings: MatchSettings
    public var live: Live
    /// Code secret du lien de pointage à distance.
    public var scoreKey: String?

    public init(id: String, settings: MatchSettings, live: Live = Live(), scoreKey: String? = nil) {
        self.id = id
        self.settings = settings
        self.live = live
        self.scoreKey = scoreKey
    }

    private enum CodingKeys: String, CodingKey { case id, live, scoreKey = "score_key" }

    public init(from decoder: Decoder) throws {
        settings = try MatchSettings(from: decoder)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        live = try values.decodeIfPresent(Live.self, forKey: .live) ?? Live()
        scoreKey = try values.decodeIfPresent(String.self, forKey: .scoreKey)
    }
}

/// Un match à créer : les réglages, un pointage à zéro et les codes des liens partagés.
public struct NewMatch: Encodable, Sendable {
    let settings: MatchSettings

    public init(settings: MatchSettings) { self.settings = settings }

    private enum CodingKeys: String, CodingKey { case live, overlayKey = "overlay_key", scoreKey = "score_key" }

    public func encode(to encoder: Encoder) throws {
        try settings.encode(to: encoder)
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(Live(), forKey: .live)
        try values.encode(UUID().uuidString.lowercased(), forKey: .overlayKey)
        try values.encode(UUID().uuidString.lowercased(), forKey: .scoreKey)
    }
}

public struct Sponsor: Identifiable, Hashable, Sendable, Decodable {
    public let id: String
    public var name: String
    public var logo: String
    public var active: Bool

    public init(id: String, name: String, logo: String, active: Bool = true) {
        self.id = id
        self.name = name
        self.logo = logo
        self.active = active
    }

    private enum CodingKeys: String, CodingKey { case id, name, logo, active }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        logo = try values.decode(String.self, forKey: .logo)
        active = try values.decodeIfPresent(Bool.self, forKey: .active) ?? true
    }
}

public enum Platform: String, Codable, Sendable, CaseIterable, Identifiable {
    case youtube, facebook, rtmp

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .youtube: "YouTube"
        case .facebook: "Facebook"
        case .rtmp: "Autre (RTMP)"
        }
    }

    public var serverURL: String {
        switch self {
        case .youtube: "rtmp://a.rtmp.youtube.com/live2"
        case .facebook: "rtmps://live-api-s.facebook.com:443/rtmp"
        case .rtmp: ""
        }
    }

    public var help: String {
        switch self {
        case .youtube: "Dans YouTube Studio : Créer, Passer au direct, puis copiez la clé de diffusion."
        case .facebook: "Sur facebook.com/live/producer : choisissez Logiciel de streaming, puis copiez la clé de diffusion."
        case .rtmp: "Copiez l'adresse du serveur et la clé fournies par votre plateforme."
        }
    }
}

public struct Destination: Identifiable, Hashable, Sendable, Decodable {
    public let id: String
    public var name: String
    public var platform: Platform
    public var url: String
    public var streamKey: String

    public init(id: String, name: String, platform: Platform, url: String, streamKey: String) {
        self.id = id
        self.name = name
        self.platform = platform
        self.url = url
        self.streamKey = streamKey
    }

    private enum CodingKeys: String, CodingKey { case id, name, platform, url, streamKey = "stream_key" }
}

public struct NewDestination: Encodable, Sendable {
    public var name: String
    public var platform: Platform
    public var url: String
    public var streamKey: String

    public init(platform: Platform) {
        self.platform = platform
        name = platform == .rtmp ? "" : platform.label
        url = platform.serverURL
        streamKey = ""
    }

    private enum CodingKeys: String, CodingKey { case name, platform, url, streamKey = "stream_key" }

    public var trimmed: NewDestination {
        var copy = self
        copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.streamKey = streamKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }

    public var isServerValid: Bool {
        guard let parts = URLComponents(string: url), let host = parts.host else { return false }
        return ["rtmp", "rtmps"].contains(parts.scheme) && !host.isEmpty
    }
}
