import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Crée et termine les directs d'un compte connecté.
public protocol LivePlatform: Sendable {
    func create(title: String, privacy: LivePrivacy) async throws -> PlatformLive
    /// Le direct peut encore recevoir la vidéo.
    func isOpen(_ live: PlatformLive) async throws -> Bool
    func finish(_ live: PlatformLive) async throws
}

public enum LiveTitle {
    /// YouTube refuse les titres vides, de plus de 100 caractères ou avec < et >.
    public static func clean(_ text: String) -> String {
        let clean = text.filter { $0 != "<" && $0 != ">" }.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "Match de volleyball" : String(clean.prefix(100))
    }

    public static func standard(_ settings: MatchSettings) -> String {
        let teams = "\(settings.home.name) contre \(settings.away.name)"
        return clean(settings.title.isEmpty ? teams : "\(settings.title) : \(teams)")
    }
}

/// Qui peut voir le direct.
public enum LivePrivacy: String, Codable, Sendable, CaseIterable, Identifiable {
    case `public`, unlisted, `private`

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .public: "Publique"
        case .unlisted: "Non répertoriée"
        case .private: "Privée"
        }
    }
}

/// Un direct créé par l'application, prêt à recevoir la vidéo.
public struct PlatformLive: Codable, Hashable, Sendable {
    public let id: String
    public let url: String
    public let streamKey: String
    public let title: String
    public let privacy: LivePrivacy
    /// Adresse à partager.
    public let page: URL?
}

/// Une chaîne YouTube, une page ou un profil Facebook où l'on peut diffuser sans copier de clé.
public struct ConnectedChannel: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public var title: String
    public let platform: Platform
    /// Accès donné par la plateforme : jeton de renouvellement chez Google, jeton de la page chez Facebook.
    let secret: String
    /// Direct commencé et pas encore terminé, pour le reprendre si l'application a été fermée.
    public var unfinished: PlatformLive?
}

public struct PlatformError: LocalizedError, Equatable, Sendable {
    /// Code donné par la plateforme, par exemple « liveStreamingNotEnabled ».
    public let reason: String
    public let message: String

    public var errorDescription: String? {
        switch reason {
        case "liveStreamingNotEnabled":
            "Le direct n'est pas activé pour cette chaîne. Activez-le dans YouTube Studio ; la première fois, cela peut prendre 24 heures."
        case "livePermissionBlocked", "insufficientLivePermissions": "YouTube ne permet pas à cette chaîne de diffuser en ce moment. Vérifiez-la dans YouTube Studio."
        case "userBroadcastsExceedLimit": "Cette chaîne a trop de directs prévus ou en cours. Supprimez-en dans YouTube Studio."
        case "quotaExceeded", "userRequestsExceedRateLimit", "rateLimitExceeded": "La limite de demandes à YouTube est atteinte. Réessayez plus tard ou collez une clé de diffusion."
        case "invalid_grant", "authError": "L'accès à YouTube a expiré ou a été retiré. Reconnectez la chaîne dans l'onglet Destinations."
        case "noChannel":
            "Aucune chaîne n'est accessible avec ce choix. Si vous êtes seulement invité dans YouTube Studio, Google ne donne pas accès à la chaîne : collez plutôt sa clé de diffusion."
        case "missingScope": "L'accès à YouTube n'a pas été accordé. Recommencez et cochez l'autorisation demandée."
        case "accessNotConfigured": "L'accès Google de l'application n'est pas terminé : activez « YouTube Data API v3 » dans Google Cloud."
        case "190": "L'accès à Facebook a expiré ou a été retiré. Reconnectez-le dans l'onglet Destinations."
        case "1363120": "Facebook demande un compte créé depuis au moins 60 jours pour diffuser."
        case "1363144": "Facebook demande au moins 100 abonnés pour diffuser."
        case "noPage": "Aucune page Facebook n'est accessible avec ce compte."
        default: "La plateforme a refusé la demande. \(message)"
        }
    }
}

/// Envoie une demande à la plateforme et rend le contenu, ou une `PlatformError`.
public typealias PlatformHTTP = @Sendable (URLRequest) async throws -> Data

public let platformHTTP: PlatformHTTP = { request in
    let (data, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(status) else { throw PlatformError(status: status, body: data) }
    return data
}

extension PlatformError {
    private struct API: Decodable {
        struct Details: Decodable {
            struct Item: Decodable { let reason: String? }
            let message: String?
            /// Codes de Facebook.
            let code: Int?
            let error_subcode: Int?
            let error_user_msg: String?
            let errors: [Item]?
        }
        let error: Details
    }

    private struct SignIn: Decodable {
        let error: String
        let error_description: String?
    }

    init(status: Int, body: Data) {
        if let failure = try? JSONDecoder().decode(API.self, from: body) {
            let details = failure.error
            let code = [details.error_subcode, details.code].compactMap { $0 }.first
            self.init(reason: details.errors?.first?.reason ?? "\(code ?? status)", message: details.error_user_msg ?? details.message ?? "")
        } else if let failure = try? JSONDecoder().decode(SignIn.self, from: body) {
            self.init(reason: failure.error, message: failure.error_description ?? "")
        } else {
            self.init(reason: "\(status)", message: "Erreur \(status).")
        }
    }
}

extension URLRequest {
    static func form(_ url: String, _ values: [String: String]) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let body = values.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&")
        request.httpBody = Data(body.utf8)
        return request
    }
}
