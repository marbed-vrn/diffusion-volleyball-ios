import AuthenticationServices
import DiffusionCore
import Foundation
import Observation
import Security

/// La personne connectée. La connexion passe par le site : mêmes comptes, mêmes pages.
@MainActor
@Observable
final class Account {
    private(set) var client: Base44Client?

    private static let scheme = "diffusionvolley"

    init() {
        client = Keychain.read().map { Base44Client(token: $0) }
    }

    enum SignInError: LocalizedError {
        case unexpectedReply
        var errorDescription: String? { "La connexion n'a pas pu être confirmée. Réessayez." }
    }

    /// `open` présente la page web et rend l'adresse de retour.
    func signIn(open: (URL, String) async throws -> URL) async throws {
        let state = UUID().uuidString
        let page = Base44Client.site
            .appending(path: "connexion-app")
            .appending(queryItems: [URLQueryItem(name: "state", value: state)])
        let reply = try await open(page, Self.scheme)
        let items = URLComponents(url: reply, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == state, let token = value("token"), !token.isEmpty else { throw SignInError.unexpectedReply }
        Keychain.write(token)
        client = Base44Client(token: token)
    }

    func signOut() {
        Keychain.delete()
        client = nil
    }
}

/// Le jeton de connexion, gardé sur cet appareil seulement.
private enum Keychain {
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "diffusion-volley",
        kSecAttrAccount: "base44",
    ]

    static func read() -> String? {
        var result: CFTypeRef?
        let request = query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ token: String) {
        delete()
        let item = query.merging([
            kSecValueData: Data(token.utf8),
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]) { $1 }
        SecItemAdd(item as CFDictionary, nil)
    }

    static func delete() { SecItemDelete(query as CFDictionary) }
}
