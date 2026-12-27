import Carbon

/// Raccourcis globaux, sans autorisation Accessibilité. Posés seulement quand une demande est affichée.
@MainActor
final class HotKeys {
    enum Key: UInt32, CaseIterable {
        case accept = 1, deny
        // O et N sont au même endroit sur un clavier AZERTY et QWERTY.
        var code: UInt32 { UInt32(self == .accept ? kVK_ANSI_O : kVK_ANSI_N) }
    }

    private var active: [Key: EventHotKeyRef] = [:]
    private static var press: ((Key) -> Void)?

    init(press: @escaping (Key) -> Void) {
        Self.press = press
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            MainActor.assumeIsolated { if let key = Key(rawValue: id.id) { HotKeys.press?(key) } }
            return noErr
        }, 1, &type, nil, nil)
    }

    /// Pour les essais : le même événement que macOS envoie quand le raccourci est frappé.
    func simulate(_ key: Key) {
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        guard let event else { return }
        var id = EventHotKeyID(signature: 0x494C4F54, id: key.rawValue)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
        SendEventToEventTarget(event, GetApplicationEventTarget())
        ReleaseEvent(event)
    }

    func set(_ keys: Set<Key>) {
        for key in Key.allCases where keys.contains(key) != (active[key] != nil) {
            if let ref = active.removeValue(forKey: key) { UnregisterEventHotKey(ref); continue }
            var ref: EventHotKeyRef?
            RegisterEventHotKey(key.code, UInt32(controlKey | cmdKey), EventHotKeyID(signature: 0x494C4F54, id: key.rawValue),
                                GetApplicationEventTarget(), 0, &ref)
            active[key] = ref
        }
    }
}
