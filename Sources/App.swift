import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var prompter: PrompterController!
    private var editor: EditorWindowController?
    private var statusItem: NSStatusItem?
    private var menuTargets: [ClosureTarget] = []
    private var pendingURL: URL?
    private var registeredCount = 0
    private let settings = PrompterSettings.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        prompter = PrompterController()
        prompter.onOpenEditor = { [weak self] in self?.showEditor() }

        if let dir = snapshotDirectory {
            runSnapshot(into: dir)
            return
        }

        setupStatusItem()
        ShortcutRecorder.recordingStateChanged = { [weak self] recording in
            if recording {
                HotKeyCenter.shared.unregisterAll()
                self?.prompter.endNudge()
            } else {
                self?.registerHotKeys()
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(shortcutsChanged),
                                               name: .prompterShortcutsChanged, object: nil)
        registerHotKeys()
        prompter.show()
        if let url = pendingURL {
            prompter.loadFile(url)
            pendingURL = nil
        }
        showEditor()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        prompter?.show()
        showEditor()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if let prompter { prompter.loadFile(url) } else { pendingURL = url }
    }

    // MARK: Windows

    private func showEditor() {
        if editor == nil {
            let controller = EditorWindowController(prompter: prompter)
            controller.onOpenFile = { [weak self] in self?.openScriptFile(nil) }
            editor = controller
        }
        editor?.present()
    }

    @objc func openScriptFile(_ sender: Any?) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = FileLoader.allowedTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a script: text, Markdown, Word, RTF, PDF, or HTML"
        if panel.runModal() == .OK, let url = panel.url {
            prompter.loadFile(url)
        }
    }

    // MARK: Global shortcuts

    @objc private func shortcutsChanged() { registerHotKeys() }

    private func registerHotKeys() {
        let center = HotKeyCenter.shared
        center.unregisterAll()
        prompter.endNudge()
        var count = 0
        for action in HotKeyAction.allCases {
            guard let shortcut = settings.shortcut(for: action) else { continue }
            let ok = center.register(name: action.rawValue, keyCode: shortcut.keyCode, modifiers: shortcut.modifiers,
                                     onPress: { [weak self] in self?.perform(action, pressed: true) },
                                     onRelease: { [weak self] in self?.perform(action, pressed: false) })
            if ok { count += 1 }
        }
        registeredCount = count
        if !center.failures.isEmpty {
            NSLog("Ghost Prompter: shortcuts already in use elsewhere: %@", center.failures.sorted().joined(separator: ", "))
        }
        NotificationCenter.default.post(name: .prompterHotKeysRegistered, object: nil)
    }

    private func perform(_ action: HotKeyAction, pressed: Bool) {
        guard let p = prompter else { return }
        switch action {
        case .nudgeBack:
            if pressed { p.beginNudge(-1) } else { p.endNudge() }
        case .nudgeForward:
            if pressed { p.beginNudge(1) } else { p.endNudge() }
        default:
            guard pressed else { return }
            switch action {
            case .playPause: p.togglePlay()
            case .toggleVoice: p.toggleFollowVoice()
            case .faster: p.changeSpeed(by: 10)
            case .slower: p.changeSpeed(by: -10)
            case .restart: p.restart()
            case .toggleVisible: p.toggleVisible()
            case .toggleLock: p.toggleLock()
            case .openEditor: showEditor()
            case .nudgeBack, .nudgeForward: break
            }
        }
    }

    // MARK: Menu bar icon

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let image = NSImage(systemSymbolName: "scroll", accessibilityDescription: "Ghost Prompter")
            ?? NSImage(systemSymbolName: "text.alignleft", accessibilityDescription: "Ghost Prompter")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = "Ghost Prompter"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem?.menu, let p = prompter else { return }
        menu.removeAllItems()
        menuTargets.removeAll()

        let playing = p.isPlaying || p.isCountingDown
        add(menu, playing ? "Pause" : "Play", .playPause) { p.togglePlay() }
        add(menu, "Follow My Voice", .toggleVoice, state: settings.followVoice) { p.toggleFollowVoice() }
        add(menu, "Nudge Up", .nudgeBack) { p.nudge(-1) }
        add(menu, "Nudge Down", .nudgeForward) { p.nudge(1) }
        add(menu, "Back to the Top", .restart) { p.restart() }
        add(menu, "Faster (\(Int(settings.wpm)) wpm now)", .faster) { p.changeSpeed(by: 10) }
        add(menu, "Slower", .slower) { p.changeSpeed(by: -10) }
        menu.addItem(.separator())

        add(menu, p.isVisible ? "Hide Prompter" : "Show Prompter", .toggleVisible) { p.toggleVisible() }
        add(menu, "Script, Settings & Shortcuts…", .openEditor) { [weak self] in self?.showEditor() }
        add(menu, "Open Script File…") { [weak self] in self?.openScriptFile(nil) }
        menu.addItem(.separator())

        add(menu, "Place Under Camera") { p.show(); p.placeUnderCamera() }
        let sizeItem = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu()
        let sizes: [(String, NSSize)] = [
            ("Compact strip (560 × 140)", NSSize(width: 560, height: 140)),
            ("Medium (700 × 240)", NSSize(width: 700, height: 240)),
            ("Tall (700 × 420)", NSSize(width: 700, height: 420)),
            ("Wide (1000 × 220)", NSSize(width: 1000, height: 220)),
        ]
        for (title, size) in sizes {
            add(sizeMenu, title) { p.show(); p.setSize(size) }
        }
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)
        add(menu, p.isLocked ? "Unlock Prompter" : "Lock Prompter (clicks pass through)", .toggleLock) { p.toggleLock() }
        add(menu, "Try to Hide from Screen Recordings", state: settings.hiddenFromCapture) {
            p.toggleHiddenFromCapture()
        }
        menu.addItem(.separator())
        let quit = add(menu, "Quit Ghost Prompter") { NSApp.terminate(nil) }
        quit.keyEquivalent = "q"
        quit.keyEquivalentModifierMask = [.command]
    }

    /// Adds a menu item, showing the action's current shortcut next to it.
    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ shortcutFor: HotKeyAction? = nil,
                     state: Bool? = nil, _ action: @escaping () -> Void) -> NSMenuItem {
        let target = ClosureTarget { _ in action() }
        menuTargets.append(target)
        let item = NSMenuItem(title: title, action: #selector(ClosureTarget.fire(_:)), keyEquivalent: "")
        if let shortcutFor, let shortcut = settings.shortcut(for: shortcutFor), let key = shortcut.menuKeyEquivalent {
            item.keyEquivalent = key
            item.keyEquivalentModifierMask = shortcut.cocoaModifiers
        }
        item.target = target
        if let state { item.state = state ? .on : .off }
        menu.addItem(item)
        return item
    }

    // MARK: Main menu (gives the editor ⌘C, ⌘V, ⌘Z, ⌘Q…)

    private func buildMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Ghost Prompter",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Ghost Prompter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        let open = NSMenuItem(title: "Open Script…", action: #selector(openScriptFile(_:)), keyEquivalent: "o")
        open.target = self
        fileMenu.addItem(open)
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        main.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        NSApp.mainMenu = main
    }

    // MARK: Self-check (renders the windows to PNG files, tests playback, then quits)

    private var snapshotDirectory: URL? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[i + 1])
    }

    private func runSnapshot(into dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let panel = prompter.panel
        panel.setFrameAutosaveName("")
        panel.setFrame(NSRect(x: 200, y: 400, width: 680, height: 240), display: true)
        prompter.show()
        prompter.revealControlsForSnapshot()
        let editorController = EditorWindowController(prompter: prompter)
        editorController.window?.setFrameAutosaveName("")
        editor = editorController
        // Show without taking keyboard focus, so typing meant for another app can't reach the check.
        editorController.window?.orderFrontRegardless()

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            self.render(self.prompter.root, to: dir.appendingPathComponent("prompter.png"))
            if let view = editorController.window?.contentView {
                self.render(view, to: dir.appendingPathComponent("editor.png"))
            }
            self.prompter.scrub(by: 160)
            self.render(self.prompter.root, to: dir.appendingPathComponent("prompter-scrolled.png"))
            panel.setFrame(NSRect(x: 200, y: 400, width: 300, height: 130), display: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                self.render(self.prompter.root, to: dir.appendingPathComponent("prompter-narrow.png"))
                let info = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
                for w in info where (w[kCGWindowOwnerPID as String] as? Int32) == getpid() {
                    print("window:", w[kCGWindowName as String] ?? "-",
                          "sharingState:", w[kCGWindowSharingState as String] ?? "?",
                          "width:", (w[kCGWindowBounds as String] as? [String: Any])?["Width"] ?? "?")
                }
                self.runChecks()
            }
        }
    }

    /// Runs a list of (delay, step) pairs one after another.
    private func sequence(_ steps: [(TimeInterval, () -> Void)], then done: @escaping () -> Void) {
        guard let first = steps.first else { done(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + first.0) {
            first.1()
            self.sequence(Array(steps.dropFirst()), then: done)
        }
    }

    private func runChecks() {
        registerHotKeys()
        print("global shortcuts registered: \(registeredCount) of \(HotKeyAction.allCases.count)",
              HotKeyCenter.shared.failures.isEmpty ? "" : "(in use elsewhere: \(HotKeyCenter.shared.failures.sorted()))")
        // Let go of them again: real key presses must not interfere with the timed checks below.
        HotKeyCenter.shared.unregisterAll()
        let p = prompter!
        p.panel.setFrame(NSRect(x: 200, y: 400, width: 680, height: 240), display: true)
        let pitch = p.debugLinePitch
        let nudgeDistance = CGFloat(settings.nudgeLines) * pitch
        var mark: CGFloat = 0
        var steps: [(TimeInterval, () -> Void)] = []

        // 1. Fixed-speed scrolling (skips the countdown by starting mid-script).
        //    Never start the real microphone from the self-check.
        guard !settings.followVoice else {
            print("self-check skipped: Follow my voice is on (it would start the microphone)")
            NSApp.terminate(nil)
            return
        }
        var ticks = 0
        steps.append((0.1, {
            p.restart()
            p.scrub(by: 200)
            p.play()
            mark = p.textView.offset
            ticks = p.debugTicks
        }))
        steps.append((2.0, {
            let words = ScriptStyler.wordCount(self.settings.script)
            let expected = CGFloat(self.settings.wpm) / 60 * p.textView.contentHeight / CGFloat(max(words, 1)) * 2
            print(String(format: "fixed speed: moved %.1f px in 2 s (expected ≈ %.1f), %d frames/s",
                         p.textView.offset - mark, expected, (p.debugTicks - ticks) / 2))
            mark = p.textView.offset
            p.beginNudge(-1)
            p.endNudge()
        }))
        // 2. Nudges, while it keeps scrolling.
        steps.append((0.6, {
            p.pause()
            print(String(format: "nudge up while playing: moved %.1f px (one nudge = %.1f, plus a little scrolling)",
                         p.textView.offset - mark, -nudgeDistance))
            mark = p.textView.offset
            p.nudge(1)
        }))
        steps.append((0.6, {
            print(String(format: "nudge down: moved %.1f px (expected %.1f)", p.textView.offset - mark, nudgeDistance))
            mark = p.textView.offset
            p.beginNudge(1)
        }))
        steps.append((1.5, {
            p.endNudge()
            print(String(format: "hold nudge down 1.5 s: moved %.1f px (more than one nudge: %@)",
                         p.textView.offset - mark, p.textView.offset - mark > nudgeDistance * 1.5 ? "yes" : "NO"))
            mark = p.textView.offset
        }))
        steps.append((0.5, {
            print(String(format: "after letting go: moved %.1f px (should be ~0)", p.textView.offset - mark))
        }))

        // 3. Follow my voice, simulated: read the script with a few misheard words and an ad-lib.
        let scriptWords = p.debugScriptWords
        var spoken: [String] = []
        for (i, word) in scriptWords.prefix(60).enumerated() {
            spoken.append(i % 9 == 4 ? "blorp" : word)            // a misheard word every so often
            if i == 20 { spoken += ["um", "so", "yeah", "anyway"] } // an ad-lib
        }
        steps.append((0.2, {
            p.restart()
            p.debugStartVoiceSimulation()
            print("voice: starting at \"\(p.textView.lineAtReadingLine().prefix(40))\"")
        }))
        var heard: [String] = []
        for (i, word) in spoken.enumerated() {
            steps.append((0.09, {
                heard.append(word)
                p.debugHear(Array(heard.suffix(12)))
                if (i + 1) % 15 == 0 || i == spoken.count - 1 || i < 3 {
                    let reading = p.textView.lineAtReadingLine()
                    print("voice: said \"\(heard.suffix(3).joined(separator: " "))\" → reading line \"\(reading.prefix(48))\"  [\(p.debugVoiceState)]")
                }
            }))
        }
        steps.append((1.2, { mark = p.textView.offset }))
        steps.append((1.5, {
            print(String(format: "voice: 1.5 s of silence → moved %.1f px (should be 0)", p.textView.offset - mark))
            p.pause()
        }))
        sequence(steps) { NSApp.terminate(nil) }
    }

    private func render(_ view: NSView, to url: URL) {
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        // Composite over the window background so translucent controls show up.
        let image = NSImage(size: view.bounds.size)
        image.lockFocus()
        var background = NSColor.windowBackgroundColor
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            background = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) ?? .darkGray
        }
        background.setFill()
        view.bounds.fill()
        rep.draw(in: view.bounds)
        image.unlockFocus()
        if let tiff = image.tiffRepresentation, let out = NSBitmapImageRep(data: tiff) {
            try? out.representation(using: .png, properties: [:])?.write(to: url)
        }
        print("rendered", url.lastPathComponent)
    }
}
