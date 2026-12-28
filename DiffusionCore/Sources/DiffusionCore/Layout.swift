import Foundation

/// L'endroit où un élément est affiché sur la vidéo.
public enum ScreenPosition: String, Codable, Sendable, CaseIterable, Identifiable {
    case topLeft = "top-left", topCenter = "top-center", topRight = "top-right"
    case bottomLeft = "bottom-left", bottomCenter = "bottom-center", bottomRight = "bottom-right"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .topLeft: "Haut gauche"
        case .topCenter: "Haut centre"
        case .topRight: "Haut droite"
        case .bottomLeft: "Bas gauche"
        case .bottomCenter: "Bas centre"
        case .bottomRight: "Bas droite"
        }
    }

    var isTop: Bool { self == .topLeft || self == .topCenter || self == .topRight }

    /// 0 à gauche, 0,5 au centre, 1 à droite.
    var alignment: Double {
        switch self {
        case .topLeft, .bottomLeft: 0
        case .topCenter, .bottomCenter: 0.5
        case .topRight, .bottomRight: 1
        }
    }
}

public struct Placement: Hashable, Sendable {
    public var position: ScreenPosition
    /// Taille en pourcentage.
    public var scale: Int

    public init(_ position: ScreenPosition, scale: Int = 100) {
        self.position = position
        self.scale = scale
    }
}

public struct Box: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    init(_ position: ScreenPosition, width: Double, height: Double) {
        x = 32 + (1280 - 64 - width) * position.alignment
        y = position.isTop ? 28 : 720 - 32 - height
        self.width = width
        self.height = height
    }

    func touches(_ other: Box, gap: Double) -> Bool {
        x < other.x + other.width + gap && other.x < x + width + gap && y < other.y + other.height + gap && other.y < y + height + gap
    }
}

/// Mêmes calculs que src/lib/layout.js dans l'application Base44, en 1280 × 720.
public struct ScreenLayout: Equatable, Sendable {
    public static let boardScales = 60...160
    public static let sponsorScales = 60...200
    public static let boardHeight = 122.0
    public static let sponsorWidth = 210.0
    public static let sponsorHeight = 100.0
    /// Temps mort et statistiques : des bandeaux empilés contre le tableau.
    public static let bannerWidth = 354.0
    public static let bannerHeight = 38.0
    private static let bannerStep = 46.0
    private static let gap = 12.0

    public let board: Box
    public let boardScale: Double
    public let sponsor: Box
    public let sponsorScale: Double
    /// Coins des bandeaux, mesurés depuis le tableau avant sa mise à l'échelle. Le premier touche le tableau.
    public let bannerX: Double
    public let bannerY: [Double]

    public static func boardWidth(sets: Int, finished: Bool) -> Double {
        306 + Double(sets) * 40 + (finished ? 8 : 62)
    }

    public init(_ settings: MatchSettings, boardWidth width: Double) {
        let position = settings.board.position
        let k = Self.factor(settings.board.scale, in: Self.boardScales)
        let s = Self.factor(settings.sponsor.scale, in: Self.sponsorScales)
        // Le commanditaire évite l'espace que le tableau peut occuper pendant tout le match, pour ne pas bouger en cours de jeu.
        let widest = Self.boardWidth(sets: settings.format.bestOf - 1, finished: false)
        let reserved = Box(position, width: widest * k, height: (Self.boardHeight + Self.bannerStep * (settings.showStats ? 2 : 1)) * k)
        var sponsor = Box(settings.sponsor.position, width: Self.sponsorWidth * s, height: Self.sponsorHeight * s)
        if reserved.touches(sponsor, gap: Self.gap) {
            sponsor.y = position.isTop ? reserved.y + reserved.height + Self.gap : reserved.y - Self.gap - sponsor.height
        }
        self.sponsor = sponsor
        board = Box(position, width: width * k, height: Self.boardHeight * k)
        boardScale = k
        sponsorScale = s
        bannerX = (width - Self.bannerWidth) * position.alignment
        bannerY = [0, 1].map { position.isTop ? Self.boardHeight + 8 + $0 * Self.bannerStep : -($0 + 1) * Self.bannerStep }
    }

    private static func factor(_ percent: Int, in range: ClosedRange<Int>) -> Double {
        Double(min(range.upperBound, max(range.lowerBound, percent))) / 100
    }
}
