import AppKit
import CommandSnapCore
import ServiceManagement
import SwiftUI

/// Settings window with the standard toolbar tabs.
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let recording: ShortcutRecording

    init(preferences: Preferences, recording: ShortcutRecording, coordinator: CaptureCoordinator) {
        self.recording = recording
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(Self.tab(
            String(localized: "General"), symbol: "gearshape",
            GeneralSettings(preferences: preferences, coordinator: coordinator)
        ))
        tabs.addTabViewItem(Self.tab(
            String(localized: "Capture"), symbol: "camera.viewfinder", CaptureSettings(preferences: preferences)
        ))
        tabs.addTabViewItem(Self.tab(
            String(localized: "Recording"), symbol: "record.circle", RecordingSettings(preferences: preferences)
        ))
        tabs.addTabViewItem(Self.tab(
            String(localized: "Thumbnail"), symbol: "photo.on.rectangle", ThumbnailSettings(preferences: preferences)
        ))
        tabs.addTabViewItem(Self.tab(
            String(localized: "Shortcuts"), symbol: "keyboard",
            ShortcutSettings(preferences: preferences, recording: recording)
        ))
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static func tab(_ title: String, symbol: String, _ view: some View) -> NSTabViewItem {
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = .preferredContentSize
        controller.title = title
        let item = NSTabViewItem(viewController: controller)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        return item
    }

    func show() {
        guard let window else { return }
        DockPresence.windowOpened(window)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidResignKey(_ notification: Notification) { recording.stop() }

    func windowWillClose(_ notification: Notification) {
        recording.stop()
        if let window { DockPresence.windowClosed(window) }
    }
}

private struct GeneralSettings: View {
    let preferences: Preferences
    let coordinator: CaptureCoordinator
    @State private var loginStatus = SMAppService.mainApp.status
    /// Rebuilds the picker when the user declines a change.
    @State private var pickerVersion = 0
    @State private var historySize = ""

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(
                    get: { loginStatus != .notRegistered && loginStatus != .notFound }, set: { setLogin($0) }
                ))
                if loginStatus == .requiresApproval {
                    LabeledContent("Allow CommandSnap in System Settings to finish.") {
                        Button("Open Settings") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
            }
            if Updater.shared.isAvailable {
                Section {
                    Toggle("Check for updates automatically", isOn: Bindable(Updater.shared).checksAutomatically)
                }
            }
            Section {
                LabeledContent("Save screenshots to") {
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(for: .folder)).resizable().frame(width: 16, height: 16)
                        Text(preferences.saveFolder.displayName)
                            .lineLimit(1).truncationMode(.middle)
                            .help(preferences.saveFolder.path(percentEncoded: false))
                        Button("Choose…", action: chooseFolder)
                    }
                }
                if preferences.saveFolder != Preferences.defaultSaveFolder {
                    Button("Use Default Folder") { preferences.saveFolder = Preferences.defaultSaveFolder }
                }
                Picker("Format", selection: Bindable(preferences).imageFormat) {
                    Text(verbatim: "PNG").tag(ImageFormat.png)
                    Text(verbatim: "JPEG").tag(ImageFormat.jpeg)
                }
                if preferences.imageFormat == .jpeg {
                    LabeledContent {
                        HStack {
                            Slider(value: Bindable(preferences).jpegQuality, in: 0.3...1) { Text("Quality") }
                                .labelsHidden()
                                .frame(width: 180)
                            Text(preferences.jpegQuality, format: .percent.precision(.fractionLength(0)))
                                .monospacedDigit()
                                .frame(width: 44, alignment: .trailing)
                        }
                    } label: {
                        Text("Quality")
                        Text("Smaller files, but transparent areas become white.")
                    }
                }
            }
            Section {
                // Closures, not `set: setLimit`: passing the method crashes the Swift 6.3 compiler (Xcode 26).
                Picker("Keep in history", selection: Binding(get: { preferences.historyLimit }, set: { setLimit($0) })) {
                    ForEach(Preferences.historyLimits, id: \.self) { Text("\($0) captures").tag($0) }
                }
                .id(pickerVersion)
                LabeledContent("Space used") { Text(verbatim: historySize).monospacedDigit() }
            } footer: {
                Text("The history stays on this Mac and lets you edit recent captures. Older ones are deleted automatically. Recordings take up the most space.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
        .task(id: pickerVersion) { historySize = await coordinator.historySize() }
        // The user may have changed it in System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
            Updater.shared.refresh()
            Task { historySize = await coordinator.historySize() }
        }
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Alerts.show(
                title: String(localized: "Couldn’t change the login setting"), message: error.localizedDescription
            )
        }
        loginStatus = SMAppService.mainApp.status
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = preferences.saveFolder
        panel.prompt = String(localized: "Choose")
        if panel.runModal() == .OK, let url = panel.url { preferences.saveFolder = url }
    }

    private func setLimit(_ limit: Int) {
        Task {
            if await coordinator.changeHistoryLimit(to: limit) { preferences.historyLimit = limit }
            pickerVersion += 1
        }
    }
}

