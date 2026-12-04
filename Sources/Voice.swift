import AppKit
import AVFoundation
import Speech

// MARK: - Listening

/// Streams the microphone into Apple's speech recognizer (on-device when the
/// Mac supports it) and reports the most recent words heard.
final class VoiceFollower: NSObject {
    var onWords: (([String]) -> Void)?
    var onLevel: ((CGFloat) -> Void)?
    var onFailure: ((String, URL?) -> Void)?
    private(set) var isRunning = false

    private final class RequestBox {
        private let lock = NSLock()
        private var request: SFSpeechAudioBufferRecognitionRequest?
        func get() -> SFSpeechAudioBufferRecognitionRequest? {
            lock.lock(); defer { lock.unlock() }
            return request
        }
        func set(_ newValue: SFSpeechAudioBufferRecognitionRequest?) {
            lock.lock(); request = newValue; lock.unlock()
        }
    }

    private var engine: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private let box = RequestBox()
    private var generation = 0
    private var committed: [String] = []   // words from earlier recognition sessions
    private var currentWords: [String] = []
    private var taskStarted: CFTimeInterval = 0
    private var lastWordsAt: CFTimeInterval = 0
    private var quickFailures = 0
    private var contextualStrings: [String] = []
    private var lastLevelSent: CFTimeInterval = 0
    private var rotationTimer: Timer?

    private static let speechSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")
    private static let micSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")

