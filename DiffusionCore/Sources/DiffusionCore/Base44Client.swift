import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct Base44Error: LocalizedError, Equatable, Sendable {
    /// Code HTTP.
    public let status: Int
    public let message: String

    public init(status: Int, message: String) {
        self.status = status
        self.message = message
    }

    public var errorDescription: String? {
        switch status {
        case 401: "Votre connexion a expiré. Reconnectez-vous."
        case 404: "Cet élément n'existe plus."
        default: "Le serveur a refusé la demande (\(status)). \(message)"
        }
    }

    /// Réessayer la même demande ne changera rien.
    public var isPermanent: Bool { (400..<500).contains(status) && status != 408 && status != 429 }
}

/// Accès aux données de l'application Base44 avec les droits de la personne connectée.
public struct Base44Client: Sendable {
    public static let appId = "6b31cac9b6448f12ffe17fea"
    public static let site = URL(string: "https://diffusion-volleyball-ffe17fea.base44.app")!

    let token: String
    let session: URLSession

    public init(token: String, session: URLSession = .shared) {
        self.token = token
        self.session = session
    }

    // MARK: Matchs

    public func matches() async throws -> [Match] {
        try await list("Match", sort: "-created_date", limit: 100)
    }

    public func match(_ id: String) async throws -> Match {
        try await send("GET", entity("Match", id))
    }

    public func create(_ settings: MatchSettings) async throws -> Match {
        try await send("POST", entity("Match"), body: NewMatch(settings: settings))
    }

    public func update(_ id: String, _ settings: MatchSettings) async throws -> Match {
        try await send("PUT", entity("Match", id), body: settings)
    }

