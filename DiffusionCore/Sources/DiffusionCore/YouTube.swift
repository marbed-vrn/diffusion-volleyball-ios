import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// La connexion à Google : page de choix du compte et de la chaîne, puis échange du code.
public struct YouTubeSignIn: Sendable {
    public let clientID: String
    private let http: PlatformHTTP

    static let host = "https://oauth2.googleapis.com/"
    static let scope = "https://www.googleapis.com/auth/youtube"

    public init(clientID: String, http: @escaping PlatformHTTP = platformHTTP) {
        self.clientID = clientID
        self.http = http
    }

    /// Google renvoie vers l'identifiant écrit à l'envers.
    public var scheme: String { clientID.split(separator: ".").reversed().joined(separator: ".") }
    private var redirect: String { "\(scheme):/oauth2redirect" }

    /// `challenge` : empreinte SHA-256 de `verifier`, en base64 pour adresse web.
    public func page(state: String, challenge: String) -> URL {
        URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!.appending(queryItems: [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.scope),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            // Toujours demander le compte, pour pouvoir ajouter une autre chaîne.
            URLQueryItem(name: "prompt", value: "select_account consent"),
        ])
    }

    private struct Grant: Decodable {
        let access_token: String
        let refresh_token: String?
        let scope: String
    }

    /// Lit l'adresse de retour et rend la chaîne choisie.
    public func channel(from reply: URL, state: String, verifier: String) async throws -> ConnectedChannel {
        let items = URLComponents(url: reply, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == state else { throw PlatformError(reason: "state", message: "La réponse ne correspond pas à la demande. Réessayez.") }
        guard let code = value("code") else {
            throw PlatformError(reason: value("error") == "access_denied" ? "missingScope" : "code", message: value("error") ?? "")
        }
        let request = URLRequest.form(Self.host + "token", [
            "client_id": clientID, "code": code, "code_verifier": verifier,
            "grant_type": "authorization_code", "redirect_uri": redirect,
        ])
        let grant = try JSONDecoder().decode(Grant.self, from: await http(request))
        guard grant.scope.split(separator: " ").contains(Substring(Self.scope)), let refresh = grant.refresh_token else {
            throw PlatformError(reason: "missingScope", message: "")
        }
        return try await YouTubeClient.channel(accessToken: grant.access_token, refreshToken: refresh, http: http)
    }

    /// Retire l'accès chez Google.
    public func revoke(_ channel: ConnectedChannel) async throws {
        _ = try await http(URLRequest.form(Self.host + "revoke", ["token": channel.secret]))
    }

}

