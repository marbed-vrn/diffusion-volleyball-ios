import XCTest
@testable import DiffusionCore

final class ConnectionTests: XCTestCase {
    func testVerdict() {
        let expected: [(Double, ConnectionVerdict.Level, VideoQuality)] = [
            (54.9, .good, .hd1080), (9.3, .good, .hd1080), (9.0, .good, .hd720), (6.3, .good, .hd720),
            (6.0, .limited, .sd480), (2.5, .limited, .sd480), (2.0, .poor, .sd480), (0, .poor, .sd480),
        ]
        for (speed, level, quality) in expected {
            let verdict = ConnectionVerdict(uploadBitRate: speed * 1_000_000)
            XCTAssertEqual(verdict.level, level, "\(speed)")
            XCTAssertEqual(verdict.recommended, quality, "\(speed)")
        }
        XCTAssertEqual(VideoQuality.hd720.destinations(at: 13_000_000), 2)
    }

    /// Un lien partagé : chaque envoi attend son tour.
    private actor Link {
        let bitRate: Double
        private var free = ContinuousClock.now
        init(bitRate: Double) { self.bitRate = bitRate }

        func reserve(_ bytes: Int) -> ContinuousClock.Instant {
            free = max(free, .now) + .seconds(Double(bytes * 8) / bitRate)
            return free
        }
    }

    func testVitesseMesuree() async throws {
        for speed in [2_000_000.0, 40_000_000] {
            let link = Link(bitRate: speed)
            let measured = try await SpeedTest.run(seconds: 3) { bytes in
                try await Task.sleep(until: await link.reserve(bytes), clock: .continuous)
                try await Task.sleep(for: .milliseconds(80))
            }
            XCTAssertEqual(measured, speed, accuracy: speed * 0.25)
        }
    }

    func testReseauArrete() async throws {
        let measured = try await SpeedTest.run(seconds: 0.5) { _ in try await Task.sleep(for: .seconds(60)) }
        XCTAssertEqual(measured, 0)
    }

    func testReseauAbsent() async {
        do {
            _ = try await SpeedTest.run(seconds: 0.5) { _ in throw URLError(.notConnectedToInternet) }
            XCTFail("Une erreur était attendue")
        } catch { XCTAssertTrue(error is URLError) }
    }

    /// Simule l'envoi pendant `seconds` avec ce que le réseau accepte à chaque seconde. Rend la plus longue attente.
    private func simulate(_ controller: inout BitRateController, seconds: Int, capacity: Int, queued: inout Int) -> Double {
        var longest = 0.0
        for _ in 0..<seconds {
            queued += (controller.bitRate + VideoQuality.audioBitRate) / 8
            let sent = min(queued, capacity / 8)
            queued -= sent
            longest = max(longest, Double(queued * 8) / Double(max(1, capacity)))
            controller.update(queued: queued, sent: sent)
        }
        return longest
    }

    func testBaisseAutomatique() {
        var controller = BitRateController(maximum: 4_000_000)
        var queued = 0
        _ = simulate(&controller, seconds: 30, capacity: 10_000_000, queued: &queued)
        XCTAssertEqual(controller.bitRate, 4_000_000)
        XCTAssertEqual(controller.link, .good)

        let wait = simulate(&controller, seconds: 60, capacity: 1_500_000, queued: &queued)
        XCTAssertLessThan(controller.bitRate, 1_700_000)
        XCTAssertLessThan(wait, 8)
        XCTAssertNotEqual(controller.link, .good)

        _ = simulate(&controller, seconds: 90, capacity: 10_000_000, queued: &queued)
        XCTAssertEqual(controller.bitRate, 4_000_000)
        XCTAssertEqual(controller.link, .good)
    }

    func testCoupureComplete() {
        var controller = BitRateController(maximum: 4_000_000)
        var queued = 0
        _ = simulate(&controller, seconds: 8, capacity: 0, queued: &queued)
        XCTAssertEqual(controller.link, .weak)
        XCTAssertGreaterThanOrEqual(controller.bitRate, 400_000)
    }
}
