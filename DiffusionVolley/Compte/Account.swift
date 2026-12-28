import AuthenticationServices
import DiffusionCore
import Foundation
import Observation

/// La personne connectée. La connexion passe par le site : mêmes comptes, mêmes pages.
@MainActor
@Observable
final class Account {
    private(set) var client: Base44Client?

    private static let scheme = "diffusionvolley"

    init() {
        client = Keychain.session.read().map { Base44Client(token: String(decoding: $0, as: UTF8.self)) }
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
        Keychain.session.write(Data(token.utf8))
        client = Base44Client(token: token)
    }

    func signOut() {
        Keychain.session.delete()
        client = nil
    }
}