/// Crée et termine les directs d'une chaîne.
public actor YouTubeClient: LivePlatform {
    private let clientID: String
    private let refreshToken: String
    private let http: PlatformHTTP
    private var access: (token: String, until: Date)?

    private static let api = URL(string: "https://www.googleapis.com/youtube/v3")!

    public init(clientID: String, channel: ConnectedChannel, http: @escaping PlatformHTTP = platformHTTP) {
        self.clientID = clientID
        refreshToken = channel.secret
        self.http = http
    }

    // MARK: Chaîne

    private struct List<Item: Decodable>: Decodable { let items: [Item]? }
    private struct ChannelItem: Decodable {
        struct Snippet: Decodable { let title: String }
        let id: String
        let snippet: Snippet
    }

    static func channel(accessToken: String, refreshToken: String, http: PlatformHTTP) async throws -> ConnectedChannel {
        let request = Self.request("GET", "channels", ["part": "snippet", "mine": "true"], token: accessToken)
        let list = try JSONDecoder().decode(List<ChannelItem>.self, from: await http(request))
        guard let item = list.items?.first else { throw PlatformError(reason: "noChannel", message: "") }
        return ConnectedChannel(id: item.id, title: item.snippet.title, platform: .youtube, secret: refreshToken)
    }

    // MARK: Directs

    private struct Created: Decodable { let id: String }

    private struct NewBroadcast: Encodable {
        struct Snippet: Encodable { let title: String; let scheduledStartTime: String }
        struct Status: Encodable { let privacyStatus: LivePrivacy; let selfDeclaredMadeForKids = false }
        struct Monitor: Encodable { let enableMonitorStream = false }
        struct Details: Encodable {
            // Le direct commence dès que la vidéo arrive. Il ne s'arrête pas seul :
            // une coupure de réseau de plus d'une minute y mettrait fin.
            let enableAutoStart = true
            let enableAutoStop = false
            let monitorStream = Monitor()
        }
        let snippet: Snippet
        let status: Status
        let contentDetails = Details()
    }

    private struct NewStream: Encodable {
        struct Snippet: Encodable { let title: String }
        struct CDN: Encodable { let ingestionType = "rtmp"; let resolution = "variable"; let frameRate = "variable" }
        /// Utilisé une seule fois : YouTube le supprime après le direct.
        struct Details: Encodable { let isReusable = false }
        let snippet: Snippet
        let cdn = CDN()
        let contentDetails = Details()
    }

    private struct Stream: Decodable {
        struct Info: Decodable { let streamName: String; let ingestionAddress: String; let rtmpsIngestionAddress: String? }
        struct CDN: Decodable { let ingestionInfo: Info }
        let id: String
        let cdn: CDN
    }

    public func create(title: String, privacy: LivePrivacy) async throws -> PlatformLive {
        try await create(title: title, privacy: privacy, now: .now)
    }

    func create(title: String, privacy: LivePrivacy, now: Date) async throws -> PlatformLive {
        let title = LiveTitle.clean(title)
        let start = ISO8601DateFormatter().string(from: now + 60)
        let broadcast: Created = try await send("POST", "liveBroadcasts", ["part": "id,snippet,status,contentDetails"],
            body: NewBroadcast(snippet: .init(title: title, scheduledStartTime: start), status: .init(privacyStatus: privacy)))
        do {
            let stream: Stream = try await send("POST", "liveStreams", ["part": "id,snippet,cdn,contentDetails"], body: NewStream(snippet: .init(title: title)))
            let _: Created = try await send("POST", "liveBroadcasts/bind", ["id": broadcast.id, "part": "id", "streamId": stream.id])
            let info = stream.cdn.ingestionInfo
            return PlatformLive(id: broadcast.id, url: info.rtmpsIngestionAddress ?? info.ingestionAddress, streamKey: info.streamName, title: title, privacy: privacy, page: URL(string: "https://youtu.be/\(broadcast.id)"))
        } catch {
            // Un direct sans flux resterait annoncé sur la chaîne.
            try? await delete(broadcast.id)
            throw error
        }
    }

    private struct StatusItem: Decodable {
        struct Status: Decodable { let lifeCycleStatus: String }
        let status: Status
    }

    private func status(_ id: String) async throws -> String? {
        let list: List<StatusItem> = try await send("GET", "liveBroadcasts", ["part": "status", "id": id])
        return list.items?.first?.status.lifeCycleStatus
    }

    private static let waiting: Set = ["created", "ready"]
    private static let running: Set = ["testStarting", "testing", "liveStarting", "live"]

    /// Le direct peut encore recevoir la vidéo.
    public func isOpen(_ live: PlatformLive) async throws -> Bool {
        guard let status = try await status(live.id) else { return false }
        return Self.waiting.contains(status) || Self.running.contains(status)
    }

    /// Termine le direct, ou le supprime s'il n'a jamais commencé.
    public func finish(_ live: PlatformLive) async throws {
        guard let status = try await status(live.id) else { return }
        if Self.waiting.contains(status) {
            try await delete(live.id)
        } else if Self.running.contains(status) {
            let _: Created = try await send("POST", "liveBroadcasts/transition", ["broadcastStatus": "complete", "id": live.id, "part": "id"])
        }
    }

    // MARK: Demandes

    private func delete(_ id: String) async throws {
        _ = try await http(Self.request("DELETE", "liveBroadcasts", ["id": id], token: token()))
    }

    private func send<T: Decodable>(_ method: String, _ path: String, _ query: [String: String]) async throws -> T {
        try JSONDecoder().decode(T.self, from: await http(Self.request(method, path, query, token: token())))
    }

    private func send<T: Decodable>(_ method: String, _ path: String, _ query: [String: String], body: some Encodable) async throws -> T {
        var request = Self.request(method, path, query, token: try await token())
        request.httpBody = try JSONEncoder().encode(body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try JSONDecoder().decode(T.self, from: await http(request))
    }

    private static func request(_ method: String, _ path: String, _ query: [String: String], token: String) -> URLRequest {
        let items = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: api.appending(path: path).appending(queryItems: items), timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    private struct Refreshed: Decodable { let access_token: String; let expires_in: Double }

    private func token() async throws -> String {
        if let access, access.until > .now { return access.token }
        let request = URLRequest.form(YouTubeSignIn.host + "token", ["client_id": clientID, "refresh_token": refreshToken, "grant_type": "refresh_token"])
        let reply = try JSONDecoder().decode(Refreshed.self, from: await http(request))
        access = (reply.access_token, Date.now + reply.expires_in - 60)
        return reply.access_token
    }
}
