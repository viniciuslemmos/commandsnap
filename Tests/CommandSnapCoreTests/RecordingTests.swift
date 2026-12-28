import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import CommandSnapCore

private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 48_000) }
private let size = CGSize(width: 640, height: 360)

/// Red changes with `level`, so each image can be told apart.
private func picture(_ level: Double) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, [
        kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
    ] as CFDictionary, &buffer)
    CVPixelBufferLockBaseAddress(buffer!, [])
    let context = CGContext(
        data: CVPixelBufferGetBaseAddress(buffer!), width: 640, height: 360, bitsPerComponent: 8,
        bytesPerRow: CVPixelBufferGetBytesPerRow(buffer!), space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    )!
    context.setFillColor(CGColor(srgbRed: level, green: 0.2, blue: 0.2, alpha: 1))
    context.fill(CGRect(origin: .zero, size: size))
    CVPixelBufferUnlockBaseAddress(buffer!, [])
    return buffer!
}

/// 20 ms of a tone.
private func tone(at time: Double, frequency: Double) throws -> CMSampleBuffer {
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960)!
    buffer.frameLength = 960
    for frame in 0..<960 {
        let value = Float(sin((time + Double(frame) / 48_000) * frequency * 2 * .pi) * 0.3)
        buffer.floatChannelData![0][frame * 2] = value
        buffer.floatChannelData![0][frame * 2 + 1] = value
    }
    var sample: CMSampleBuffer?
    var timing = CMSampleTimingInfo(
        duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: seconds(time), decodeTimeStamp: .invalid
    )
    CMSampleBufferCreate(
        allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
        formatDescription: format.formatDescription, sampleCount: 960, sampleTimingEntryCount: 1,
        sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample
    )
    CMSampleBufferSetDataBufferFromAudioBufferList(
        sample!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: buffer.audioBufferList
    )
    return try #require(sample)
}

private func temporaryFile(_ ext: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("commandsnap-\(UUID()).\(ext)")
}

/// Red level of the movie at a time, from 0 to 1.
private func level(of file: URL, at time: Double, x: Int = 0, y: Int = 0) async throws -> Double {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let image = try await generator.image(at: seconds(time)).image
    return red(of: image, x: x, y: y)
}

