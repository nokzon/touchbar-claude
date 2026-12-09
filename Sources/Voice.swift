import AVFoundation
import ApplicationServices
import Cocoa
import QuartzCore
import Speech

// Dictation for the next prompt: tap the mic on the Touch Bar, say what you want, and the
// words are typed into whichever app is running Claude Code — no leaving your main screen.
// Speech recognition comes from Apple's Speech framework, the same one as Dictation.

final class VoiceDictation {
    enum State: Equatable { case off, starting, listening, denied, failed }

    private(set) var state: State = .off
    private(set) var level: CGFloat = 0        // 0...1 loudness, drives the little meter
    /// Called with the finished transcript. Never called with an empty string.
    var onFinish: ((String) -> Void)?

    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale.current)
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var text = ""
    private var heardSomething = false
    private var hasTap = false
    private var lastWords = 0.0                // when the transcript last grew
    private var startedAt = 0.0

    static let silenceStop: Double = 2.0       // a pause this long ends dictation on its own
    static let nothingHeard: Double = 8        // give up if you never say anything
    static let maxLength: Double = 60          // never listen longer than this
    private static let messageHold: Double = 5 // how long a denied / failed mic stays flagged

    var isOn: Bool { state == .starting || state == .listening }

    // MARK: Start & stop

    func toggle() { isOn ? stop(insert: true) : start() }

    func start() {
        guard !isOn else { return }
        state = .starting
        text = ""
        level = 0
        heardSomething = false
        startedAt = CACurrentMediaTime()
        lastWords = startedAt
        askPermission { [weak self] ok in
            guard let self, self.state == .starting else { return }   // stopped while asking
            if ok { self.listen() } else { self.state = .denied }
        }
    }

    /// `insert: false` throws the words away (long-press to cancel).
    func stop(insert: Bool) {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let wasOn = isOn
        tearDown()
        if wasOn { state = .off }
        if insert, !said.isEmpty { onFinish?(said) }
    }

    /// Called from the app's frame timer: ends dictation after a pause or the hard cap.
    func tick() {
        let now = CACurrentMediaTime()
        switch state {
        case .listening:
            if now - startedAt > Self.maxLength || (heardSomething && now - lastWords > Self.silenceStop) {
                stop(insert: true)
            } else if !heardSomething && now - startedAt > Self.nothingHeard {
                stop(insert: false)
            }
        case .denied, .failed:
            if now - startedAt > Self.messageHold { state = .off }
        default:
            break
        }
        level *= 0.85
    }

    // MARK: Plumbing

    private func askPermission(_ done: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            guard status == .authorized else {
                DispatchQueue.main.async { done(false) }
                return
            }
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async { done(ok) }
            }
        }
    }

    private func listen() {
        guard let recognizer, recognizer.isAvailable else { state = .failed; return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true                       // so we can tell when you stop talking
        if #available(macOS 13, *) { req.addsPunctuation = true }
        request = req

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { state = .failed; return }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            self?.request?.append(buffer)
            self?.meter(buffer)
        }
        hasTap = true
        engine.prepare()
        do {
            try engine.start()
        } catch {
            tearDown()
            state = .failed
            return
        }

        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.isOn else { return }
                if let result {
                    let said = result.bestTranscription.formattedString
                    if said != self.text {
                        self.text = said
                        self.heardSomething = true
                        self.lastWords = CACurrentMediaTime()
                    }
                    if result.isFinal { self.stop(insert: true) }
                } else if error != nil {
                    if self.text.isEmpty { self.tearDown(); self.state = .failed } else { self.stop(insert: true) }
                }
            }
        }
        state = .listening
    }

    private func tearDown() {
        if engine.isRunning { engine.stop() }
        if hasTap { engine.inputNode.removeTap(onBus: 0); hasTap = false }
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        text = ""
        level = 0
    }

    /// Rough loudness of the incoming audio, kept on the main thread for the drawing code.
    private func meter(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return }
        var sum: Float = 0
        for i in 0..<frames { sum += channel[i] * channel[i] }
        let loud = min(1, CGFloat(sqrt(sum / Float(frames))) * 12)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.level = max(self.level, loud)
        }
    }
}

// MARK: - Typing the prompt

/// Types the dictated words into the app running Claude Code. Posting keystrokes to another
/// app needs Accessibility permission (System Settings → Privacy & Security → Accessibility),
/// same as any text expander. Nothing is submitted: Return stays yours to press.
enum PromptTyper {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Asks once, which also puts Touchbar Claude in the Accessibility list.
    static func askForAccessibility() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue()
        AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    /// Runs off the main thread: typing paces itself, and the bar keeps animating meanwhile.
    static func type(_ text: String) {
        DispatchQueue.global(qos: .userInitiated).async { send(text) }
    }

