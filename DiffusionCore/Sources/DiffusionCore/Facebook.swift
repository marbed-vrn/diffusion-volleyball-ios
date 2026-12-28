import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// La connexion à Facebook passe par le site, qui seul connaît le secret de l'application Meta.
extension Base44Client {
    public static func facebookPage(state: String) -> URL {
        site.appending(path: "api/public-routes/facebook-connexion").appending(queryItems: [URLQueryItem(name: "state", value: state)])
    }

    private struct FacebookAccounts: Decodable {
        struct Item: Decodable { let id: String; let name: String; let token: String }
        let accounts: [Item]
    }

    /// Lit l'adresse de retour et rend les pages et le profil où la personne peut diffuser.
    public func facebookChannels(from reply: URL, state: String) async throws -> [ConnectedChannel] {
        let items = URLComponents(url: reply, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == state else { throw PlatformError(reason: "state", message: "La réponse ne correspond pas à la demande. Réessayez.") }
        guard let code = value("code"), !code.isEmpty else { throw PlatformError(reason: "facebookRefused", message: "L'accès n'a pas été accordé.") }
        let accounts = try await facebookAccounts(code: code)
        guard !accounts.isEmpty else { throw PlatformError(reason: "noPage", message: "") }
        return accounts
    }

    private func facebookAccounts(code: String) async throws -> [ConnectedChannel] {
        let reply: FacebookAccounts = try await send("POST", Self.site.appending(path: "api/facebook"), body: ["code": code])
        return reply.accounts.map { ConnectedChannel(id: $0.id, title: $0.name, platform: .facebook, secret: $0.token) }
    }
}

public struct FacebookClient: LivePlatform {
    private let channel: ConnectedChannel
    private let http: PlatformHTTP

    public init(channel: ConnectedChannel, http: @escaping PlatformHTTP = platformHTTP) {
        self.channel = channel
        self.http = http
    }

    private struct Created: Decodable {
        let id: String
        let secure_stream_url: String
        let permalink_url: String?
    }

    /// Une page diffuse toujours en public. Pour un profil, Facebook applique le public choisi à la connexion.
    public func create(title: String, privacy: LivePrivacy) async throws -> PlatformLive {
        let title = LiveTitle.clean(title)
        let made: Created = try await send("POST", "\(channel.id)/live_videos", [
            "status": "LIVE_NOW", "title": title, "description": title, "fields": "id,secure_stream_url,permalink_url",
        ])
        let (url, key) = Self.split(made.secure_stream_url)
        let page = made.permalink_url.flatMap { URL(string: $0, relativeTo: URL(string: "https://www.facebook.com"))?.absoluteURL }
        return PlatformLive(id: made.id, url: url, streamKey: key, title: title, privacy: privacy, page: page)
    }

    /// « rtmps://serveur:443/rtmp/CLE?options » : l'adresse, puis la clé avec ses options.
    static func split(_ address: String) -> (url: String, key: String) {
        let path = address.prefix { $0 != "?" }
        guard let slash = path.lastIndex(of: "/") else { return (address, "") }
        return (String(address[..<slash]), String(address[address.index(after: slash)...]))
    }

    private struct Status: Decodable { let status: String }

    public func isOpen(_ live: PlatformLive) async throws -> Bool {
        let reply: Status = try await send("GET", live.id, ["fields": "status"])
        return !["LIVE_STOPPED", "PROCESSING", "VOD"].contains(reply.status)
    }

    private struct Ended: Decodable { let id: String? }

    public func finish(_ live: PlatformLive) async throws {
        guard try await isOpen(live) else { return }
        let _: Ended = try await send("POST", live.id, ["end_live_video": "true"])
    }

    private func send<T: Decodable>(_ method: String, _ path: String, _ values: [String: String]) async throws -> T {
        let url = "https://graph.facebook.com/v27.0/\(path)"
        var request = URLRequest.form(url, values)
        if method == "GET" {
            request = URLRequest(url: URL(string: url)!.appending(queryItems: values.map { URLQueryItem(name: $0.key, value: $0.value) }), timeoutInterval: 20)
        }
        request.setValue("Bearer \(channel.secret)", forHTTPHeaderField: "Authorization")
        return try JSONDecoder().decode(T.self, from: await http(request))
    }
}