private func red(of image: CGImage, x: Int, y: Int) -> Double {
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(
        data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
    return Double(pixel[0]) / 255
}

/// Waits for the writer, as in a real recording, where images arrive over time.
private func pace() async { try? await Task.sleep(for: .milliseconds(2)) }

/// Four seconds from t = 100: dark for one, then light. Paused from 102 to 105.
private func record(audio: Set<MovieRecorder.AudioSource>) async throws -> URL {
    let file = temporaryFile("mov")
    let recorder = try MovieRecorder(file: file, size: size, framesPerSecond: 30, audio: audio)
    let dark = picture(0.2), light = picture(0.9), other = picture(0.5)
    for step in 0..<350 {
        let time = 99.9 + Double(step) * 0.02
        if step == 5 { recorder.append(dark, at: seconds(100)) }
        if step == 55 { recorder.append(light, at: seconds(101)) }
        if step == 105 { recorder.pause(at: seconds(102)) }
        if step == 200 { recorder.append(other, at: seconds(103.9)) }
        if step == 255 { recorder.resume(at: seconds(105)) }
        for source in audio { recorder.append(try tone(at: time, frequency: source == .system ? 440 : 660), from: source) }
        await pace()
    }
    recorder.finish(at: seconds(107))
    try await recorder.save()
    return file
}

private func duration(of file: URL) async throws -> Double { try await AVURLAsset(url: file).load(.duration).seconds }

@Test func timelineSkipsPauses() {
    var timeline = RecordingTimeline()
    #expect(timeline.position(of: seconds(1)) == nil)
    timeline.begin(at: seconds(10))
    timeline.pause(at: seconds(12))
    #expect(timeline.isPaused)
    #expect(timeline.duration(until: seconds(20)) == seconds(2))
    timeline.resume(at: seconds(15))
    #expect(timeline.position(of: seconds(9)) == nil)
    #expect(timeline.position(of: seconds(13)) == nil)
    #expect(timeline.position(of: seconds(16)) == seconds(3))
    // Audio from before the pause, delivered after it.
    #expect(timeline.position(of: seconds(11)) == seconds(1))
}

@Test func movieSizeIsEvenAndFitsTheEncoder() {
    #expect(Geometry.movieSize(CGSize(width: 801, height: 601)) == CGSize(width: 800, height: 600))
    #expect(Geometry.movieSize(CGSize(width: 5120, height: 2880)) == CGSize(width: 4096, height: 2304))
    #expect(Geometry.movieSize(CGSize(width: 2880, height: 5120)) == CGSize(width: 2304, height: 4096))
    let fullHD = Geometry.movieSize(CGSize(width: 2560, height: 1440), limit: CGSize(width: 1920, height: 1080))
    #expect(fullHD == CGSize(width: 1920, height: 1080))
}

@Test func recordsWithPauseAndBothSounds() async throws {
    let source = try await record(audio: [.system, .microphone]), file = temporaryFile("mp4")
    defer { [source, file].forEach { try? FileManager.default.removeItem(at: $0) } }
    try await MovieExporter.export(source, to: file, as: .mp4)
    let length = try await duration(of: file)
    #expect(abs(length - 4) < 0.06)
    let asset = AVURLAsset(url: file)
    let audio = try await asset.loadTracks(withMediaType: .audio)
    #expect(audio.count == 1)
    let sound = try await audio[0].load(.timeRange)
    #expect(abs(sound.duration.seconds - 4) < 0.15)
    // Dark, light, and what the screen showed after the pause.
    let levels = [try await level(of: file, at: 0.5), try await level(of: file, at: 1.5), try await level(of: file, at: 3)]
    #expect(levels[0] < 0.35)
    #expect(levels[1] > 0.8)
    #expect(abs(levels[2] - 0.5) < 0.12)
}

@Test func trimKeepsTheImageOfAStillScreen() async throws {
    let source = try await record(audio: [.system]), file = temporaryFile("mp4")
    defer { [source, file].forEach { try? FileManager.default.removeItem(at: $0) } }
    // Nothing changes on screen between 0.4 and 0.9.
    try await MovieExporter.export(source, to: file, as: .mp4, range: 0.4...1.6)
    let length = try await duration(of: file)
    #expect(abs(length - 1.2) < 0.06)
    let start = try await level(of: file, at: 0), end = try await level(of: file, at: 1)
    #expect(start < 0.35)
    #expect(end > 0.8)
}

@Test func exportsGIF() async throws {
    let source = try await record(audio: []), file = temporaryFile("gif")
    defer { [source, file].forEach { try? FileManager.default.removeItem(at: $0) } }
    try await MovieExporter.export(source, to: file, as: .gif)
    let image = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
    let count = CGImageSourceGetCount(image)
    #expect(count >= 3)
    var total = 0.0
    for index in 0..<count {
        let properties = CGImageSourceCopyPropertiesAtIndex(image, index, nil) as? [CFString: Any]
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        total += gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0
    }
    #expect(abs(total - 4) < 0.1)
    let first = try #require(CGImageSourceCreateImageAtIndex(image, 0, nil))
    #expect(red(of: first, x: 5, y: 5) < 0.35)
}

@Test func gifKeepsWhatDidNotChange() throws {
    let file = temporaryFile("gif")
    defer { try? FileManager.default.removeItem(at: file) }
    func image(squareAt x: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 0.1, green: 0.4, blue: 0.4, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        context.setFillColor(CGColor(srgbRed: 1, green: 0.4, blue: 0.4, alpha: 1))
        context.fill(CGRect(x: x, y: 40, width: 20, height: 20))
        return context.makeImage()!
    }
    let writer = try GIFWriter(file: file)
    for x in [10, 100, 100, 170] { try writer.add(image(squareAt: x), delay: 7) }
    try writer.finish()
    let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
    #expect(CGImageSourceGetCount(source) == 4)
    for (index, x) in [10, 100, 100, 170].enumerated() {
        let shown = try #require(CGImageSourceCreateImageAtIndex(source, index, nil))
        #expect(shown.width == 200 && shown.height == 100)
        for place in [10, 100, 170] {
            let level = red(of: shown, x: place + 10, y: 50)
            #expect(place == x ? level > 0.8 : level < 0.3)
        }
    }
}

@Test func highlightsClicksOnAStillScreen() async throws {
    let source = temporaryFile("mov")
    defer { try? FileManager.default.removeItem(at: source) }
    let recorder = try MovieRecorder(file: source, size: size, framesPerSecond: 30, audio: [])
    recorder.clickStyle.color = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    recorder.append(picture(0.1), at: seconds(10))
    recorder.press(at: CGPoint(x: 100, y: 60), time: seconds(11))
    for step in 1...60 {
        let time = seconds(11 + Double(step) / 30)
        if step == 15 { recorder.release(at: time) }
        recorder.refresh(at: time)
        await pace()
    }
    #expect(!recorder.isAnimating)
    recorder.finish(at: seconds(14))
    try await recorder.save()
    let before = try await level(of: source, at: 0.5, x: 100, y: 60)
    let during = try await level(of: source, at: 1.3, x: 100, y: 60)
    let elsewhere = try await level(of: source, at: 1.3, x: 100, y: 300)
    let after = try await level(of: source, at: 2.8, x: 100, y: 60)
    #expect(during > before + 0.15)
    #expect(abs(elsewhere - before) < 0.05)
    #expect(abs(after - before) < 0.05)
}

/// A microphone that never sends anything must not stop the images.
@Test func survivesASilentMicrophone() async throws {
    let source = temporaryFile("mov"), file = temporaryFile("mp4")
    defer { [source, file].forEach { try? FileManager.default.removeItem(at: $0) } }
    let recorder = try MovieRecorder(file: source, size: size, framesPerSecond: 30, audio: [.microphone])
    let images = [picture(0.2), picture(0.9)]
    for step in 0..<600 {
        recorder.append(images[step / 30 % 2], at: seconds(5 + Double(step) / 30))
        await pace()
    }
    recorder.finish(at: seconds(25))
    try await recorder.save()
    try await MovieExporter.export(source, to: file, as: .mp4)
    let asset = AVURLAsset(url: file)
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let rate = try await track.load(.nominalFrameRate)
    #expect(rate > 25)
    let late = try await level(of: file, at: 19.5)
    #expect(late > 0.8)
}

@Test func emptyRecordingFails() async throws {
    let source = temporaryFile("mov")
    let recorder = try MovieRecorder(file: source, size: size, framesPerSecond: 30, audio: [])
    recorder.finish(at: seconds(1))
    await #expect(throws: RecordingError.self) { try await recorder.save() }
}

// MARK: - Clicks

@Test func clickWithoutAnimationStaysBriefly() {
    var click = ClickHighlight(position: .zero)
    var style = ClickStyle()
    #expect(click.strength(at: seconds(1), style: style) == 1)
    click.releasedAt = seconds(1)
    #expect(abs(click.strength(at: seconds(1.175), style: style) - 0.5) < 0.01)
    #expect(click.strength(at: seconds(1.4), style: style) == 0)
    style.isAnimated = false
    #expect(click.strength(at: seconds(1.1), style: style) == 1)
    #expect(click.strength(at: seconds(1.2), style: style) == 0)
}

@Test func outlinedClickLeavesTheInsideClear() throws {
    for isFilled in [true, false] {
        let context = try #require(CGContext(
            data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ClickStyle(color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), radius: 40, isFilled: isFilled)
            .draw(at: CGPoint(x: 50, y: 50), in: context)
        let image = try #require(context.makeImage())
        #expect((red(of: image, x: 50, y: 50) > 0.2) == isFilled)
        #expect(red(of: image, x: 90, y: 50) > 0.9)
    }
}

