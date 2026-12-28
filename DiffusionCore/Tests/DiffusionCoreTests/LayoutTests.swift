import XCTest
@testable import DiffusionCore

final class LayoutTests: XCTestCase {
    /// Une disposition calculée par la version JavaScript. Les cadres sont [x, y, largeur, hauteur].
    private struct Example: Decodable {
        let settings: MatchSettings
        let width: Double
        let board: [Double]
        let sponsor: [Double]
        let banners: [[Double]]
    }

    func testMemeDispositionQueLaVersionWeb() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "dispositions", withExtension: "json", subdirectory: "Ressources"))
        let examples = try JSONDecoder().decode([Example].self, from: Data(contentsOf: url))
        XCTAssertFalse(examples.isEmpty)
        for example in examples {
            let layout = ScreenLayout(example.settings, boardWidth: example.width)
            let actual = [layout.board, layout.sponsor].flatMap { [$0.x, $0.y, $0.width, $0.height] } + layout.bannerY.flatMap { [layout.bannerX, $0] }
            for (value, expected) in zip(actual, example.board + example.sponsor + example.banners.flatMap { $0 }) {
                XCTAssertEqual(value, expected, accuracy: 0.001, "\(example)")
            }
        }
    }

    func testLesReglagesSontGardes() throws {
        var settings = MatchSettings()
        settings.board = Placement(.bottomCenter, scale: 130)
        settings.sponsor = Placement(.topRight, scale: 80)
        XCTAssertEqual(try JSONDecoder().decode(MatchSettings.self, from: JSONEncoder().encode(settings)), settings)
    }
}
