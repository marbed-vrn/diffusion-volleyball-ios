import AVFoundation
import CoreImage
import DiffusionCore
import HaishinKit
import Observation
import Photos
import UIKit

/// La caméra, le tableau posé sur l'image, l'enregistrement et les diffusions en cours.
@MainActor
@Observable
final class Camera {
    enum Failure: LocalizedError {
        case refused, unavailable, photosRefused
        var errorDescription: String? {
            switch self {
            case .refused: "Autorisez la caméra et le micro dans Réglages, Apps, Diffusion Volley."
            case .unavailable: "La caméra de cet appareil n'est pas disponible."
            case .photosRefused: "Autorisez l'ajout de photos dans Réglages, Apps, Diffusion Volley. La vidéo reste dans l'application Fichiers."
            }
        }
    }

    private(set) var isReady = false
    private(set) var isMuted = false
    private(set) var isRecording = false
    private(set) var zoom: CGFloat = 1
    /// Zoom minimal affiché : 0,5 avec un ultra grand-angle, sinon 1.
    private(set) var minZoom: CGFloat = 1
    private(set) var outputs: [LiveOutput] = []
    private(set) var quality = VideoQuality.hd720
    let microphone = MicrophoneMeter()
    let clips = ClipBuffer()

    static let maxZoom: CGFloat = 6

    let mixer = MediaMixer(captureSessionMode: .single)
    private let layer = OverlayLayer()
    private var shown: Overlay?
    private var keepsClips = false
    private var recorder: StreamRecorder?
    /// Facteur de l'appareil qui correspond à « 1x » pour la personne.
    private var baseZoom: CGFloat = 1

    var isLive: Bool { outputs.contains { $0.isActive } }

    /// La connexion la plus faible parmi les diffusions en cours.
    var link: BitRateController.Link {
        let links = outputs.filter(\.isActive).map { $0.state == .reconnecting ? .weak : $0.link }
        return links.contains(.weak) ? .weak : links.contains(.reduced) ? .reduced : .good
    }

    // MARK: Démarrage et arrêt

