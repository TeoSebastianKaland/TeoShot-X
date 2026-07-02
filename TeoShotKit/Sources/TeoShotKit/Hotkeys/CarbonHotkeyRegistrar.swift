import Carbon.HIToolbox

/// Production registrar backed by RegisterEventHotKey. Carbon is the only
/// public API for global hotkeys that works without the Accessibility
/// permission; events arrive on the main thread's event dispatcher.
@MainActor
public final class CarbonHotkeyRegistrar: GlobalHotkeyRegistrating {
    public var onHotkey: ((UInt32) -> Void)?

    private var hotkeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var eventHandler: EventHandlerRef?
    private static let signature: FourCharCode = 0x54534858 // 'TSHX'

    public init() {}

    public func register(_ combo: HotkeyCombo, id: UInt32) throws {
        installEventHandlerIfNeeded()
        unregister(id: id)

        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            combo.keyCode,
            combo.modifiers.carbonFlags,
            EventHotKeyID(signature: Self.signature, id: id),
            GetEventDispatcherTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else {
            throw HotkeyError.systemRegistrationFailed(status: status)
        }
        hotkeyRefs[id] = ref
    }

    public func unregister(id: UInt32) {
        if let ref = hotkeyRefs.removeValue(forKey: id) {
            UnregisterEventHotKey(ref)
        }
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, userData in
                guard let event, let userData else { return noErr }
                var hotkeyID = EventHotKeyID()
                GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotkeyID
                )
                let registrar = Unmanaged<CarbonHotkeyRegistrar>
                    .fromOpaque(userData).takeUnretainedValue()
                // Carbon dispatches on the main thread.
                MainActor.assumeIsolated {
                    registrar.onHotkey?(hotkeyID.id)
                }
                return noErr
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
    }
}

private extension HotkeyCombo.Modifiers {
    var carbonFlags: UInt32 {
        var flags: UInt32 = 0
        if contains(.command) { flags |= UInt32(cmdKey) }
        if contains(.shift) { flags |= UInt32(shiftKey) }
        if contains(.option) { flags |= UInt32(optionKey) }
        if contains(.control) { flags |= UInt32(controlKey) }
        return flags
    }
}