// MARK: - Sound

@Test func measuresHowLoudASoundIs() throws {
    let peak = AudioLevel.peak(of: try tone(at: 0, frequency: 440))
    #expect(abs(peak - 0.3) < 0.01)
    #expect(peak > AudioLevel.silence)
    // Below what a person can hear.
    #expect(AudioLevel.peak(of: try tone(at: 0, frequency: 0)) == 0)
    #expect(AudioLevel.meter(0) == 0)
    #expect(AudioLevel.meter(1) == 1)
    #expect(AudioLevel.meter(0.1) > 0.5 && AudioLevel.meter(0.1) < 0.8)
    #expect(AudioLevel.meter(AudioLevel.silence) == 0)
}

// MARK: - History

@Test func recordingsGoToTheHistory() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("commandsnap-\(UUID())")
    let movie = temporaryFile("mov"), file = temporaryFile("mp4")
    defer { [folder, movie, file].forEach { try? FileManager.default.removeItem(at: $0) } }
    try Data([1, 2, 3]).write(to: movie)
    try Data([4]).write(to: file)
    var document = CaptureDocument(imageFileName: "a.png", metadata: CaptureMetadata(
        kind: .recording, capturedAt: Date(timeIntervalSince1970: 0), region: Rect(.zero), scale: 1, source: nil
    ))
    document.recording = RecordingInfo(format: .gif, duration: 12, file: file)
    let store = CaptureStore(directory: folder)
    let stored = try await store.save(document, poster: Data([9]), movie: movie)
    #expect(try Data(contentsOf: stored.movieURL) == Data([1, 2, 3]))
    #expect(!FileManager.default.fileExists(atPath: movie.path))
    #expect(await store.size() > 0)

    document.recording?.range = 2...5
    try store.update(StoredCapture(document: document, folder: stored.folder), poster: Data([8]))
    let saved = try #require(try await store.all().first)
    #expect(saved.document.recording?.range == 2...5)
    #expect(try Data(contentsOf: saved.imageURL) == Data([8]))

    // Found even after the user renames it.
    let renamed = temporaryFile("mp4")
    defer { try? FileManager.default.removeItem(at: renamed) }
    try FileManager.default.moveItem(at: file, to: renamed)
    let found = try #require(saved.document.recording).file
    #expect(found.resolvingSymlinksInPath().path == renamed.resolvingSymlinksInPath().path)

    // Deleting it from the history leaves the user's copy alone.
    try await store.remove(saved)
    #expect(!FileManager.default.fileExists(atPath: saved.folder.path))
    #expect(FileManager.default.fileExists(atPath: renamed.path))
}

@Test func recordingThatCannotBeKeptLeavesNothingBehind() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("commandsnap-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = CaptureStore(directory: folder)
    let document = CaptureDocument(imageFileName: "a.png", metadata: CaptureMetadata(
        kind: .recording, capturedAt: Date(), region: Rect(.zero), scale: 1, source: nil
    ))
    await #expect(throws: (any Error).self) {
        try await store.save(document, poster: Data(), movie: temporaryFile("mov"))
    }
    #expect(try await store.all().isEmpty)
}
