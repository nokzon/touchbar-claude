import Cocoa
import QuartzCore

// MARK: - Private Touch Bar API (the same calls Pock / MTMR use to own the Touch Bar globally)

enum PrivateTouchBar {
    private static let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    static func setControlStripPresence(_ id: NSTouchBarItem.Identifier, _ on: Bool) {
        guard let sym = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        typealias F = @convention(c) (CFString, Bool) -> Void
        unsafeBitCast(sym, to: F.self)(id.rawValue as CFString, on)
    }

    static func showCloseBox(_ on: Bool) {
        guard let sym = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        typealias F = @convention(c) (Bool) -> Void
        unsafeBitCast(sym, to: F.self)(on)
    }

    static func addSystemTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("addSystemTrayItem:")
        guard let m = class_getClassMethod(NSTouchBarItem.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBarItem.self, sel, item)
    }

    static func present(_ bar: NSTouchBar, trayId: NSTouchBarItem.Identifier) {
        let sel = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar, NSString) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar, trayId.rawValue as NSString)
    }

    static func minimize(_ bar: NSTouchBar) {
        let sel = NSSelectorFromString("minimizeSystemModalTouchBar:")
        guard let m = class_getClassMethod(NSTouchBar.self, sel) else { return }
        typealias F = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
        unsafeBitCast(method_getImplementation(m), to: F.self)(NSTouchBar.self, sel, bar)
    }
}

// MARK: - Status model (reads the files the Claude Code hook writes)

final class StatusModel {
    struct Session { var id: String; var state: String; var since: Double; var workStart: Double; var updated: Double; var tool: String; var agents = 0 }

