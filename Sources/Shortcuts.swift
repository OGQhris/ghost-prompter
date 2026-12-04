import AppKit
import Carbon.HIToolbox

/// A keyboard shortcut: a key plus Carbon modifier flags.
struct Shortcut: Codable, Equatable {
    var keyCode: Int
    var modifiers: Int // Carbon: controlKey, optionKey, shiftKey, cmdKey
    var keyLabel: String

    static func == (a: Shortcut, b: Shortcut) -> Bool {
        a.keyCode == b.keyCode && a.modifiers == b.modifiers
    }

    var display: String {
        var s = ""
        if modifiers & controlKey != 0 { s += "⌃" }
        if modifiers & optionKey != 0 { s += "⌥" }
        if modifiers & shiftKey != 0 { s += "⇧" }
        if modifiers & cmdKey != 0 { s += "⌘" }
        return s + keyLabel
    }

    var cocoaModifiers: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if modifiers & controlKey != 0 { f.insert(.control) }
        if modifiers & optionKey != 0 { f.insert(.option) }
        if modifiers & shiftKey != 0 { f.insert(.shift) }
        if modifiers & cmdKey != 0 { f.insert(.command) }
        return f
    }

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> Int {
        var m = 0
        if flags.contains(.control) { m |= controlKey }
        if flags.contains(.option) { m |= optionKey }
        if flags.contains(.shift) { m |= shiftKey }
        if flags.contains(.command) { m |= cmdKey }
        return m
    }

    static let functionKeys: [Int: Int] = [
        kVK_F1: 1, kVK_F2: 2, kVK_F3: 3, kVK_F4: 4, kVK_F5: 5, kVK_F6: 6, kVK_F7: 7,
        kVK_F8: 8, kVK_F9: 9, kVK_F10: 10, kVK_F11: 11, kVK_F12: 12, kVK_F13: 13,
        kVK_F14: 14, kVK_F15: 15, kVK_F16: 16, kVK_F17: 17, kVK_F18: 18, kVK_F19: 19, kVK_F20: 20,
    ]

    /// Keys that may be used without ⌃, ⌥ or ⌘ (they don't get in the way of typing,
    /// and presentation clickers usually send Page Up / Page Down).
    static let standaloneKeys: Set<Int> = Set(functionKeys.keys).union([kVK_PageUp, kVK_PageDown, kVK_Home, kVK_End])

    private static let namedKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_PageUp: "Page Up", kVK_PageDown: "Page Down", kVK_Home: "Home", kVK_End: "End",
    ]

    static func label(keyCode: Int, event: NSEvent) -> String {
        if let name = namedKeys[keyCode] { return name }
        if let n = functionKeys[keyCode] { return "F\(n)" }
        let chars = event.charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return chars.isEmpty ? "Key \(keyCode)" : chars.uppercased()
    }

    /// The key equivalent used to show this shortcut next to a menu item.
    var menuKeyEquivalent: String? {
        func fn(_ code: Int) -> String { String(Character(UnicodeScalar(UInt16(code))!)) }
        switch keyCode {
        case kVK_LeftArrow: return fn(NSLeftArrowFunctionKey)
        case kVK_RightArrow: return fn(NSRightArrowFunctionKey)
        case kVK_UpArrow: return fn(NSUpArrowFunctionKey)
        case kVK_DownArrow: return fn(NSDownArrowFunctionKey)
        case kVK_PageUp: return fn(NSPageUpFunctionKey)
        case kVK_PageDown: return fn(NSPageDownFunctionKey)
        case kVK_Home: return fn(NSHomeFunctionKey)
        case kVK_End: return fn(NSEndFunctionKey)
        case kVK_Space: return " "
        default:
            if let n = Shortcut.functionKeys[keyCode] { return fn(NSF1FunctionKey + n - 1) }
            return keyLabel.count == 1 ? keyLabel.lowercased() : nil
        }
    }
}

/// Everything that can have a global shortcut.
enum HotKeyAction: String, CaseIterable {
    case playPause, toggleVoice, nudgeBack, nudgeForward, faster, slower, restart, toggleVisible, toggleLock, openEditor

    var title: String {
        switch self {
        case .playPause: "Play / pause"
        case .toggleVoice: "Follow my voice on / off"
        case .nudgeBack: "Nudge up (back)"
        case .nudgeForward: "Nudge down (ahead)"
        case .faster: "Faster"
        case .slower: "Slower"
        case .restart: "Back to the top"
        case .toggleVisible: "Show / hide prompter"
        case .toggleLock: "Lock / unlock"
        case .openEditor: "Open this window"
        }
    }

