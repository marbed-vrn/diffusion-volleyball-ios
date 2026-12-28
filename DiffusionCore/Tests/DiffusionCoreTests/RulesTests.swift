import XCTest
@testable import DiffusionCore

final class RulesTests: XCTestCase {
    /// Une partie jouée par la version JavaScript : [id, action, heure, état attendu].
    private struct Game: Decodable {
        let match: MatchSettings
        let start: Live
        let steps: [Step]
    }

    private struct Step: Decodable {
        let id: String
        let action: Action
        let now: Double
        let expected: Expected

        init(from decoder: Decoder) throws {
            var values = try decoder.unkeyedContainer()
            id = try values.decode(String.self)
            action = try values.decode(Action.self)
            now = try values.decode(Double.self)
            expected = try values.decode(Expected.self)
        }
    }

    private struct Expected: Decodable {
        let play: Play
        let timeout: Timeout?
        let moment: Moment?
        let clip: Double?
        let stats: [Stat?]
        let summary: String
        let scene: Display
        let h: Int
        let s: Int
        let over: Bool
        let won: Tally

        private enum CodingKeys: String, CodingKey { case timeout, moment, clip, stats, summary, scene, h, s, over, won }

        init(from decoder: Decoder) throws {
            play = try Play(from: decoder)
            let values = try decoder.container(keyedBy: CodingKeys.self)
            timeout = try values.decodeIfPresent(Timeout.self, forKey: .timeout)
            moment = try values.decodeIfPresent(Moment.self, forKey: .moment)
            clip = try values.decodeIfPresent(Double.self, forKey: .clip)
            stats = try values.decode([Stat?].self, forKey: .stats)
            summary = try values.decode(String.self, forKey: .summary)
            scene = try values.decode(Display.self, forKey: .scene)
            h = try values.decode(Int.self, forKey: .h)
            s = try values.decode(Int.self, forKey: .s)
            over = try values.decode(Bool.self, forKey: .over)
            won = try values.decode(Tally.self, forKey: .won)
        }
    }

    func testMemesResultatsQueLaVersionWeb() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "parties", withExtension: "json", subdirectory: "Ressources"))
        let games = try JSONDecoder().decode([Game].self, from: Data(contentsOf: url))
        XCTAssertFalse(games.isEmpty)
        for (g, game) in games.enumerated() {
            var live = game.start
            let format = game.match.format
            for (i, step) in game.steps.enumerated() {
                live = live.applyingOnce(step.action, id: step.id, format: format, now: step.now)
                let place = "partie \(g), étape \(i)"
                XCTAssertEqual(live.play, step.expected.play, place)
                XCTAssertEqual(live.timeout, step.expected.timeout, place)
                XCTAssertEqual(live.moment, step.expected.moment, place)
                XCTAssertEqual(live.clip, step.expected.clip, place)
                XCTAssertEqual([0, 2000, 5000, 9999, 12000].map { live.stat(game.match, now: step.now + $0) }, step.expected.stats, place)
                XCTAssertEqual(live.breakSummary(game.match), step.expected.summary, place)
                XCTAssertEqual(live.scene, step.expected.scene, place)
                XCTAssertEqual(live.history.count, step.expected.h, place)
                XCTAssertEqual(live.seen.count, step.expected.s, place)
                XCTAssertEqual(live.isSetOver(format), step.expected.over, place)
                XCTAssertEqual(live.setsWon, step.expected.won, place)
            }
        }
    }

    func testLiveGardeLeFormatDeBase44() throws {
        var live = Live().applying(.point(.home), format: MatchFormat(), now: 0)
        live = live.applying(.timeout(.away), format: MatchFormat(), now: 5)
        let data = try JSONEncoder().encode(live)
        XCTAssertEqual(try JSONDecoder().decode(Live.self, from: data), live)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let expected: Set = ["set", "home", "away", "serving", "sets", "swapped", "finished", "timeouts", "timeout", "log", "started", "moment", "clip", "scene", "history", "seen"]
        XCTAssertEqual(Set(json.keys), expected)
    }

    func testMatchIncompletPrendLesValeursParDefaut() throws {
        let json = #"{"id":"a","home_name":"Titans","away_name":"Phénix","home_logo":null,"best_of":3}"#
        let match = try JSONDecoder().decode(Match.self, from: Data(json.utf8))
        XCTAssertEqual(match.settings.home, Side(name: "Titans", color: "#1d4ed8"))
        XCTAssertEqual(match.settings.format, MatchFormat(bestOf: 3))
        XCTAssertEqual(match.live, Live())
    }

    func testNouveauMatch() throws {
        var settings = MatchSettings()
        settings.home.name = "Titans"
        let data = try JSONEncoder().encode(NewMatch(settings: settings))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["home_name"] as? String, "Titans")
        XCTAssertEqual((json["score_key"] as? String)?.count, 36)
        XCTAssertNotNil(json["live"] as? [String: Any])
    }

    func testAdresseDuServeur() {
        var destination = NewDestination(platform: .facebook)
        XCTAssertTrue(destination.isServerValid)
        destination.url = "https://exemple.com"
        XCTAssertFalse(destination.isServerValid)
        destination.url = "rtmp://"
        XCTAssertFalse(destination.isServerValid)
    }
}
