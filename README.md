# Ghost Prompter

A floating teleprompter for macOS. It stays on top of every window (including full-screen apps) while you record with Loom, Screen Studio, or any other recorder, and you control it with keyboard shortcuts that work from any app.

## Download

1. Download **Ghost-Prompter-1.0.zip** from the [latest release](https://github.com/OGQhris/ghost-prompter/releases/latest).
2. Double-click the zip to unzip it, then drag **Ghost Prompter** into your **Applications** folder.
3. Open it. The first time, macOS says it can't verify the app, because it isn't signed with a paid Apple developer account. Click **Done** (not Move to Trash).
4. Go to **System Settings ▸ Privacy & Security**, scroll down, and click **Open Anyway** next to the Ghost Prompter message. Confirm with your password. You only do this once.

It needs macOS 14 (Sonoma) or newer and runs on Apple Silicon and Intel Macs. It opens in the menu bar (scroll icon at the top right), not the Dock.

## Build it yourself

You need Apple's command-line tools (`xcode-select --install`).

```bash
./build.sh                    # builds build/Ghost Prompter.app
open "build/Ghost Prompter.app"
./build.sh --install          # optional: copies it into /Applications
./build.sh --release          # Apple Silicon + Intel build, zipped for a GitHub release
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

| Default shortcut | Does |
|---|---|
| ⌃⌥ Space | Play / pause (or start / stop listening in Follow my voice) |
| ⌃⌥ V | Follow my voice on / off |
| ⌃⌥ ↑ / ↓ | Nudge back / ahead a couple of lines. **Hold** to keep scrolling |
| ⌃⌥ ← / → | Slower / faster (10 wpm steps) |
| ⌃⌥ R | Back to the top |
| ⌃⌥ H | Show / hide the prompter |
| ⌃⌥ L | Lock in place: clicks pass through to whatever is underneath |
| ⌃⌥ E | Open Script & Settings |

These shortcuts work from any app, even while you're recording. The app you're demoing keeps the focus, so you can nudge the script without breaking stride. Nudges also work while it's scrolling. **Nudge by** in Script & Settings sets how far one tap goes (1–6 lines).

### Change a shortcut

In **Script & Settings ▸ Shortcuts**, click a shortcut and press the new keys. **Delete** clears it, **Esc** cancels, and **Reset Shortcuts** restores the defaults. A shortcut needs ⌃, ⌥ or ⌘, except F1–F20, Page Up / Page Down and Home / End, which work alone. That means a presentation clicker (most send Page Up / Page Down) or a foot pedal can nudge the script. A shortcut shown in red with ⚠︎ is already taken by another app: pick a different one.

On the prompter box itself:
- **Drag** to move it.
- **Drag an edge or corner** to resize it.
- **Scroll** to move through the text by hand.
- **Click** to play or pause. After a click, the arrow keys, Space, R, V and +/− work on the box too.
- **Hover** to show the control bar: play, follow my voice, back to top, speed, text size, hide-from-recording, lock, edit, and close.

Speed is in **words per minute**, so it doesn't change when you resize the box or change the text size. Natural speech is about 130–160 wpm. The control bar shows the time left, and the editor shows the total read time.

The menu bar icon also has **Place Under Camera** and **Size** presets. Keeping the box just under your webcam keeps your eyes near the lens.

## Follow my voice

Instead of a fixed speed, the prompter can listen as you read and keep the line you're on at the reading line. It moves when you talk and stops when you stop.

1. Turn it on: **Scrolling ▸ Follow my voice** in Script & Settings, the waveform button in the control bar, or ⌃⌥ V.
2. Press play (⌃⌥ Space). The first time, macOS asks for **Microphone** and **Speech Recognition** access; allow both. A mic badge in the corner of the prompter shows it's listening and turns green when it hears you.
3. Read. Press play again to stop listening.

- It matches what you say against the script, so skipped words, misheard words and short ad-libs don't throw it off. If you jump ahead, it finds you again after you've read a few words of the new spot.
- To move it yourself, nudge (⌃⌥ ↑ / ↓) or scroll. It picks up from wherever you leave it.
- Stage cues in `[brackets]` are skipped.
- It listens to your Mac's default input (System Settings ▸ Sound ▸ Input). It can share the mic with Loom or Screen Studio.
- Speech is recognized on your Mac when your language supports it (English does). Otherwise macOS uses Apple's speech service.
- The app is self-signed, so after you rebuild it macOS may ask for these permissions again. If you denied them, turn them on in System Settings ▸ Privacy & Security ▸ Microphone and ▸ Speech Recognition.

## Keeping it out of your recording: test first

The app asks macOS to leave its windows out of screenshots and recordings. It's on by default, and the eye icon in the control bar toggles it. But **from macOS 15 on (including macOS 26), Apple's ScreenCaptureKit doesn't reliably honor that request**. Screen Studio, QuickTime, and Zoom use ScreenCaptureKit, and Loom likely does too. Apple has said there is no public API that stops another app from capturing a window.

So before an important take, **make a 5-second test recording with the prompter on screen.** If it shows up, use one of these setups, which always work:

1. **Record a window, not the whole screen.** Screen Studio and Loom both let you pick a single window. The prompter is its own window, so it's never included.
2. **Record an area or custom size**, and keep the prompter outside it.
3. **Use two screens.** Record one display and put the prompter on the other (an iPad with Sidecar works).

## Project layout

- `Sources/Prompter.swift`: the floating box, text drawing, drag/resize
- `Sources/PrompterController.swift`: playback, nudges, follow-my-voice scrolling, and the hover controls
- `Sources/Voice.swift`: listening (speech recognition) and matching what you say to the script
- `Sources/Editor.swift`: the Script & Settings window
- `Sources/App.swift`: the menu bar icon, global shortcuts, and the main menu
- `Sources/Shortcuts.swift`: the shortcut list and the shortcut recorder
- `Sources/Settings.swift`: saved preferences and text styling
- `Sources/FileLoader.swift`: reading .txt / .md / .docx / .rtf / .pdf / .html
- `Sources/HotKeys.swift`: system-wide shortcuts (no Accessibility permission needed)

`GhostPrompter --snapshot <folder>` renders the windows to PNGs and runs a self-check of scrolling, nudges and a simulated read-through for Follow my voice, then quits. It uses a throwaway copy of your settings and never turns on the microphone.