    func start() async throws {
        guard await AVCaptureDevice.requestAccess(for: .video), await AVCaptureDevice.requestAccess(for: .audio) else { throw Failure.refused }
        guard let device = Self.backCamera else { throw Failure.unavailable }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker])
        try session.setActive(true)

        if [.builtInTripleCamera, .builtInDualWideCamera].contains(device.deviceType),
           let wide = device.virtualDeviceSwitchOverVideoZoomFactors.first {
            baseZoom = CGFloat(truncating: wide)
            minZoom = 1 / baseZoom
        }

        await mixer.setSessionPreset(.hd1280x720)
        var video = await mixer.videoMixerSettings
        video.mode = .offscreen
        await mixer.setVideoMixerSettings(video)
        try await mixer.setFrameRate(30)
        await updateOrientation()
        try await mixer.attachVideo(device, track: 0) { $0.preferredVideoStabilizationMode = .standard }
        try await mixer.attachAudio(AVCaptureDevice.default(for: .audio))
        try await layer.attach(to: mixer)
        await mixer.addOutput(microphone)
        await setClips(keepsClips)
        await mixer.startRunning()
        await setZoom(1)
        isReady = true
    }

    func stop() async {
        for output in outputs { output.stop() }
        try? await stopRecording()
        await mixer.stopRunning()
        await mixer.removeOutput(clips)
        clips.reset()
        try? await mixer.attachVideo(nil, track: 0)
        try? await mixer.attachAudio(nil)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        isReady = false
    }

    /// Un appareil virtuel passe de l'ultra grand-angle au téléobjectif sans coupure.
    private static var backCamera: AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera, .builtInWideAngleCamera],
            mediaType: .video,
            position: .back
        ).devices.first
    }

    // MARK: Réglages

    func updateOrientation() async {
        let isLeft = AppDelegate.windowScene?.interfaceOrientation == .landscapeLeft
        await mixer.setVideoOrientation(isLeft ? .landscapeLeft : .landscapeRight)
    }

    func setZoom(_ value: CGFloat) async {
        zoom = min(Self.maxZoom, max(minZoom, value))
        let factor = zoom * baseZoom
        try? await mixer.configuration(video: 0) { unit in
            guard let device = unit.device else { return }
            try device.lockForConfiguration()
            device.videoZoomFactor = min(device.maxAvailableVideoZoomFactor, max(device.minAvailableVideoZoomFactor, factor))
            device.unlockForConfiguration()
        }
    }

    func toggleMute() async {
        isMuted.toggle()
        var settings = await mixer.audioMixerSettings
        var track = settings.tracks[0] ?? .init()
        track.isMuted = isMuted
        settings.tracks[0] = track
        await mixer.setAudioMixerSettings(settings)
    }

    func show(_ overlay: Overlay) {
        guard overlay != shown else { return }
        shown = overlay
        guard let image = overlay.image(scale: imageScale) else { return }
        Task { await layer.show(image) }
    }

    /// En 480p, l'image est composée en 720p puis réduite à l'envoi.
    private var imageScale: CGFloat { quality == .hd1080 ? 1.5 : 1 }

    /// Change la taille de l'image. Sans effet pendant un direct ou un enregistrement.
    func setQuality(_ value: VideoQuality) async {
        guard value != quality, !isLive, !isRecording else { return }
        quality = value
        await mixer.setSessionPreset(value == .hd1080 ? .hd1920x1080 : .hd1280x720)
        let size = CGSize(width: Overlay.size.width * imageScale, height: Overlay.size.height * imageScale)
        await layer.resize(size, in: mixer)
        // Le zoom revient à sa valeur de départ avec le format de la caméra.
        await setZoom(zoom)
        if let overlay = shown {
            shown = nil
            show(overlay)
        }
    }

    /// Garde ou non les dernières secondes en mémoire pour les temps forts.
    func setClips(_ isOn: Bool) async {
        keepsClips = isOn
        if isOn {
            await mixer.addOutput(clips)
        } else {
            await mixer.removeOutput(clips)
            clips.reset()
        }
    }

    // MARK: Enregistrement

    func startRecording() async throws {
        let recorder = StreamRecorder()
        // Le fichier est écrit au fur et à mesure : un arrêt brusque ne perd que les dernières secondes.
        await recorder.setMovieFragmentInterval(10)
        await mixer.addOutput(recorder)
        do {
            try await recorder.startRecording()
        } catch {
            await mixer.removeOutput(recorder)
            throw error
        }
        self.recorder = recorder
        isRecording = true
    }

    /// Termine le fichier et l'ajoute à Photos.
    func stopRecording() async throws {
        guard let recorder else { return }
        self.recorder = nil
        isRecording = false
        await mixer.removeOutput(recorder)
        let file = try await recorder.stopRecording()
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { throw Failure.photosRefused }
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = true
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: file, options: options)
        }
    }

    // MARK: Diffusion

    func setDestinations(_ destinations: [Destination], channels: Channels) {
        outputs = channels.all.map {
            LiveOutput(id: $0.id, name: $0.title, platform: $0.platform, source: ChannelSource(channels: channels, id: $0.id), mixer: mixer)
        } + destinations.map { LiveOutput(destination: $0, mixer: mixer) }
    }
}

/// L'image transparente posée sur la vidéo par HaishinKit.
@ScreenActor
final class OverlayLayer {
    private lazy var object: ImageScreenObject = {
        let object = ImageScreenObject()
        object.size = Overlay.size
        return object
    }()

    nonisolated init() {}

    func attach(to mixer: MediaMixer) async throws {
        try mixer.screen.addChild(object)
    }

    func resize(_ size: CGSize, in mixer: MediaMixer) {
        mixer.screen.size = size
        object.size = size
    }

    func show(_ image: CGImage) {
        object.ciImage = CIImage(cgImage: image)
    }
}
