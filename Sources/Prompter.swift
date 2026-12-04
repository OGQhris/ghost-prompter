import AppKit
import QuartzCore

// MARK: - Small helpers

/// A label that never swallows clicks, so drags and clicks reach the box behind it.
final class PassthroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Controls that respond on the first click even though the prompter never takes focus.
final class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class FirstMouseSlider: NSSlider {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

func symbolImage(_ name: String, size: CGFloat = 13, weight: NSFont.Weight = .semibold) -> NSImage {
    let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        ?? NSImage(systemSymbolName: "questionmark", accessibilityDescription: nil)
        ?? NSImage()
    return base.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight)) ?? base
}

// MARK: - Panel

/// A borderless floating panel that sits above other windows (and full-screen apps)
/// without stealing focus from the app being recorded.
final class PrompterPanel: NSPanel {
    convenience init(contentRect: NSRect) {
        self.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel],
                  backing: .buffered, defer: false)
        sharingType = .none // set before the window is ever shown
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = false // moved by our own drag code
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        minSize = NSSize(width: 260, height: 110)
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - Scrolling text

final class PromptTextView: NSView {
    let storage = NSTextStorage()
    let layoutManager = NSLayoutManager()
    let container = NSTextContainer(size: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
    private let fadeMask = CAGradientLayer()

    let horizontalPadding: CGFloat = 28
    var markerFraction: CGFloat = 0.3 { didSet { needsDisplay = true } }
    var offset: CGFloat = 0 { didSet { if offset != oldValue { needsDisplay = true } } }
    var fadeEnabled = true { didSet { updateFadeMask() } }
    private(set) var contentHeight: CGFloat = 0
    private(set) var lineHeight: CGFloat = 36
    var onLayoutChange: (() -> Void)?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        updateContainerWidth()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var markerY: CGFloat { (bounds.height * markerFraction).rounded() }
    var maxOffset: CGFloat { max(0, contentHeight - lineHeight) }

    private var textOrigin: NSPoint {
        let scale = window?.backingScaleFactor ?? 2
        let y = markerY - lineHeight / 2 - offset
        return NSPoint(x: horizontalPadding, y: (y * scale).rounded() / scale)
    }

    func setAttributedText(_ text: NSAttributedString, keepPosition: Bool) {
        let anchor = keepPosition ? anchorCharacterIndex() : nil
        storage.setAttributedString(text)
        if !keepPosition { offset = 0 }
        relayout(anchor: anchor)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - frame.width) > 0.5
        let anchor = widthChanged ? anchorCharacterIndex() : nil
        super.setFrameSize(newSize)
        if widthChanged {
            updateContainerWidth()
            relayout(anchor: anchor)
        }
        updateFadeMask()
    }

    private func updateContainerWidth() {
        container.size = NSSize(width: max(40, bounds.width - horizontalPadding * 2),
                                height: CGFloat.greatestFiniteMagnitude)
    }

    private func relayout(anchor: Int?) {
        guard container.layoutManager != nil else { return }
        layoutManager.ensureLayout(for: container)
        contentHeight = ceil(layoutManager.usedRect(for: container).height)
        if storage.length > 0 {
            lineHeight = max(1, layoutManager.lineFragmentUsedRect(forGlyphAt: 0, effectiveRange: nil).height)
        }
        if let anchor { offset = lineTop(forCharacter: anchor) }
        offset = offset.clamped(to: 0...maxOffset)
        needsDisplay = true
        onLayoutChange?()
    }

    /// The character currently sitting on the reading line, so the reading spot
    /// survives resizing and font changes.
    func anchorCharacterIndex() -> Int? {
        guard storage.length > 0, container.layoutManager != nil else { return nil }
        let glyph = layoutManager.glyphIndex(for: NSPoint(x: 1, y: offset + lineHeight / 2), in: container)
        return layoutManager.characterIndexForGlyph(at: glyph)
    }

    private func lineTop(forCharacter index: Int) -> CGFloat {
        guard storage.length > 0 else { return 0 }
        let glyph = layoutManager.glyphIndexForCharacter(at: min(index, storage.length - 1))
        return layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
    }

