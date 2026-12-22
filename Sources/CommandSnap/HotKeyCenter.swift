import Carbon.HIToolbox
import CommandSnapCore

/// Global shortcuts through the Carbon API, which needs no Accessibility permission.
final class HotKeyCenter {
    private var actions: [UInt32: () -> Void] = [:]
    private var references: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private let signature: OSType = 0x434D_5350 // "CMSP"

    /// Returns `false` if the shortcut is unavailable.
    func register(_ shortcut: Shortcut, id: UInt32, action: @escaping () -> Void) -> Bool {
        guard installHandlerIfNeeded() else { return false }
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(shortcut.keyCode), UInt32(shortcut.carbonModifiers), EventHotKeyID(signature: signature, id: id),
            GetApplicationEventTarget(), 0, &reference
        )
        guard status == noErr, let reference else { return false }
        references.append(reference)
        actions[id] = action
        return true
    }

    func unregisterAll() {
        references.forEach { UnregisterEventHotKey($0) }
        references = []
        actions = [:]
    }

    private func installHandlerIfNeeded() -> Bool {
        guard handler == nil else { return true }
        var type = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)
        )
        // HotKeyCenter lives as long as the app, so the pointer stays valid.
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let context else { return OSStatus(eventNotHandledErr) }
                var hotKey = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey
                )
                guard status == noErr else { return status }
                let id = hotKey.id
                let address = UInt(bitPattern: context)
                // Carbon delivers events on the main thread.
                MainActor.assumeIsolated {
                    guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
                    Unmanaged<HotKeyCenter>.fromOpaque(pointer).takeUnretainedValue().actions[id]?()
                }
                return noErr
            },
            1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler
        )
        return status == noErr
    }
}