    private static func send(_ text: String) {
        let units = Array(text.utf16)
        let source = CGEventSource(stateID: .combinedSessionState)
        let chunk = 16                                    // keyboardSetUnicodeString takes small strings
        var i = 0
        while i < units.count {
            var slice = Array(units[i..<min(i + chunk, units.count)])
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                event.post(tap: .cghidEventTap)
            }
            i += chunk
            usleep(3000)                                  // let the receiving app keep up
        }
    }
}

// MARK: - The Touch Bar button

final class MicView: NSView {
    let voice: VoiceDictation
    /// False while Claude is working: there's no prompt waiting for your words yet.
    var isReady = true
    var onTap: (() -> Void)?
    var onLongPress: (() -> Void)?
    private var swallowTap = false

    static let width: CGFloat = 56

    init(voice: VoiceDictation) {
        self.voice = voice
        super.init(frame: NSRect(x: 0, y: 0, width: MicView.width, height: 30))
        wantsLayer = true
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
        let hold = NSPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.allowedTouchTypes = .direct
        hold.minimumPressDuration = 0.45
        addGestureRecognizer(hold)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: Self.width, height: 30) }

    @objc private func tapped() {
        if swallowTap { swallowTap = false; return }   // the finger-up that ended a long press
        onTap?()
    }

    @objc private func held(_ g: NSPressGestureRecognizer) {
        guard g.state == .began else { return }
        swallowTap = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.swallowTap = false }
        onLongPress?()
    }

    private static let clay = CGColor(srgbRed: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 1)
    private static let alarm = CGColor(srgbRed: 0xF0 / 255, green: 0x6B / 255, blue: 0x5F / 255, alpha: 1)

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let on = voice.isOn
        let plate = bounds.insetBy(dx: 3, dy: 2)
        if on {   // plain black like the rest of the bar until it's listening
            c.addPath(CGPath(roundedRect: plate, cornerWidth: 6, cornerHeight: 6, transform: nil))
            c.setFillColor(Self.clay)
            c.fillPath()
        }

        if on {   // two bars that jump with your voice
            let h = 5 + 15 * voice.level
            c.setFillColor(CGColor(gray: 1, alpha: 0.55))
            for x in [plate.minX + 4, plate.maxX - 6.5] {
                c.addPath(CGPath(roundedRect: CGRect(x: x, y: bounds.midY - h / 2, width: 2.5, height: h),
                                 cornerWidth: 1.25, cornerHeight: 1.25, transform: nil))
                c.fillPath()
            }
        }

        let tint: CGColor
        switch voice.state {
        case .denied, .failed: tint = Self.alarm
        case .starting, .listening: tint = CGColor(gray: 1, alpha: 1)
        case .off: tint = isReady ? Self.clay : CGColor(gray: 1, alpha: 0.3)
        }
        drawMic(c, centre: CGPoint(x: bounds.midX, y: bounds.midY + 1.5), tint: tint,
                crossedOut: voice.state == .denied || voice.state == .failed)
    }

    private func drawMic(_ c: CGContext, centre p: CGPoint, tint: CGColor, crossedOut: Bool) {
        c.setFillColor(tint)
        c.setStrokeColor(tint)
        c.addPath(CGPath(roundedRect: CGRect(x: p.x - 3.5, y: p.y - 4, width: 7, height: 12),
                         cornerWidth: 3.5, cornerHeight: 3.5, transform: nil))
        c.fillPath()
        c.setLineWidth(1.6)
        c.addArc(center: CGPoint(x: p.x, y: p.y - 1), radius: 6.5, startAngle: .pi, endAngle: 2 * .pi, clockwise: false)
        c.strokePath()
        c.fill(CGRect(x: p.x - 0.8, y: p.y - 9.5, width: 1.6, height: 2.5))
        c.addPath(CGPath(roundedRect: CGRect(x: p.x - 4.5, y: p.y - 11.5, width: 9, height: 2),
                         cornerWidth: 1, cornerHeight: 1, transform: nil))
        c.fillPath()
        if crossedOut {
            c.setLineWidth(1.6)
            c.move(to: CGPoint(x: p.x - 7, y: p.y - 10))
            c.addLine(to: CGPoint(x: p.x + 7, y: p.y + 10))
            c.strokePath()
        }
    }
}
