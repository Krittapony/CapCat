import AppKit
import Carbon.HIToolbox

/// Registers system-wide hot keys through Carbon. This needs no Accessibility permission
/// and works whichever app is in front.
final class HotKeyManager {
    static let shared = HotKeyManager()

    var onAction: ((HotKeyAction) -> Void)?

    private var hotKeyRefs: [EventHotKeyRef] = []
    private var actionsByID: [UInt32: HotKeyAction] = [:]
    private var eventHandler: EventHandlerRef?
    private static let signature: OSType = 0x5443_4150 // "TCAP"

    private init() {}

    func register(_ bindings: [HotKeyAction: KeyCombo]) {
        installHandlerIfNeeded()
        unregisterAll()

        for (index, action) in HotKeyAction.allCases.enumerated() {
            guard let combo = bindings[action] else { continue }
            let id = UInt32(index + 1)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                combo.keyCode,
                combo.carbonModifiers,
                EventHotKeyID(signature: Self.signature, id: id),
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs.append(ref)
                actionsByID[id] = action
            }
        }
    }

    /// Temporarily disables all shortcuts, e.g. while the user records a new one.
    func unregisterAll() {
        hotKeyRefs.forEach { UnregisterEventHotKey($0) }
        hotKeyRefs.removeAll()
        actionsByID.removeAll()
    }

    fileprivate func handle(id: UInt32) {
        guard let action = actionsByID[id] else { return }
        onAction?(action)
    }

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyEventHandler, 1, &eventType, nil, &eventHandler)
    }
}

/// C callback for Carbon. Hot key events are dispatched on the main run loop.
nonisolated private func hotKeyEventHandler(
    _ next: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr else { return status }
    let id = hotKeyID.id
    MainActor.assumeIsolated {
        HotKeyManager.shared.handle(id: id)
    }
    return noErr
}
