import AppKit
import CommandSnapCore
import CoreMedia
@preconcurrency import ScreenCaptureKit
import SwiftUI

enum RecordingTarget {
    /// In global Core Graphics coordinates.
    case area(CGRect, CGDirectDisplayID)
    case screen(CGDirectDisplayID)
    case window(WindowInfo)

    var screen: NSScreen? {
        switch self {
        case .area(_, let id), .screen(let id): NSScreen.screens.first { $0.displayID == id }
        case .window(let window):
            NSScreen.screens.first {
                $0.frame.intersects(Geometry.flip(window.frame, primaryScreenHeight: NSScreen.primaryHeight))
            }
        }
    }
}

/// One recording, from the first image until the user stops or discards it.
@Observable
final class RecordingSession {
    enum State { case starting, recording, paused, finishing }

    private(set) var state = State.starting
    /// In whole seconds.
    private(set) var elapsed = 0
    /// What is being recorded besides the screen, and how loud it is, from 0 to 1.
    private(set) var levels: [MovieRecorder.AudioSource: Double] = [:]
    /// Nothing has come from the microphone for a while, not even the noise of the room.
    private(set) var isMicrophoneSilent = false
    /// Identifier of the one being recorded, if any.
    @ObservationIgnored private var microphone: String?
    /// When something last came from the microphone.
    @ObservationIgnored private var heardAt: CMTime?
    /// Why it stopped before the user asked, if it did.
    @ObservationIgnored private(set) var failure: Error?
    /// After each second and each change of state.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let target: RecordingTarget
    @ObservationIgnored private let options: RecordingOptions
    @ObservationIgnored private let file: URL
    @ObservationIgnored private var stream: RecordingStream?
    /// The same as the recorder's, to show the time without waiting for it.
    @ObservationIgnored private var timeline = RecordingTimeline()
    @ObservationIgnored private var ending: CheckedContinuation<Bool, Never>?
    /// Set if it ended before anyone was waiting.
    @ObservationIgnored private var isKept: Bool?
    @ObservationIgnored private var endTime: CMTime?
    @ObservationIgnored private var panels: [NSPanel] = []
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    init(target: RecordingTarget, options: RecordingOptions, file: URL) {
        self.target = target
        self.options = options
        self.file = file
    }

