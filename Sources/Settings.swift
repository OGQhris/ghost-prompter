import AppKit

extension Notification.Name {
    static let prompterSettingsChanged = Notification.Name("GhostPrompter.settingsChanged")
    static let prompterScriptChanged = Notification.Name("GhostPrompter.scriptChanged")
}

enum FontStyle: String, CaseIterable {
    case system = "System"
    case rounded = "Rounded"
    case serif = "Serif"
    case mono = "Monospaced"
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

/// Every user preference, saved in UserDefaults. Each change posts a notification
/// so the prompter and the editor window stay in sync.
final class PrompterSettings {
    static let shared = PrompterSettings()

    static let wpmRange: ClosedRange<Double> = 40...400
    static let fontSizeRange: ClosedRange<Double> = 14...120
    static let lineSpacingRange: ClosedRange<Double> = 1.0...2.2
    static let opacityRange: ClosedRange<Double> = 0.1...1.0
    static let markerRange: ClosedRange<Double> = 0.1...0.8

    private let defaults = UserDefaults.standard

    private enum Key {
        static let script = "script"
        static let wpm = "wpm"
        static let fontSize = "fontSize"
        static let fontStyle = "fontStyle"
        static let lineSpacing = "lineSpacing"
        static let center = "centerAligned"
        static let color = "textColor"
        static let opacity = "backgroundOpacity"
        static let marker = "markerPosition"
        static let showMarker = "showMarker"
        static let fade = "fadeEdges"
        static let countdown = "countdownSeconds"
        static let hidden = "hiddenFromCapture"

        static let resettable = [wpm, fontSize, fontStyle, lineSpacing, center, color,
                                 opacity, marker, showMarker, fade, countdown, hidden]
    }

    // MARK: Script

    var script: String {
        get { defaults.string(forKey: Key.script) ?? PrompterSettings.sampleScript }
        set {
            guard newValue != script else { return }
            defaults.set(newValue, forKey: Key.script)
            NotificationCenter.default.post(name: .prompterScriptChanged, object: nil)
        }
    }

    // MARK: Playback & look

    var wpm: Double {
        get { double(Key.wpm, 140) }
        set { store(newValue.clamped(to: Self.wpmRange), Key.wpm) }
    }

    var fontSize: Double {
        get { double(Key.fontSize, 30) }
        set { store(newValue.clamped(to: Self.fontSizeRange), Key.fontSize) }
    }

    var fontStyle: FontStyle {
        get { FontStyle(rawValue: defaults.string(forKey: Key.fontStyle) ?? "") ?? .system }
        set { store(newValue.rawValue, Key.fontStyle) }
    }

    var lineSpacing: Double {
        get { double(Key.lineSpacing, 1.25) }
        set { store(newValue.clamped(to: Self.lineSpacingRange), Key.lineSpacing) }
    }

    var centerAligned: Bool {
        get { bool(Key.center, false) }
        set { store(newValue, Key.center) }
    }

    var textColor: NSColor {
        get {
            let parts = (defaults.string(forKey: Key.color) ?? "").split(separator: ",").compactMap { Double($0) }
            guard parts.count == 4 else { return .white }
            return NSColor(srgbRed: parts[0], green: parts[1], blue: parts[2], alpha: parts[3])
        }
        set { store(Self.encode(newValue), Key.color) }
    }

    var backgroundOpacity: Double {
        get { double(Key.opacity, 0.78) }
        set { store(newValue.clamped(to: Self.opacityRange), Key.opacity) }
    }

    /// Where the reading line sits, as a fraction of the box height from the top.
    var markerPosition: Double {
        get { double(Key.marker, 0.3) }
        set { store(newValue.clamped(to: Self.markerRange), Key.marker) }
    }

    var showMarker: Bool {
        get { bool(Key.showMarker, true) }
        set { store(newValue, Key.showMarker) }
    }

    var fadeEdges: Bool {
        get { bool(Key.fade, true) }
        set { store(newValue, Key.fade) }
    }

