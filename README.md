# Ghost Prompter

A floating teleprompter for macOS. It stays on top of every window (including full-screen apps) while you record with Loom, Screen Studio, or any other recorder, and you control it with keyboard shortcuts that work from any app.

## Run it

```bash
./build.sh                    # builds build/Ghost Prompter.app
open "build/Ghost Prompter.app"
./build.sh --install          # optional: copies it into /Applications
```

It lives in the menu bar (scroll icon), not the Dock. Launching it opens the prompter and the **Script & Settings** window.

## Load a script

- **Paste** into the Script & Settings window (or click **Paste from Clipboard**).
- **Open File…** from that window or the menu bar icon.
- **Drop a file** (or selected text) right onto the prompter.

Supported: `.txt`, `.md` (formatting is stripped), `.docx` / `.doc`, `.rtf`, `.pdf` (text-based, not scans), `.html`.
From Google Docs, copy and paste, or use File ▸ Download ▸ Word. From Pages, use File ▸ Export To ▸ Word.

Text in `[square brackets]` shows as a yellow stage cue, like `[pause]` or `[smile]`, and isn't counted as spoken words.

## Control it

| Shortcut | Does |
|---|---|
| ⌃⌥ Space | Play / pause |
| ⌃⌥ ↑ / ↓ | Faster / slower (10 wpm steps) |
| ⌃⌥ ← / → | Back / forward a few lines |
| ⌃⌥ R | Back to the top |
| ⌃⌥ H | Show / hide the prompter |
| ⌃⌥ L | Lock in place: clicks pass through to whatever is underneath |
| ⌃⌥ E | Open Script & Settings |

These shortcuts work from any app, even while you're recording.

On the prompter box itself:
- **Drag** to move it.
- **Drag an edge or corner** to resize it.
- **Scroll** to move through the text by hand.
- **Click** to play or pause.
- **Hover** to show the control bar: play, back to top, speed, text size, hide-from-recording, lock, edit, and close.

Speed is in **words per minute**, so it doesn't change when you resize the box or change the text size. Natural speech is about 130–160 wpm. The control bar shows the time left, and the editor shows the total read time.

The menu bar icon also has **Place Under Camera** and **Size** presets. Keeping the box just under your webcam keeps your eyes near the lens.

## Keeping it out of your recording: test first

The app asks macOS to leave its windows out of screenshots and recordings. It's on by default, and the eye icon in the control bar toggles it. But **from macOS 15 on (including macOS 26), Apple's ScreenCaptureKit doesn't reliably honor that request**. Screen Studio, QuickTime, and Zoom use ScreenCaptureKit, and Loom likely does too. Apple has said there is no public API that stops another app from capturing a window.

So before an important take, **make a 5-second test recording with the prompter on screen.** If it shows up, use one of these setups, which always work:

1. **Record a window, not the whole screen.** Screen Studio and Loom both let you pick a single window. The prompter is its own window, so it's never included.
2. **Record an area or custom size**, and keep the prompter outside it.
3. **Use two screens.** Record one display and put the prompter on the other (an iPad with Sidecar works).

## Project layout

- `Sources/Prompter.swift`: the floating box, scrolling, drag/resize, and the hover controls
- `Sources/Editor.swift`: the Script & Settings window
- `Sources/App.swift`: the menu bar icon, global shortcuts, and the main menu
- `Sources/Settings.swift`: saved preferences and text styling
- `Sources/FileLoader.swift`: reading .txt / .md / .docx / .rtf / .pdf / .html
- `Sources/HotKeys.swift`: system-wide shortcuts (no Accessibility permission needed)

`GhostPrompter --snapshot <folder>` renders the windows to PNGs and runs a playback self-check, then quits.
