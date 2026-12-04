import AppKit
import QuartzCore

// MARK: - Hover control bar

final class ControlBar: NSVisualEffectView {
    let play = ControlBar.iconButton("play.fill")
    let voice = ControlBar.iconButton("waveform")
    let restart = ControlBar.iconButton("backward.end.fill")
    let slower = ControlBar.iconButton("minus")
    let speed = FirstMouseSlider(value: 140, minValue: PrompterSettings.wpmRange.lowerBound,
                                 maxValue: PrompterSettings.wpmRange.upperBound, target: nil, action: nil)
    let faster = ControlBar.iconButton("plus")
    let speedLabel = ControlBar.label(width: 58)
    let smaller = ControlBar.iconButton("textformat.size.smaller")
    let larger = ControlBar.iconButton("textformat.size.larger")
    let timeLabel = ControlBar.label(width: 62)
    let capture = ControlBar.iconButton("eye.slash")
    let lock = ControlBar.iconButton("lock.open")
    let edit = ControlBar.iconButton("square.and.pencil")
    let close = ControlBar.iconButton("xmark")

    static func iconButton(_ symbol: String) -> FirstMouseButton {
        let b = FirstMouseButton(image: symbolImage(symbol), target: nil, action: nil)
        b.isBordered = false
        b.imagePosition = .imageOnly
        b.contentTintColor = NSColor(white: 1, alpha: 0.92)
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
        stack.setViews([play, voice, restart, slower, speed, faster, speedLabel, smaller, larger, timeLabel], in: .leading)
        stack.setViews([capture, lock, edit, close], in: .trailing)
        let priorities: [(NSView, Float)] = [(timeLabel, 300), (smaller, 400), (larger, 400), (speed, 450),
                                             (lock, 500), (capture, 550), (restart, 600), (voice, 650)]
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
    private let micBadge = NSImageView()
    private let settings = PrompterSettings.shared
    private let voice = VoiceFollower()
    private let aligner = ScriptAligner()

    var onOpenEditor: (() -> Void)?

    /// True while the script moves on its own: fixed-speed scrolling or following your voice.
    private(set) var isPlaying = false
    private(set) var isFollowingVoice = false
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
    private var linePitch: CGFloat = 36
    private var styleSignature = ""
    private var lastFollowVoiceSetting: Bool?

    // Nudging: a smooth step per press, continuous scrolling while held.
    private var pendingNudge: CGFloat = 0
    private var holdDirection: CGFloat = 0
    private var holdStart: CFTimeInterval = 0
    private var resyncAfterNudge = false

    // Voice following: where your voice says the script should be.
    private var voiceTarget: CGFloat?

    override init() {
        super.init()
        buildViews()
        if !panel.setFrameUsingName(Self.frameName) || !isOnScreen(panel.frame) {
            placeUnderCamera(animate: false)
        }
        panel.setFrameAutosaveName(Self.frameName)

        voice.onWords = { [weak self] words in self?.voiceHeard(words) }
        voice.onLevel = { [weak self] level in self?.voiceLevel(level) }
        voice.onFailure = { [weak self] message, url in self?.voiceFailed(message, url) }

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(settingsDidChange), name: .prompterSettingsChanged, object: nil)
        nc.addObserver(self, selector: #selector(scriptDidChange), name: .prompterScriptChanged, object: nil)
        nc.addObserver(self, selector: #selector(shortcutsDidChange), name: .prompterShortcutsChanged, object: nil)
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
        textView.onLayoutChange = { [weak self] in
            self?.voiceTarget = nil
            self?.refreshStatus()
        }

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

        for (badge, symbol) in [(lockBadge, "lock.fill"), (micBadge, "mic.fill")] {
            badge.image = symbolImage(symbol, size: 11)
            badge.contentTintColor = NSColor(white: 1, alpha: 0.6)
            badge.isHidden = true
            badge.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(badge)
        }
        micBadge.toolTip = "Listening: the script follows your voice"

        root.addSubview(bar)
        NSLayoutConstraint.activate([
            placeholder.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: -10),
            placeholder.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -60),
            countdownLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            countdownLabel.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            lockBadge.topAnchor.constraint(equalTo: root.topAnchor, constant: 9),
            lockBadge.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            micBadge.topAnchor.constraint(equalTo: root.topAnchor, constant: 9),
            micBadge.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -8),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
            bar.heightAnchor.constraint(equalToConstant: 32),
        ])

