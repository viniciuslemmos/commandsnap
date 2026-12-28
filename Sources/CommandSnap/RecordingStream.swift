import AppKit
@preconcurrency import AVFoundation
import CommandSnapCore
@preconcurrency import ScreenCaptureKit

struct Microphone: Identifiable {
    let id: String
    let name: String

    static var available: [Microphone] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified)
            .devices.map { Microphone(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// The one with that identifier, or else the one chosen in System Settings. `nil` if there is none.
    static func identifier(preferring id: String?) -> String? {
        (id.flatMap(AVCaptureDevice.init(uniqueID:)) ?? AVCaptureDevice.default(for: .audio))?.uniqueID
    }

    /// Asks for permission the first time.
    static func isAllowed() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }
}

/// Receives the screen and the sound, and hands them to the recorder. Everything it keeps belongs to `queue`.
nonisolated final class RecordingStream: NSObject, @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.commandsnap.recording", qos: .userInteractive)
    private let recorder: MovieRecorder
    private let framesPerSecond: Int
    private let onStart: @Sendable (CMTime) -> Void
    private let onStop: @Sendable (Error?) -> Void
    private let onSound: @Sendable ([MovieRecorder.AudioSource: Float]) -> Void
    /// Loudest since the last time they were reported.
    private var peaks: [MovieRecorder.AudioSource: Float] = [:]
    private var reportedAt = CMTime.negativeInfinity
    private var stream: SCStream?
    private var microphone: AVCaptureSession?
    private var timer: DispatchSourceTimer?
    private var hasStopped = false
    /// Where the content is on the screen, in global Core Graphics points, and in the image, in pixels.
    private var placement: (screen: CGRect, image: CGRect)?
    /// Windows move and change size while they are recorded.
    private let followsWindow: Bool

    static var now: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    /// - Parameters:
    ///   - region: what is recorded, or `nil` for a window, in global Core Graphics coordinates.
    ///   - onSound: how loud each source is, ten times per second.
    init(
        recorder: MovieRecorder, size: CGSize, region: CGRect?, framesPerSecond: Int,
        onStart: @escaping @Sendable (CMTime) -> Void, onStop: @escaping @Sendable (Error?) -> Void,
        onSound: @escaping @Sendable ([MovieRecorder.AudioSource: Float]) -> Void
    ) {
        self.recorder = recorder
        self.framesPerSecond = framesPerSecond
        self.onStart = onStart
        self.onStop = onStop
        self.onSound = onSound
        followsWindow = region == nil
        placement = region.map { ($0, CGRect(origin: .zero, size: size)) }
    }

    // MARK: - Starting and stopping

    /// - Parameter device: identifier of the microphone to record, if any.
    func start(_ filter: SCContentFilter, configuration: SCStreamConfiguration, microphone device: String?) async throws {
        // First: it takes longer to start, and what it says before the first image is left out.
        if let device { try await startMicrophone(device) }
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if configuration.capturesAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        queue.sync { self.stream = stream }
        do {
            try await stream.startCapture()
        } catch {
            stopMicrophone()
            throw error
        }
    }

    private func startMicrophone(_ identifier: String) async throws {
        guard let device = AVCaptureDevice(uniqueID: identifier) else { throw RecordingError.failed }
        let session = AVCaptureSession(), input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureAudioDataOutput()
        // Always the same, even if the microphone changes its own halfway through.
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else { throw RecordingError.failed }
        session.addInput(input)
        session.addOutput(output)
        queue.sync { microphone = session }
        await withCheckedContinuation { continuation in
            // Blocks until it starts.
            DispatchQueue.global(qos: .userInitiated).async {
                session.startRunning()
                continuation.resume()
            }
        }
    }

    private func stopMicrophone() {
        let session = queue.sync { microphone }
        session?.stopRunning()
    }

    func update(_ filter: SCContentFilter) async {
        try? await queue.sync { stream }?.updateContentFilter(filter)
    }

    func pause(at time: CMTime) { queue.async { self.recorder.pause(at: time) } }
    func resume(at time: CMTime) { queue.async { self.recorder.resume(at: time) } }

    /// Stops everything and completes the file.
    func finish(at time: CMTime) async throws {
        let stream = queue.sync {
            hasStopped = true
            stopTimer()
            recorder.finish(at: time)
            return self.stream
        }
        // Fails if macOS already stopped it.
        try? await stream?.stopCapture()
        stopMicrophone()
        try await recorder.save()
    }

    func cancel() async {
        let stream = queue.sync {
            hasStopped = true
            stopTimer()
            recorder.cancel()
            return self.stream
        }
        try? await stream?.stopCapture()
        stopMicrophone()
    }

    /// Only the first reason counts.
    private func stopped(_ error: Error?) {
        guard !hasStopped else { return }
        hasStopped = true
        onStop(error)
    }

    // MARK: - Clicks

    /// - Parameter location: in global Core Graphics coordinates.
    func press(at location: CGPoint, time: CMTime) {
        queue.async {
            guard let position = self.position(of: location) else { return }
            self.recorder.press(at: position, time: time)
            self.startTimer()
        }
    }

    func drag(to location: CGPoint) {
        queue.async {
            if let position = self.position(of: location) { self.recorder.drag(to: position) }
        }
    }

    func release(at time: CMTime) { queue.async { self.recorder.release(at: time) } }

    /// `nil` outside of what is being recorded.
    private func position(of location: CGPoint) -> CGPoint? {
        guard let (screen, image) = placement, screen.contains(location), screen.width > 0, screen.height > 0 else { return nil }
        return CGPoint(
            x: image.minX + (location.x - screen.minX) / screen.width * image.width,
            y: image.minY + (location.y - screen.minY) / screen.height * image.height
        )
    }

    /// Keeps the highlight moving: the screen sends nothing while it is still.
    private func startTimer() {
        guard timer == nil, !hasStopped else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1 / Double(framesPerSecond))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            recorder.refresh(at: Self.now)
            if !recorder.isAnimating { stopTimer() }
        }
        self.timer = timer
        timer.resume()
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }
}

