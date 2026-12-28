import XCTest
@testable import DiffusionCore

/// Applique les actions comme le serveur, avec un réseau qu'on peut couper.
private actor FakeServer: ScoreServer {
    var live = Live()
    var failure: (any Error)?
    /// Le serveur a compté l'action, mais sa réponse s'est perdue.
    var losesReply = false

    func set(failure: (any Error)?) { self.failure = failure }
    func loseNextReply() { losesReply = true }

    func send(_ action: Action, id: String) throws -> Live {
        if let failure { throw failure }
        live = live.applyingOnce(action, id: id, format: MatchFormat(), now: 0)
        if losesReply {
            losesReply = false
            throw URLError(.networkConnectionLost)
        }
        return live
    }

    func refresh() throws -> Live {
        if let failure { throw failure }
        return live
    }

    func scoreFromElsewhere() { live = live.applyingOnce(.point(.away), id: UUID().uuidString, format: MatchFormat(), now: 0) }
}

@MainActor
final class ScoreStoreTests: XCTestCase {
    private func wait(_ reason: String, until condition: () async -> Bool) async throws {
        for _ in 0..<200 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Délai dépassé : \(reason)")
    }

    private func start(_ server: FakeServer) -> (ScoreStore, Task<Void, Never>) {
        let store = ScoreStore(live: Live(), format: MatchFormat(), server: server, interval: .milliseconds(20))
        return (store, Task { await store.poll() })
    }

    func testCoupureReseau() async throws {
        let server = FakeServer()
        let (store, polling) = start(server)
        defer { polling.cancel() }
        await server.set(failure: URLError(.notConnectedToInternet))
        for _ in 0..<3 { store.dispatch(.point(.home)) }
        XCTAssertEqual(store.live.home, 3)
        try await wait("hors ligne") { store.isOffline }
        await server.set(failure: nil)
        try await wait("points envoyés") { await server.live.home == 3 }
        try await wait("en ligne") { !store.isOffline }
        XCTAssertEqual(store.live.home, 3)
    }

    func testReponsePerdueNeComptePasDeuxFois() async throws {
        let server = FakeServer()
        let (store, polling) = start(server)
        defer { polling.cancel() }
        await server.loseNextReply()
        store.dispatch(.point(.home))
        store.dispatch(.point(.home))
        try await wait("deux actions reçues") { await server.live.seen.count == 2 }
        try await Task.sleep(for: .milliseconds(80))
        let total = await server.live.home
        XCTAssertEqual(total, 2)
        XCTAssertEqual(store.live.home, 2)
    }

    func testPointageParUneAutrePersonne() async throws {
        let server = FakeServer()
        let (store, polling) = start(server)
        defer { polling.cancel() }
        await server.scoreFromElsewhere()
        try await wait("point reçu") { store.live.away == 1 }
    }

    func testRefusDefinitif() async throws {
        let server = FakeServer()
        let (store, polling) = start(server)
        defer { polling.cancel() }
        await server.set(failure: Base44Error(status: 401, message: ""))
        store.dispatch(.point(.home))
        try await wait("refus affiché") { store.failure != nil }
        XCTAssertEqual(store.live.home, 1)
    }

    func testSansServeur() {
        let store = ScoreStore(live: Live(), format: MatchFormat(), server: nil)
        store.dispatch(.point(.away))
        store.dispatch(.undo)
        XCTAssertEqual(store.live.away, 0)
    }
}