        wire(bar.play, #selector(togglePlay))
        wire(bar.voice, #selector(toggleFollowVoice))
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

    // MARK: Play / pause

    @objc func togglePlay() {
        (isPlaying || isCountingDown) ? pause() : play()
    }

    func play() {
        guard textView.storage.length > 0 else { return }
        if settings.followVoice {
            startFollowingVoice()
            return
        }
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
        if voice.isRunning { voice.stop() }
        isPlaying = false
        isFollowingVoice = false
        voiceTarget = nil
        micBadge.isHidden = true
        refreshControls()
    }

    @objc func restart() {
        pendingNudge = 0
        voiceTarget = nil
        if isFollowingVoice {
            textView.offset = 0
            aligner.resync(toCharacter: 0)
        } else {
            pause()
            textView.offset = 0
        }
        refreshStatus()
    }

    private func startScrolling() {
        cancelCountdown()
        isPlaying = true
        runLink()
        refreshControls()
        if !hovering { scheduleControlsHide(after: 0.8) }
    }

    // MARK: Follow my voice

    @objc func toggleFollowVoice() {
        settings.followVoice.toggle() // applySettings switches modes if already running
    }

    private func startFollowingVoice() {
        cancelCountdown()
        isPlaying = true
        isFollowingVoice = true
        voiceTarget = nil
        aligner.resync(toCharacter: textView.anchorCharacterIndex() ?? 0)
        micBadge.isHidden = false
        micBadge.alphaValue = 0.4
        voice.start(contextualStrings: aligner.distinctiveWords(limit: 100))
        refreshControls()
        if !hovering { scheduleControlsHide(after: 0.8) }
    }

    private func voiceHeard(_ spoken: [String]) {
        guard isFollowingVoice, pendingNudge == 0, holdDirection == 0, !resyncAfterNudge else { return }
        guard let index = aligner.advance(with: spoken) else { return }
        voiceTarget = textView.offset(forCharacter: aligner.endOfWord(index)).clamped(to: 0...textView.maxOffset)
        runLink()
    }

    private func voiceLevel(_ level: CGFloat) {
        guard isFollowingVoice else { return }
        micBadge.alphaValue = 0.35 + 0.65 * level
        micBadge.contentTintColor = level > 0.25 ? .systemGreen : NSColor(white: 1, alpha: 0.85)
    }

    private func voiceFailed(_ message: String, _ settingsURL: URL?) {
        pause()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Can't follow your voice yet"
        alert.informativeText = message
        if settingsURL != nil {
            alert.addButton(withTitle: "Open System Settings")
            alert.addButton(withTitle: "Cancel")
        }
        if alert.runModal() == .alertFirstButtonReturn, let settingsURL {
            NSWorkspace.shared.open(settingsURL)
        }
    }

    // MARK: Nudge & scrub

    /// Starts a nudge: -1 moves back (scroll up), +1 moves ahead (scroll down).
    /// Holding the key keeps it scrolling until `endNudge()`.
    func beginNudge(_ direction: CGFloat) {
        guard textView.storage.length > 0 else { return }
        pendingNudge += direction * CGFloat(settings.nudgeLines) * linePitch
        holdDirection = direction
        holdStart = CACurrentMediaTime()
        voiceTarget = nil
        resyncAfterNudge = true
        runLink()
    }

    func endNudge() { holdDirection = 0 }

    /// A single nudge (menu items, buttons).
    func nudge(_ direction: CGFloat) {
        beginNudge(direction)
        endNudge()
    }

    func scrub(by delta: CGFloat) {
        textView.offset = (textView.offset + delta).clamped(to: 0...textView.maxOffset)
        if isFollowingVoice {
            voiceTarget = nil
            aligner.resync(toCharacter: textView.anchorCharacterIndex() ?? 0)
        }
        refreshStatus()
    }

    // MARK: Animation

    private func runLink() {
        if displayLink == nil {
            let link = textView.displayLink(target: self, selector: #selector(tick(_:)))
            link.isPaused = true
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        if let link = displayLink, link.isPaused {
            lastTick = CACurrentMediaTime()
            link.isPaused = false
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        debugTicks += 1
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(0.25, max(0, now - lastTick)))
        lastTick = now
        let maxOffset = textView.maxOffset
        var offset = textView.offset

        let fixedSpeed = isPlaying && !isFollowingVoice
        if fixedSpeed { offset += pixelsPerSecond * dt }
        if let target = voiceTarget {
            let gap = target - offset
            if abs(gap) < 0.5 {
                offset = target
                voiceTarget = nil
            } else {
                offset += gap * min(1, dt * 4.5)
            }
        }
        if pendingNudge != 0 {
            let step = abs(pendingNudge) < 0.5 ? pendingNudge : pendingNudge * min(1, dt * 14)
            offset += step
            pendingNudge -= step
        }
        if holdDirection != 0 && now - holdStart > 0.35 {
            offset += holdDirection * linePitch * 5 * dt
        }

        let clamped = offset.clamped(to: 0...maxOffset)
        if clamped != offset { pendingNudge = 0 }
        textView.offset = clamped

        if fixedSpeed && clamped >= maxOffset { pause() }
        if resyncAfterNudge && pendingNudge == 0 && holdDirection == 0 {
            resyncAfterNudge = false
            if isFollowingVoice { aligner.resync(toCharacter: textView.anchorCharacterIndex() ?? 0) }
        }
        if now - lastStatusRefresh > 0.25 {
            lastStatusRefresh = now
            refreshStatus()
        }

        let busy = (isPlaying && !isFollowingVoice) || voiceTarget != nil || pendingNudge != 0 || holdDirection != 0
        if !busy {
            link.isPaused = true
            refreshStatus()
        }
    }

    /// Fixed speed is set in words per minute, so it stays the same when you
    /// change the text size or the width of the box.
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
    @objc private func shortcutsDidChange() { refreshTooltips() }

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
        // Switching between fixed speed and voice while running: carry on in the new mode.
        let follow = settings.followVoice
        if let last = lastFollowVoiceSetting, last != follow, isPlaying || isCountingDown {
            pause()
            play()
        }
        lastFollowVoiceSetting = follow
        refreshControls()
    }

    private func reloadScript(keepPosition: Bool) {
        let text = settings.script
        wordCount = ScriptStyler.wordCount(text)
        let font = settings.font(size: CGFloat(settings.fontSize))
        linePitch = NSLayoutManager().defaultLineHeight(for: font) * CGFloat(settings.lineSpacing)
        textView.setAttributedText(ScriptStyler.attributed(text, settings: settings), keepPosition: keepPosition)
        aligner.load(text)
        aligner.resync(toCharacter: textView.anchorCharacterIndex() ?? 0)
        voiceTarget = nil
        placeholder.isHidden = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        refreshStatus()
    }

    private func refreshControls() {
        let active = isPlaying || isCountingDown
        let follow = settings.followVoice
        bar.play.image = symbolImage(active ? "pause.fill" : (follow ? "mic.fill" : "play.fill"))
        bar.voice.image = symbolImage(follow ? "waveform.circle.fill" : "waveform")
        bar.voice.contentTintColor = follow ? .systemGreen : NSColor(white: 1, alpha: 0.92)
        for control in [bar.slower, bar.speed, bar.faster] as [NSControl] { control.isEnabled = !follow }
        bar.speedLabel.alphaValue = follow ? 0.4 : 1
        bar.speed.doubleValue = settings.wpm
        bar.speedLabel.stringValue = "\(Int(settings.wpm)) wpm"
        let hidden = settings.hiddenFromCapture
        bar.capture.image = symbolImage(hidden ? "eye.slash" : "eye")
        bar.capture.contentTintColor = hidden ? NSColor(white: 1, alpha: 0.92) : .systemOrange
        bar.capture.toolTip = hidden
            ? "Asking macOS to keep this out of screen recordings (click to turn off). Always do a quick test recording."
            : "Not hidden from screen recordings (click to turn hiding back on)"
        refreshTooltips()
        refreshStatus()
    }

    private func refreshTooltips() {
        func tip(_ text: String, _ action: HotKeyAction) -> String {
            guard let shortcut = settings.shortcut(for: action) else { return text }
            return "\(text)  (\(shortcut.display))"
        }
        bar.play.toolTip = settings.followVoice
            ? tip("Start / stop following your voice", .playPause)
            : tip("Play / pause", .playPause)
        bar.voice.toolTip = tip(settings.followVoice
            ? "Follow my voice is ON: the script scrolls as you speak and stops when you stop. Click for fixed speed."
            : "Follow my voice: scroll as you speak instead of at a fixed speed", .toggleVoice)
        bar.restart.toolTip = tip("Back to the top", .restart)
        bar.slower.toolTip = tip("Slower", .slower)
        bar.faster.toolTip = tip("Faster", .faster)
        bar.smaller.toolTip = "Smaller text"
        bar.larger.toolTip = "Larger text"
        bar.lock.toolTip = tip("Lock in place so clicks pass through to what's underneath. Unlock from the menu bar", .toggleLock)
        bar.edit.toolTip = tip("Edit script, settings & shortcuts", .openEditor)
        bar.close.toolTip = tip("Hide the prompter. Bring it back from the menu bar", .toggleVisible)
    }

    private func refreshStatus() {
        if isFollowingVoice {
            bar.timeLabel.stringValue = "listening"
            return
        }
        let speed = pixelsPerSecond
        guard speed > 0, !settings.followVoice else { bar.timeLabel.stringValue = ""; return }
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

    // MARK: Self-check helpers (used by --snapshot)

    func revealControlsForSnapshot() {
        barHideWork?.cancel()
        hovering = true
        bar.isHidden = false
        bar.alphaValue = 1
    }

    /// Follows a simulated voice instead of the microphone.
    func debugStartVoiceSimulation() {
        pause()
        isPlaying = true
        isFollowingVoice = true
        aligner.resync(toCharacter: textView.anchorCharacterIndex() ?? 0)
        refreshControls()
    }

    func debugHear(_ words: [String]) { voiceHeard(words) }

    var debugScriptWords: [String] { aligner.words.map(\.text) }
    var debugLinePitch: CGFloat { linePitch }
    private(set) var debugTicks = 0
    var debugVoiceState: String {
        String(format: "pos=%d offset=%.1f target=%@ resync=%@ following=%@ link=%@",
               aligner.position, textView.offset, voiceTarget.map { String(format: "%.1f", $0) } ?? "nil",
               resyncAfterNudge ? "y" : "n", isFollowingVoice ? "y" : "n",
               displayLink?.isPaused == false ? "running" : "paused")
    }
}
