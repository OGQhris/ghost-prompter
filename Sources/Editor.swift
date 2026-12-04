import AppKit

/// Lets controls and menu items call a closure.
final class ClosureTarget: NSObject {
    private let handler: (Any?) -> Void
    init(_ handler: @escaping (Any?) -> Void) { self.handler = handler }
    @objc func fire(_ sender: Any?) { handler(sender) }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Plain-text script editor that also accepts files dropped onto it.
final class ScriptTextView: NSTextView {
    var onFileDrop: ((URL) -> Void)?

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + [.fileURL]
    }

    private func fileURL(_ info: NSDraggingInfo) -> URL? {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls?.first
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileURL(sender) != nil ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileURL(sender) != nil ? .copy : super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let url = fileURL(sender) {
            onFileDrop?(url)
            return true
        }
        return super.performDragOperation(sender)
    }
}

final class EditorWindowController: NSWindowController, NSWindowDelegate, NSTextViewDelegate {
    private let settings = PrompterSettings.shared
    private let prompter: PrompterController
    var onOpenFile: (() -> Void)?

    private var targets: [ClosureTarget] = []
    private let textView = ScriptTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
    private let statsLabel = NSTextField(labelWithString: "")
    private var pushWork: DispatchWorkItem?
    private var suppressEcho = false

    private let speedSlider = NSSlider(value: 140, minValue: PrompterSettings.wpmRange.lowerBound,
                                       maxValue: PrompterSettings.wpmRange.upperBound, target: nil, action: nil)
    private let speedValue = EditorWindowController.valueLabel()
    private let sizeSlider = NSSlider(value: 30, minValue: PrompterSettings.fontSizeRange.lowerBound,
                                      maxValue: PrompterSettings.fontSizeRange.upperBound, target: nil, action: nil)
    private let sizeValue = EditorWindowController.valueLabel()
    private let fontPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let spacingSlider = NSSlider(value: 1.25, minValue: PrompterSettings.lineSpacingRange.lowerBound,
                                         maxValue: PrompterSettings.lineSpacingRange.upperBound, target: nil, action: nil)
    private let spacingValue = EditorWindowController.valueLabel()
    private let alignControl = NSSegmentedControl(labels: ["Left", "Center"], trackingMode: .selectOne,
                                                  target: nil, action: nil)
    private let colorWell = NSColorWell(style: .minimal)
    private let bgSlider = NSSlider(value: 78, minValue: 10, maxValue: 100, target: nil, action: nil)
    private let bgValue = EditorWindowController.valueLabel()
    private let markerSlider = NSSlider(value: 30, minValue: 10, maxValue: 80, target: nil, action: nil)
    private let markerValue = EditorWindowController.valueLabel()
    private let markerCheck = NSButton(checkboxWithTitle: "Show reading-line arrows", target: nil, action: nil)
    private let fadeCheck = NSButton(checkboxWithTitle: "Fade text at top and bottom", target: nil, action: nil)
    private let countdownPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let hideCheck = NSButton(checkboxWithTitle: "Hide from screen recordings", target: nil, action: nil)
    private let scrollModeControl = NSSegmentedControl(labels: ["Fixed speed", "Follow my voice"],
                                                       trackingMode: .selectOne, target: nil, action: nil)
    private let nudgePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private var voiceNote: NSTextField!
    private var recorders: [HotKeyAction: ShortcutRecorder] = [:]

