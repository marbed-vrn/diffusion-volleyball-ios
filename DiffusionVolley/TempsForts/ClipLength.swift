import DiffusionCore
import Foundation

/// La durée d'un temps fort. Sans temps forts, aucune image n'est gardée en mémoire.
enum ClipLength: Int, CaseIterable, Identifiable {
    case off = 0, short = 10, standard = 15, long = 30

    static let key = "dureeTempsFort"

    var id: Int { rawValue }
    var label: String { self == .off ? "Désactivés" : "\(rawValue) secondes" }
}

extension ClipLibrary {
    /// Dans l'espace privé de l'application, sur cet iPhone seulement.
    static let shared = ClipLibrary(folder: URL.applicationSupportDirectory.appending(path: "TempsForts"))
}