nonisolated extension RecordingStream: SCStreamOutput, SCStreamDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sample.isValid, !hasStopped else { return }
        switch type {
        case .screen: receive(sample)
        case .audio:
            measure(sample, from: .system)
            recorder.append(sample, from: .system)
        default: break
        }
        if let error = recorder.error { stopped(error) }
    }

    private func measure(_ sample: CMSampleBuffer, from source: MovieRecorder.AudioSource) {
        peaks[source] = max(peaks[source] ?? 0, AudioLevel.peak(of: sample))
        let now = Self.now
        guard (now - reportedAt).seconds >= 0.1 else { return }
        reportedAt = now
        onSound(peaks)
        peaks = [:]
    }

    private func receive(_ sample: CMSampleBuffer) {
        let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]]
        guard let info = list?.first, let status = info[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let image = sample.imageBuffer
        else { return }
        if followsWindow, let screen = Self.rect(info[.screenRect]), let content = Self.rect(info[.contentRect]) {
            let scale = info[.scaleFactor] as? Double ?? 1
            placement = (screen, CGRect(
                x: content.minX * scale, y: content.minY * scale, width: content.width * scale, height: content.height * scale
            ))
        }
        let isFirst = !recorder.timeline.hasStarted
        recorder.append(image, at: sample.presentationTimeStamp)
        if isFirst { onStart(sample.presentationTimeStamp) }
    }

    private static func rect(_ value: Any?) -> CGRect? {
        (value as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) { queue.async { self.stopped(error) } }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !hasStopped else { return }
        measure(sample, from: .microphone)
        // The microphone may follow its own clock.
        let time = microphone?.synchronizationClock.map {
            CMSyncConvertTime(sample.presentationTimeStamp, from: $0, to: CMClockGetHostTimeClock())
        } ?? sample.presentationTimeStamp
        guard let timed = try? CMSampleBuffer(copying: sample, withNewTiming: [CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: time, decodeTimeStamp: .invalid
        )]) else { return }
        recorder.append(timed, from: .microphone)
    }
}
