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
        case 49: c.togglePlay()            // space
        case 126: c.changeSpeed(by: 10)    // up
        case 125: c.changeSpeed(by: -10)   // down
        case 123: c.jump(lines: -3)        // left
        case 124: c.jump(lines: 3)         // right
        case 53: c.pause()                 // esc
        case 115: c.restart()              // home
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "r": c.restart()
            case "=", "+": c.changeFontSize(by: 2)
            case "-", "_": c.changeFontSize(by: -2)
            case "e": c.openEditor()
            default: super.keyDown(with: event)
            }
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

// MARK: - Hover control bar

final class ControlBar: NSVisualEffectView {
    let play = ControlBar.iconButton("play.fill", "Play / pause  (⌃⌥Space)")
    let restart = ControlBar.iconButton("backward.end.fill", "Back to the top  (⌃⌥R)")
    let slower = ControlBar.iconButton("minus", "Slower  (⌃⌥↓)")
    let speed = FirstMouseSlider(value: 140, minValue: PrompterSettings.wpmRange.lowerBound,
                                 maxValue: PrompterSettings.wpmRange.upperBound, target: nil, action: nil)
    let faster = ControlBar.iconButton("plus", "Faster  (⌃⌥↑)")
    let speedLabel = ControlBar.label(width: 58)
    let smaller = ControlBar.iconButton("textformat.size.smaller", "Smaller text")
    let larger = ControlBar.iconButton("textformat.size.larger", "Larger text")
    let timeLabel = ControlBar.label(width: 62)
    let capture = ControlBar.iconButton("eye.slash", "")
    let lock = ControlBar.iconButton("lock.open", "Lock in place and let clicks pass through to what's underneath  (unlock with ⌃⌥L or from the menu bar)")
    let edit = ControlBar.iconButton("square.and.pencil", "Edit script & settings  (⌃⌥E)")
    let close = ControlBar.iconButton("xmark", "Hide the prompter  (bring it back with ⌃⌥H or from the menu bar)")

    static func iconButton(_ symbol: String, _ tip: String) -> FirstMouseButton {
        let b = FirstMouseButton(image: symbolImage(symbol), target: nil, action: nil)
        b.isBordered = false
        b.imagePosition = .imageOnly
        b.contentTintColor = NSColor(white: 1, alpha: 0.92)
        b.toolTip = tip
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 26).isActive = true
        b.heightAnchor.constraint(equalToConstant: 26).isActive = true
        return b
    }

    static func label(width: CGFloat) -> PassthroughLabel {
        let l = PassthroughLabel(labelWithString: "")
        l.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        l.textColor = NSColor(white: 1, alpha: 0.78)
        l.alignment = .center
        l.lineBreakMode = .byClipping
        l.translatesAutoresizingMaskIntoConstraints = false
        l.widthAnchor.constraint(equalToConstant: width).isActive = true
        return l
    }

    init() {
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false

        speed.controlSize = .small
        speed.isContinuous = true
        speed.toolTip = "Scroll speed in words per minute"
        speed.translatesAutoresizingMaskIntoConstraints = false
        let preferred = speed.widthAnchor.constraint(equalToConstant: 110)
        preferred.priority = .defaultLow
        preferred.isActive = true
        speed.widthAnchor.constraint(greaterThanOrEqualToConstant: 70).isActive = true
        speed.widthAnchor.constraint(lessThanOrEqualToConstant: 140).isActive = true

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        // Let the box get narrower than the full bar: the stack then drops its
        // least important controls instead of forcing the window to stay wide.
        stack.setClippingResistancePriority(.defaultLow, for: .horizontal)
        stack.setViews([play, restart, slower, speed, faster, speedLabel, smaller, larger, timeLabel], in: .leading)
        stack.setViews([capture, lock, edit, close], in: .trailing)
        let priorities: [(NSView, Float)] = [(timeLabel, 300), (smaller, 400), (larger, 400),
                                             (speed, 450), (lock, 500), (capture, 550), (restart, 600)]
        for (view, p) in priorities {
            stack.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: p), for: view)
        }
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

// MARK: - Controller

