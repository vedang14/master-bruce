import AlfredCore
import Carbon.HIToolbox

/// A global ⌃⌥ shortcut. Carbon hot keys need no Accessibility permission.
final class HotKey {
    private static var next: UInt32 = 1
    private var reference: EventHotKeyRef?
    private let id: UInt32
    private let pressed: () -> Void, released: () -> Void

    init(_ key: Int, pressed: @escaping () -> Void, released: @escaping () -> Void = {}) {
        self.pressed = pressed
        self.released = released
        id = Self.next
        Self.next += 1
        var specs = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            let me = Unmanaged<HotKey>.fromOpaque(context!).takeUnretainedValue()
            var which = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &which)
            guard which.id == me.id else { return OSStatus(eventNotHandledErr) } // another shortcut's
            GetEventKind(event) == UInt32(kEventHotKeyPressed) ? me.pressed() : me.released()
            return noErr
        }, specs.count, &specs, Unmanaged.passUnretained(self).toOpaque(), nil)
        RegisterEventHotKey(UInt32(Keyboard.code(key, layout: Keyboard.current()) ?? key), UInt32(controlKey | optionKey),
                            EventHotKeyID(signature: 0x474C4E43, id: id), GetApplicationEventTarget(), 0, &reference)
    }
}
