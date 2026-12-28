import XCTest
@testable import DiffusionCore

final class ClipTests: XCTestCase {
    private func clip(_ match: String, _ live: Live = Live(), at seconds: Double = 0) -> Clip {
        var settings = MatchSettings()
        settings.home.name = "Titans"
        settings.away.name = "Phénix"
        return Clip(match: match, settings: settings, live: live, date: Date(timeIntervalSince1970: seconds))
    }

    func testPointageDeLExtrait() {
        let format = MatchFormat(bestOf: 3, points: 2, tiebreak: 2)
        var live = Live()
        for _ in 0..<2 { live = live.applying(.point(.home), format: format, now: 0) }
        XCTAssertEqual(clip("a", live).score, "manche 1, 2-0")
        live = live.applying(.endSet, format: format, now: 0)
        XCTAssertEqual(clip("a", live).score, "manche 1, 2-0")
        live = live.applying(.point(.away), format: format, now: 0)
        XCTAssertEqual(clip("a", live).score, "manche 2, 0-1")
        live = live.applying(.point(.home), format: format, now: 0)
        for _ in 0..<2 { live = live.applying(.point(.home), format: format, now: 0) }
        live = live.applying(.endSet, format: format, now: 0)
        XCTAssertTrue(live.finished)
        XCTAssertEqual(clip("a", live).score, "manche 2, 3-1")
    }

    func testClassementParMatch() throws {
        let library = ClipLibrary(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        XCTAssertEqual(library.matches(), [])
        try library.prepare()
        let clips = [clip("a", at: 1), clip("b", at: 2), clip("a", at: 3)]
        for clip in clips {
            try Data("vidéo".utf8).write(to: library.video(clip))
            try library.add(clip)
        }
        XCTAssertEqual(library.matches().map(\.id), ["a", "b"])
        XCTAssertEqual(library.matches()[0].clips, [clips[2], clips[0]])
        XCTAssertEqual(library.matches().map(\.bytes), [12, 6])
        XCTAssertEqual(library.matches()[0].name, "Titans contre Phénix")
        try library.remove(clips[1])
        XCTAssertEqual(library.matches().map(\.id), ["a"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.video(clips[1]).path))
    }
}
