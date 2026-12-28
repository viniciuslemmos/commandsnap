import CoreMedia

/// Turns the time something was captured into its place in the movie, which starts at zero and skips pauses.
public struct RecordingTimeline: Sendable {
    private var start: CMTime?
    /// The last one has no end while paused.
    private var pauses: [(start: CMTime, end: CMTime?)] = []

    public init() {}

    public var hasStarted: Bool { start != nil }
    public var isPaused: Bool { pauses.last.map { $0.end == nil } ?? false }

    public mutating func begin(at time: CMTime) { if start == nil { start = time } }

    public mutating func pause(at time: CMTime) { if !isPaused { pauses.append((time, nil)) } }

    public mutating func resume(at time: CMTime) {
        guard isPaused else { return }
        pauses[pauses.count - 1].end = max(time, pauses[pauses.count - 1].start)
    }

    /// `nil` before the start and during pauses. Audio can arrive late, so any past time works.
    public func position(of time: CMTime) -> CMTime? {
        guard let start, time >= start else { return nil }
        let isSkipped = pauses.contains { time >= $0.start && $0.end.map { time < $0 } ?? true }
        return isSkipped ? nil : duration(until: time)
    }

    /// Length of the movie at that time. It doesn't grow during a pause.
    public func duration(until time: CMTime) -> CMTime {
        guard let start, time > start else { return .zero }
        return pauses.reduce(time - start) { total, pause in
            let from = max(pause.start, start), to = min(pause.end ?? time, time)
            return to > from ? total - (to - from) : total
        }
    }
}