    var countdownSeconds: Int {
        get { defaults.object(forKey: Key.countdown) == nil ? 3 : defaults.integer(forKey: Key.countdown) }
        set { store(max(0, newValue), Key.countdown) }
    }

    var hiddenFromCapture: Bool {
        get { bool(Key.hidden, true) }
        set { store(newValue, Key.hidden) }
    }

    /// Changes only when something that affects text layout changes.
    var styleSignature: String {
        "\(fontSize)|\(fontStyle.rawValue)|\(lineSpacing)|\(centerAligned)|\(Self.encode(textColor))"
    }

    func resetToDefaults() {
        Key.resettable.forEach { defaults.removeObject(forKey: $0) }
        NotificationCenter.default.post(name: .prompterSettingsChanged, object: nil)
    }

    func font(size: CGFloat, italic: Bool = false) -> NSFont {
        let base: NSFont = fontStyle == .mono
            ? .monospacedSystemFont(ofSize: size, weight: .medium)
            : .systemFont(ofSize: size, weight: .medium)
        var descriptor = base.fontDescriptor
        switch fontStyle {
        case .rounded: descriptor = descriptor.withDesign(.rounded) ?? descriptor
        case .serif: descriptor = descriptor.withDesign(.serif) ?? descriptor
        default: break
        }
        if italic {
            descriptor = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.italic))
        }
        return NSFont(descriptor: descriptor, size: size) ?? base
    }

    // MARK: Private

    private func double(_ key: String, _ fallback: Double) -> Double {
        defaults.object(forKey: key) == nil ? fallback : defaults.double(forKey: key)
    }

    private func bool(_ key: String, _ fallback: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
    }

    private func store(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: .prompterSettingsChanged, object: nil)
    }

    private static func encode(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? .white
        return "\(c.redComponent),\(c.greenComponent),\(c.blueComponent),\(c.alphaComponent)"
    }

    static let sampleScript = """
    Welcome to Ghost Prompter.

    This is a floating teleprompter for recording with Loom, Screen Studio, or any other screen recorder.

    Press Control-Option-Space to start and stop the scroll. That shortcut works from any app, even while you're recording.

    Drag this box anywhere on your screen. Drag its edges or corners to make it bigger or smaller. Scroll on it to move through your script by hand.

    Hover over the box to see the controls: play, speed, text size, and edit.

    To use your own script, click the pencil and paste your text, or drop a file right onto this box.

    [pause] Text in square brackets shows up as a yellow cue, like a reminder to pause or smile. Cues aren't counted as spoken words.

    That's it. Go make something great.
    """
}

/// Turns the plain script into the styled text the prompter draws.
enum ScriptStyler {
    static let cuePattern = try! NSRegularExpression(pattern: "\\[[^\\]\\n]{1,80}\\]")

    static func attributed(_ text: String, settings s: PrompterSettings) -> NSAttributedString {
        let size = CGFloat(s.fontSize)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = s.centerAligned ? .center : .left
        paragraph.lineHeightMultiple = CGFloat(s.lineSpacing)
        paragraph.paragraphSpacing = size * 0.45
        paragraph.lineBreakMode = .byWordWrapping

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.85)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)

        let result = NSMutableAttributedString(string: text, attributes: [
            .font: s.font(size: size),
            .foregroundColor: s.textColor,
            .paragraphStyle: paragraph,
            .shadow: shadow,
        ])
        let range = NSRange(location: 0, length: (text as NSString).length)
        for match in cuePattern.matches(in: text, range: range) {
            result.addAttributes([
                .foregroundColor: NSColor.systemYellow.withAlphaComponent(0.9),
                .font: s.font(size: size * 0.8, italic: true),
            ], range: match.range)
        }
        return result
    }

    /// Spoken words only: bracketed cues are skipped.
    static func wordCount(_ text: String) -> Int {
        let range = NSRange(location: 0, length: (text as NSString).length)
        let spoken = cuePattern.stringByReplacingMatches(in: text, range: range, withTemplate: " ")
        return spoken.split(whereSeparator: { $0.isWhitespace }).count
    }
}
