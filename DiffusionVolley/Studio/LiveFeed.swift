import AVFoundation
import HaishinKit
import os
import RTMPHaishinKit

/// Relie la caméra à une diffusion et fait partir l'image et le son au même instant.
/// HaishinKit 2.3.2 annonce au serveur seulement les pistes déjà reçues avant la publication, puis compte
/// le temps de chaque piste depuis son propre début : un départ décalé décalerait le son pendant tout le match.
final class LiveFeed: MediaMixerOutput {
    private enum Phase {
        /// HaishinKit apprend le format des pistes, sans rien envoyer.
        case announcing(video: Bool, audio: Bool)
        case held
        case open(since: TimeInterval?)
    }

    var videoTrackId: UInt8? { UInt8.max }
    var audioTrackId: UInt8? { UInt8.max }

    private let stream: RTMPStream
    private let phase = OSAllocatedUnfairLock(initialState: Phase.announcing(video: false, audio: false))

    init(stream: RTMPStream) { self.stream = stream }

    func selectTrack(_ id: UInt8?, mediaType: CMFormatDescription.MediaType) async {}

    /// Attend l'image et le son, au plus 2 secondes.
    func waitForTracks() async {
        for _ in 0..<40 {
            if case .announcing(video: true, audio: true) = phase.withLock({ $0 }) { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    func hold() { phase.withLock { $0 = .held } }
    func open() { phase.withLock { $0 = .open(since: nil) } }

    func mixer(_ mixer: MediaMixer, didOutput sampleBuffer: CMSampleBuffer) {
        let time = sampleBuffer.presentationTimeStamp.seconds
        let isPassing = phase.withLock { phase in
            switch phase {
            case .announcing(_, let audio): phase = .announcing(video: true, audio: audio)
            case .held: return false
            case .open(let start): phase = .open(since: start ?? time)
            }
            return true
        }
        if isPassing { stream.mixer(mixer, didOutput: sampleBuffer) }
    }

    func mixer(_ mixer: MediaMixer, didOutput buffer: AVAudioPCMBuffer, when: AVAudioTime) {
        let time = AVAudioTime.seconds(forHostTime: when.hostTime)
        let isPassing = phase.withLock { phase in
            switch phase {
            case .announcing(let video, _): phase = .announcing(video: video, audio: true)
            case .held: return false
            // Le son commence avec la première image.
            case .open(let start): return start.map { time >= $0 } ?? false
            }
            return true
        }
        if isPassing { stream.mixer(mixer, didOutput: buffer, when: when) }
    }
}
