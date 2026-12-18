import Carbon
import Foundation

private let scrCtlHotKeySignature: OSType = 0x5343544C // "SCTL"

@MainActor
public final class ShortcutManager {
    private var actionHotKeyRefs: [CaptureAction: EventHotKeyRef] = [:]
    private var sessionHotKeyRefs: [EventHotKeyRef] = []
    private var eventHandlerRef: EventHandlerRef?

    private var onActionTriggered: ((CaptureAction) -> Void)?
    private var onEscapePressed: (() -> Void)?
    private var onReturnPressed: (() -> Void)?

    private static let sessionEscapeID: UInt32 = 100
    private static let sessionReturnID: UInt32 = 101

    public init() {
        installHandlerIfNeeded()
    }

    public func registerActions(
        _ combos: [CaptureAction: KeyCombo],
        handler: @escaping (CaptureAction) -> Void
    ) {
        onActionTriggered = handler
        unregisterAllActions()

        for (action, combo) in combos {
            guard combo.isValidShortcut else { continue }
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: scrCtlHotKeySignature, id: action.hotKeyID)
            let status = RegisterEventHotKey(
                combo.keyCode,
                combo.modifiers.carbonFlags,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                actionHotKeyRefs[action] = ref
            }
        }
    }

    public func unregisterAllActions() {
        for (_, ref) in actionHotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        actionHotKeyRefs.removeAll()
    }

    /// Registers global Esc (and optionally Return/Enter) during active recording or scrolling capture.
    public func registerSessionKeys(
        onEscape: (() -> Void)?,
        onReturn: (() -> Void)?
    ) {
        unregisterSessionKeys()
        onEscapePressed = onEscape
        onReturnPressed = onReturn

        if onEscape != nil {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: scrCtlHotKeySignature, id: Self.sessionEscapeID)
            if RegisterEventHotKey(UInt32(kVK_Escape), 0, id, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref {
                sessionHotKeyRefs.append(ref)
            }
        }

        if onReturn != nil {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: scrCtlHotKeySignature, id: Self.sessionReturnID)
            if RegisterEventHotKey(UInt32(kVK_Return), 0, id, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref {
                sessionHotKeyRefs.append(ref)
            }
        }
    }

    public func unregisterSessionKeys() {
        for ref in sessionHotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        sessionHotKeyRefs.removeAll()
        onEscapePressed = nil
        onReturnPressed = nil
    }

    /// Temporarily disables global action hotkeys while the user is recording a new shortcut in Settings.
    public func suspendActionsForRecording() {
        unregisterAllActions()
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr, hotKeyID.signature == scrCtlHotKeySignature else {
                    return OSStatus(eventNotHandledErr)
                }
                let manager = Unmanaged<ShortcutManager>.fromOpaque(userData).takeUnretainedValue()
                let idValue = hotKeyID.id
                Task { @MainActor in
                    manager.dispatchHotKey(id: idValue)
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )
    }

    private func dispatchHotKey(id: UInt32) {
        if id == Self.sessionEscapeID {
            onEscapePressed?()
            return
        }
        if id == Self.sessionReturnID {
            onReturnPressed?()
            return
        }
        if let action = CaptureAction.allCases.first(where: { $0.hotKeyID == id }) {
            onActionTriggered?(action)
        }
    }
}