    init(prompter: PrompterController) {
        self.prompter = prompter
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Ghost Prompter: Script & Settings"
        window.minSize = NSSize(width: 820, height: 560)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildUI()
        if !window.setFrameUsingName("GhostPrompterEditor") { window.center() }
        window.setFrameAutosaveName("GhostPrompterEditor")

        textView.string = settings.script
        refreshControls()
        refreshStats()

        refreshShortcuts()

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(settingsDidChange), name: .prompterSettingsChanged, object: nil)
        nc.addObserver(self, selector: #selector(scriptDidChange), name: .prompterScriptChanged, object: nil)
        nc.addObserver(self, selector: #selector(refreshShortcuts), name: .prompterShortcutsChanged, object: nil)
        nc.addObserver(self, selector: #selector(refreshShortcuts), name: .prompterHotKeysRegistered, object: nil)
    }

    // Never leave global shortcuts paused because a recorder was mid-recording.
    func windowDidResignKey(_ notification: Notification) {
        recorders.values.forEach { $0.stop() }
    }

    func windowWillClose(_ notification: Notification) {
        recorders.values.forEach { $0.stop() }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func present() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(textView)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Building the window

    private func buildUI() {
        guard let window else { return }
        let content = NSView()
        window.contentView = content

        // Settings sidebar on the right
        let sidebar = NSVisualEffectView()
        sidebar.material = .sidebar
        sidebar.blendingMode = .behindWindow
        sidebar.state = .followsWindowActiveState
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(sidebar)

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(divider)

        let sideScroll = NSScrollView()
        sideScroll.translatesAutoresizingMaskIntoConstraints = false
        sideScroll.drawsBackground = false
        sideScroll.hasVerticalScroller = true
        sideScroll.autohidesScrollers = true
        sidebar.addSubview(sideScroll)

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        sideScroll.documentView = doc

        let sideStack = NSStackView()
        sideStack.orientation = .vertical
        sideStack.alignment = .leading
        sideStack.spacing = 14
        sideStack.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(sideStack)

        let placeButton = pushButton("Place Under Camera", symbol: "camera") { [weak self] in
            self?.prompter.show()
            self?.prompter.placeUnderCamera()
        }
        let resetButton = pushButton("Reset", symbol: "arrow.counterclockwise") { [weak self] in
            self?.settings.resetToDefaults()
        }
        let buttonRow = NSStackView(views: [placeButton, resetButton])
        buttonRow.spacing = 8

        voiceNote = wrappingNote("Follow my voice listens through your mic and keeps the line you're reading on the reading line. It moves as fast as you talk, stops when you stop, and waits while you go off-script. Speech is recognized on your Mac.")

        let resetShortcutsButton = pushButton("Reset Shortcuts", symbol: "arrow.counterclockwise") { [weak self] in
            self?.settings.resetShortcuts()
        }
        let shortcutHint = wrappingNote("Click a shortcut, then press the new keys. Delete clears it, Esc cancels. F-keys and Page Up / Page Down work on their own, so a presentation clicker works too. Other keys need ⌃, ⌥ or ⌘. Hold a nudge shortcut to keep scrolling.")

        sideStack.addArrangedSubview(sectionTitle("Prompter"))
        sideStack.addArrangedSubview(buildSettingsGrid())
        sideStack.addArrangedSubview(voiceNote)
        sideStack.addArrangedSubview(buttonRow)
        sideStack.setCustomSpacing(22, after: buttonRow)
        sideStack.addArrangedSubview(sectionTitle("Shortcuts (work in any app)"))
        sideStack.addArrangedSubview(buildShortcutsGrid())
        sideStack.addArrangedSubview(shortcutHint)
        sideStack.addArrangedSubview(resetShortcutsButton)
        sideStack.setCustomSpacing(22, after: resetShortcutsButton)
        let tips = wrappingNote("""
        On the prompter: drag to move it, drag an edge or corner to resize it, scroll to move through the text, click to play or pause. Drop a file onto it to load it.

        Before an important take, make a 5-second test recording to check whether the prompter shows up. If it does, record a single window or a custom area and keep the prompter outside it, or put the prompter on a second screen.
        """)
        sideStack.addArrangedSubview(tips)

        // Script editor on the left
        let openButton = pushButton("Open File…", symbol: "doc") { [weak self] in self?.onOpenFile?() }
        let pasteButton = pushButton("Paste from Clipboard", symbol: "doc.on.clipboard") { [weak self] in
            self?.pasteFromClipboard()
        }
        let clearButton = pushButton("Clear", symbol: "trash") { [weak self] in
            guard let self else { return }
            self.textView.string = ""
            self.pushScript(now: true)
        }
        let playButton = pushButton("Play from Top", symbol: "play.fill") { [weak self] in
            guard let self else { return }
            self.pushScript(now: true)
            self.prompter.show()
            self.prompter.restart()
            self.prompter.play()
        }
        let topRow = NSStackView()
        topRow.orientation = .horizontal
        topRow.spacing = 8
        topRow.translatesAutoresizingMaskIntoConstraints = false
        topRow.setViews([openButton, pasteButton, clearButton], in: .leading)
        topRow.setViews([playButton], in: .trailing)
        content.addSubview(topRow)

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 8
        scroll.layer?.borderWidth = 1
        scroll.layer?.borderColor = NSColor.separatorColor.cgColor
        content.addSubview(scroll)

        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.font = .systemFont(ofSize: 16)
        textView.textContainerInset = NSSize(width: 14, height: 14)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.delegate = self
        textView.onFileDrop = { [weak self] url in self?.prompter.loadFile(url) }
        scroll.documentView = textView

        statsLabel.font = .systemFont(ofSize: 12)
        statsLabel.textColor = .secondaryLabelColor
        statsLabel.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(statsLabel)

        NSLayoutConstraint.activate([
            sidebar.topAnchor.constraint(equalTo: content.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            sidebar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 350),
            divider.topAnchor.constraint(equalTo: content.topAnchor),
            divider.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            divider.trailingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),

            sideScroll.topAnchor.constraint(equalTo: sidebar.topAnchor),
            sideScroll.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
            sideScroll.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            sideScroll.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            doc.leadingAnchor.constraint(equalTo: sideScroll.contentView.leadingAnchor),
            doc.topAnchor.constraint(equalTo: sideScroll.contentView.topAnchor),
            doc.widthAnchor.constraint(equalTo: sideScroll.contentView.widthAnchor),
            sideStack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 18),
            sideStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 18),
            sideStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -18),
            doc.bottomAnchor.constraint(equalTo: sideStack.bottomAnchor, constant: 18),
            tips.widthAnchor.constraint(equalTo: sideStack.widthAnchor),
            voiceNote.widthAnchor.constraint(equalTo: sideStack.widthAnchor),
            shortcutHint.widthAnchor.constraint(equalTo: sideStack.widthAnchor),

            topRow.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            topRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            topRow.trailingAnchor.constraint(equalTo: divider.leadingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: divider.leadingAnchor, constant: -16),
            scroll.bottomAnchor.constraint(equalTo: statsLabel.topAnchor, constant: -8),
            statsLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
            statsLabel.trailingAnchor.constraint(lessThanOrEqualTo: divider.leadingAnchor, constant: -16),
            statsLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
        ])
    }

    private func buildSettingsGrid() -> NSGridView {
        bind(speedSlider) { [weak self] c in
            self?.settings.wpm = (c.doubleValue / 5).rounded() * 5
        }
        bind(sizeSlider) { [weak self] c in self?.settings.fontSize = c.doubleValue.rounded() }
        fontPopup.addItems(withTitles: FontStyle.allCases.map(\.rawValue))
        bind(fontPopup) { [weak self] c in
            guard let title = (c as? NSPopUpButton)?.titleOfSelectedItem, let style = FontStyle(rawValue: title) else { return }
            self?.settings.fontStyle = style
        }
        bind(spacingSlider) { [weak self] c in
            self?.settings.lineSpacing = (c.doubleValue * 20).rounded() / 20
        }
        bind(alignControl) { [weak self] c in
            self?.settings.centerAligned = (c as? NSSegmentedControl)?.selectedSegment == 1
        }
        bind(colorWell) { [weak self] c in
            guard let well = c as? NSColorWell else { return }
            self?.settings.textColor = well.color
        }
        bind(bgSlider) { [weak self] c in self?.settings.backgroundOpacity = c.doubleValue.rounded() / 100 }
        bind(markerSlider) { [weak self] c in self?.settings.markerPosition = c.doubleValue.rounded() / 100 }
        bind(markerCheck) { [weak self] c in self?.settings.showMarker = (c as? NSButton)?.state == .on }
        bind(fadeCheck) { [weak self] c in self?.settings.fadeEdges = (c as? NSButton)?.state == .on }
        for (title, seconds) in [("Off", 0), ("3 seconds", 3), ("5 seconds", 5)] {
            countdownPopup.addItem(withTitle: title)
            countdownPopup.lastItem?.tag = seconds
        }
        bind(countdownPopup) { [weak self] c in
            self?.settings.countdownSeconds = (c as? NSPopUpButton)?.selectedTag() ?? 0
        }
        bind(hideCheck) { [weak self] c in self?.settings.hiddenFromCapture = (c as? NSButton)?.state == .on }
        bind(scrollModeControl) { [weak self] c in
            self?.settings.followVoice = (c as? NSSegmentedControl)?.selectedSegment == 1
        }
        scrollModeControl.controlSize = .small
        for lines in [1, 2, 3, 4, 6] {
            nudgePopup.addItem(withTitle: lines == 1 ? "1 line" : "\(lines) lines")
            nudgePopup.lastItem?.tag = lines
        }
        nudgePopup.controlSize = .small
        bind(nudgePopup) { [weak self] c in
            self?.settings.nudgeLines = (c as? NSPopUpButton)?.selectedTag() ?? 2
        }
        hideCheck.toolTip = "Asks macOS to leave the prompter out of screenshots and recordings. Some recorders on recent macOS versions ignore this, so do a quick test recording first."

        for slider in [speedSlider, sizeSlider, spacingSlider, bgSlider, markerSlider] {
            slider.isContinuous = true
            slider.controlSize = .small
            slider.translatesAutoresizingMaskIntoConstraints = false
            slider.widthAnchor.constraint(equalToConstant: 140).isActive = true
        }
        fontPopup.controlSize = .small
        countdownPopup.controlSize = .small
        alignControl.controlSize = .small

        let empty = NSGridCell.emptyContentView
        let grid = NSGridView(views: [
            [rowLabel("Scrolling"), scrollModeControl],
            [rowLabel("Speed"), sliderRow(speedSlider, speedValue)],
            [rowLabel("Nudge by"), nudgePopup],
            [rowLabel("Text size"), sliderRow(sizeSlider, sizeValue)],
            [rowLabel("Font"), fontPopup],
            [rowLabel("Line spacing"), sliderRow(spacingSlider, spacingValue)],
            [rowLabel("Alignment"), alignControl],
            [rowLabel("Text color"), colorWell],
            [rowLabel("Background"), sliderRow(bgSlider, bgValue)],
            [rowLabel("Reading line"), sliderRow(markerSlider, markerValue)],
            [empty, markerCheck],
            [empty, fadeCheck],
            [rowLabel("Countdown"), countdownPopup],
            [empty, hideCheck],
        ])
        grid.rowSpacing = 10
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .none
        for i in 0..<grid.numberOfRows { grid.row(at: i).yPlacement = .center }
        return grid
    }

    private func buildShortcutsGrid() -> NSGridView {
        let rows: [[NSView]] = HotKeyAction.allCases.map { action in
            let title = NSTextField(labelWithString: action.title)
            title.font = .systemFont(ofSize: 12)
            let recorder = ShortcutRecorder()
            recorder.onChange = { [weak self] shortcut in
                self?.settings.setShortcut(shortcut, for: action)
            }
            recorders[action] = recorder
            return [title, recorder]
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 6
        grid.columnSpacing = 10
        grid.column(at: 0).width = 160
        grid.rowAlignment = .none
        for i in 0..<grid.numberOfRows { grid.row(at: i).yPlacement = .center }
        return grid
    }

    @objc private func refreshShortcuts() {
        for (action, recorder) in recorders where !recorder.isRecording {
            recorder.shortcut = settings.shortcut(for: action)
            recorder.hasProblem = HotKeyCenter.shared.failures.contains(action.rawValue)
        }
    }

    // MARK: Small builders

    private func bind(_ control: NSControl, _ handler: @escaping (NSControl) -> Void) {
        let target = ClosureTarget { [weak control] _ in
            if let control { handler(control) }
        }
        targets.append(target)
        control.target = target
        control.action = #selector(ClosureTarget.fire(_:))
    }

    private func pushButton(_ title: String, symbol: String?, _ handler: @escaping () -> Void) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.bezelStyle = .rounded
        if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            button.image = image
            button.imagePosition = .imageLeading
        }
        bind(button) { _ in handler() }
        return button
    }

    private static func valueLabel() -> NSTextField {
        let l = NSTextField(labelWithString: "")
        l.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        l.textColor = .secondaryLabelColor
        l.translatesAutoresizingMaskIntoConstraints = false
        l.widthAnchor.constraint(equalToConstant: 66).isActive = true
        return l
    }

    private func sliderRow(_ slider: NSSlider, _ value: NSTextField) -> NSStackView {
        let row = NSStackView(views: [slider, value])
        row.spacing = 8
        return row
    }

    private func rowLabel(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: 12.5)
        return l
    }

    private func sectionTitle(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: 13, weight: .semibold)
        return l
    }

    private func wrappingNote(_ text: String) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: text)
        l.font = .systemFont(ofSize: 11.5)
        l.textColor = .secondaryLabelColor
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }

    // MARK: Script syncing

    func textDidChange(_ notification: Notification) {
        refreshStats()
        pushScript(now: false)
    }

    private func pushScript(now: Bool) {
        pushWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.suppressEcho = true
            self.settings.script = self.textView.string
            self.suppressEcho = false
        }
        pushWork = work
        if now {
            work.perform()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
        refreshStats()
    }

    private func pasteFromClipboard() {
        let pb = NSPasteboard.general
        var text = pb.string(forType: .string)
        if text == nil, let rtf = pb.data(forType: .rtf) {
            text = NSAttributedString(rtf: rtf, documentAttributes: nil)?.string
        }
        guard let text, !text.isEmpty else { NSSound.beep(); return }
        textView.string = FileLoader.normalize(text)
        pushScript(now: true)
        prompter.restart()
    }

    @objc private func scriptDidChange() {
        if !suppressEcho && textView.string != settings.script {
            pushWork?.cancel()
            textView.string = settings.script
        }
        refreshStats()
    }

    @objc private func settingsDidChange() {
        refreshControls()
        refreshStats()
    }

    private func refreshStats() {
        let words = ScriptStyler.wordCount(textView.string)
        let wpm = settings.wpm
        let seconds = Double(words) / wpm * 60
        statsLabel.stringValue = words == 0
            ? "Paste or type your script above, or drop a file here. Supports .txt, .md, .docx, .rtf, .pdf, and .html."
            : "\(words) words · about \(PrompterController.format(seconds)) at \(Int(wpm)) words per minute"
    }

    private func refreshControls() {
        speedSlider.doubleValue = settings.wpm
        speedValue.stringValue = "\(Int(settings.wpm)) wpm"
        sizeSlider.doubleValue = settings.fontSize
        sizeValue.stringValue = "\(Int(settings.fontSize)) pt"
        fontPopup.selectItem(withTitle: settings.fontStyle.rawValue)
        spacingSlider.doubleValue = settings.lineSpacing
        spacingValue.stringValue = String(format: "%.2f×", settings.lineSpacing)
        alignControl.selectedSegment = settings.centerAligned ? 1 : 0
        if !colorWell.isActive { colorWell.color = settings.textColor }
        bgSlider.doubleValue = settings.backgroundOpacity * 100
        bgValue.stringValue = "\(Int((settings.backgroundOpacity * 100).rounded()))%"
        markerSlider.doubleValue = settings.markerPosition * 100
        markerValue.stringValue = "\(Int((settings.markerPosition * 100).rounded()))% down"
        markerCheck.state = settings.showMarker ? .on : .off
        fadeCheck.state = settings.fadeEdges ? .on : .off
        countdownPopup.selectItem(withTag: settings.countdownSeconds)
        hideCheck.state = settings.hiddenFromCapture ? .on : .off
        window?.sharingType = settings.hiddenFromCapture ? .none : .readOnly
        scrollModeControl.selectedSegment = settings.followVoice ? 1 : 0
        nudgePopup.selectItem(withTag: settings.nudgeLines)
        speedSlider.isEnabled = !settings.followVoice
        voiceNote?.isHidden = !settings.followVoice
    }
}
