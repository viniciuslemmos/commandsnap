import AppKit
import SwiftUI

/// Short floating message at the bottom of the screen, for actions with no window of their own.
final class NoticePresenter {
    static let shared = NoticePresenter()

    struct Notice {
        var title: String
        var detail: String?
        /// Without a symbol, the notice shows a progress indicator.
        var symbol: String?
    }

    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    /// - Parameter duration: `nil` keeps the notice until the next one or `hide()`.
    func show(_ notice: Notice, for duration: Duration? = .seconds(2.5)) {
        hide()
        let hosting = NSHostingView(rootView: NoticeView(notice: notice))
        let size = hosting.fittingSize
        let area = (NSScreen.underPointer ?? NSScreen.main)?.visibleFrame ?? .zero
        let panel = NSPanel(
            contentRect: CGRect(x: area.midX - size.width / 2, y: area.minY + 60, width: size.width, height: size.height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = hosting
        panel.orderFrontRegardless()
        self.panel = panel

        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: [notice.title, notice.detail].compactMap(\.self).joined(separator: ". "),
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
        guard let duration else { return }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            if !Task.isCancelled { self?.hide() }
        }
    }

    func hide() {
        hideTask?.cancel()
        panel?.orderOut(nil)
        panel = nil
    }
}

struct NoticeView: View {
    let notice: NoticePresenter.Notice

    var body: some View {
        HStack(spacing: 12) {
            if let symbol = notice.symbol {
                Image(systemName: symbol).font(.title2)
            } else {
                ProgressView().controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title).font(.headline)
                if let detail = notice.detail {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .frame(maxWidth: 340, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .modifier(SystemPanelBackground())
    }
}