private struct CaptureSettings: View {
    @Bindable var preferences: Preferences

    var body: some View {
        Form {
            Section("While choosing an area") {
                Toggle(isOn: $preferences.showsCrosshair) {
                    Text("Show crosshair")
                    Text("Lines across the screen, to line up the selection.")
                }
                Toggle(isOn: $preferences.showsMagnifier) {
                    Text("Show magnifier")
                    Text("Enlarges the pixels around the pointer. The arrow keys move it one point at a time.")
                }
                Toggle(isOn: $preferences.freezesScreen) {
                    Text("Freeze the screen")
                    Text("Captures the moment you press the shortcut, even if something is moving.")
                }
            }
            Section("In new captures") {
                Toggle(isOn: $preferences.addsBackdrop) {
                    Text("Use the last background")
                    Text("Turns on when you choose a background in the editor, and off when you remove it.")
                }
                Toggle(isOn: $preferences.addsWindowShadow) {
                    Text("Add a shadow to windows")
                    Text("Only when there is no background, which has its own shadow.")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The mark as it will look, at half its size so the largest fits in the row.
private struct ClickPreview: View {
    let style: ClickStyle

    var body: some View {
        Canvas { context, size in
            var style = style
            style.radius /= 2
            context.withCGContext { style.draw(at: CGPoint(x: size.width / 2, y: size.height / 2), in: $0) }
        }
        .frame(width: 60, height: 60)
        .accessibilityHidden(true)
    }
}

private struct RecordingSettings: View {
    @Bindable var preferences: Preferences

    @ViewBuilder private var clickStyle: some View {
        LabeledContent("Color") {
            HStack(spacing: 12) {
                ClickPreview(style: preferences.recording.clickStyle)
                ColorButton(hex: (NSColor(cgColor: preferences.recording.clickStyle.color) ?? .controlAccentColor).hex) {
                    preferences.recording.clickColorHex = $0
                }
                .frame(width: 36, height: 28)
                if preferences.recording.clickColorHex != nil {
                    Button("Use Accent Color") { preferences.recording.clickColorHex = nil }
                }
            }
        }
        LabeledContent("Size") {
            HStack {
                Slider(value: $preferences.recording.clickSize, in: ClickStyle.radii) { Text("Size") }
                    .labelsHidden()
                    .frame(width: 180)
                Text(verbatim: "\(Int((preferences.recording.clickSize * 2).rounded())) pt")
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
        }
        Picker("Style", selection: $preferences.recording.fillsClicks) {
            Text("Filled").tag(true)
            Text("Outline Only").tag(false)
        }
        Toggle("Animate when the button is released", isOn: $preferences.recording.animatesClicks)
    }

    var body: some View {
        Form {
            Section {
                Picker("Resolution", selection: $preferences.recording.resolution) {
                    Text("Original").tag(RecordingOptions.Resolution.full)
                    Text(verbatim: "1080p").tag(RecordingOptions.Resolution.p1080)
                    Text(verbatim: "720p").tag(RecordingOptions.Resolution.p720)
                }
                Picker(selection: $preferences.recording.frameRate) {
                    ForEach(RecordingOptions.frameRates, id: \.self) { Text("\($0) per second").tag($0) }
                } label: {
                    Text("Images")
                    Text("60 looks smoother, but takes up more space. GIFs always use 15.")
                }
            }
            Section {
                Toggle("Show the pointer", isOn: $preferences.recording.showsPointer)
                Toggle(isOn: $preferences.recording.highlightsClicks) {
                    Text("Highlight clicks")
                    Text("A circle around the pointer, only in the recording.")
                }
                if preferences.recording.highlightsClicks { clickStyle }
                Toggle(isOn: $preferences.recording.hidesNotifications) {
                    Text("Hide notifications")
                    Text("You still see them, but the recording doesn’t show them.")
                }
                Toggle(isOn: $preferences.recording.hidesDesktop) {
                    Text("Hide desktop icons and widgets")
                    Text("Only the wallpaper shows up in recordings of the screen or an area.")
                }
            } footer: {
                Text("Recordings are saved to the same folder as your screenshots. The format and the sound are chosen before each one.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ThumbnailSettings: View {
    @Bindable var preferences: Preferences

    var body: some View {
        Form {
            Section {
                Picker("Position", selection: $preferences.thumbnailSide) {
                    Text("Bottom Left").tag(ThumbnailSide.left)
                    Text("Bottom Right").tag(ThumbnailSide.right)
                }
                Picker("Size", selection: $preferences.thumbnailSize) {
                    Text("Regular").tag(ThumbnailSize.regular)
                    Text("Large").tag(ThumbnailSize.large)
                }
                Picker("Close automatically", selection: $preferences.thumbnailTimeout) {
                    ForEach(Preferences.thumbnailTimeouts, id: \.self) { seconds in
                        if seconds == 0 {
                            Text("Never").tag(seconds)
                        } else {
                            Text(verbatim: Duration.seconds(seconds).formatted(.units(allowed: [.seconds], width: .wide))).tag(seconds)
                        }
                    }
                }
            } footer: {
                Text("""
                    Changes apply to the next captures. Pinned thumbnails never close on their own. \
                    To close one, you can also swipe it off the screen with two fingers.
                    """)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ShortcutSettings: View {
    let preferences: Preferences
    let recording: ShortcutRecording
    @State private var conflicts = SystemShortcuts.conflicts

    var body: some View {
        Form {
            Section {
                ForEach(CaptureCommand.allCases, id: \.self) { command in
                    LabeledContent {
                        HStack {
                            if preferences.unavailable.contains(command) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.yellow)
                                    .help("Another app already uses this shortcut.")
                                    .accessibilityLabel("Another app already uses this shortcut.")
                            }
                            Button { recording.toggle(command) } label: {
                                Text(label(for: command)).frame(minWidth: 130)
                            }
                            .accessibilityLabel(command.title)
                            .accessibilityValue(label(for: command))
                        }
                    } label: {
                        Label(command.title, systemImage: command.symbol)
                    }
                }
            } footer: {
                Text(recording.message ?? String(localized: "Click a shortcut and type the new one. Delete removes it; Esc cancels."))
                    .foregroundStyle(recording.message == nil ? .secondary : Color.red)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !conflicts.isEmpty {
                Section {
                    LabeledContent("macOS still uses some of these shortcuts.") {
                        Button("Free Up macOS Shortcuts…") { SystemShortcuts.explain() }
                    }
                }
            }
            Section {
                Button("Restore Defaults") {
                    recording.stop()
                    preferences.restoreDefaultShortcuts()
                }
                .disabled(preferences.hasDefaultShortcuts)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: preferences.shortcuts) { conflicts = SystemShortcuts.conflicts }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            conflicts = SystemShortcuts.conflicts
        }
    }

    private func label(for command: CaptureCommand) -> String {
        if recording.command == command { return String(localized: "Type the shortcut…") }
        return preferences.shortcuts[command]?.displayName ?? String(localized: "None")
    }
}