    /// The scroll offset that puts this character's line on the reading line,
    /// moved along in proportion to how far through the line the character is.
    func offset(forCharacter index: Int) -> CGFloat {
        guard storage.length > 0, container.layoutManager != nil else { return 0 }
        let glyph = layoutManager.glyphIndexForCharacter(at: min(index, storage.length - 1))
        var lineGlyphs = NSRange()
        let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &lineGlyphs)
        let used = layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        let progress = CGFloat(glyph - lineGlyphs.location) / CGFloat(max(1, lineGlyphs.length))
        return line.minY + progress * used.height
    }

    /// The text of the line currently on the reading line (used by the self-check).
    func lineAtReadingLine() -> String {
        guard let index = anchorCharacterIndex() else { return "" }
        let glyph = layoutManager.glyphIndexForCharacter(at: index)
        var lineGlyphs = NSRange()
        layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &lineGlyphs)
        let chars = layoutManager.characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil)
        return (storage.string as NSString).substring(with: chars).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard storage.length > 0 else { return }
        let origin = textOrigin
        let visible = NSRect(x: 0, y: dirtyRect.minY - origin.y, width: container.size.width, height: dirtyRect.height)
        let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: container)
        guard glyphs.length > 0 else { return }
        layoutManager.drawBackground(forGlyphRange: glyphs, at: origin)
        layoutManager.drawGlyphs(forGlyphRange: glyphs, at: origin)
    }

    private func updateFadeMask() {
        guard let layer else { return }
        guard fadeEnabled, bounds.height > 0 else { layer.mask = nil; return }
        let fade = min(bounds.height * 0.2, 56) / bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fadeMask.frame = layer.bounds
        fadeMask.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        fadeMask.locations = [0, NSNumber(value: Double(fade)), NSNumber(value: Double(1 - fade)), 1]
        layer.mask = fadeMask
        CATransaction.commit()
    }
}

/// The two small arrows that mark the line to read.
final class MarkerView: NSView {
    var fraction: CGFloat = 0.3 { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let y = (bounds.height * fraction).rounded()
        let w = bounds.width
        NSColor.systemYellow.withAlphaComponent(0.9).setFill()
        for (outer, inner) in [(CGFloat(8), CGFloat(17)), (w - 8, w - 17)] {
            let arrow = NSBezierPath()
            arrow.move(to: NSPoint(x: outer, y: y - 7))
            arrow.line(to: NSPoint(x: inner, y: y))
            arrow.line(to: NSPoint(x: outer, y: y + 7))
            arrow.close()
            arrow.fill()
        }
    }
}

// MARK: - Root view: background, drag to move, edges to resize, scroll, keys, drops

final class PrompterRootView: NSView {
    weak var controller: PrompterController?
    var backgroundOpacity: CGFloat = 0.78 {
        didSet { needsDisplay = true; window?.invalidateShadow() }
    }
    private let cornerRadius: CGFloat = 16

    private struct Edges: OptionSet {
        let rawValue: Int
        static let left = Edges(rawValue: 1)
        static let right = Edges(rawValue: 2)
        static let top = Edges(rawValue: 4)
        static let bottom = Edges(rawValue: 8)
    }