    func start(contextualStrings: [String]) {
        guard !isRunning else { return }
        isRunning = true
        self.contextualStrings = contextualStrings
        committed = []
        currentWords = []
        quickFailures = 0
        requestPermissions { [weak self] problem in
            guard let self, self.isRunning else { return }
            if let problem {
                self.fail(problem.0, problem.1)
            } else {
                self.beginListening()
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        generation += 1
        rotationTimer?.invalidate()
        rotationTimer = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        let request = box.get()
        box.set(nil)
        request?.endAudio()
        task?.cancel()
        task = nil
        onLevel?(0)
    }

    private func fail(_ message: String, _ settingsURL: URL?) {
        stop()
        onFailure?(message, settingsURL)
    }

    // MARK: Permissions

    private func requestPermissions(_ done: @escaping ((String, URL?)?) -> Void) {
        let micDenied = ("Ghost Prompter needs your microphone to follow your voice. Turn it on in System Settings ▸ Privacy & Security ▸ Microphone, then press play again.",
                         Self.micSettingsURL)
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    done(("Ghost Prompter needs Speech Recognition to follow your voice. Turn it on in System Settings ▸ Privacy & Security ▸ Speech Recognition, then press play again.",
                          Self.speechSettingsURL))
                    return
                }
                switch AVCaptureDevice.authorizationStatus(for: .audio) {
                case .authorized:
                    done(nil)
                case .notDetermined:
                    AVCaptureDevice.requestAccess(for: .audio) { granted in
                        DispatchQueue.main.async { done(granted ? nil : micDenied) }
                    }
                default:
                    done(micDenied)
                }
            }
        }
    }

    // MARK: Audio

    private func beginListening() {
        var recognizer = SFSpeechRecognizer(locale: Locale.current)
        if recognizer?.isAvailable != true {
            recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        }
        guard let recognizer else {
            fail("Speech recognition isn't available for your language on this Mac.", nil)
            return
        }
        self.recognizer = recognizer

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fail("No microphone was found. Connect one and press play again.", Self.micSettingsURL)
            return
        }
        let box = self.box
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            box.get()?.append(buffer)
            let level = VoiceFollower.level(of: buffer)
            DispatchQueue.main.async { self?.report(level: level) }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            fail("Couldn't start the microphone: \(error.localizedDescription)", Self.micSettingsURL)
            return
        }
        self.engine = engine
        startTask()

        let timer = Timer(timeInterval: 1, target: self, selector: #selector(checkRotation), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        rotationTimer = timer
    }

    private static func level(of buffer: AVAudioPCMBuffer) -> CGFloat {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let count = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<count { sum += samples[i] * samples[i] }
        let decibels = 20 * log10(max(sqrt(sum / Float(count)), 0.000_001))
        return CGFloat(((decibels + 55) / 40).clamped(to: 0...1))
    }

    private func report(level: CGFloat) {
        guard isRunning else { return }
        let now = CACurrentMediaTime()
        guard now - lastLevelSent > 0.05 else { return }
        lastLevelSent = now
        onLevel?(level)
    }

    // MARK: Recognition

    private func startTask() {
        guard isRunning, let recognizer else { return }
        generation += 1
        let gen = generation
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = false
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        request.contextualStrings = contextualStrings
        box.set(request)
        taskStarted = CACurrentMediaTime()
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let words = result.map { VoiceFollower.words(in: $0.bestTranscription) }
            let finished = result?.isFinal ?? false
            let failed = error != nil
            DispatchQueue.main.async {
                self?.handle(words: words, finished: finished, failed: failed, generation: gen)
            }
        }
    }

    private static func words(in transcription: SFTranscription) -> [String] {
        transcription.segments.flatMap { $0.substring.split(separator: " ").map(String.init) }
    }

    private func handle(words: [String]?, finished: Bool, failed: Bool, generation gen: Int) {
        guard isRunning, gen == generation else { return }
        if let words, !words.isEmpty, words != currentWords {
            currentWords = words
            lastWordsAt = CACurrentMediaTime()
            quickFailures = 0
            onWords?(Array((committed + words).suffix(12)))
        }
        guard finished || failed else { return }

        // The recognizer ended this session (after silence, or a hiccup): start a new one.
        if failed && currentWords.isEmpty && CACurrentMediaTime() - taskStarted < 1.5 {
            quickFailures += 1
        }
        if quickFailures >= 8 {
            fail("Speech recognition keeps stopping. Check that your Mac's dictation language is installed (System Settings ▸ Keyboard ▸ Dictation), then try again.", nil)
            return
        }
        let delay = Double(quickFailures) * 0.4
        task = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.isRunning, gen == self.generation else { return }
            self.rotateTask()
        }
    }

    /// Long recognition sessions get slow, so start a fresh one during a pause.
    @objc private func checkRotation() {
        guard isRunning, task != nil else { return }
        let now = CACurrentMediaTime()
        let age = now - taskStarted
        if age > 58 || (age > 40 && now - lastWordsAt > 0.7) { rotateTask() }
    }

    private func rotateTask() {
        committed = Array((committed + currentWords).suffix(12))
        currentWords = []
        let oldRequest = box.get()
        let oldTask = task
        startTask()
        oldRequest?.endAudio()
        oldTask?.cancel()
    }
}

// MARK: - Finding your place in the script

/// Matches the words you just said against the script and works out which
/// script word you're on. It looks near your current spot first, needs more
/// evidence to jump backwards or far ahead, and ignores ad-libs.
final class ScriptAligner {
    struct Word {
        let text: String
        let norm: String
        let range: NSRange
        let weight: CGFloat
    }

    private(set) var words: [Word] = []
    /// Index of the last script word you said (-1 = before the first word).
    private(set) var position = -1
    private var lastTail: [String] = []

    private static let wordPattern = try! NSRegularExpression(pattern: "[\\p{L}\\p{N}][\\p{L}\\p{N}'’]*")
    private static let fillers: Set<String> = [
        "the", "a", "an", "and", "or", "but", "to", "of", "in", "on", "at", "for", "is", "it", "its",
        "i", "you", "we", "they", "he", "she", "this", "that", "so", "be", "are", "was", "with", "as",
        "my", "your", "our", "me", "do", "if", "just", "like", "um", "uh", "can", "will", "im", "youre",
    ]

