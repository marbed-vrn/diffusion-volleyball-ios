@preconcurrency import AVFoundation
import HaishinKit
import VideoToolbox

/// Garde les dernières secondes de l'image diffusée, déjà compressées, et en tire un fichier vidéo sur demande.
final class ClipBuffer: MediaMixerOutput, @unchecked Sendable {
    enum Failure: LocalizedError {
        case empty, writing((any Error)?)

        var errorDescription: String? {
            switch self {
            case .empty: "Le temps fort n'a pas pu être gardé : la caméra vient de démarrer. Réessayez dans quelques secondes."
            case .writing(let error): "Le temps fort n'a pas pu être enregistré. \(error?.localizedDescription ?? "")"
            }
        }
    }

    /// Retard accepté d'une demande venue du pointage à distance, en secondes.
    static let maxDelay = 12.0
    private static let capacity = CMTime(seconds: Double(ClipLength.long.rawValue) + maxDelay + 3, preferredTimescale: 600)

    var videoTrackId: UInt8? { UInt8.max }
    var audioTrackId: UInt8? { UInt8.max }

    /// Tout ce qui suit n'est lu et modifié que dans cette file.
    private let queue = DispatchQueue(label: "app.diffusionvolley.tempsforts", qos: .userInitiated)
    private var encoder: VTCompressionSession?
    private var dimensions = CMVideoDimensions(width: 0, height: 0)
    private var frames: [CMSampleBuffer] = []
    private var sounds: [CMSampleBuffer] = []

    func selectTrack(_ id: UInt8?, mediaType: CMFormatDescription.MediaType) async {}

    func mixer(_ mixer: MediaMixer, didOutput sampleBuffer: CMSampleBuffer) {
        queue.async { self.encode(sampleBuffer) }
    }

    func mixer(_ mixer: MediaMixer, didOutput buffer: AVAudioPCMBuffer, when: AVAudioTime) {
        // Copié tout de suite : HaishinKit réutilise ce tampon.
        guard let sound = Self.sample(buffer, CMClockMakeHostTimeFromSystemUnits(when.hostTime)) else { return }
        queue.async {
            self.sounds.append(sound)
            Self.trim(&self.sounds)
        }
    }

    func reset() {
        queue.async {
            self.closeEncoder()
            self.frames = []
            self.sounds = []
        }
    }

    // MARK: Compression

    private func encode(_ sample: CMSampleBuffer) {
        guard let image = sample.imageBuffer, let format = sample.formatDescription else { return }
        let size = format.dimensions
        if encoder == nil || size.width != dimensions.width || size.height != dimensions.height { openEncoder(size) }
        guard let encoder else { return }
        let status = VTCompressionSessionEncodeFrame(
            encoder, imageBuffer: image, presentationTimeStamp: sample.presentationTimeStamp,
            duration: .invalid, frameProperties: nil, infoFlagsOut: nil
        ) { [weak self] status, _, compressed in
            guard let self, status == noErr, let compressed else { return }
            queue.async {
                // Une image d'un encodeur déjà fermé ne va pas avec les suivantes.
                guard self.encoder === encoder else { return }
                self.frames.append(compressed)
                Self.trim(&self.frames)
            }
        }
        // iOS ferme l'encodeur quand l'application passe à l'arrière-plan : la prochaine image en ouvre un autre.
        if status != noErr { closeEncoder() }
    }

    private func openEncoder(_ size: CMVideoDimensions) {
        closeEncoder()
        frames = []
        dimensions = size
        var session: VTCompressionSession?
        VTCompressionSessionCreate(
            allocator: nil, width: size.width, height: size.height, codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil, compressionSessionOut: &session
        )
        guard let session else { return }
        VTSessionSetProperties(session, propertyDictionary: [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_High_AutoLevel,
            kVTCompressionPropertyKey_AverageBitRate: size.height > 720 ? 8_000_000 : 5_000_000,
            kVTCompressionPropertyKey_ExpectedFrameRate: 30,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            // Un extrait commence sur une image complète : une par seconde.
            kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: 1,
        ] as CFDictionary)
        encoder = session
    }

