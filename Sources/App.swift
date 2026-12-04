import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var prompter: PrompterController!
    private var editor: EditorWindowController?
    private var statusItem: NSStatusItem?
    private var menuTargets: [ClosureTarget] = []
    private var pendingURL: URL?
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

    private func registerHotKeys() {
        let mods = controlKey | optionKey
        let center = HotKeyCenter.shared
        var failed: [String] = []
        func add(_ key: Int, _ name: String, _ action: @escaping () -> Void) {
            if !center.register(keyCode: key, modifiers: mods, handler: action) { failed.append(name) }
        }
        add(kVK_Space, "⌃⌥Space") { [weak self] in self?.prompter.togglePlay() }
        add(kVK_UpArrow, "⌃⌥↑") { [weak self] in self?.prompter.changeSpeed(by: 10) }
        add(kVK_DownArrow, "⌃⌥↓") { [weak self] in self?.prompter.changeSpeed(by: -10) }
        add(kVK_LeftArrow, "⌃⌥←") { [weak self] in self?.prompter.jump(lines: -3) }
        add(kVK_RightArrow, "⌃⌥→") { [weak self] in self?.prompter.jump(lines: 3) }
        add(kVK_ANSI_R, "⌃⌥R") { [weak self] in self?.prompter.restart() }
        add(kVK_ANSI_H, "⌃⌥H") { [weak self] in self?.prompter.toggleVisible() }
        add(kVK_ANSI_L, "⌃⌥L") { [weak self] in self?.prompter.toggleLock() }
        add(kVK_ANSI_E, "⌃⌥E") { [weak self] in self?.showEditor() }
        if failed.isEmpty {
            print("global shortcuts registered: 9 of 9")
        } else {
            NSLog("Ghost Prompter: another app already uses %@", failed.joined(separator: ", "))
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
        let ctrlOpt: NSEvent.ModifierFlags = [.control, .option]

        let playing = p.isPlaying || p.isCountingDown
        add(menu, playing ? "Pause" : "Play", key: " ", mods: ctrlOpt) { p.togglePlay() }
        add(menu, "Back to the Top", key: "r", mods: ctrlOpt) { p.restart() }
        add(menu, "Faster (\(Int(settings.wpm)) wpm now)", key: arrow(NSUpArrowFunctionKey), mods: ctrlOpt) { p.changeSpeed(by: 10) }
        add(menu, "Slower", key: arrow(NSDownArrowFunctionKey), mods: ctrlOpt) { p.changeSpeed(by: -10) }
        menu.addItem(.separator())

        add(menu, p.isVisible ? "Hide Prompter" : "Show Prompter", key: "h", mods: ctrlOpt) { p.toggleVisible() }
        add(menu, "Edit Script & Settings…", key: "e", mods: ctrlOpt) { [weak self] in self?.showEditor() }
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
        add(menu, p.isLocked ? "Unlock Prompter" : "Lock Prompter (clicks pass through)", key: "l", mods: ctrlOpt) {
            p.toggleLock()
        }
        add(menu, "Try to Hide from Screen Recordings", state: settings.hiddenFromCapture) {
            p.toggleHiddenFromCapture()
        }
        menu.addItem(.separator())
        add(menu, "Quit Ghost Prompter", key: "q", mods: [.command]) { NSApp.terminate(nil) }
    }

    private func arrow(_ key: Int) -> String {
        String(Character(UnicodeScalar(UInt16(key))!))
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, key: String = "", mods: NSEvent.ModifierFlags = [],
                     state: Bool? = nil, _ action: @escaping () -> Void) -> NSMenuItem {
        let target = ClosureTarget { _ in action() }
        menuTargets.append(target)
        let item = NSMenuItem(title: title, action: #selector(ClosureTarget.fire(_:)), keyEquivalent: key)
        item.keyEquivalentModifierMask = mods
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

    // MARK: Self-check (renders the windows to PNG files, then quits)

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
        editorController.present()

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
                          "bounds:", w[kCGWindowBounds as String] ?? "?")
                }
                self.runPlaybackCheck()
            }
        }
    }

    /// Presses play, then reports whether the countdown ran and the text moved
    /// at the expected speed. Also checks the global shortcuts registered.
    private func runPlaybackCheck() {
        registerHotKeys()
        let p = prompter!
        p.panel.setFrame(NSRect(x: 200, y: 400, width: 680, height: 240), display: true)
        p.restart()
        let countdown = Double(settings.countdownSeconds)
        p.play()
        print("countdown running:", p.isCountingDown, "for", countdown, "s")
        let measureFrom = countdown + 0.5
        DispatchQueue.main.asyncAfter(deadline: .now() + measureFrom) {
            let start = p.textView.offset
            print("after countdown → playing:", p.isPlaying, "offset:", String(format: "%.1f", start))
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                let moved = p.textView.offset - start
                let words = ScriptStyler.wordCount(self.settings.script)
                let expected = CGFloat(self.settings.wpm) / 60 * p.textView.contentHeight / CGFloat(words) * 2
                print(String(format: "moved %.1f px in 2 s (expected ≈ %.1f px)", moved, expected))
                p.togglePlay()
                print("after pause → playing:", p.isPlaying)
                NSApp.terminate(nil)
            }
        }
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
