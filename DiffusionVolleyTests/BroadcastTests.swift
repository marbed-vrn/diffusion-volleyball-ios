import AVFoundation
import DiffusionCore
import HaishinKit
import SwiftUI
import XCTest
@testable import DiffusionVolley

/// Diffuse une image et un son fabriqués vers un vrai serveur RTMP, comme le fait la caméra.
/// Le serveur est lancé par outils/tester.sh.
@MainActor
final class BroadcastTests: XCTestCase {
    private static let environment = ProcessInfo.processInfo.environment

    private var live: Live {
        var live = Live()
        for (points, team) in [(25, Team.home), (20, .away)] { for _ in 0..<points { live.play.points[team] += 1 } }
        live = live.applying(.endSet, format: MatchFormat(), now: 0)
        for _ in 0..<7 { live = live.applying(.point(.home), format: MatchFormat(), now: 0) }
        for _ in 0..<9 { live = live.applying(.point(.away), format: MatchFormat(), now: 0) }
        return live
    }

    private var settings: MatchSettings {
        var settings = MatchSettings()
        settings.title = "Demi-finale régionale"
        settings.home.name = "Titans de l'Abitibi-Témiscamingue"
        settings.away = Side(name: "Phénix", color: "#f59e0b")
        return settings
    }

    private static func channels() throws -> [ConnectedChannel] {
        let json = #"[{"id":"UC1","title":"Volleyball Titans","platform":"youtube","secret":"x"},{"id":"UC2","title":"Chaîne personnelle","platform":"youtube","secret":"x"},{"id":"P1","title":"Club de volleyball","platform":"facebook","secret":"x"}]"#
        return try JSONDecoder().decode([ConnectedChannel].self, from: Data(json.utf8))
    }

    /// Enregistre l'image pour la regarder après les tests.
    private func save(_ image: UIImage, _ name: String) throws {
        guard let folder = Self.environment["OUTPUT_DIR"] else { return }
        try XCTUnwrap(image.pngData()).write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }

    func testDessinDuTableau() throws {
        let logos = LogoStore()
        for (name, display, action) in [("tableau", Display.match, DiffusionCore.Action.timeout(.away)), ("pause", .pause, .serve(.home))] {
            let live = live.applying(action, format: MatchFormat(), now: 0).applying(.scene(display), format: MatchFormat(), now: 0)
            let image = try XCTUnwrap(Overlay(settings: settings, live: live, logos: logos, now: 4000).image())
            XCTAssertEqual(CGSize(width: image.width, height: image.height), Overlay.size)
            try save(UIImage(cgImage: image), name)
        }
        XCTAssertNotNil(UIFont(name: OverlayFont.bold.rawValue, size: 20), "La police n'est pas chargée")
    }

    func testDisposition() async throws {
        let logos = LogoStore()
        var settings = settings
        settings.board = Placement(.bottomRight, scale: 140)
        settings.sponsor = Placement(.bottomRight, scale: 150)
        let live = live.applying(.timeout(.away), format: MatchFormat(), now: 0)
        try save(UIImage(cgImage: XCTUnwrap(Overlay(settings: settings, live: live, logos: logos, now: 4000).image())), "disposition")
    }