    private enum Gesture { case idle, move, resize(Edges) }
    private var gesture: Gesture = .idle
    private var startMouse = NSPoint.zero
    private var startFrame = NSRect.zero
    private var dragged = false
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, .string])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: cornerRadius, yRadius: cornerRadius)
        NSColor(calibratedWhite: 0.05, alpha: backgroundOpacity).setFill()
        path.fill()
        NSColor(white: 1, alpha: 0.10).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    // Edges

    private func edges(at p: NSPoint) -> Edges {
        let edge: CGFloat = 7, corner: CGFloat = 16
        let nearLeft = p.x < corner, nearRight = p.x > bounds.width - corner
        let nearBottom = p.y < corner, nearTop = p.y > bounds.height - corner
        var e: Edges = []
        if (nearLeft || nearRight) && (nearBottom || nearTop) {
            e.insert(nearLeft ? .left : .right)
            e.insert(nearBottom ? .bottom : .top)
            return e
        }
        if p.x < edge { e.insert(.left) } else if p.x > bounds.width - edge { e.insert(.right) }
        if p.y < edge { e.insert(.bottom) } else if p.y > bounds.height - edge { e.insert(.top) }
        return e
    }

    private func cursor(for e: Edges) -> NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition
            switch e {
            case [.left, .top]: position = .topLeft
            case [.right, .top]: position = .topRight
            case [.left, .bottom]: position = .bottomLeft
            case [.right, .bottom]: position = .bottomRight
            case [.left]: position = .left
            case [.right]: position = .right
            case [.top]: position = .top
            default: position = .bottom
            }
            return NSCursor.frameResize(position: position, directions: .all)
        }
        if e == .left || e == .right { return .resizeLeftRight }
        if e == .top || e == .bottom { return .resizeUpDown }
        return .crosshair
    }

    // Hover tracking

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { controller?.setHovering(true) }

    override func mouseExited(with event: NSEvent) {
        controller?.setHovering(false)
        NSCursor.arrow.set()
    }

    override func mouseMoved(with event: NSEvent) {
        guard case .idle = gesture else { return }
        let e = edges(at: convert(event.locationInWindow, from: nil))
        (e.isEmpty ? NSCursor.arrow : cursor(for: e)).set()
    }

    // Drag to move / resize, click to play-pause

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        startMouse = NSEvent.mouseLocation
        startFrame = window.frame
        dragged = false
        let e = edges(at: convert(event.locationInWindow, from: nil))
        gesture = e.isEmpty ? .move : .resize(e)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - startMouse.x, dy = mouse.y - startMouse.y
        if !dragged && hypot(dx, dy) < 3 { return }
        dragged = true
        switch gesture {
        case .move:
            window.setFrameOrigin(NSPoint(x: startFrame.minX + dx, y: startFrame.minY + dy))
        case .resize(let e):
            var f = startFrame
            let minW = window.minSize.width, minH = window.minSize.height
            if e.contains(.right) { f.size.width = max(minW, startFrame.width + dx) }
            if e.contains(.left) {
                let w = max(minW, startFrame.width - dx)
                f.origin.x = startFrame.maxX - w
                f.size.width = w
            }
            if e.contains(.top) { f.size.height = max(minH, startFrame.height + dy) }
            if e.contains(.bottom) {
                let h = max(minH, startFrame.height - dy)
                f.origin.y = startFrame.maxY - h
                f.size.height = h
            }
            window.setFrame(f, display: true)
        case .idle:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        if case .move = gesture, !dragged { controller?.togglePlay() }
        if case .resize = gesture { window?.invalidateShadow() }
        gesture = .idle
    }

    // Scroll to scrub through the script

    override func scrollWheel(with event: NSEvent) {
        var dy = event.scrollingDeltaY
        if !event.hasPreciseScrollingDeltas { dy *= 18 }
        controller?.scrub(by: -dy)
    }

    // Keys (when the prompter has been clicked)

    override func keyDown(with event: NSEvent) {
        guard let c = controller else { return super.keyDown(with: event) }
        switch Int(event.keyCode) {
        case 49: c.togglePlay()                                 // space
        case 126: if !event.isARepeat { c.beginNudge(-1) }      // up: nudge back (hold to keep going)
        case 125: if !event.isARepeat { c.beginNudge(1) }       // down: nudge ahead
        case 123: c.changeSpeed(by: -10)                        // left: slower
        case 124: c.changeSpeed(by: 10)                         // right: faster
        case 53: c.pause()                                      // esc
        case 115: c.restart()                                   // home
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "r": c.restart()
            case "v": c.toggleFollowVoice()
            case "=", "+": c.changeFontSize(by: 2)
            case "-", "_": c.changeFontSize(by: -2)
            case "e": c.openEditor()
            default: super.keyDown(with: event)
            }
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 126 || event.keyCode == 125 {
            controller?.endNudge()
        } else {
            super.keyUp(with: event)
        }
    }

    // Drop a file (or text) onto the box to load it

    private func fileURL(from info: NSDraggingInfo) -> URL? {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls?.first
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let ok = fileURL(from: sender) != nil || sender.draggingPasteboard.string(forType: .string) != nil
        return ok ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let url = fileURL(from: sender) {
            controller?.loadFile(url)
            return true
        }
        if let text = sender.draggingPasteboard.string(forType: .string),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            controller?.load(text: text)
            return true
        }
        return false
    }
}

