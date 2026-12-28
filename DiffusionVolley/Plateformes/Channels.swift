import CryptoKit
import DiffusionCore
import Foundation
import Observation

/// Les chaînes et les pages connectées, gardées dans le trousseau de cet iPhone seulement.
@MainActor
@Observable
final class Channels {
    private(set) var all: [ConnectedChannel]
    /// Titre et visibilité du prochain direct.
    var title = ""
    var privacy: LivePrivacy {
        didSet { UserDefaults.standard.set(privacy.rawValue, forKey: Self.privacyKey) }
    }

    let googleClientID: String
    let hasFacebook: Bool
    private let store: Keychain?
    private static let privacyKey = "visibiliteDirect"
    static let scheme = "diffusionvolley"

    /// `store` absent : rien n'est gardé, pour les tests.
    init(googleClientID: String = PlatformAccess.googleClientID, hasFacebook: Bool = PlatformAccess.hasFacebook, store: Keychain? = .channels, channels: [ConnectedChannel] = []) {
        self.googleClientID = googleClientID
        self.hasFacebook = hasFacebook
        self.store = store
        let saved = store?.read().flatMap { try? JSONDecoder().decode([ConnectedChannel].self, from: $0) }
        all = saved ?? channels
        privacy = UserDefaults.standard.string(forKey: Self.privacyKey).flatMap(LivePrivacy.init) ?? .unlisted
    }

    var hasGoogle: Bool { !googleClientID.isEmpty }

    // MARK: Connexion

    /// `open` présente la page web et rend l'adresse de retour.
    func connectYouTube(open: (URL, String) async throws -> URL) async throws {
        let signIn = YouTubeSignIn(clientID: googleClientID)
        let state = UUID().uuidString
        let verifier = Self.base64URL(Data((0..<32).map { _ in UInt8.random(in: 0...255) }))
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let reply = try await open(signIn.page(state: state, challenge: challenge), signIn.scheme)
        add([try await signIn.channel(from: reply, state: state, verifier: verifier)])
    }

    /// Ajoute toutes les pages du compte, et son profil.
    func connectFacebook(client: Base44Client, open: (URL, String) async throws -> URL) async throws {
        let state = UUID().uuidString
        let reply = try await open(Base44Client.facebookPage(state: state), Self.scheme)
        add(try await client.facebookChannels(from: reply, state: state))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private func add(_ channels: [ConnectedChannel]) {
        for var channel in channels {
            if let index = all.firstIndex(where: { $0.id == channel.id }) {
                channel.unfinished = all[index].unfinished
                all[index] = channel
            } else {
                all.append(channel)
            }
        }
        save()
    }

    func remove(_ channel: ConnectedChannel) {
        all.removeAll { $0.id == channel.id }
        save()
        // Retirer l'accès chez Google déconnecterait aussi les autres chaînes du même compte.
        guard channel.platform == .youtube, !all.contains(where: { $0.platform == .youtube }) else { return }
        let signIn = YouTubeSignIn(clientID: googleClientID)
        Task { try? await signIn.revoke(channel) }
    }

    func removeAll() { for channel in all { remove(channel) } }

    private func save() {
        if let data = try? JSONEncoder().encode(all) { store?.write(data) }
    }

    // MARK: Direct

    private func platform(_ channel: ConnectedChannel) -> any LivePlatform {
        channel.platform == .facebook ? FacebookClient(channel: channel) : YouTubeClient(clientID: googleClientID, channel: channel)
    }

    private func setUnfinished(_ live: PlatformLive?, of id: String) {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        all[index].unfinished = live
        save()
    }

    /// Reprend le direct laissé ouvert s'il porte le même titre ; sinon le termine et en crée un nouveau.
    fileprivate func openLive(_ id: String) async throws -> PlatformLive {
        guard let channel = all.first(where: { $0.id == id }) else { throw LiveSourceError.disconnected }
        let platform = platform(channel)
        let title = LiveTitle.clean(title)
        if let live = channel.unfinished, try await platform.isOpen(live) {
            if live.title == title, live.privacy == privacy { return live }
            try await platform.finish(live)
        }
        let live = try await platform.create(title: title, privacy: privacy)
        setUnfinished(live, of: id)
        return live
    }

    fileprivate func isOpen(_ id: String) async -> Bool {
        guard let channel = all.first(where: { $0.id == id }), let live = channel.unfinished else { return false }
        // Sans réponse, on suppose que oui : c'est souvent le réseau qui vient de couper.
        return (try? await platform(channel).isOpen(live)) ?? true
    }

    /// Réessaie un peu : le réseau est parfois la raison de l'arrêt. Sinon, le direct reste noté pour la prochaine fois.
    fileprivate func finishLive(_ id: String) async {
        guard let channel = all.first(where: { $0.id == id }), let live = channel.unfinished else { return }
        let platform = platform(channel)
        for wait in [0, 3, 10] {
            try? await Task.sleep(for: .seconds(wait))
            if (try? await platform.finish(live)) != nil {
                setUnfinished(nil, of: id)
                return
            }
        }
    }
}

enum LiveSourceError: LocalizedError {
    case disconnected
    var errorDescription: String? { "Ce compte n'est plus connecté. Reconnectez-le dans l'onglet Destinations." }
}

/// Où envoyer la vidéo, et l'adresse publique du direct si elle est connue.
struct LiveTarget {
    let url: String
    let streamKey: String
    var page: URL?
}

/// Ce qui prépare et termine un direct.
@MainActor
protocol LiveSource {
    func open() async throws -> LiveTarget
    /// Faux quand le direct a été terminé ailleurs, par exemple dans YouTube Studio.
    func isOpen() async -> Bool
    func close() async
}

/// Une adresse et une clé collées à la main.
struct KeySource: LiveSource {
    let destination: Destination
    func open() -> LiveTarget { LiveTarget(url: destination.url, streamKey: destination.streamKey) }
    func isOpen() -> Bool { true }
    func close() {}
}

/// Une chaîne ou une page connectée.
struct ChannelSource: LiveSource {
    let channels: Channels
    let id: String

    func open() async throws -> LiveTarget {
        let live = try await channels.openLive(id)
        return LiveTarget(url: live.url, streamKey: live.streamKey, page: live.page)
    }
    func isOpen() async -> Bool { await channels.isOpen(id) }
    func close() async { await channels.finishLive(id) }
}