    /// `CLAUDEBAR_SESSIONS` overrides the folder (used by tests; the `meta` folder is read from its sibling).
    static let dir = ProcessInfo.processInfo.environment["CLAUDEBAR_SESSIONS"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/sessions")
    static let doneHold: Double = 60         // wave the flag this long, then go back to idle
    static let staleWorking: Double = 20 * 60
    static let sleepAfter: Double = 10 * 60      // no activity this long: the mascot dozes off
    static let thinkingAfter: Double = 1.2       // a tool just finished: only "thinking" if it lasts
    static let workingStates: Set<String> = ["working", "thinking", "compacting", "oops", "denied"]
    static let flashSeconds: Double = 3          // how long "oops" / "denied" show before it is back to thinking
    static let toolMoods: Set<Mood> = [.working, .reading, .searching, .surfing, .typing, .testing, .installing,
                                       .shipping, .planning, .studying, .plugging]

    /// Which mood a tool call gets. `Bash.ship` etc. come from the hook, which sorts shell commands into kinds.
    static func toolMood(_ tool: String) -> Mood {
        switch tool {
        case "": return .thinking
        case "Bash.ship": return .shipping
        case "Bash.test": return .testing
        case "Bash.install": return .installing
        case "Bash.web": return .surfing
        case "Bash.build": return .working
        case "Bash", "BashOutput", "KillShell": return .typing
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return .working
        case "Read": return .reading
        case "Grep", "Glob", "LS", "ToolSearch": return .searching
        case "WebFetch", "WebSearch": return .surfing
        case "TodoWrite", "TaskCreate", "TaskUpdate", "TaskList", "TaskGet", "EnterPlanMode", "ExitPlanMode": return .planning
        case "Skill": return .studying
        default:
            guard tool.hasPrefix("mcp__") else { return .working }
            let l = tool.lowercased()
            return ["chrome", "playwright", "puppeteer", "browser"].contains(where: l.contains) ? .surfing : .plugging
        }
    }

    private(set) var mood: Mood = .idle
    private(set) var animStart = CACurrentMediaTime()
    private(set) var sessions: [Session] = []
    private var lastPoll = 0.0
    private var preview: (mood: Mood, until: Double)?
    var onMoodChange: ((Mood) -> Void)?
    private let launchedAt = Date().timeIntervalSince1970
    /// Last plan usage seen (5 h window, weekly window) with its reset time: it stays true until the reset,
    /// even after the status line stops reporting it.
    private var fiveKnown: (used: Double, reset: Double)?
    private var weekKnown: (used: Double, reset: Double)?
    private var lastLimitPoll = 0.0
    private(set) var contextFill: Double?          // share of the context window in use (when the limit is known)
    private var previousIds: Set<String> = []
    private var byeUntil = 0.0
    var isPreviewing: Bool { preview != nil }

    func tick() {
        let now = CACurrentMediaTime()
        guard now - lastPoll >= 0.4 else { return }
        lastPoll = now
        sessions = Self.readSessions()
        let ids = Set(sessions.map(\.id))
        if !previousIds.isEmpty, !previousIds.isSubset(of: ids) { byeUntil = Date().timeIntervalSince1970 + 4 }   // a session ended
        previousIds = ids
        if sessions.isEmpty { contextFill = nil }
        pollLimits(now)
        var m = computeMood()
        if let p = preview {
            if now < p.until { m = p.mood } else { preview = nil }
        }
        setMood(m)
    }

    func startPreview(_ m: Mood) {
        preview = (m, CACurrentMediaTime() + (m == .done ? 20 : 12))
        mood = m == .idle ? .working : .idle   // force a change so the animation restarts
        lastPoll = 0
        tick()
    }

    private func setMood(_ m: Mood) {
        guard m != mood else { return }
        mood = m
        animStart = CACurrentMediaTime()
        onMoodChange?(m)
    }

    private static func readSessions() -> [Session] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let now = Date().timeIntervalSince1970
        var out: [Session] = []
        for f in files where !f.hasPrefix(".") {
            let url = dir.appendingPathComponent(f)
            guard let s = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let parts = s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 5).map(String.init)
            guard parts.count >= 4, let since = Double(parts[1]), let ws = Double(parts[2]), let up = Double(parts[3]) else { continue }
            let tool = parts.count > 4 && parts[4] != "-" ? parts[4] : ""
            if now - up > 12 * 3600 { try? fm.removeItem(at: url); continue }   // abandoned session
            out.append(Session(id: f, state: parts[0], since: since, workStart: ws, updated: up, tool: tool, agents: parts.count > 5 ? Int(parts[5]) ?? 0 : 0))
        }
        return out
    }

    var working: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { Self.workingStates.contains($0.state) && now - $0.updated < Self.staleWorking }
    }
    var waiting: [Session] { sessions.filter { $0.state == "waiting" } }
    var done: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "done" && now - $0.since < Self.doneHold }
    }

    /// The session that is busiest right now (most recent activity).
    var activeSession: Session? { working.max { $0.updated < $1.updated } }

    private func computeMood() -> Mood {
        let now = Date().timeIntervalSince1970
        if !waiting.isEmpty { return .waiting }
        if let s = activeSession {
            if working.count > 1 { return .juggling }                        // one ball per session
            if s.state == "oops" && now - s.since < Self.flashSeconds { return .oops }
            if s.state == "denied" && now - s.since < Self.flashSeconds { return .denied }
            if s.state == "compacting" { return .compacting }
            if s.agents > 0 { return .subagent }
            if s.workStart > 0, now - s.workStart > 600, Int(now / 15) % 4 == 0 { return .marathon }   // a long turn: now and then, a breather
            if ["thinking", "oops", "denied"].contains(s.state) {
                // Tools often follow each other within a second: keep the last look until thinking really lasts.
                let fresh = s.state == "thinking" && now - s.since < Self.thinkingAfter
                if fresh { return Self.toolMood(s.tool) }
                return .thinking
            }
            return Self.toolMood(s.tool)
        }
        let failed = sessions.filter { $0.state == "broken" && now - $0.since < 90 }
        if !failed.isEmpty { return .broken }
        if !done.isEmpty {
            let d = finishedTurnSeconds
            return d <= 0 ? .done : d >= 600 ? .victory : d < 15 ? .thumbsup : .done
        }
        if sessions.contains(where: { $0.state == "nudge" && now - $0.since < 600 }) { return .nudge }
        if sessions.contains(where: { $0.state == "idle" && $0.tool.isEmpty && now - $0.since < 4 && $0.since >= launchedAt - 2 }) { return .hello }
        if byeUntil > now { return .bye }
        let lastActivity = max(launchedAt, sessions.map(\.updated).max() ?? 0)
        let idleFor = now - lastActivity
        if idleFor > Self.sleepAfter { return .sleeping }
        if let f = contextFill, f >= 0.85 { return .stuffed }
        if tiredLevel != nil { return .tired }
        if idleFor > 45 {   // nothing to do for a while: pick up a hobby
            let hobbies: [Mood] = [.dancing, .fishing, .coffee, .stargazing, .idle]
            return hobbies[Int((idleFor - 45) / 25) % hobbies.count]
        }
        return .idle
    }

    /// Plan usage in percent while it is nearly used up (5 h window >= 90 %, week >= 95 %), else nil.
    var tiredLevel: Double? { tired?.used }
    var tired: (used: Double, reset: Double)? {
        let now = Date().timeIntervalSince1970
        let hit = [fiveKnown.flatMap { $0.used >= 90 ? $0 : nil }, weekKnown.flatMap { $0.used >= 95 ? $0 : nil }]
            .compactMap { $0 }.filter { $0.reset > now }
        return hit.max { $0.used < $1.used }
    }

    private func pollLimits(_ now: Double) {
        guard now - lastLimitPoll >= 3, !sessions.isEmpty else { return }
        lastLimitPoll = now
        let (d, l) = detailInfo()
        if let l {
            if let u = l.fiveHour, let r = l.fiveReset { fiveKnown = (u, r) }
            if let u = l.week, let r = l.weekReset { weekKnown = (u, r) }
        }
        // Context fill: needs the window size (known from the Terminal status line, or a [1m] model).
        if let d, d.contextTokens > 0, let limit = l?.contextLimit ?? (d.model.contains("[1m]") ? 1_000_000 : nil) {
            contextFill = Double(d.contextTokens) / Double(limit)
        } else {
            contextFill = nil
        }
    }

    /// How long the turn that just finished took (for the "worth a sound" check).
    var finishedTurnSeconds: Double {
        guard let s = done.max(by: { $0.since < $1.since }), s.since > s.workStart else { return 0 }
        return s.since - s.workStart
    }

    private func dots() -> [DotKind] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { now - $0.updated < 3 * 3600 }.sorted { $0.id < $1.id }.map { s in
            if s.state == "waiting" { return .waiting }
            if Self.workingStates.contains(s.state), now - s.updated < Self.staleWorking { return .working }
            if s.state == "done", now - s.since < Self.doneHold { return .done }
            return .idle
        }
    }

    // MARK: Details (shown when you tap the mascot)

    private let reader = TranscriptReader()
    private var detailCache: (at: Double, sid: String?, details: SessionDetails?, limits: Limits?)?

    /// The session the bar is currently about: the one driving the mood, else the most recent.
    var focusSession: Session? {
        let group: [Session]
        switch mood {
        case .waiting: group = waiting
        case .done, .victory, .thumbsup: group = done
        case .nudge, .idle, .sleeping, .tired, .stuffed, .hello, .bye, .broken, .dancing, .fishing, .coffee, .stargazing: group = sessions
        default: group = working
        }
        return (group.isEmpty ? sessions : group).max { $0.updated < $1.updated }
    }

    func detailInfo() -> (SessionDetails?, Limits?) {
        let now = CACurrentMediaTime()
        let sid = focusSession?.id
        if let c = detailCache, now - c.at < 1, c.sid == sid { return (c.details, c.limits) }
        var d: SessionDetails?
        if let sid {
            let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
            if let lines = (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n"), lines.count > 1 {
                var info = reader.details(transcript: lines[0]) ?? SessionDetails()
                // Lines 5-6 come from the hook; a session last seen by an older hook only has its folder.
                info.project = lines.count > 5 ? lines[4] : (lines[1] as NSString).lastPathComponent
                info.branch = lines.count > 5 ? lines[5] : ""
                if let s = focusSession, s.workStart > 0 {
                    let end = Self.workingStates.contains(s.state) || s.state == "waiting" ? Date().timeIntervalSince1970 : s.since
                    if end > s.workStart { info.turn = Self.duration(end - s.workStart) }
                }
                d = info
            }
        }
        var l: Limits?
        if let sid, let d { l = Limits.read(sessionId: sid, details: d) }
        detailCache = (now, sid, d, l)
        return (d, l)
    }

    // MARK: Jump to the session (tap)

    /// Brings the app running the focus session to the front (Terminal, iTerm, VS Code, Claude...).
    func activateFocusApp() {
        var target: NSRunningApplication?
        if let sid = focusSession?.id {
            let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
            let lines = (try? String(contentsOf: meta, encoding: .utf8))?
                .components(separatedBy: "\n") ?? []
            // Walk up from the first ancestor still alive to the GUI app that owns it.
            let pids = (lines.count > 3 ? lines[3] : "").split(separator: " ").compactMap { pid_t($0) }
            if let live = pids.first(where: { kill($0, 0) == 0 }) { target = Self.guiApp(above: live) }
            if target == nil, lines.count > 2, !lines[2].isEmpty {
                target = NSRunningApplication.runningApplications(withBundleIdentifier: lines[2]).first
            }
        }
        if target == nil {   // no session info: fall back to the Claude desktop app if it's open
            target = NSRunningApplication.runningApplications(withBundleIdentifier: "com.anthropic.claudefordesktop").first
        }
        guard let target else { return }
        // macOS 14 ignores activateIgnoringOtherApps; asking Launch Services to open the (already running) app
        // brings it forward from a background app like this one.
        if let url = target.bundleURL {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, _ in }
        } else {
            target.activate(options: [.activateAllWindows])
        }
    }

    private static func guiApp(above pid: pid_t) -> NSRunningApplication? {
        var p = pid
        for _ in 0..<20 where p > 1 {
            if let app = NSRunningApplication(processIdentifier: p), app.activationPolicy == .regular { return app }
            p = parentPid(p)
        }
        return nil
    }

    private static func parentPid(_ pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }

    // MARK: Text for the bar

    func scene() -> Scene {
        let t = CACurrentMediaTime() - animStart
        let now = Date().timeIntervalSince1970
        let isPreview = preview != nil
        let sessionDots = isPreview ? [] : dots()
        let dotText = String(repeating: ".", count: Int(t * 2.5) % 4)
        let s = isPreview ? nil : activeSession
        let elapsed = s.map { $0.workStart > 0 ? now - $0.workStart : t } ?? t
        let turn = " · " + Self.duration(elapsed)
        func make(_ title: String, _ sub: String, level: Double = 0, agents: Int = 0) -> Scene {
            Scene(mood: mood, t: t, title: title, subtitle: sub, level: level, dots: sessionDots, agents: agents)
        }
        let tool = s?.tool ?? ""
        switch mood {
        case .idle: return make("Ready", "Waiting for your prompt")
        case .sleeping:
            let idleFor = Self.duration(now - max(launchedAt, sessions.map(\.updated).max() ?? 0))
            return make("Zzz", isPreview ? "Quiet for a while" : "Quiet for \(idleFor) · send a prompt to wake me")
        case .tired:
            let k = isPreview ? (used: 93.0, reset: now + 4500) : tired
            let sub = k.map { "Plan usage \(Int($0.used.rounded()))% · resets in \(DetailsRenderer.resetIn($0.reset))" } ?? "Plan usage is almost used up"
            return make("Running low", sub, level: k?.used ?? 93)
        case .stuffed:
            let f = isPreview ? 0.91 : (contextFill ?? 0.9)
            return make("Stuffed", "Context \(Int((f * 100).rounded()))% full · time for /compact", level: f * 100)
        case .waiting:
            let n = waiting.count
            return make("Needs you", n > 1 ? "\(n) sessions are asking for permission" : "Claude is asking for permission")
        case .nudge: return make("Your turn", "Claude is waiting for your next message")
        case .hello: return make("Hello!", "New session started")
        case .bye: return make("See you!", "Session closed")
        case .oops: return make("Oops!", "A tool call failed · Claude is carrying on")
        case .denied: return make("Denied", "Permission denied · Claude will try another way")
        case .broken: return make("Hit a snag", "The turn ended on an error · check the session")
        case .victory:
            let d = isPreview ? 1450 : finishedTurnSeconds
            return make("Victory!", "A long one: finished in \(Self.duration(d))")
        case .thumbsup:
            let d = isPreview ? 8 : finishedTurnSeconds
            return make("Done!", "Finished in \(Self.duration(d))")
        case .done:
            var sub = "All finished"
            if let s = done.max(by: { $0.since < $1.since }), !isPreview, s.workStart > 0, s.since > s.workStart {
                sub = "Finished in \(Self.duration(s.since - s.workStart))"
            }
            return make("Done!", sub)
        case .dancing: return make("Vibing", "Nothing to do, so: dance break")
        case .fishing: return make("Fishing", "Nothing to do, so: gone fishing")
        case .coffee: return make("Coffee break", "Nothing to do, so: coffee time")
        case .stargazing: return make("Stargazing", "Nothing to do, so: counting stars")
        case .juggling:
            let n = isPreview ? 3 : working.count
            return make("Juggling" + dotText, "\(n) sessions at once" + turn, agents: n)
        case .subagent:
            let n = isPreview ? 3 : max(1, s?.agents ?? 1)
            return make("Delegating" + dotText, (n == 1 ? "1 subagent is working" : "\(n) subagents are working") + turn, agents: n)
        case .thinking: return make("Thinking" + dotText, "Working out the next step" + turn)
        case .compacting: return make("Compacting" + dotText, "Squeezing the conversation down" + turn)
        case .marathon: return make("Still going" + dotText, "A long turn, and Claude is still at it" + turn)
        case .working:
            let w = working.sorted { $0.updated > $1.updated }
            var sub = "Editing files" + turn
            if let s = w.first, !isPreview { sub = Self.label(for: s.tool) + turn }
            // A new spinner verb every few seconds, starting somewhere different each prompt.
            let seed = Int(working.first?.workStart ?? 0) % SpinnerVerbs.all.count
            let verb = SpinnerVerbs.all[(seed + Int(t / 3.2) * 11) % SpinnerVerbs.all.count]  // 11 is coprime with the count, so every verb comes up
            return make(verb + dotText, sub)
        case .reading, .searching, .surfing, .typing, .testing, .installing, .shipping, .planning, .studying, .plugging:
            return make(mood.title + dotText, (isPreview ? Self.previewLabel(mood) : Self.label(for: tool)) + turn)
        }
    }

    static func previewLabel(_ m: Mood) -> String {
        switch m {
        case .reading: return "Reading files"
        case .searching: return "Searching the code"
        case .surfing: return "Browsing the web"
        case .typing: return "Running a command"
        case .testing: return "Running the tests"
        case .installing: return "Installing packages"
        case .shipping: return "Shipping your code"
        case .planning: return "Planning"
        case .studying: return "Using a skill"
        default: return "Using a tool"
        }
    }

    static func label(for tool: String) -> String {
        switch tool {
        case "": return "Thinking"
        case "Bash.ship": return "Shipping your code"
        case "Bash.test": return "Running the tests"
        case "Bash.install": return "Installing packages"
        case "Bash.web": return "Calling the network"
        case "Bash.build": return "Building"
        case "Skill": return "Using a skill"
        case "Bash", "BashOutput", "KillShell": return "Running a command"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return "Editing files"
        case "Read": return "Reading files"
        case "Grep", "Glob", "LS": return "Searching the code"
        case "WebFetch", "WebSearch": return "Browsing the web"
        case "Task", "Agent": return "Running a subagent"
        case "TodoWrite", "TaskCreate", "TaskUpdate", "TaskList", "TaskGet", "EnterPlanMode", "ExitPlanMode": return "Planning"
        case "ToolSearch": return "Finding a tool"
        default:
            // mcp__server__some_tool -> "Using some tool"
            guard tool.hasPrefix("mcp__"), let name = tool.components(separatedBy: "__").last, !name.isEmpty else { return tool }
            return "Using " + name.replacingOccurrences(of: "_", with: " ")
        }
    }

    static func duration(_ s: Double) -> String {
        let s = Int(max(0, s))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \(s % 3600 / 60)m"
    }
}

