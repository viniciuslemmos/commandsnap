import Carbon.HIToolbox

/// Atalhos globais pela API do Carbon, que não exige permissão de Acessibilidade.
final class HotKeyCenter {
    /// ⇧⌘, como na captura nativa do macOS.
    static let modifiers = UInt32(cmdKey | shiftKey)

    private var actions: [UInt32: () -> Void] = [:]
    private var references: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private let signature: OSType = 0x434D_5350 // "CMSP"

    /// Registra ⇧⌘ + tecla. Devolve `false` se o atalho não estiver disponível.
    func register(keyCode: UInt32, id: UInt32, action: @escaping () -> Void) -> Bool {
        guard installHandlerIfNeeded() else { return false }
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode, Self.modifiers, EventHotKeyID(signature: signature, id: id),
            GetApplicationEventTarget(), 0, &reference
        )
        guard status == noErr, let reference else { return false }
        references.append(reference)
        actions[id] = action
        return true
    }

    private func installHandlerIfNeeded() -> Bool {
        guard handler == nil else { return true }
        var type = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)
        )
        // O HotKeyCenter vive durante toda a execução do app, então o ponteiro permanece válido.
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
                // O Carbon entrega os eventos na thread principal.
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
