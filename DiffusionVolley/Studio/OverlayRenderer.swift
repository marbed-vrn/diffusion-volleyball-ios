import CoreText
import DiffusionCore
import UIKit

enum OverlayFont: String {
    case medium = "BarlowCondensed-Medium"
    case semibold = "BarlowCondensed-SemiBold"
    case bold = "BarlowCondensed-Bold"

    static func register() {
        let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    }

    func size(_ size: CGFloat) -> UIFont {
        UIFont(name: rawValue, size: size) ?? .systemFont(ofSize: size, weight: .bold)
    }
}

/// Tout ce qui est dessiné par-dessus la vidéo. Une valeur égale donne la même image.
struct Overlay: Equatable {
    static let size = CGSize(width: 1280, height: 720)

    let settings: MatchSettings
    let play: Play
    let setsWon: Tally
    let display: Display
    let timeout: Team?
    let timeoutSeconds: Int
    let stat: Stat?
    /// Résumé entre les manches, pour l'écran de pause.
    let summary: String
    let homeLogo: UIImage?
    let awayLogo: UIImage?
    let sponsors: [UIImage]
    let sponsorIndex: Int

    @MainActor
    init(settings: MatchSettings, live: Live, logos: LogoStore, now: Double) {
        self.settings = settings
        play = live.play
        setsWon = live.setsWon
        display = live.scene
        let remaining = ((live.timeout?.until ?? 0) - now) / 1000
        timeout = remaining > 0 ? live.timeout?.team : nil
        timeoutSeconds = remaining > 0 ? Int(remaining.rounded(.up)) : 0
        stat = live.stat(settings, now: now)
        summary = live.breakSummary(settings)
        homeLogo = logos[settings.home.logo]
        awayLogo = logos[settings.away.logo]
        sponsors = logos.sponsors
        let period = Double(max(3, settings.sponsorInterval)) * 1000
        sponsorIndex = sponsors.isEmpty ? 0 : Int(now / period) % sponsors.count
    }

    /// `scale` : 1 en 720p, 1,5 en 1080p.
    func image(scale: CGFloat = 1) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: Self.size, format: format).image { context in
            Painter(overlay: self, context: context.cgContext).draw()
        }.cgImage
    }
}

// Mêmes mesures que src/lib/scoreboard.js dans l'application Base44, en 1280 × 720.
private struct Painter {
    let overlay: Overlay
    let context: CGContext

    private static let accent = UIColor(hex: "#facc15")
    private static let panel = UIColor.ink.withAlphaComponent(0.92)
    private static let soft = UIColor(hex: "#cbd5e1")
    private static let faint = UIColor(hex: "#94a3b8")
    private static let row: CGFloat = 46

    private var play: Play { overlay.play }

    func draw() {
        guard overlay.display == .match else {
            drawCard()
            return
        }
        let width = ScreenLayout.boardWidth(sets: play.sets.count, finished: play.finished)
        let layout = ScreenLayout(overlay.settings, boardWidth: width)
        at(layout.board, layout.boardScale) {
            drawScoreboard(width: width)
            drawBanners(layout)
        }
        if overlay.settings.showSponsors, !overlay.sponsors.isEmpty {
            at(layout.sponsor, layout.sponsorScale) { drawSponsor() }
        }
    }

    // MARK: Tableau

    /// Dessine à partir de (0, 0) : l'emplacement et la taille viennent de la disposition.
    private func at(_ box: Box, _ scale: Double, _ draw: () -> Void) {
        context.saveGState()
        context.translateBy(x: box.x, y: box.y)
        context.scaleBy(x: scale, y: scale)
        draw()
        context.restoreGState()
    }