    static func time(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: seconds < 3600 ? .minuteSecond : .hourMinuteSecond))
    }

    /// - Parameter onStart: once it is recording, or failed to start.
    /// - Returns: `false` if the user discarded it.
    func run(onStart: () -> Void) async throws -> Bool {
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Recording the screen"
        )
        prepareSound()
        showPanels()
        defer {
            ProcessInfo.processInfo.endActivity(activity)
            tearDown()
        }
        let stream: RecordingStream
        do {
            stream = try await start()
            onStart()
        } catch {
            onStart()
            throw error
        }
        let ticks = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                let seconds = Int(timeline.duration(until: RecordingStream.now).seconds)
                if seconds != elapsed {
                    elapsed = seconds
                    onChange?()
                }
                checkMicrophone()
            }
        }
        let keeps = await withCheckedContinuation { continuation in
            if let isKept { continuation.resume(returning: isKept) } else { ending = continuation }
        }
        ticks.cancel()
        tearDown()
        guard keeps else {
            await stream.cancel()
            return false
        }
        try await stream.finish(at: endTime ?? RecordingStream.now)
        return true
    }

    // MARK: - Sound

    /// Before the bar shows up, since its size depends on this. GIFs have no sound.
    func prepareSound() {
        guard options.format != .gif else { return }
        if options.usesMicrophone { microphone = Microphone.identifier(preferring: options.microphoneID) }
        if microphone != nil { levels[.microphone] = 0 }
        if options.recordsSystemAudio { levels[.system] = 0 }
    }

    /// Long enough for the microphone to start and for a pause between sentences.
    private static let silenceLimit = 4.0

    func heard(_ peaks: [MovieRecorder.AudioSource: Float], at time: CMTime = RecordingStream.now) {
        for (source, peak) in peaks where levels[source] != nil { levels[source] = AudioLevel.meter(peak) }
        guard let peak = peaks[.microphone], peak > AudioLevel.silence else { return }
        heardAt = time
        if isMicrophoneSilent {
            isMicrophoneSilent = false
            NoticePresenter.shared.hide()
        }
    }

    func checkMicrophone(at time: CMTime = RecordingStream.now) {
        guard levels[.microphone] != nil, state == .recording, !isMicrophoneSilent else { return }
        guard let heardAt else { return heardAt = time }
        guard (time - heardAt).seconds > Self.silenceLimit else { return }
        isMicrophoneSilent = true
        NoticePresenter.shared.show(.init(
            title: String(localized: "No sound from the microphone"),
            detail: String(localized: "It may be muted. Check the button on the microphone or its volume in System Settings › Sound."),
            symbol: "mic.slash.fill"
        ), for: .seconds(8))
    }

    // MARK: - Controls

    func togglePause() {
        let time = RecordingStream.now
        switch state {
        case .recording:
            timeline.pause(at: time)
            stream?.pause(at: time)
            state = .paused
        case .paused:
            timeline.resume(at: time)
            stream?.resume(at: time)
            // The time it was paused doesn't count.
            heardAt = time
            state = .recording
        case .starting, .finishing: return
        }
        onChange?()
    }

    func finish() { end(keeping: true) }

    /// Asks first, without recording the question.
    func discard() {
        let wasRecording = state == .recording
        if wasRecording { togglePause() }
        let confirmed = Alerts.confirm(
            title: String(localized: "Discard this recording?"), message: String(localized: "This can’t be undone."),
            action: String(localized: "Discard")
        )
        if confirmed {
            end(keeping: false)
        } else if wasRecording, state == .paused {
            togglePause()
        }
    }

    private func end(keeping: Bool) {
        guard state != .finishing else { return }
        endTime = RecordingStream.now
        state = .finishing
        isKept = keeping
        onChange?()
        ending?.resume(returning: keeping)
        ending = nil
    }

    // MARK: - Starting

    private func start() async throws -> RecordingStream {
        let (filter, region, size) = try await content()
        let configuration = SCStreamConfiguration()
        let movieSize = Geometry.movieSize(size, limit: options.resolution.limit)
        configuration.width = Int(movieSize.width)
        configuration.height = Int(movieSize.height)
        configuration.scalesToFit = true
        configuration.captureResolution = .best
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(options.frameRate))
        configuration.queueDepth = 8
        configuration.showsCursor = options.showsPointer
        configuration.ignoreShadowsSingleWindow = true
        if case .area = target, let region, let display = target.screen?.displayID {
            let bounds = CGDisplayBounds(display)
            configuration.sourceRect = region.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        }
        if levels[.system] != nil {
            configuration.capturesAudio = true
            configuration.sampleRate = 48_000
            configuration.channelCount = 2
            configuration.excludesCurrentProcessAudio = true
        }

        let recorder = try MovieRecorder(file: file, size: movieSize, framesPerSecond: options.frameRate, audio: Set(levels.keys))
        recorder.clickStyle = options.clickStyle
        // The same size on screen whatever the resolution of the movie.
        recorder.clickStyle.radius *= movieSize.width / (region ?? filter.contentRect).width
        let stream = RecordingStream(
            recorder: recorder, size: movieSize, region: region, framesPerSecond: options.frameRate,
            onStart: { [weak self] time in Task { @MainActor in self?.started(at: time) } },
            onStop: { [weak self] error in Task { @MainActor in self?.stopped(error) } },
            onSound: { [weak self] peaks in Task { @MainActor in self?.heard(peaks) } }
        )
        self.stream = stream
        try await stream.start(filter, configuration: configuration, microphone: microphone)
        if options.highlightsClicks { watchClicks(stream) }
        watchWindows(stream)
        return stream
    }

    /// What is recorded, where it is (unless it's a window, which can move) and its size in pixels.
    private func content() async throws -> (SCContentFilter, CGRect?, CGSize) {
        switch target {
        case .window(let window):
            let filter = try await ScreenCapturer.filter(for: window.id)
            let scale = CGFloat(filter.pointPixelScale), size = filter.contentRect.size
            return (filter, nil, CGSize(width: size.width * scale, height: size.height * scale))
        case .area(_, let displayID), .screen(let displayID):
            let filter = try await ScreenCapturer.recordingFilter(
                for: displayID, hidingNotifications: options.hidesNotifications, hidingDesktop: options.hidesDesktop, leavingOut: panels
            )
            let bounds = CGDisplayBounds(displayID), scale = CGFloat(filter.pointPixelScale)
            var region = bounds
            if case .area(let area, _) = target { region = Geometry.alignToPixels(area.intersection(bounds), scale: scale) }
            guard !region.isNull, region.width >= 2, region.height >= 2 else { throw CaptureError.emptyRegion }
            return (filter, region, CGSize(width: region.width * scale, height: region.height * scale))
        }
    }

    private func started(at time: CMTime) {
        timeline.begin(at: time)
        if state == .starting { state = .recording }
        onChange?()
    }

    private func stopped(_ error: Error?) {
        // Stopped by the user from the menu bar of macOS: nothing went wrong.
        if let error, (error as? SCStreamError)?.code != .userStopped { failure = error }
        end(keeping: true)
    }

    // MARK: - Following the user

    /// Watching clicks, unlike keys, needs no permission.
    private func watchClicks(_ stream: RecordingStream) {
        let recorded: CGWindowID? = if case .window(let window) = target { window.id } else { nil }
        let handle: (NSEvent) -> Void = { event in
            guard let location = event.cgEvent?.location else { return }
            switch event.type {
            case .leftMouseDown, .rightMouseDown:
                // Another window may be covering the one being recorded.
                if let recorded, WindowFinder.visibleWindows().first(where: { $0.frame.contains(location) })?.id != recorded { return }
                stream.press(at: location, time: RecordingStream.now)
            case .leftMouseDragged, .rightMouseDragged: stream.drag(to: location)
            default: stream.release(at: RecordingStream.now)
            }
        }
        let events: NSEvent.EventTypeMask = [
            .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .rightMouseDragged, .rightMouseUp,
        ]
        let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: handle)
        let local = NSEvent.addLocalMonitorForEvents(matching: events) { event in
            // Not over the controls: they aren't in the movie.
            if event.window is OverlayPanel == false { handle(event) }
            return event
        }
        monitors = [global, local].compactMap(\.self)
    }

    /// Everything from CommandSnap is left out but its regular windows, and new ones have to be added.
    private func watchWindows(_ stream: RecordingStream) {
        guard case let displayID? = target.screen?.displayID else { return }
        if case .window = target { return }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self, options] _ in
            Task { @MainActor in
                // New windows take a moment to be listed.
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, self.state != .finishing, let filter = try? await ScreenCapturer.recordingFilter(
                    for: displayID, hidingNotifications: options.hidesNotifications, hidingDesktop: options.hidesDesktop
                ) else { return }
                await stream.update(filter)
            }
        })
    }

    private func tearDown() {
        panels.forEach { $0.orderOut(nil) }
        panels = []
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    // MARK: - Panels

    private func showPanels() {
        guard let screen = target.screen else { return }
        let hosting = FirstMouseHostingView(rootView: AnyView(RecordingBar(session: self)))
        let bar = OverlayPanel(content: hosting), size = hosting.fittingSize, visible = screen.visibleFrame
        if case .area(let region, _) = target {
            let selection = Geometry.flip(region, primaryScreenHeight: NSScreen.primaryHeight)
            let frame = OverlayPanel(
                screen: screen, content: ScrollingFrameView(selection: selection, dimming: 0, color: .systemRed), image: nil
            )
            frame.ignoresMouseEvents = true
            frame.orderFrontRegardless()
            panels.append(frame)
            bar.place(size, beside: selection, in: visible)
        } else {
            bar.setFrame(
                CGRect(x: visible.midX - size.width / 2, y: visible.minY + 20, width: size.width, height: size.height), display: true
            )
        }
        bar.orderFrontRegardless()
        panels.append(bar)
    }
}