    func load(_ text: String) {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        let cues = ScriptStyler.cuePattern.matches(in: text, range: full).map(\.range)
        words = Self.wordPattern.matches(in: text, range: full).compactMap { match in
            if cues.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) { return nil }
            let raw = ns.substring(with: match.range)
            let norm = Self.normalize(raw)
            guard !norm.isEmpty else { return nil }
            return Word(text: raw, norm: norm, range: match.range, weight: Self.fillers.contains(norm) ? 0.4 : 1)
        }
        position = min(position, words.count - 1)
        lastTail = []
    }

    static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Re-anchors on the reading line (after a manual scroll, nudge, or jump).
    func resync(toCharacter index: Int) {
        var lo = 0, hi = words.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if words[mid].range.location < index { lo = mid + 1 } else { hi = mid }
        }
        position = lo - 1
        lastTail = []
    }

    func endOfWord(_ index: Int) -> Int {
        NSMaxRange(words[index].range)
    }

    /// Longer, less common words help the recognizer hear your script correctly.
    func distinctiveWords(limit: Int) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for word in words where word.norm.count >= 6 && !seen.contains(word.norm) {
            seen.insert(word.norm)
            result.append(word.text)
            if result.count >= limit { break }
        }
        return result
    }

    /// Feed the latest words heard. Returns the script word you're on if it changed.
    func advance(with spokenWords: [String]) -> Int? {
        let tail = Array(spokenWords.map(Self.normalize).filter { !$0.isEmpty }.suffix(6))
        guard !tail.isEmpty, !words.isEmpty, tail != lastTail else { return nil }
        lastTail = tail

        var best: (index: Int, rank: CGFloat)?
        let lo = max(0, position - 15), hi = min(words.count - 1, position + 40)
        if lo <= hi {
            for j in lo...hi {
                let s = score(endingAt: j, tail: tail)
                guard s > 0 else { continue }
                let step = j - position
                let expected = (0...6).contains(step)
                guard s >= (expected ? 1.0 : 2.5) else { continue }
                // Prefer small forward steps; a jump has to be clearly better.
                let rank = s + (expected ? 1.0 : 0) - (step < 0 ? 0.3 : 0) - CGFloat(abs(step - 1)) * 0.01
                if best == nil || rank > best!.rank { best = (j, rank) }
            }
        }
        if best == nil && tail.count >= 4 {
            for j in 0..<words.count {
                let s = score(endingAt: j, tail: tail)
                if s >= 3.5 && (best == nil || s > best!.rank) { best = (j, s) }
            }
        }
        guard let best, best.index != position else { return nil }
        position = best.index
        return position
    }

    /// How well the words just heard line up with the script, ending at word `j`.
    private func score(endingAt j: Int, tail: [String]) -> CGFloat {
        guard Self.matches(tail[tail.count - 1], words[j].norm) else { return 0 }
        let start = max(0, j - (tail.count + 2))
        let segment = Array(words[start...j])
        var dp = Array(repeating: Array(repeating: CGFloat(0), count: segment.count + 1), count: tail.count + 1)
        for a in 1...tail.count {
            for b in 1...segment.count {
                let skip = max(dp[a - 1][b], dp[a][b - 1])
                dp[a][b] = Self.matches(tail[a - 1], segment[b - 1].norm)
                    ? max(skip, dp[a - 1][b - 1] + segment[b - 1].weight)
                    : skip
            }
        }
        return dp[tail.count][segment.count]
    }

    /// Exact, or close enough to forgive small recognition slips ("record" / "recording").
    static func matches(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard min(a.count, b.count) >= 4 else { return false }
        if (a.hasPrefix(b) || b.hasPrefix(a)) && abs(a.count - b.count) <= 3 { return true }
        return withinOneEdit(a, b)
    }

    private static func withinOneEdit(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        guard abs(x.count - y.count) <= 1 else { return false }
        var i = 0, j = 0, edits = 0
        while i < x.count && j < y.count {
            if x[i] == y[j] { i += 1; j += 1; continue }
            edits += 1
            if edits > 1 { return false }
            if x.count > y.count { i += 1 } else if x.count < y.count { j += 1 } else { i += 1; j += 1 }
        }
        return edits + (x.count - i) + (y.count - j) <= 1
    }
}