    var defaultShortcut: Shortcut {
        let ctrlOpt = controlKey | optionKey
        switch self {
        case .playPause: return Shortcut(keyCode: kVK_Space, modifiers: ctrlOpt, keyLabel: "Space")
        case .toggleVoice: return Shortcut(keyCode: kVK_ANSI_V, modifiers: ctrlOpt, keyLabel: "V")
        case .nudgeBack: return Shortcut(keyCode: kVK_UpArrow, modifiers: ctrlOpt, keyLabel: "↑")
        case .nudgeForward: return Shortcut(keyCode: kVK_DownArrow, modifiers: ctrlOpt, keyLabel: "↓")
        case .slower: return Shortcut(keyCode: kVK_LeftArrow, modifiers: ctrlOpt, keyLabel: "←")
        case .faster: return Shortcut(keyCode: kVK_RightArrow, modifiers: ctrlOpt, keyLabel: "→")
        case .restart: return Shortcut(keyCode: kVK_ANSI_R, modifiers: ctrlOpt, keyLabel: "R")
        case .toggleVisible: return Shortcut(keyCode: kVK_ANSI_H, modifiers: ctrlOpt, keyLabel: "H")
        case .toggleLock: return Shortcut(keyCode: kVK_ANSI_L, modifiers: ctrlOpt, keyLabel: "L")
        case .openEditor: return Shortcut(keyCode: kVK_ANSI_E, modifiers: ctrlOpt, keyLabel: "E")
        }
    }
}

/// A button that records a new shortcut: click it, then press the keys.
/// Delete clears the shortcut, Esc cancels.
final class ShortcutRecorder: NSButton {
    /// Called when recording starts or stops, so global shortcuts can be paused
    /// (otherwise they would swallow the keys being recorded).
    static var recordingStateChanged: ((Bool) -> Void)?

    var shortcut: Shortcut? { didSet { updateTitle() } }
    var hasProblem = false { didSet { updateTitle() } }
    var onChange: ((Shortcut?) -> Void)?
    private(set) var isRecording = false
    private var heldModifiers: NSEvent.ModifierFlags = []

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        controlSize = .small
        font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        target = self
        action = #selector(clicked)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 128).isActive = true
        updateTitle()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }

    @objc private func clicked() {
        isRecording ? stop() : start()
    }

    func start() {
        guard !isRecording else { return }
        isRecording = true
        heldModifiers = []
        window?.makeFirstResponder(self)
        Self.recordingStateChanged?(true)
        updateTitle()
    }

    func stop() {
        guard isRecording else { return }
        isRecording = false
        Self.recordingStateChanged?(false)
        updateTitle()
    }

    override func resignFirstResponder() -> Bool {
        stop()
        return super.resignFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording, window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        record(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else { return super.keyDown(with: event) }
        record(event)
    }

    override func flagsChanged(with event: NSEvent) {
        guard isRecording else { return super.flagsChanged(with: event) }
        heldModifiers = event.modifierFlags.intersection([.control, .option, .shift, .command])
        updateTitle()
    }

    private func record(_ event: NSEvent) {
        let code = Int(event.keyCode)
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        if flags.isEmpty && code == kVK_Escape { stop(); return }
        if flags.isEmpty && (code == kVK_Delete || code == kVK_ForwardDelete) {
            stop()
            onChange?(nil)
            return
        }
        let hasStrongModifier = !flags.intersection([.control, .option, .command]).isEmpty
        guard hasStrongModifier || Shortcut.standaloneKeys.contains(code) else {
            NSSound.beep()
            toolTip = "Add ⌃, ⌥ or ⌘ to that key. F-keys and Page Up / Page Down also work on their own."
            return
        }
        let shortcut = Shortcut(keyCode: code, modifiers: Shortcut.carbonModifiers(flags),
                                keyLabel: Shortcut.label(keyCode: code, event: event))
        stop()
        onChange?(shortcut)
    }

    private func updateTitle() {
        let text: String
        var color = NSColor.labelColor
        if isRecording {
            let held = Shortcut(keyCode: 0, modifiers: Shortcut.carbonModifiers(heldModifiers), keyLabel: "").display
            text = held.isEmpty ? "Press keys…" : held + "…"
            color = .controlAccentColor
            toolTip = "Press the new shortcut. Delete clears it, Esc cancels."
        } else if let shortcut {
            text = shortcut.display + (hasProblem ? "  ⚠︎" : "")
            if hasProblem { color = .systemRed }
            toolTip = hasProblem
                ? "Another app or macOS is already using this shortcut. Click to pick a different one."
                : "Click to change this shortcut"
        } else {
            text = "None"
            color = .secondaryLabelColor
            toolTip = "Click to set a shortcut"
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        attributedTitle = NSAttributedString(string: text, attributes: [
            .foregroundColor: color,
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: isRecording ? .semibold : .regular),
            .paragraphStyle: paragraph,
        ])
    }
}
