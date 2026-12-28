import AVFoundation
import CoreGraphics

public enum RecordingError: Error {
    /// Nothing was recorded, such as when it stops before the first image.
    case empty
    case failed
}

/// Writes a recording to disk as it happens, so its length isn't limited by memory.
///
/// Not thread safe: use it from a single queue. Every time is on the host clock.
public final class MovieRecorder {
    public enum AudioSource: Sendable, CaseIterable { case system, microphone }

    public private(set) var timeline = RecordingTimeline()
    /// Set when the movie can't be written any more, such as when the disk is full.
    public var error: Error? { writer.status == .failed ? writer.error ?? RecordingError.failed : nil }
    /// With its radius in pixels of the movie.
    public var clickStyle = ClickStyle()

    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var audio: [AudioSource: AVAssetWriterInput] = [:]
    /// The screen only sends images when something changes, so the last one is used again when needed.
    private var lastImage: CVPixelBuffer?
    private var lastPosition = CMTime.negativeInfinity
    private var clicks: [ClickHighlight] = []
    private var isFinished = false

    /// - Parameter file: a `.mov`, which can still be opened if the app quits halfway through.
    public init(file: URL, size: CGSize, framesPerSecond: Int, audio sources: Set<AudioSource>) throws {
        writer = try AVAssetWriter(outputURL: file, fileType: .mov)
        writer.movieFragmentInterval = CMTime(value: 5, timescale: 1)
        video = AVAssetWriterInput(
            mediaType: .video, outputSettings: MovieSettings.video(size: size, framesPerSecond: framesPerSecond)
        )
        video.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        writer.add(video)
        for source in AudioSource.allCases where sources.contains(source) {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: MovieSettings.audio)
            input.expectsMediaDataInRealTime = true
            writer.add(input)
            audio[source] = input
        }
        guard writer.startWriting() else { throw writer.error ?? RecordingError.failed }
        writer.startSession(atSourceTime: .zero)
    }

    // MARK: - Adding

    /// The movie starts with the first image.
    public func append(_ image: CVPixelBuffer, at time: CMTime) {
        timeline.begin(at: time)
        lastImage = image
        write(at: time)
    }

    public func append(_ sample: CMSampleBuffer, from source: AudioSource) {
        guard !isFinished, let input = audio[source], input.isReadyForMoreMediaData, writer.status == .writing,
              let position = timeline.position(of: sample.presentationTimeStamp),
              let copy = try? CMSampleBuffer(copying: sample, withNewTiming: [CMSampleTimingInfo(
                  duration: CMTime(value: 1, timescale: sample.formatDescription?.audioStreamBasicDescription.map { CMTimeScale($0.mSampleRate) } ?? 48_000),
                  presentationTimeStamp: position, decodeTimeStamp: .invalid
              )])
        else { return }
        input.append(copy)
    }

    private func write(at time: CMTime) {
        guard let lastImage, let position = timeline.position(of: time) else { return }
        write(marked(lastImage, at: time) ?? lastImage, at: position)
    }

    private func write(_ image: CVPixelBuffer, at position: CMTime) {
        guard !isFinished, position > lastPosition, video.isReadyForMoreMediaData, writer.status == .writing else { return }
        if adaptor.append(image, withPresentationTime: position) { lastPosition = position }
    }

    // MARK: - Clicks

    /// Whether `refresh` is needed to keep a highlight moving while the screen is still.
    public var isAnimating: Bool { !clicks.isEmpty }

    /// - Parameter position: in pixels of the movie, with a top-left origin.
    public func press(at position: CGPoint, time: CMTime) {
        release(at: time)
        clicks.append(ClickHighlight(position: position))
        write(at: time)
    }

    public func drag(to position: CGPoint) {
        guard let index = clicks.lastIndex(where: { $0.releasedAt == nil }) else { return }
        clicks[index].position = position
    }

    public func release(at time: CMTime) {
        for index in clicks.indices where clicks[index].releasedAt == nil { clicks[index].releasedAt = time }
    }

    public func refresh(at time: CMTime) {
        guard isAnimating else { return }
        write(at: time)
        // After drawing: the last time around removes what was left of it.
        clicks.removeAll { $0.strength(at: time, style: clickStyle) == 0 }
    }

    private func marked(_ image: CVPixelBuffer, at time: CMTime) -> CVPixelBuffer? {
        guard isAnimating, let pool = adaptor.pixelBufferPool else { return nil }
        var copy: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &copy)
        guard let copy, copy.fill(with: image, drawing: { context in
            for click in clicks {
                let strength = click.strength(at: time, style: clickStyle)
                if strength > 0 { clickStyle.draw(at: click.position, strength: strength, in: context) }
            }
        }) else { return nil }
        return copy
    }

    // MARK: - Pausing and finishing

    public func pause(at time: CMTime) { timeline.pause(at: time) }

    public func resume(at time: CMTime) {
        timeline.resume(at: time)
        // What changed on screen during the pause.
        write(at: time)
    }

    /// Nothing can be added after this. Then call `save()`, on any queue.
    public func finish(at time: CMTime) {
        guard !isFinished, writer.status == .writing else { return }
        let end = timeline.duration(until: time)
        // The last image stays until the end, even if it arrived long before.
        if let lastImage, end > lastPosition { write(lastImage, at: end) }
        isFinished = true
        video.markAsFinished()
        audio.values.forEach { $0.markAsFinished() }
        if end > .zero { writer.endSession(atSourceTime: end) }
    }

    /// Completes the file.
    public func save() async throws {
        guard timeline.hasStarted else {
            writer.cancelWriting()
            throw RecordingError.empty
        }
        guard writer.status == .writing else { throw error ?? RecordingError.failed }
        await writer.finishWriting()
        if let error { throw error }
    }

    public func cancel() { writer.cancelWriting() }
}

enum MovieSettings {
    static func video(size: CGSize, framesPerSecond: Int) -> [String: Any] {
        // An upper limit for busy scenes: a screen that barely moves uses much less.
        let bitRate = min(max(size.width * size.height * Double(framesPerSecond) * 0.1, 4_000_000), 60_000_000)
        return [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Int(bitRate),
                AVVideoExpectedSourceFrameRateKey: framesPerSecond,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ] as [String: Any],
        ]
    }

    static var audio: [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000,
        ]
    }
}
