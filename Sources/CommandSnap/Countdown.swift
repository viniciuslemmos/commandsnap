import AppKit
import Observation
import SwiftUI

/// Waits before a capture, showing the time left. It never takes the focus, so menus can be opened meanwhile.
@Observable
final class Countdown {
    fileprivate private(set) var remaining: Int
    fileprivate private(set) var isCancelled = false

    private init(seconds: Int) { remaining = seconds }

    /// Returns `false` if the user cancels.
    static func run(seconds: Int, on screen: NSScreen?) async -> Bool {
        guard seconds > 0 else { return true }
        let countdown = Countdown(seconds: seconds)
        let hosting = FirstMouseHostingView(rootView: AnyView(CountdownView(countdown: countdown)))
        let panel = OverlayPanel(content: hosting)
        let size = hosting.fittingSize, area = (screen ?? NSScreen.main)?.visibleFrame ?? .zero
        panel.setFrame(
            CGRect(x: area.midX - size.width / 2, y: area.minY + 60, width: size.width, height: size.height), display: true
        )
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        while countdown.remaining > 0, !countdown.isCancelled {
            // In short steps, so cancelling is immediate.
            for _ in 0..<10 where !countdown.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
            countdown.remaining -= 1
        }
        return !countdown.isCancelled
    }

    fileprivate func cancel() { isCancelled = true }
}

private struct CountdownView: View {
    let countdown: Countdown

    var body: some View {
        HStack(spacing: 14) {
            Text(verbatim: "\(max(countdown.remaining, 1))")
                .font(.system(size: 34, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .frame(minWidth: 44)
                .accessibilityLabel("\(countdown.remaining) seconds")
            Button("Cancel", action: countdown.cancel)
        }
        .fixedSize()
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .modifier(SystemPanelBackground())
    }
}