final class PrompterController: NSObject {
    static let frameName = "GhostPrompterPanel"

    let panel = PrompterPanel(contentRect: NSRect(x: 0, y: 0, width: 680, height: 230))
    let root = PrompterRootView(frame: NSRect(x: 0, y: 0, width: 680, height: 230))
    let textView = PromptTextView(frame: .zero)
    private let marker = MarkerView()
    private let bar = ControlBar()
    private let countdownLabel = PassthroughLabel(labelWithString: "")
    private let placeholder = PassthroughLabel(wrappingLabelWithString: "")
    private let lockBadge = NSImageView()
    private let settings = PrompterSettings.shared

    var onOpenEditor: (() -> Void)?

    private(set) var isPlaying = false
    private(set) var isLocked = false
    var isCountingDown: Bool { countdownTimer != nil }
    var isVisible: Bool { panel.isVisible }

    private var displayLink: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var lastStatusRefresh: CFTimeInterval = 0
    private var countdownTimer: Timer?
    private var countdownRemaining = 0
    private var hovering = false
    private var barHideWork: DispatchWorkItem?
    private var wordCount = 0
    private var styleSignature = ""

    override init() {
        super.init()
        buildViews()
        if !panel.setFrameUsingName(Self.frameName) || !isOnScreen(panel.frame) {
            placeUnderCamera(animate: false)
        }
        panel.setFrameAutosaveName(Self.frameName)
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(settingsDidChange), name: .prompterSettingsChanged, object: nil)
        nc.addObserver(self, selector: #selector(scriptDidChange), name: .prompterScriptChanged, object: nil)
        applySettings()
    }

