import SwiftUI

extension UIColor {
    /// Couleur #rrggbb.
    convenience init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        self.init(
            red: CGFloat(value >> 16 & 255) / 255,
            green: CGFloat(value >> 8 & 255) / 255,
            blue: CGFloat(value & 255) / 255,
            alpha: 1
        )
    }

    static let ink = UIColor(hex: "#0b1220")

    /// Texte lisible, clair ou foncé, sur cette couleur.
    var readableText: UIColor {
        var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        getRed(&red, green: &green, blue: &blue, alpha: nil)
        return red * 0.299 + green * 0.587 + blue * 0.114 > 150 / 255 ? .ink : .white
    }
}

extension Color {
    init(hex: String) { self.init(uiColor: UIColor(hex: hex)) }

    var hex: String {
        var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: nil)
        // Les couleurs hors sRVB dépassent 0...1.
        let parts = [red, green, blue].map { Int((min(1, max(0, $0)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", parts[0], parts[1], parts[2])
    }
}