// MARK: - Spinner verbs (the playful words Claude Code shows while it works)

enum SpinnerVerbs {
    // Only words of similar width (about 65-86 pt at the title font), so the subtitle column
    // stays tight: no gap left by one very long word, no tiny ones that look lost.
    static let all = [
        "Forging", "Herding", "Stewing", "Brewing", "Ideating", "Crafting", "Honking",
        "Hustling", "Whirring", "Thinking", "Clauding", "Doodling", "Noodling", "Hatching",
        "Finagling", "Churning", "Shucking", "Puttering", "Tinkering", "Moseying", "Conjuring",
        "Mustering", "Wrangling", "Pondering", "Crunching", "Cogitating", "Marinating", "Simmering",
    ]
}

// MARK: - Views

final class MascotView: NSView {
    let model: StatusModel
    let compact: Bool
    var onTap: (() -> Void)?
    var onLongPress: (() -> Void)?
    private var swallowTap = false
    /// Full bar only: show model / context / usage instead of the status text.
    var detailsUntil: Double = 0
    var showingDetails: Bool { !compact && CACurrentMediaTime() < detailsUntil }
    func toggleDetails() { detailsUntil = showingDetails ? 0 : CACurrentMediaTime() + 15 }

    init(model: StatusModel, compact: Bool) {
        self.model = model
        self.compact = compact
        super.init(frame: NSRect(x: 0, y: 0, width: compact ? 46 : MascotView.fullWidth, height: 30))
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

    static let fullWidth: CGFloat = 660
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: compact ? 46 : Self.fullWidth, height: 30) }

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

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        if showingDetails {
            Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
            let (d, l) = model.detailInfo()
            DetailsRenderer.draw(c, bounds: bounds, details: d, limits: l)
        } else {
            Renderer.draw(c, bounds: bounds, scene: model.scene(), compact: compact)
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate, NSMenuDelegate {
    let model = StatusModel()
    let trayId = NSTouchBarItem.Identifier("com.touchbarclaude.tray")
    let mainId = NSTouchBarItem.Identifier("com.touchbarclaude.main")
    var bar: NSTouchBar!
    var trayView: MascotView!
    var fullView: MascotView!
    var statusItem: NSStatusItem!
    var timer: Timer?
    let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    /// Bring the bar back on every status change, Ready included. Closing it with ✕ (or Hide)
    /// still works: it stays closed until Claude's status next changes.
    var keepShowing: Bool {
        get { UserDefaults.standard.object(forKey: "keepShowing") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keepShowing") }
    }
    let keepItem = NSMenuItem(title: "Keep on Touch Bar", action: nil, keyEquivalent: "")
    /// While any screenshot UI is on screen (⌘⇧3 thumbnail, ⌘⇧4 crosshair, ⌘⇧5 toolbar, ⌘⇧6),
    /// the bar steps aside so the Touch Bar shows the screenshot controls (Cancel, Options...).
    private var steppedAside = false
    private var lastScreenshotCheck = 0.0
    private static let screenshotApps: Set<String> = ["com.apple.screencaptureui", "com.apple.screencapture", "com.apple.Screenshot"]

    /// Checks window owners only (no window titles or contents, so no Screen Recording permission).
    private static func screenshotOnScreen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return list.contains { w in
            let name = (w[kCGWindowOwnerName as String] as? String ?? "").lowercased()
            if name.contains("screencapture") || name == "screenshot" { return true }
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t else { return false }
            return screenshotApps.contains(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "")
        }
    }

    private func checkScreenshot() {
        let now = CACurrentMediaTime()
        guard now - lastScreenshotCheck > 0.4 else { return }
        lastScreenshotCheck = now
        let on = Self.screenshotOnScreen()
        if on, !steppedAside {
            steppedAside = true
            PrivateTouchBar.minimize(bar)
        } else if !on, steppedAside {
            steppedAside = false
            if keepShowing { showBar() }
        }
    }

    /// Sound alerts: a "Ping" when Claude needs you, a "Glass" when a turn that took a while finishes.
    var soundOn: Bool {
        get { UserDefaults.standard.object(forKey: "soundAlerts") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "soundAlerts") }
    }
    /// "auto" follows the calendar (Santa hat in December, party hat at New Year, witch hat in Halloween week).
    var costumeSetting: String {
        get { UserDefaults.standard.string(forKey: "costume") ?? "auto" }
        set { UserDefaults.standard.set(newValue, forKey: "costume") }
    }
    private func applyCostume() {
        switch costumeSetting {
        case "auto": Renderer.accessory = Accessory.today()
        case "none": Renderer.accessory = .none
        default: Renderer.accessory = Accessory(rawValue: costumeSetting) ?? .none
        }
    }
    private var costumeItems: [NSMenuItem] = []
    @objc private func pickCostume(_ sender: NSMenuItem) {
        costumeSetting = sender.representedObject as? String ?? "auto"
        applyCostume()
        for it in costumeItems { it.state = (it.representedObject as? String) == costumeSetting ? .on : .off }
    }
    let soundItem = NSMenuItem(title: "Sound alerts", action: nil, keyEquivalent: "")
    private var launched = false

    private func playAlert(for m: Mood) {
        guard soundOn, launched, !model.isPreviewing else { return }
        switch m {
        case .waiting: NSSound(named: "Ping")?.play()
        case .done where model.finishedTurnSeconds >= 15: NSSound(named: "Glass")?.play()
        case .victory: NSSound(named: "Hero")?.play()
        case .broken: NSSound(named: "Basso")?.play()
        case .nudge: NSSound(named: "Tink")?.play()
        default: break
        }
    }

    var autoShow: Bool {
        get { UserDefaults.standard.object(forKey: "autoShow") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoShow") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
        Renderer.workingTitleWidth = (SpinnerVerbs.all + Mood.allCases.filter(\.dotted).map(\.title))
            .map { NSAttributedString(string: $0 + "...", attributes: [.font: titleFont]).size().width }
            .max() ?? 82
        fullView = MascotView(model: model, compact: false)
        fullView.widthAnchor.constraint(equalToConstant: MascotView.fullWidth).isActive = true
        trayView = MascotView(model: model, compact: true)
        trayView.widthAnchor.constraint(equalToConstant: 46).isActive = true
        // Tap: jump to the app running Claude. Long-press: model / context / usage details.
        trayView.onTap = { [weak self] in self?.showBar() }
        trayView.onLongPress = { [weak self] in
            self?.showBar()
            self?.fullView.detailsUntil = CACurrentMediaTime() + 15
        }
        fullView.onTap = { [weak self] in self?.model.activateFocusApp() }
        fullView.onLongPress = { [weak self] in self?.fullView.toggleDetails() }

        bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [mainId]

        let tray = NSCustomTouchBarItem(identifier: trayId)
        tray.view = trayView
        PrivateTouchBar.addSystemTrayItem(tray)
        PrivateTouchBar.setControlStripPresence(trayId, true)
        PrivateTouchBar.showCloseBox(false)   // no ✕: hide the bar from the menu bar icon instead

        setupMenuBar()

        model.onMoodChange = { [weak self] m in
            guard let self else { return }
            self.playAlert(for: m)
            guard !self.steppedAside else { return }
            if self.keepShowing || (self.autoShow && m != .idle) { self.showBar() }
        }
        applyCostume()
        model.tick()
        launched = true
        showBar()

        timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.frame() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    private var lastCostumeCheck = 0.0
    private func frame() {
        model.tick()
        if CACurrentMediaTime() - lastCostumeCheck > 600 { lastCostumeCheck = CACurrentMediaTime(); applyCostume() }
        checkScreenshot()
        fullView.needsDisplay = true
        trayView.needsDisplay = true
    }

    @objc func showBar() { PrivateTouchBar.present(bar, trayId: trayId) }
    @objc func hideBar() { PrivateTouchBar.minimize(bar) }

    @objc private func toggleKeep(_ sender: NSMenuItem) {
        keepShowing.toggle()
        sender.state = keepShowing ? .on : .off
        if keepShowing { showBar() }
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard id == mainId else { return nil }
        let item = NSCustomTouchBarItem(identifier: id)
        item.view = fullView
        return item
    }

    // MARK: Menu bar

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = Self.menuIcon()
        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show on Touch Bar", action: #selector(showBar), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Hide from Touch Bar", action: #selector(hideBar), keyEquivalent: "").target = self
        keepItem.action = #selector(toggleKeep(_:))
        keepItem.target = self
        keepItem.state = keepShowing ? .on : .off
        menu.addItem(keepItem)
        let auto = menu.addItem(withTitle: "Pop up when status changes", action: #selector(toggleAuto(_:)), keyEquivalent: "")
        auto.target = self
        auto.state = autoShow ? .on : .off
        soundItem.action = #selector(toggleSound(_:))
        soundItem.target = self
        soundItem.state = soundOn ? .on : .off
        menu.addItem(soundItem)
        menu.addItem(.separator())
        let previewMenu = NSMenu()
        for (gi, (group, moods)) in Mood.groups.enumerated() {
            if gi > 0 { previewMenu.addItem(.separator()) }
            let head = NSMenuItem(title: group.uppercased(), action: nil, keyEquivalent: "")
            head.isEnabled = false
            head.attributedTitle = NSAttributedString(string: group.uppercased(), attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor])
            previewMenu.addItem(head)
            for m in moods {
                let it = previewMenu.addItem(withTitle: m.menuTitle, action: #selector(preview(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = m.rawValue
            }
        }
        let p = menu.addItem(withTitle: "Preview animation", action: nil, keyEquivalent: "")
        menu.setSubmenu(previewMenu, for: p)
        let costumeMenu = NSMenu()
        for (title, key) in [("Automatic (by date)", "auto"), ("None", "none"), ("Santa hat", "santa"), ("Party hat", "party"), ("Witch hat", "witch")] {
            let it = costumeMenu.addItem(withTitle: title, action: #selector(pickCostume(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = key
            it.state = key == costumeSetting ? .on : .off
            costumeItems.append(it)
        }
        let cm = menu.addItem(withTitle: "Costume", action: nil, keyEquivalent: "")
        menu.setSubmenu(costumeMenu, for: cm)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Touchbar Claude", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        let s = model.scene()
        statusLine.title = "\(s.title.trimmingCharacters(in: CharacterSet(charactersIn: "."))) — \(s.subtitle)"
    }

    @objc private func toggleSound(_ sender: NSMenuItem) {
        soundOn.toggle()
        sender.state = soundOn ? .on : .off
        if soundOn { NSSound(named: "Ping")?.play() }
    }

    @objc private func toggleAuto(_ sender: NSMenuItem) {
        autoShow.toggle()
        sender.state = autoShow ? .on : .off
    }

    @objc private func preview(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = Mood(rawValue: raw) else { return }
        showBar()
        model.startPreview(m)
    }

    private static func menuIcon() -> NSImage {
        let img = NSImage(size: NSSize(width: 26, height: 18), flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            Renderer.draw(c, bounds: r.insetBy(dx: 0, dy: 0), scene: Scene(mood: .idle, t: 0, title: "", subtitle: ""), compact: true)
            return true
        }
        return img
    }
}

// `TouchbarClaude --version` style CLI flags are not needed; just run the app.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