    private func closeEncoder() {
        if let encoder { VTCompressionSessionInvalidate(encoder) }
        encoder = nil
    }

    private static func trim(_ samples: inout [CMSampleBuffer]) {
        guard let last = samples.last else { return }
        let limit = last.presentationTimeStamp - capacity
        samples.removeFirst(samples.firstIndex { $0.presentationTimeStamp >= limit } ?? 0)
    }

    // MARK: Extrait

    /// Écrit les `seconds` secondes qui finissent il y a `delay` secondes.
    func write(seconds: Double, delay: Double = 0, to url: URL) async throws {
        let end = CMClockGetTime(CMClockGetHostTimeClock()) - CMTime(seconds: delay, preferredTimescale: 600)
        // Les dernières images sont encore dans l'encodeur.
        for _ in 0..<20 where queue.sync(execute: { frames.last.map { $0.presentationTimeStamp < end } ?? true }) {
            try await Task.sleep(for: .milliseconds(50))
        }
        let (video, audio) = queue.sync { excerpt(from: end - CMTime(seconds: seconds, preferredTimescale: 600), to: end) }
        guard let first = video.first, let last = video.last else { throw Failure.empty }

        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            writer.shouldOptimizeForNetworkUse = true
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: first.formatDescription)
            writer.add(videoInput)
            var audioInput: AVAssetWriterInput?
            if let sound = audio.first?.formatDescription?.audioStreamBasicDescription {
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                    AVSampleRateKey: sound.mSampleRate,
                    AVNumberOfChannelsKey: Int(sound.mChannelsPerFrame),
                ])
                writer.add(input)
                audioInput = input
            }
            guard writer.startWriting() else { throw Failure.writing(writer.error) }
            writer.startSession(atSourceTime: first.presentationTimeStamp)
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await Self.feed(video, to: videoInput, of: writer) }
                if let audioInput { group.addTask { await Self.feed(audio, to: audioInput, of: writer) } }
            }
            if writer.status == .writing {
                writer.endSession(atSourceTime: last.presentationTimeStamp + CMTime(value: 1, timescale: 30))
                await writer.finishWriting()
            }
            guard writer.status == .completed else { throw Failure.writing(writer.error) }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    private func excerpt(from start: CMTime, to end: CMTime) -> (video: [CMSampleBuffer], audio: [CMSampleBuffer]) {
        let first = frames.lastIndex { $0.isKeyFrame && $0.presentationTimeStamp <= start } ?? frames.firstIndex(where: \.isKeyFrame)
        guard let first else { return ([], []) }
        let video = frames[first...].filter { $0.presentationTimeStamp <= end }
        guard let begin = video.first?.presentationTimeStamp else { return ([], []) }
        return (video, sounds.filter { $0.presentationTimeStamp >= begin && $0.presentationTimeStamp <= end })
    }

    private static func feed(_ samples: [CMSampleBuffer], to input: AVAssetWriterInput, of writer: AVAssetWriter) async {
        for sample in samples {
            while !input.isReadyForMoreMediaData, writer.status == .writing { try? await Task.sleep(for: .milliseconds(5)) }
            guard writer.status == .writing, input.append(sample) else { break }
        }
        input.markAsFinished()
    }

    private static func sample(_ buffer: AVAudioPCMBuffer, _ time: CMTime) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(buffer.format.sampleRate)),
            presentationTimeStamp: time,
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        CMSampleBufferCreate(
            allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
            formatDescription: buffer.format.formatDescription, sampleCount: CMItemCount(buffer.frameLength),
            sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil,
            sampleBufferOut: &sample
        )
        guard let sample, CMSampleBufferSetDataBufferFromAudioBufferList(
            sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: buffer.audioBufferList
        ) == noErr else { return nil }
        return sample
    }
}

private extension CMSampleBuffer {
    var isKeyFrame: Bool {
        let attachments = CMSampleBufferGetSampleAttachmentsArray(self, createIfNecessary: false) as? [[CFString: Any]]
        return attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true
    }
}