    private func drawScoreboard(width: CGFloat) {
        let frame = CGRect(x: 0, y: 0, width: width, height: ScreenLayout.boardHeight)
        context.saveGState()
        UIBezierPath(roundedRect: frame, cornerRadius: 8).addClip()
        fill(frame, Self.panel)
        text(play.finished ? "Match terminé" : "Manche \(play.set)", 22, 15, 19, .semibold, Self.accent)
        text("Manches \(overlay.setsWon.home)-\(overlay.setsWon.away)", 268, 15, 19, .semibold, Self.soft, align: .right)
        for i in play.sets.indices {
            text("M\(i + 1)", 324 + CGFloat(i) * 40, 15, 16, .medium, Self.faint, align: .center)
        }
        drawRow(.home, logo: overlay.homeLogo, x: 0, y: 28, width: width)
        drawRow(.away, logo: overlay.awayLogo, x: 0, y: 30 + Self.row, width: width)
        context.restoreGState()
    }

    private func drawRow(_ team: Team, logo: UIImage?, x: CGFloat, y: CGFloat, width: CGFloat) {
        let side = overlay.settings[team]
        let middle = y + Self.row / 2
        fill(CGRect(x: x, y: y, width: 8, height: Self.row), UIColor(hex: side.color))
        if let logo { contain(logo, CGRect(x: x + 16, y: y + 5, width: 36, height: 36)) }
        let nameX = x + (logo == nil ? 22 : 62)
        text(side.name, nameX, middle, 28, max: x + 268 - nameX)
        if play.serving == team {
            context.setFillColor(Self.accent.cgColor)
            context.fillEllipse(in: CGRect(x: x + 280, y: middle - 6, width: 12, height: 12))
        }
        for (i, set) in play.sets.enumerated() {
            let won = set[team] > set[team.other]
            text("\(set[team])", x + 324 + CGFloat(i) * 40, middle, 25, won ? .bold : .medium, won ? .white : Self.faint, align: .center)
        }
        if !play.finished {
            fill(CGRect(x: x + width - 62, y: y, width: 62, height: Self.row), Self.accent)
            text("\(play.points[team])", x + width - 31, middle, 34, .bold, .ink, align: .center)
        }
    }

    private func drawBanners(_ layout: ScreenLayout) {
        var places = layout.bannerY.map { CGPoint(x: layout.bannerX, y: $0) }
        if let team = overlay.timeout {
            drawBanner(at: places.removeFirst(), team: team, label: "Temps mort \(overlay.settings[team].name)", value: "\(overlay.timeoutSeconds)")
        }
        if let stat = overlay.stat { drawBanner(at: places[0], team: stat.team, label: stat.label, value: stat.value) }
    }

    /// Le libellé cède la place à la valeur.
    private func drawBanner(at place: CGPoint, team: Team?, label: String, value: String) {
        let frame = CGRect(x: place.x, y: place.y, width: ScreenLayout.bannerWidth, height: ScreenLayout.bannerHeight)
        if let team {
            rounded(frame, 8, UIColor(hex: overlay.settings[team].color))
            rounded(frame, 8, UIColor.ink.withAlphaComponent(0.45))
        } else {
            rounded(frame, 8, Self.panel)
        }
        let valueWidth = NSAttributedString(string: value, attributes: [.font: OverlayFont.bold.size(23)]).size().width
        text(value, frame.maxX - 14, frame.minY + 20, 23, .bold, Self.accent, align: .right)
        text(label, frame.minX + 14, frame.minY + 20, 22, max: frame.width - 40 - valueWidth)
    }

    private func drawSponsor() {
        let frame = CGRect(x: 0, y: 0, width: ScreenLayout.sponsorWidth, height: ScreenLayout.sponsorHeight)
        rounded(frame, 10, UIColor.white.withAlphaComponent(0.95))
        contain(overlay.sponsors[overlay.sponsorIndex], frame.insetBy(dx: 12, dy: 10))
    }

    // MARK: Écran plein, avant le match et pendant les pauses

