import Carbon
import Foundation

enum HotKeyAction: UInt32, CaseIterable {
    case switchWeChat = 1
    case switchQQ = 2
    case toggleVisibility = 3
}

@MainActor
final class GlobalHotKeyManager {
    private var hotKeyRefs: [EventHotKeyRef?] = []
    private var eventHandlerRef: EventHandlerRef?
    private let onTrigger: (HotKeyAction) -> Void

    init(onTrigger: @escaping (HotKeyAction) -> Void) {
        self.onTrigger = onTrigger
        installHandler()
        registerDefaults()
    }

    deinit {
        for ref in hotKeyRefs {
            if let ref { UnregisterEventHotKey(ref) }
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    private func installHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return noErr }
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
                guard status == noErr, let action = HotKeyAction(rawValue: hotKeyID.id) else {
                    return noErr
                }
                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                MainActor.assumeIsolated {
                    manager.onTrigger(action)
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )
    }

    private func registerDefaults() {
        // Option + 1 -> WeChat, Option + 2 -> QQ, Option + W -> Toggle Hide/Show
        register(keyCode: UInt32(kVK_ANSI_1), modifiers: UInt32(optionKey), action: .switchWeChat)
        register(keyCode: UInt32(kVK_ANSI_2), modifiers: UInt32(optionKey), action: .switchQQ)
        register(keyCode: UInt32(kVK_ANSI_W), modifiers: UInt32(optionKey), action: .toggleVisibility)
    }

    private func register(keyCode: UInt32, modifiers: UInt32, action: HotKeyAction) {
        let signature: OSType = 0x4643574E // "FCWN"
        let hotKeyID = EventHotKeyID(signature: signature, id: action.rawValue)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            hotKeyRefs.append(ref)
        }
    }
}