    private struct LayoutChange: Encodable {
        let settings: MatchSettings

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: MatchSettings.CodingKeys.self)
            try values.encode(settings.board.position, forKey: .boardPosition)
            try values.encode(settings.board.scale, forKey: .boardScale)
            try values.encode(settings.sponsor.position, forKey: .sponsorPosition)
            try values.encode(settings.sponsor.scale, forKey: .sponsorScale)
            try values.encode(settings.showStats, forKey: .showStats)
        }
    }

    /// Enregistre seulement les réglages d'affichage : taille, emplacement et statistiques.
    public func updateLayout(_ id: String, _ settings: MatchSettings) async throws {
        let _: Match = try await send("PUT", entity("Match", id), body: LayoutChange(settings: settings))
    }

    public func deleteMatch(_ id: String) async throws { try await delete("Match", id) }

    private struct ScoreRequest: Encodable {
        let id: String
        let actionId: String
        let action: Action
    }

    private struct ScoreResponse: Decodable { let live: Live }

    public func score(matchId: String, actionId: String, action: Action) async throws -> Live {
        let body = ScoreRequest(id: matchId, actionId: actionId, action: action)
        let response: ScoreResponse = try await send("POST", Self.site.appending(path: "api/score"), body: body)
        return response.live
    }

    // MARK: Commanditaires

    public func sponsors() async throws -> [Sponsor] {
        try await list("Sponsor", sort: "created_date", limit: 100)
    }

    private struct NewSponsor: Encodable {
        let name: String
        let logo: String
        let active = true
    }

    public func createSponsor(name: String, logo: String) async throws -> Sponsor {
        try await send("POST", entity("Sponsor"), body: NewSponsor(name: name, logo: logo))
    }

    public func setSponsor(_ id: String, active: Bool) async throws -> Sponsor {
        try await send("PUT", entity("Sponsor", id), body: ["active": active])
    }

    public func deleteSponsor(_ id: String) async throws { try await delete("Sponsor", id) }

    // MARK: Destinations

    public func destinations() async throws -> [Destination] {
        try await list("Destination", sort: "created_date", limit: 50)
    }

    public func create(_ destination: NewDestination) async throws -> Destination {
        try await send("POST", entity("Destination"), body: destination)
    }

    public func deleteDestination(_ id: String) async throws { try await delete("Destination", id) }

    // MARK: Logos

    private struct Upload: Decodable {
        let fileURL: String
        private enum CodingKeys: String, CodingKey { case fileURL = "file_url" }
    }

    /// Le fichier est public : le logo paraît dans la diffusion et sur le site.
    public func uploadLogo(png: Data) async throws -> String {
        let boundary = "diffusion-\(UUID().uuidString)"
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"logo.png\"\r\nContent-Type: image/png\r\n\r\n".utf8)
        body.append(png)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let url = Self.site.appending(path: "api/apps/\(Self.appId)/integration-endpoints/Core/UploadPublicFile")
        let data = try await perform("POST", url, data: body, contentType: "multipart/form-data; boundary=\(boundary)")
        return try JSONDecoder().decode(Upload.self, from: data).fileURL
    }

    // MARK: Test de connexion

    /// Vitesse d'envoi vers le serveur, en bits par seconde. Chaque envoi a sa propre connexion.
    public func measureUpload() async throws -> Double {
        // Au hasard : des zéros pourraient être comprimés en route.
        var generator = SystemRandomNumberGenerator()
        var data = Data(capacity: 3_000_000)
        while data.count < 3_000_000 { withUnsafeBytes(of: generator.next()) { data.append(contentsOf: $0) } }
        let sessions = (0..<SpeedTest.workers).map { _ in URLSession(configuration: .ephemeral) }
        defer { for session in sessions { session.invalidateAndCancel() } }
        var request = authorized("POST", Self.site.appending(path: "api/debit"))
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        return try await SpeedTest.run { [request, data] worker, onSent in
            let (body, response) = try await sessions[worker].upload(for: request, from: data, delegate: UploadProgress(onSent: onSent))
            try Self.check(body, response)
        }
    }

    private final class UploadProgress: NSObject, URLSessionTaskDelegate, Sendable {
        let onSent: @Sendable (Int) -> Void
        init(onSent: @escaping @Sendable (Int) -> Void) { self.onSent = onSent }

        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
            onSent(Int(bytesSent))
        }
    }

    // MARK: Requêtes

    private func entity(_ name: String, _ id: String? = nil) -> URL {
        let url = Self.site.appending(path: "api/apps/\(Self.appId)/entities/\(name)")
        return id.map { url.appending(path: $0) } ?? url
    }

    private func list<T: Decodable>(_ name: String, sort: String, limit: Int) async throws -> [T] {
        let query = [URLQueryItem(name: "sort", value: sort), URLQueryItem(name: "limit", value: String(limit))]
        return try await send("GET", entity(name).appending(queryItems: query))
    }

    private func delete(_ name: String, _ id: String) async throws {
        _ = try await perform("DELETE", entity(name, id))
    }

    private func send<T: Decodable>(_ method: String, _ url: URL) async throws -> T {
        try JSONDecoder().decode(T.self, from: await perform(method, url))
    }

    private func send<T: Decodable>(_ method: String, _ url: URL, body: some Encodable) async throws -> T {
        let data = try JSONEncoder().encode(body)
        return try JSONDecoder().decode(T.self, from: await perform(method, url, data: data, contentType: "application/json"))
    }

    private struct Failure: Decodable {
        let message: String?
        let error: String?
    }

    private func authorized(_ method: String, _ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.appId, forHTTPHeaderField: "X-App-Id")
        return request
    }

    private static func check(_ body: Data, _ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard !(200..<300).contains(status) else { return }
        let failure = try? JSONDecoder().decode(Failure.self, from: body)
        throw Base44Error(status: status, message: failure?.message ?? failure?.error ?? "")
    }

    private func perform(_ method: String, _ url: URL, data: Data? = nil, contentType: String? = nil) async throws -> Data {
        var request = authorized(method, url)
        request.httpBody = data
        if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        let (body, response) = try await session.data(for: request)
        try Self.check(body, response)
        return body
    }
}