/// Shows that each sound is getting through.
private struct SoundMeters: View {
    let session: RecordingSession

    var body: some View {
        HStack(spacing: 10) {
            if let level = session.levels[.microphone] {
                meter(
                    level, symbol: session.isMicrophoneSilent ? "mic.slash.fill" : "mic.fill",
                    title: session.isMicrophoneSilent
                        ? String(localized: "No sound from the microphone") : String(localized: "Microphone"),
                    isWarning: session.isMicrophoneSilent
                )
            }
            if let level = session.levels[.system] {
                meter(level, symbol: "speaker.wave.2.fill", title: String(localized: "Sound of the Mac"))
            }
        }
    }

    private func meter(_ level: Double, symbol: String, title: String, isWarning: Bool = false) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .foregroundStyle(isWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                // Symbols have different widths, and the bar can't change size.
                .frame(width: 20)
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<5, id: \.self) { index in
                    let isLit = session.state == .recording && level > (Double(index) + 0.5) / 5
                    Capsule()
                        .fill(isLit ? AnyShapeStyle(.green) : AnyShapeStyle(.quaternary))
                        .frame(width: 3, height: 6 + Double(index) * 2)
                }
            }
        }
        .help(title)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(level, format: .percent.precision(.fractionLength(0))))
    }
}

struct RecordingBar: View {
    let session: RecordingSession

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: session.state == .paused ? "pause.fill" : "circle.fill")
                .foregroundStyle(session.state == .recording ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(RecordingSession.time(session.elapsed))
                .font(.headline)
                .monospacedDigit()
                // Room for an hour or more, so the bar doesn't change size.
                .frame(width: 66, alignment: .leading)
            if !session.levels.isEmpty { SoundMeters(session: session) }
            HStack(spacing: 4) {
                Button(
                    session.state == .paused ? "Resume" : "Pause",
                    systemImage: session.state == .paused ? "play.fill" : "pause.fill", action: session.togglePause
                )
                .help(session.state == .paused ? "Resume" : "Pause")
                Button("Discard Recording", systemImage: "trash", action: session.discard).help("Discard Recording")
            }
            .labelStyle(.iconOnly)
            .disabled(session.state == .starting)
            Button("Stop", action: session.finish).buttonStyle(.borderedProminent).tint(.red)
                .disabled(session.state == .starting)
        }
        .disabled(session.state == .finishing)
        .fixedSize()
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        // It can be moved out of the way.
        .background { WindowDragArea() }
        .modifier(SystemPanelBackground())
    }
}
