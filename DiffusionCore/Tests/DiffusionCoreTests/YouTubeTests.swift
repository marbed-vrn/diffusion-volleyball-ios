import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import DiffusionCore

/// Répond comme Google et note les demandes reçues.
private actor FakeGoogle {
    private(set) var calls: [String] = []
    private(set) var bodies: [String: String] = [:]
    var status = "ready"
    var failure: (call: String, reason: String)?
    var channels = #"[{"id":"UC1","snippet":{"title":"Club de volleyball"}}]"#
    var scope = YouTubeSignIn.scope

    func set(status: String) { self.status = status }
    func set(channels: String) { self.channels = channels }
    func set(scope: String) { self.scope = scope }
    func fail(_ call: String, _ reason: String) { failure = (call, reason) }

    func reply(_ request: URLRequest) throws -> Data {
        let call = "\(request.httpMethod!) \(request.url!.path.replacingOccurrences(of: "/youtube/v3/", with: ""))"
        calls.append(call)
        bodies[call] = request.httpBody.map { String(decoding: $0, as: UTF8.self) }
        if let failure, failure.call == call {
            throw PlatformError(status: 403, body: Data(#"{"error":{"code":403,"message":"Non","errors":[{"reason":"\#(failure.reason)"}]}}"#.utf8))
        }
        return Data(try json(call).utf8)
    }

    private func json(_ call: String) throws -> String {
        switch call {
        case "POST /token": #"{"access_token":"court","refresh_token":"long","expires_in":3600,"scope":"\#(scope)"}"#
        case "GET channels": #"{"items":\#(channels)}"#
        case "POST liveBroadcasts", "POST liveBroadcasts/bind", "POST liveBroadcasts/transition": #"{"id":"direct1"}"#
        case "POST liveStreams":
            #"{"id":"flux1","cdn":{"ingestionInfo":{"streamName":"cle","ingestionAddress":"rtmp://a/live2","rtmpsIngestionAddress":"rtmps://a/live2"}}}"#
        case "GET liveBroadcasts": #"{"items":[{"status":{"lifeCycleStatus":"\#(status)"}}]}"#
        default: ""
        }
    }
}

final class YouTubeTests: XCTestCase {
    private let google = FakeGoogle()
    private let id = "123-abc.apps.googleusercontent.com"
    private var http: PlatformHTTP { { [google] in try await google.reply($0) } }
    private var client: YouTubeClient { YouTubeClient(clientID: id, channel: ConnectedChannel(id: "UC1", title: "Club", platform: .youtube, secret: "long"), http: http) }
    private let live = PlatformLive(id: "direct1", url: "", streamKey: "", title: "", privacy: .public, page: nil)

    func testConnexion() async throws {
        let signIn = YouTubeSignIn(clientID: id, http: http)
        XCTAssertEqual(signIn.scheme, "com.googleusercontent.apps.123-abc")
        let page = signIn.page(state: "s", challenge: "c").absoluteString
        XCTAssertTrue(page.contains("code_challenge=c") && page.contains("code_challenge_method=S256") && page.contains("state=s"), page)
        let reply = URL(string: "\(signIn.scheme):/oauth2redirect?state=s&code=4/ab+c")!
        let channel = try await signIn.channel(from: reply, state: "s", verifier: "v")
        XCTAssertEqual(channel, ConnectedChannel(id: "UC1", title: "Club de volleyball", platform: .youtube, secret: "long"))
        let body = await google.bodies["POST /token"] ?? ""
        XCTAssertTrue(body.contains("code=4%2Fab%2Bc") && body.contains("code_verifier=v"), body)
    }

    private func reason(_ work: () async throws -> some Any) async -> String? {
        do {
            _ = try await work()
            return nil
        } catch { return (error as? PlatformError)?.reason }
    }

    func testConnexionRefusee() async {
        let signIn = YouTubeSignIn(clientID: id, http: http)
        let good = URL(string: "x:/r?state=s&code=c")!
        var found = await reason { try await signIn.channel(from: good, state: "autre", verifier: "v") }
        XCTAssertEqual(found, "state")
        found = await reason { try await signIn.channel(from: URL(string: "x:/r?state=s&error=access_denied")!, state: "s", verifier: "v") }
        XCTAssertEqual(found, "missingScope")
        await google.set(channels: "[]")
        found = await reason { try await signIn.channel(from: good, state: "s", verifier: "v") }
        XCTAssertEqual(found, "noChannel")
        await google.set(scope: "openid")
        found = await reason { try await signIn.channel(from: good, state: "s", verifier: "v") }
        XCTAssertEqual(found, "missingScope")
    }

    func testCreerUnDirect() async throws {
        let made = try await client.create(title: "Titans <contre> Phénix", privacy: .unlisted, now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(made, PlatformLive(id: "direct1", url: "rtmps://a/live2", streamKey: "cle", title: "Titans contre Phénix", privacy: .unlisted, page: URL(string: "https://youtu.be/direct1")))
        let calls = await google.calls
        XCTAssertEqual(calls, ["POST /token", "POST liveBroadcasts", "POST liveStreams", "POST liveBroadcasts/bind"])
        let body = await google.bodies["POST liveBroadcasts"] ?? ""
        for part in [#""privacyStatus":"unlisted""#, #""enableAutoStart":true"#, #""enableAutoStop":false"#, #""enableMonitorStream":false"#, "1970-01-01T00:01:00Z"] {
            XCTAssertTrue(body.contains(part), "\(part) manque dans \(body)")
        }
    }

    func testDirectPasActive() async {
        await google.fail("POST liveBroadcasts", "liveStreamingNotEnabled")
        let found = await reason { try await client.create(title: "", privacy: .public) }
        XCTAssertEqual(found, "liveStreamingNotEnabled")
    }

    func testDirectIncompletEstSupprime() async {
        await google.fail("POST liveStreams", "quotaExceeded")
        let found = await reason { try await client.create(title: "", privacy: .public) }
        XCTAssertEqual(found, "quotaExceeded")
        let last = await google.calls.last
        XCTAssertEqual(last, "DELETE liveBroadcasts")
    }

    func testTerminer() async throws {
        for (status, expected, open) in [("live", "POST liveBroadcasts/transition", true), ("ready", "DELETE liveBroadcasts", true), ("complete", "GET liveBroadcasts", false)] {
            await google.set(status: status)
            let isOpen = try await client.isOpen(live)
            XCTAssertEqual(isOpen, open, status)
            try await client.finish(live)
            let last = await google.calls.last
            XCTAssertEqual(last, expected, status)
        }
    }

    func testAccesRetire() {
        XCTAssertEqual(PlatformError(status: 400, body: Data(#"{"error":"invalid_grant","error_description":"x"}"#.utf8)).reason, "invalid_grant")
        XCTAssertEqual(LiveTitle.clean(String(repeating: "a", count: 200)).count, 100)
        XCTAssertEqual(LiveTitle.clean(" "), "Match de volleyball")
    }
}
