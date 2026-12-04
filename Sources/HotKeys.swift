import AppKit
import Carbon.HIToolbox

/// System-wide keyboard shortcuts. Uses the Carbon hot-key API, which works
/// while other apps are in front, never takes focus, and needs no
/// Accessibility permission. Reports both key-down and key-up, so a shortcut
/// can be held down.
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private struct Entry {
        let onPress: () -> Void
        let onRelease: (() -> Void)?
    }

    private var entries: [UInt32: Entry] = [:]
    private var refs: [EventHotKeyRef] = []
    private var nextID: UInt32 = 1
    private var handlerInstalled = false
    /// Names of shortcuts that couldn't be registered (usually taken by another app).
    private(set) var failures: Set<String> = []

    @discardableResult
    func register(name: String, keyCode: Int, modifiers: Int,
                  onPress: @escaping () -> Void, onRelease: (() -> Void)? = nil) -> Bool {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4750_5254), id: id) // 'GPRT'
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hotKeyID,
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            failures.insert(name)
            return false
        }
        refs.append(ref)
        entries[id] = Entry(onPress: onPress, onRelease: onRelease)
        return true
    }

    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        entries.removeAll()
        failures.removeAll()
    }

    fileprivate func fire(_ id: UInt32, pressed: Bool) {
        guard let entry = entries[id] else { return }
        if pressed { entry.onPress() } else { entry.onRelease?() }
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let err = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                        EventParamType(typeEventHotKeyID), nil,
                                        MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            if err == noErr {
                let id = hotKeyID.id
                let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                DispatchQueue.main.async { HotKeyCenter.shared.fire(id, pressed: pressed) }
            }
            return noErr
        }, specs.count, &specs, nil, nil)
    }
}