    private func buildViews() {
        root.controller = self
        panel.contentView = root
        panel.initialFirstResponder = root
        panel.makeFirstResponder(root)

        for view in [textView, marker] as [NSView] {
            view.frame = root.bounds
            view.autoresizingMask = [.width, .height]
            root.addSubview(view)
        }
        textView.onLayoutChange = { [weak self] in self?.refreshStatus() }

        placeholder.stringValue = "Your script is empty.\nHover here and click the pencil, or drop a text file onto this box."
        placeholder.alignment = .center
        placeholder.font = .systemFont(ofSize: 15, weight: .medium)
        placeholder.textColor = NSColor(white: 1, alpha: 0.7)
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(placeholder)

        countdownLabel.font = .monospacedDigitSystemFont(ofSize: 64, weight: .bold)
        countdownLabel.textColor = .white
        countdownLabel.alignment = .center
        countdownLabel.isHidden = true
        countdownLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(countdownLabel)

        lockBadge.image = symbolImage("lock.fill", size: 11)
        lockBadge.contentTintColor = NSColor(white: 1, alpha: 0.55)
        lockBadge.isHidden = true
        lockBadge.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(lockBadge)

        root.addSubview(bar)
        NSLayoutConstraint.activate([
            placeholder.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: -10),
            placeholder.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -60),
            countdownLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            countdownLabel.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            lockBadge.topAnchor.constraint(equalTo: root.topAnchor, constant: 9),
            lockBadge.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -8),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
            bar.heightAnchor.constraint(equalToConstant: 32),
        ])

        wire(bar.play, #selector(togglePlay))
        wire(bar.restart, #selector(restart))
        wire(bar.slower, #selector(slowerAction))
        wire(bar.faster, #selector(fasterAction))
        wire(bar.speed, #selector(speedSliderMoved(_:)))
        wire(bar.smaller, #selector(smallerText))
        wire(bar.larger, #selector(largerText))
        wire(bar.capture, #selector(toggleHiddenFromCapture))
        wire(bar.lock, #selector(lockAction))
        wire(bar.edit, #selector(openEditor))
        wire(bar.close, #selector(hide))
    }

    private func wire(_ control: NSControl, _ action: Selector) {
        control.target = self
        control.action = action
    }

    // MARK: Showing

    @objc func show() {
        panel.orderFrontRegardless()
        flashControls()
    }

    @objc func hide() { panel.orderOut(nil) }

    func toggleVisible() { isVisible ? hide() : show() }

    @objc func openEditor() { onOpenEditor?() }

    // MARK: Playback

    @objc func togglePlay() {
        (isPlaying || isCountingDown) ? pause() : play()
    }

    func play() {
        guard textView.storage.length > 0 else { return }
        if textView.offset >= textView.maxOffset - 0.5 { textView.offset = 0 }
        let seconds = settings.countdownSeconds
        if seconds > 0 && textView.offset < 1 {
            startCountdown(seconds)
        } else {
            startScrolling()
        }
    }

    func pause() {
        cancelCountdown()
        isPlaying = false
        displayLink?.isPaused = true
        refreshControls()
    }

    @objc func restart() {
        pause()
        textView.offset = 0
        refreshStatus()
    }

    func jump(lines: Int) {
        scrub(by: CGFloat(lines) * textView.lineHeight)
    }

    func scrub(by delta: CGFloat) {
        textView.offset = (textView.offset + delta).clamped(to: 0...textView.maxOffset)
        refreshStatus()
    }

    private func startScrolling() {
        cancelCountdown()
        isPlaying = true
        lastTick = CACurrentMediaTime()
        if displayLink == nil {
            let link = textView.displayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        displayLink?.isPaused = false
        refreshControls()
        if !hovering { scheduleControlsHide(after: 0.8) }
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let dt = min(0.1, max(0, now - lastTick))
        lastTick = now
        guard isPlaying else { return }
        let next = textView.offset + pixelsPerSecond * CGFloat(dt)
        if next >= textView.maxOffset {
            textView.offset = textView.maxOffset
            pause()
            return
        }
        textView.offset = next
        if now - lastStatusRefresh > 0.25 {
            lastStatusRefresh = now
            refreshStatus()
        }
    }

    /// Speed is set in words per minute, so it stays the same when you change
    /// the text size or the width of the box.
    private var pixelsPerSecond: CGFloat {
        guard wordCount > 0 else { return 0 }
        let pixelsPerWord = max(textView.contentHeight, textView.lineHeight) / CGFloat(wordCount)
        return CGFloat(settings.wpm) / 60 * pixelsPerWord
    }

    // MARK: Countdown

    private func startCountdown(_ seconds: Int) {
        cancelCountdown()
        countdownRemaining = seconds
        countdownLabel.stringValue = "\(seconds)"
        countdownLabel.isHidden = false
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(countdownStep),
                          userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        countdownTimer = timer
        refreshControls()
    }

    @objc private func countdownStep() {
        countdownRemaining -= 1
        if countdownRemaining <= 0 {
            startScrolling()
        } else {
            countdownLabel.stringValue = "\(countdownRemaining)"
        }
    }

    private func cancelCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdownLabel.isHidden = true
    }

    // MARK: Speed, size, options

    func changeSpeed(by delta: Double) {
        settings.wpm = ((settings.wpm + delta) / 5).rounded() * 5
    }

    @objc private func slowerAction() { changeSpeed(by: -10) }
    @objc private func fasterAction() { changeSpeed(by: 10) }

    @objc private func speedSliderMoved(_ sender: NSSlider) {
        settings.wpm = (sender.doubleValue / 5).rounded() * 5
    }

    func changeFontSize(by delta: Double) {
        settings.fontSize = (settings.fontSize + delta).rounded()
    }

    @objc private func smallerText() { changeFontSize(by: -2) }
    @objc private func largerText() { changeFontSize(by: 2) }

    @objc func toggleHiddenFromCapture() {
        settings.hiddenFromCapture.toggle()
    }

    func setLocked(_ locked: Bool) {
        isLocked = locked
        panel.ignoresMouseEvents = locked
        lockBadge.isHidden = !locked
        if locked {
            hovering = false
            hideControls()
        } else {
            flashControls()
        }
    }

    func toggleLock() { setLocked(!isLocked) }
    @objc private func lockAction() { setLocked(true) }

    // MARK: Loading

    func loadFile(_ url: URL) {
        do {
            load(text: try FileLoader.loadText(from: url))
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Couldn't open “\(url.lastPathComponent)”"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    func load(text: String) {
        pause()
        settings.script = FileLoader.normalize(text)
        reloadScript(keepPosition: false)
        show()
    }

    // MARK: Settings

    @objc private func settingsDidChange() { applySettings() }
    @objc private func scriptDidChange() { reloadScript(keepPosition: true) }

    private func applySettings() {
        root.backgroundOpacity = CGFloat(settings.backgroundOpacity)
        textView.markerFraction = CGFloat(settings.markerPosition)
        marker.fraction = CGFloat(settings.markerPosition)
        marker.isHidden = !settings.showMarker
        textView.fadeEnabled = settings.fadeEdges
        panel.sharingType = settings.hiddenFromCapture ? .none : .readOnly
        let signature = settings.styleSignature
        if signature != styleSignature {
            styleSignature = signature
            reloadScript(keepPosition: true)
        }
        refreshControls()
    }

    private func reloadScript(keepPosition: Bool) {
        let text = settings.script
        wordCount = ScriptStyler.wordCount(text)
        textView.setAttributedText(ScriptStyler.attributed(text, settings: settings), keepPosition: keepPosition)
        placeholder.isHidden = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        refreshStatus()
    }

    private func refreshControls() {
        let active = isPlaying || isCountingDown
        bar.play.image = symbolImage(active ? "pause.fill" : "play.fill")
        bar.speed.doubleValue = settings.wpm
        bar.speedLabel.stringValue = "\(Int(settings.wpm)) wpm"
        let hidden = settings.hiddenFromCapture
        bar.capture.image = symbolImage(hidden ? "eye.slash" : "eye")
        bar.capture.contentTintColor = hidden ? NSColor(white: 1, alpha: 0.92) : .systemOrange
        bar.capture.toolTip = hidden
            ? "Asking macOS to keep this out of screen recordings (click to turn off). Always do a quick test recording."
            : "Not hidden from screen recordings (click to turn hiding back on)"
        refreshStatus()
    }

    private func refreshStatus() {
        let speed = pixelsPerSecond
        guard speed > 0 else { bar.timeLabel.stringValue = ""; return }
        let remaining = Double(max(0, textView.maxOffset - textView.offset) / speed)
        bar.timeLabel.stringValue = "\(Self.format(remaining)) left"
    }

    static func format(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: Hover controls

    func setHovering(_ isHovering: Bool) {
        hovering = isHovering
        if isHovering { showControls() } else { scheduleControlsHide(after: 0.6) }
    }

    private func showControls() {
        barHideWork?.cancel()
        guard !isLocked else { return }
        if bar.isHidden {
            bar.alphaValue = 0
            bar.isHidden = false
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            bar.animator().alphaValue = 1
        }
    }

    private func scheduleControlsHide(after delay: TimeInterval) {
        barHideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.hovering else { return }
            self.hideControls()
        }
        barHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func hideControls() {
        barHideWork?.cancel()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            bar.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, !self.hovering, self.bar.alphaValue < 0.01 else { return }
            self.bar.isHidden = true
        })
    }

    private func flashControls() {
        showControls()
        if !hovering { scheduleControlsHide(after: 3.5) }
    }

    /// Used by the --snapshot self-check.
    func revealControlsForSnapshot() {
        barHideWork?.cancel()
        hovering = true
        bar.isHidden = false
        bar.alphaValue = 1
    }

    // MARK: Position & size

    func placeUnderCamera(animate: Bool = true) {
        let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
            ?? panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        let visible = screen.visibleFrame
        var f = panel.frame
        f.size.width = min(f.width, visible.width - 40)
        f.origin.x = (screen.frame.midX - f.width / 2).rounded()
        f.origin.y = visible.maxY - f.height - 6
        panel.setFrame(f, display: true, animate: animate)
    }

    /// Resizes while keeping the top edge and the horizontal center in place.
    func setSize(_ size: NSSize) {
        let f = panel.frame
        let newFrame = NSRect(x: (f.midX - size.width / 2).rounded(), y: f.maxY - size.height,
                              width: size.width, height: size.height)
        panel.setFrame(newFrame, display: true, animate: true)
    }

    private func isOnScreen(_ frame: NSRect) -> Bool {
        NSScreen.screens.contains { $0.frame.intersects(frame) }
    }
}