    func testEcrans() async throws {
        let scene = try XCTUnwrap(AppDelegate.windowScene)
        let account = Account()
        let channels = Channels(googleClientID: "1-a.apps.googleusercontent.com", hasFacebook: true, store: nil, channels: try Self.channels())
        channels.title = LiveTitle.standard(settings)
        let camera = Camera()
        camera.setDestinations([Destination(id: "3", name: "Site du club", platform: .rtmp, url: "rtmps://club", streamKey: "abcd")], channels: channels)
        let screens: [(String, CGSize, AnyView)] = [
            ("connexion", CGSize(width: 393, height: 852), AnyView(SignInView())),
            ("destinations", CGSize(width: 393, height: 852), AnyView(DestinationsView(client: Base44Client(token: "essai", session: .init(configuration: .ephemeral))))),
            ("diffuser", CGSize(width: 393, height: 852), AnyView(LiveSheet(camera: camera, client: nil))),
            ("reglage-disposition", CGSize(width: 852, height: 393), AnyView(LayoutSheet(settings: .constant(settings)))),
            ("camera", CGSize(width: 852, height: 393), AnyView(StudioView(match: Match(id: "essai", settings: settings, live: live), client: nil))),
        ]
        for (name, size, view) in screens {
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
            window.rootViewController = UIHostingController(rootView: view.environment(account).environment(channels).tint(.yellow).preferredColorScheme(.dark))
            window.isHidden = false
            try await Task.sleep(for: .seconds(1))
            if name == "camera" {
                // La caméra tourne l'écran : la fenêtre d'essai doit suivre.
                try await Task.sleep(for: .seconds(3))
                window.frame = scene.coordinateSpace.bounds
                try await Task.sleep(for: .seconds(1))
            }
            try save(UIGraphicsImageRenderer(size: window.bounds.size).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }, name)
            window.isHidden = true
        }
    }

    func testDiffusionRTMP() async throws {
        let server = try XCTUnwrap(Self.environment["RTMP_SERVER"], "Lancez les tests avec outils/tester.sh")
        let mixer = MediaMixer(captureSessionMode: .manual)
        var video = await mixer.videoMixerSettings
        video.mode = .offscreen
        await mixer.setVideoMixerSettings(video)
        try await mixer.setFrameRate(30)
        let layer = OverlayLayer()
        try await layer.attach(to: mixer)
        let overlay = try XCTUnwrap(Overlay(settings: settings, live: live, logos: LogoStore(), now: 0).image())
        await layer.show(overlay)
        // Comme dans l'application : les temps forts compressent déjà l'image avant le direct.
        let clips = ClipBuffer()
        await mixer.addOutput(clips)
        await mixer.startRunning()
        let feed = Task.detached { try await Self.feed(mixer) }
        defer { feed.cancel() }
        try await Task.sleep(for: .seconds(8))

        let output = LiveOutput(destination: Destination(id: "1", name: "Test", platform: .rtmp, url: server, streamKey: "essai"), mixer: mixer)
        output.start()
        try await wait(40, "en direct") { output.state == .live }
        // Le script de test coupe la connexion après une vingtaine de secondes.
        try await wait(90, "coupure repérée") { output.state == .reconnecting }
        try await wait(60, "reprise") { output.state == .live }
        try await Task.sleep(for: .seconds(3))
        XCTAssertEqual(output.state, .live)
        output.stop()
        XCTAssertEqual(output.state, .idle)
        try await Task.sleep(for: .seconds(2))
        await mixer.stopRunning()
    }

    func testApercuDuTestDeConnexion() async throws {
        let test = ConnectionTest()
        let camera = Camera()
        await test.run(microphone: camera.microphone, isMuted: false) { 8_000_000 }
        XCTAssertEqual(test.verdict?.recommended, .hd720)
        XCTAssertEqual(test.checks.count, 3)
        let scene = try XCTUnwrap(AppDelegate.windowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = UIHostingController(rootView: List { ConnectionSection(test: test, camera: camera) {} }.tint(.yellow).preferredColorScheme(.dark))
        window.isHidden = false
        try await Task.sleep(for: .seconds(1))
        try save(UIGraphicsImageRenderer(size: window.bounds.size).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }, "test-connexion")
        window.isHidden = true
    }

    func testTableauEn1080p() throws {
        let image = try XCTUnwrap(Overlay(settings: settings, live: live, logos: LogoStore(), now: 0).image(scale: 1.5))
        XCTAssertEqual(image.width, 1920)
        XCTAssertEqual(image.height, 1080)
    }

    func testTempsFort() async throws {
        let mixer = MediaMixer(captureSessionMode: .manual)
        var video = await mixer.videoMixerSettings
        video.mode = .offscreen
        await mixer.setVideoMixerSettings(video)
        try await mixer.setFrameRate(30)
        let layer = OverlayLayer()
        try await layer.attach(to: mixer)
        await layer.show(try XCTUnwrap(Overlay(settings: settings, live: live, logos: LogoStore(), now: 0).image()))
        let clips = ClipBuffer()
        await mixer.addOutput(clips)
        await mixer.startRunning()
        let feed = Task.detached { try await Self.feed(mixer) }
        try await Task.sleep(for: .seconds(12))

        let library = ClipLibrary(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        try library.prepare()
        for delay in [0.0, 3] {
            let clip = Clip(match: "essai", settings: settings, live: live)
            try await clips.write(seconds: 5, delay: delay, to: library.video(clip))
            try library.add(clip)
            let asset = AVURLAsset(url: library.video(clip))
            let duration = try await asset.load(.duration).seconds
            XCTAssertEqual(duration, 5.5, accuracy: 0.8)
            let image = try await asset.loadTracks(withMediaType: .video)
            let sound = try await asset.loadTracks(withMediaType: .audio)
            let size = try await image.first?.load(.naturalSize)
            XCTAssertEqual(size, Overlay.size)
            let soundDuration = try await sound.first?.load(.timeRange).duration.seconds
            XCTAssertEqual(try XCTUnwrap(soundDuration), duration, accuracy: 0.3)
            if let folder = Self.environment["OUTPUT_DIR"] {
                try FileManager.default.copyItem(at: library.video(clip), to: URL(filePath: folder).appending(path: "temps-fort-\(Int(delay)).mp4"))
            }
        }
        feed.cancel()
        await mixer.stopRunning()

        let window = UIWindow(windowScene: try XCTUnwrap(AppDelegate.windowScene))
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = UIHostingController(rootView: ClipsView(library: library).tint(.yellow).preferredColorScheme(.dark))
        window.isHidden = false
        try await Task.sleep(for: .seconds(2))
        try save(UIGraphicsImageRenderer(size: window.bounds.size).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }, "temps-forts")
        window.isHidden = true
    }

    func testAucuneImageEnMemoire() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "vide.mp4")
        do {
            try await ClipBuffer().write(seconds: 5, to: url)
            XCTFail("Une erreur était attendue")
        } catch ClipBuffer.Failure.empty {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testServeurAbsent() async throws {
        let mixer = MediaMixer(captureSessionMode: .manual)
        let output = LiveOutput(destination: Destination(id: "2", name: "Test", platform: .rtmp, url: "rtmp://127.0.0.1:9/live", streamKey: "x"), mixer: mixer)
        output.start()
        try await wait(30, "échec annoncé") { if case .failed = output.state { true } else { false } }
    }

    private func wait(_ seconds: Int, _ reason: String, until condition: () -> Bool) async throws {
        for _ in 0..<(seconds * 10) {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Délai dépassé : \(reason)")
    }

    // MARK: Image et son fabriqués

    private nonisolated static func feed(_ mixer: MediaMixer) async throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        var frame = 0
        let start = CMClockGetTime(CMClockGetHostTimeClock())
        while !Task.isCancelled {
            let time = CMTimeAdd(start, CMTime(value: CMTimeValue(frame), timescale: 30))
            if let sample = makeVideo(frame, time) { await mixer.append(sample) }
            let sound = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600)!
            sound.frameLength = 1600
            for i in 0..<1600 { sound.floatChannelData![0][i] = 0.2 * sinf(Float(frame * 1600 + i) * 2 * .pi * 440 / 48_000) }
            await mixer.append(sound, when: AVAudioTime(hostTime: CMClockConvertHostTimeToSystemUnits(time), sampleTime: AVAudioFramePosition(frame * 1600), atRate: 48_000))
            frame += 1
            let next = CMTimeAdd(start, CMTime(value: CMTimeValue(frame), timescale: 30))
            let delay = CMTimeGetSeconds(CMTimeSubtract(next, CMClockGetTime(CMClockGetHostTimeClock())))
            if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
        }
    }

    /// Un fond vert traversé par une bande claire.
    private nonisolated static func makeVideo(_ frame: Int, _ time: CMTime) -> CMSampleBuffer? {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_32BGRA, attributes, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: 1280, height: 720, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
        context?.setFillColor(red: 0.1, green: 0.45, blue: 0.3, alpha: 1)
        context?.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
        context?.setFillColor(red: 0.9, green: 0.9, blue: 0.8, alpha: 1)
        context?.fill(CGRect(x: frame * 8 % 1280, y: 0, width: 60, height: 720))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample)
        return sample
    }
}