    private func drawCard() {
        let center = Overlay.size.width / 2
        fill(CGRect(origin: .zero, size: Overlay.size), .ink)
        text(overlay.settings.title, center, 62, 34, .semibold, Self.soft, align: .center, max: 1100)
        let title = play.finished ? "Match terminé" : overlay.display == .start ? "Le match commence bientôt" : "De retour dans un instant"
        text(title, center, 112, 42, .bold, Self.accent, align: .center)
        drawCardTeam(.home, logo: overlay.homeLogo, center: 320)
        drawCardTeam(.away, logo: overlay.awayLogo, center: 960)
        if play.sets.isEmpty, play.points.total == 0 {
            text("contre", center, 260, 54, align: .center)
        } else {
            text("\(overlay.setsWon.home) - \(overlay.setsWon.away)", center, 260, 110, align: .center)
        }
        var played = play.sets.map { "\($0.home)-\($0.away)" }
        if !play.finished, play.points.total > 0 { played.append("\(play.home)-\(play.away)") }
        text(played.joined(separator: "    "), center, 440, 34, .semibold, Self.soft, align: .center, max: 1000)
        text(overlay.summary, center, 480, 24, .medium, Self.faint, align: .center, max: 1000)
        drawSponsorStrip()
    }

    private func drawCardTeam(_ team: Team, logo: UIImage?, center: CGFloat) {
        let side = overlay.settings[team]
        let color = UIColor(hex: side.color)
        if let logo {
            contain(logo, CGRect(x: center - 70, y: 170, width: 140, height: 140))
        } else {
            context.setFillColor(color.cgColor)
            context.fillEllipse(in: CGRect(x: center - 62, y: 178, width: 124, height: 124))
            text(side.name.prefix(1).uppercased(), center, 240, 72, .bold, color.readableText, align: .center)
        }
        text(side.name, center, 350, 46, align: .center, max: 400)
        fill(CGRect(x: center - 60, y: 384, width: 120, height: 6), color)
    }

    private func drawSponsorStrip() {
        let shown = overlay.sponsors.prefix(6)
        guard !shown.isEmpty else { return }
        let center = Overlay.size.width / 2
        text("Merci à nos commanditaires", center, 516, 24, .medium, Self.faint, align: .center)
        let left = center - (CGFloat(shown.count) * 196 - 16) / 2
        for (i, logo) in shown.enumerated() {
            let frame = CGRect(x: left + CGFloat(i) * 196, y: 546, width: 180, height: 110)
            rounded(frame, 10, .white)
            contain(logo, frame.insetBy(dx: 12, dy: 10))
        }
    }

    // MARK: Formes et texte

    private func fill(_ frame: CGRect, _ color: UIColor) {
        context.setFillColor(color.cgColor)
        context.fill(frame)
    }

    private func rounded(_ frame: CGRect, _ radius: CGFloat, _ color: UIColor) {
        color.setFill()
        UIBezierPath(roundedRect: frame, cornerRadius: radius).fill()
    }

    private func contain(_ image: UIImage, _ frame: CGRect) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        let scale = min(frame.width / image.size.width, frame.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height))
    }

    /// Texte centré verticalement sur `y`. Il rétrécit jusqu'à 60 %, puis se termine par « … ».
    private func text(
        _ value: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ font: OverlayFont = .bold,
        _ color: UIColor = .white, align: NSTextAlignment = .left, max limit: CGFloat = .infinity
    ) {
        guard !value.isEmpty else { return }
        func string(_ size: CGFloat) -> NSAttributedString {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            return NSAttributedString(string: value, attributes: [.font: font.size(size), .foregroundColor: color, .paragraphStyle: style])
        }
        var fitted = size
        while fitted > size * 0.6, string(fitted).size().width > limit { fitted -= 1 }
        let drawn = string(fitted)
        let box = drawn.size()
        let width = min(box.width.rounded(.up), limit)
        let left = align == .right ? x - width : align == .center ? x - width / 2 : x
        drawn.draw(with: CGRect(x: left, y: y - box.height / 2, width: width, height: box.height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
    }
}
