import AVFoundation
import HaishinKit
import os

/// Retient le son le plus fort capté depuis la dernière remise à zéro.
final class MicrophoneMeter: MediaMixerOutput {
    var videoTrackId: UInt8? { nil }
    var audioTrackId: UInt8? { UInt8.max }
    private let peak = OSAllocatedUnfairLock(initialState: Float(0))

    func reset() { peak.withLock { $0 = 0 } }

    /// Même une salle calme dépasse ce seuil, environ -70 dB.
    var hasSound: Bool { peak.withLock { $0 > 0.0003 } }

    func mixer(_ mixer: MediaMixer, didOutput sampleBuffer: CMSampleBuffer) {}

    func mixer(_ mixer: MediaMixer, didOutput buffer: AVAudioPCMBuffer, when: AVAudioTime) {
        let count = Int(buffer.frameLength)
        var loudest: Float = 0
        if let samples = buffer.floatChannelData?[0] {
            for i in 0..<count { loudest = max(loudest, abs(samples[i])) }
        } else if let samples = buffer.int16ChannelData?[0] {
            for i in 0..<count { loudest = max(loudest, abs(Float(samples[i])) / 32768) }
        }
        let found = loudest
        peak.withLock { $0 = max($0, found) }
    }

    func selectTrack(_ id: UInt8?, mediaType: CMFormatDescription.MediaType) async {}
}
