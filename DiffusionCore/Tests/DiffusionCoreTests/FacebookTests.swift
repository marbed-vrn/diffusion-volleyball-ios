import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import DiffusionCore

private actor FakeFacebook {
    private(set) var calls: [String] = []
    var status = "LIVE"
    func set(status: String) { self.status = status }

    func reply(_ request: URLRequest) -> Data {
        let body = request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? request.url!.query ?? ""
        let call = "\(request.httpMethod ?? "GET") \(request.url!.path) \(body.split(separator: "&").sorted().joined(separator: "&"))"
        calls.append(call)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer jeton")
        if call.contains("fields=status") { return Data(#"{"status":"\#(status)","id":"9"}"#.utf8) }
        return Data(#"{"id":"9","secure_stream_url":"rtmps://live-api-s.facebook.com:443/rtmp/FB-9-0-Ab?s_bl=1&a=x/y","permalink_url":"/club/videos/9/"}"#.utf8)
    }
}

final class FacebookTests: XCTestCase {
    func testDirect() async throws {
        let facebook = FakeFacebook()
        let client = FacebookClient(channel: ConnectedChannel(id: "page1", title: "Club", platform: .facebook, secret: "jeton")) { await facebook.reply($0) }
        let live = try await client.create(title: "Titans & Phénix", privacy: .public)
        XCTAssertEqual(live.page?.absoluteString, "https://www.facebook.com/club/videos/9/")
        let first = await facebook.calls[0]
        XCTAssertTrue(first.hasPrefix("POST /v27.0/page1/live_videos") && first.contains("status=LIVE_NOW") && first.contains("title=Titans%20%26%20Ph%C3%A9nix"), first)
        try await client.finish(live)
        var last = await facebook.calls.last
        XCTAssertEqual(last, "POST /v27.0/9 end_live_video=true")
        await facebook.set(status: "VOD")
        let isOpen = try await client.isOpen(live)
        XCTAssertFalse(isOpen)
        try await client.finish(live)
        last = await facebook.calls.last
        XCTAssertEqual(last, "GET /v27.0/9 fields=status")
    }

    func testAdresseEtCle() {
        let parts = FacebookClient.split("rtmps://live-api-s.facebook.com:443/rtmp/FB-9-0-Ab?s_bl=1&a=x/y")
        XCTAssertEqual(parts.url, "rtmps://live-api-s.facebook.com:443/rtmp")
        XCTAssertEqual(parts.key, "FB-9-0-Ab?s_bl=1&a=x/y")
    }

    func testRefusDeFacebook() {
        let body = #"{"error":{"message":"(#200)","code":200,"error_subcode":1363144,"error_user_msg":"x"}}"#
        XCTAssertEqual(PlatformError(status: 400, body: Data(body.utf8)).reason, "1363144")
        XCTAssertEqual(PlatformError(status: 401, body: Data(#"{"error":{"message":"x","code":190}}"#.utf8)).reason, "190")
    }
}
