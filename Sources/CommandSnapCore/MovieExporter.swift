import AVFoundation

public enum RecordingFormat: String, Codable, Sendable, CaseIterable {
    case mp4, gif

    public func fileName(for fileName: String) -> String {
        "\((fileName as NSString).deletingPathExtension).\(rawValue)"
    }
}

/// Turns what was recorded into the file the user gets, with the start and the end cut if they want to.
public enum MovieExporter {
    static let gifFrameRate = 15.0
    static let gifWidth = 960.0

    /// - Parameter range: in seconds; `nil` keeps everything.
    @concurrent
    public static func export(
        _ source: URL, to file: URL, as format: RecordingFormat, range: ClosedRange<Double>? = nil
    ) async throws {
        do {
            switch format {
            case .mp4: try await exportMovie(source, to: file, range: range)
            case .gif: try await exportGIF(source, to: file, range: range)
            }
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    // MARK: - MP4

    private static func exportMovie(_ source: URL, to file: URL, range: ClosedRange<Double>?) async throws {
        let asset = AVURLAsset(url: source)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw RecordingError.empty }
        let (size, formats, rate) = try await video.load(.naturalSize, .formatDescriptions, .nominalFrameRate)
        let times = try await timeRange(range, of: asset)
        let reader = try AVAssetReader(asset: asset), writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        reader.timeRange = times
        writer.shouldOptimizeForNetworkUse = true

        // Copied as is, unless something was cut: then what was left out must not stay hidden in the file.
        let videoOutput = AVAssetReaderTrackOutput(track: video, outputSettings: range == nil ? nil : [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        let videoInput = range == nil
            ? AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: formats.first)
            : AVAssetWriterInput(mediaType: .video, outputSettings: MovieSettings.video(
                size: size, framesPerSecond: rate > 31 ? 60 : 30
            ))
        videoOutput.alwaysCopiesSampleData = false
        reader.add(videoOutput)
        writer.add(videoInput)
        var pumps = [Pump(output: videoOutput, input: videoInput)]

        // The microphone and the sound of the Mac become one track: many players only play the first one.
        var audio: [AVAssetTrack] = []
        for track in try await asset.loadTracks(withMediaType: .audio)
        where try await track.load(.timeRange).duration > .zero { audio.append(track) }
        if !audio.isEmpty {
            let output = AVAssetReaderAudioMixOutput(audioTracks: audio, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
            ])
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: MovieSettings.audio)
            reader.add(output)
            writer.add(input)
            pumps.append(Pump(output: output, input: input))
        }

        guard reader.startReading() else { throw reader.error ?? RecordingError.failed }
        guard writer.startWriting() else { throw writer.error ?? RecordingError.failed }
        writer.startSession(atSourceTime: times.start)
        await withTaskGroup(of: Void.self) { group in for pump in pumps { group.addTask { await pump.run() } } }
        guard reader.status == .completed, writer.status == .writing else {
            reader.cancelReading()
            writer.cancelWriting()
            throw reader.error ?? writer.error ?? RecordingError.failed
        }
        writer.endSession(atSourceTime: times.end)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? RecordingError.failed }
    }

    private static func timeRange(_ range: ClosedRange<Double>?, of asset: AVAsset) async throws -> CMTimeRange {
        let whole = CMTimeRange(start: .zero, duration: try await asset.load(.duration))
        guard let range else { return whole }
        let start = CMTime(seconds: range.lowerBound, preferredTimescale: 600)
        let end = CMTime(seconds: range.upperBound, preferredTimescale: 600)
        let result = CMTimeRange(start: start, end: end).intersection(whole)
        guard result.duration > .zero else { throw RecordingError.empty }
        return result
    }

    /// Moves one track from the reader to the writer, which asks for more on a queue of its own.
    private final class Pump: @unchecked Sendable {
        private let output: AVAssetReaderOutput
        private let input: AVAssetWriterInput
        private let queue = DispatchQueue(label: "app.commandsnap.export")
        private var continuation: CheckedContinuation<Void, Never>?

        init(output: AVAssetReaderOutput, input: AVAssetWriterInput) {
            self.output = output
            self.input = input
        }

        func run() async {
            await withCheckedContinuation { continuation in
                queue.async {
                    self.continuation = continuation
                    self.input.requestMediaDataWhenReady(on: self.queue) { self.move() }
                }
            }
        }

        private func move() {
            guard continuation != nil else { return }
            while input.isReadyForMoreMediaData {
                if let sample = output.copyNextSampleBuffer(), input.append(sample) { continue }
                input.markAsFinished()
                continuation?.resume()
                continuation = nil
                return
            }
        }
    }

    // MARK: - GIF

    private static func exportGIF(_ source: URL, to file: URL, range: ClosedRange<Double>?) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw RecordingError.empty }
        let size = try await track.load(.naturalSize), times = try await timeRange(range, of: asset)
        let scale = min(gifWidth / max(size.width, size.height), 1)
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = times
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: max(Int((size.width * scale).rounded()), 1),
            kCVPixelBufferHeightKey as String: max(Int((size.height * scale).rounded()), 1),
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? RecordingError.failed }

        let writer = try GIFWriter(file: file)
        /// GIF counts time in hundredths of a second. Rounding positions, not lengths, keeps it from drifting.
        func hundredths(_ seconds: Double) -> Int { Int((seconds * 100).rounded()) }
        var pending: (image: CGImage, start: Double)?
        func flush(until end: Double) throws {
            guard let pending else { return }
            try writer.add(pending.image, delay: max(hundredths(end) - hundredths(pending.start), 2))
        }
        while let sample = output.copyNextSampleBuffer() {
            try autoreleasepool {
                guard let buffer = sample.imageBuffer else { return }
                let time = max((sample.presentationTimeStamp - times.start).seconds, 0)
                let slot = slot(at: time)
                guard let image = image(from: buffer) else { throw RecordingError.failed }
                // The last image of each slot wins, so the final state of a movement is never lost.
                if let current = pending, slot <= current.start {
                    pending = (image, current.start)
                } else {
                    try flush(until: slot)
                    pending = (image, pending == nil ? 0 : slot)
                }
            }
        }
        guard reader.status == .completed else { throw reader.error ?? RecordingError.failed }
        guard pending != nil else { throw RecordingError.empty }
        try flush(until: times.duration.seconds)
        try writer.finish()
    }

    /// Start of the slot a time falls in. Each slot becomes one image at most.
    private static func slot(at time: Double) -> Double { (time * gifFrameRate).rounded(.down) / gifFrameRate }

    private static func image(from buffer: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        // `makeImage` copies, so the buffer can be reused.
        return CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: CVPixelBufferGetWidth(buffer),
            height: CVPixelBufferGetHeight(buffer), bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )?.makeImage()
    }
}
