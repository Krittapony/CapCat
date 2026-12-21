import AppKit
import Carbon.HIToolbox
import Observation

/// Registers system-wide hot keys through Carbon. This needs no Accessibility permission
/// and works whichever app is in front.
@Observable
final class HotKeyManager {
    static let shared = HotKeyManager()

    @ObservationIgnored var onAction: ((HotKeyAction) -> Void)?

    /// Actions whose shortcut macOS refused (already taken by the system or another app).
    /// The UI shows "Need setting" for these instead of a shortcut that wouldn't work.
    /// Not cleared by `unregisterAll()`, so the labels don't flicker while a new shortcut is recorded.
    private(set) var failedActions: Set<HotKeyAction> = []

    @ObservationIgnored private var hotKeyRefs: [EventHotKeyRef] = []
    @ObservationIgnored private var actionsByID: [UInt32: HotKeyAction] = [:]
    @ObservationIgnored private var eventHandler: EventHandlerRef?
    private static let signature: OSType = 0x5443_4150 // "TCAP"

    private init() {}

    func register(_ bindings: [HotKeyAction: KeyCombo]) {
        installHandlerIfNeeded()
        unregisterAll()

        var failed: Set<HotKeyAction> = []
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
            } else {
                failed.insert(action)
            }
        }
        if failed != failedActions { failedActions = failed }
    }

    /// The shortcut that really triggers `action` right now, or nil if none is set or it failed to register.
    func workingCombo(for action: HotKeyAction) -> KeyCombo? {
        guard !failedActions.contains(action) else { return nil }
        return AppSettings.shared.hotKeys[action]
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
