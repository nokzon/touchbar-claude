import Cocoa

// Session chips: one chip per Claude Code session on the full bar, so you can see at a glance
// which terminal tab needs you next, and tap a chip to jump straight to that tab.

struct Chip {
    /// Sort order: asking for permission first, then finished (your turn), then working, then idle.
    enum Kind: Int { case waiting = 0, done, working, idle }
    var sessionId: String
    var kind: Kind
    var name: String
    var elapsed: Double?   // how long it has been waiting on you; nil while working or idle
}

/// The hook's per-session meta file (transcript, cwd, app, pid chain, project, branch),
/// re-read at most every 2 seconds per session.
enum SessionMeta {
    static let dir = StatusModel.dir.deletingLastPathComponent().appendingPathComponent("meta")
    private static var cache: [String: (at: Double, lines: [String])] = [:]

    static func lines(_ sid: String) -> [String] {
        let now = CACurrentMediaTime()
        if let c = cache[sid], now - c.at < 2 { return c.lines }
        let l = (try? String(contentsOf: dir.appendingPathComponent(sid), encoding: .utf8))?
            .components(separatedBy: "\n") ?? []
        cache[sid] = (now, l)
        return l
    }

    /// False once every process in the session's pid chain has exited (tab closed, Claude killed
    /// without its SessionEnd hook). True when there is no chain to check.
    /// A spare process Claude Code starts ahead of the next background job: it reports a session
    /// start but has no transcript and no tab, so its chip could never jump anywhere.
    static func isSpare(_ s: StatusModel.Session) -> Bool {
        guard s.state == "idle", let path = lines(s.id).first, !path.isEmpty else { return false }
        return !FileManager.default.fileExists(atPath: path)
    }

    static func isAlive(_ sid: String) -> Bool {
        let l = lines(sid)
        let pids = (l.count > 3 ? l[3] : "").split(separator: " ").compactMap { pid_t($0) }
        return pids.isEmpty || pids.contains { kill($0, 0) == 0 }
    }

    /// Project name and a short label: the branch's last part, or the project when on main/master.
    static func names(_ sid: String) -> (project: String, short: String) {
        let l = lines(sid)
        var project = l.count > 4 ? l[4] : ""
        if project.isEmpty, l.count > 1 { project = (l[1] as NSString).lastPathComponent }
        let branch = l.count > 5 ? l[5] : ""
        if !branch.isEmpty, branch != "main", branch != "master" {
            return (project, String(branch.split(separator: "/").last ?? Substring(branch)))
        }
        return (project, project.isEmpty ? "session" : project)
    }
}

extension StatusModel {
    func chips() -> [Chip] {
        let now = Date().timeIntervalSince1970
        var out: [(chip: Chip, since: Double, project: String)] = []
        for s in sessions where SessionMeta.isAlive(s.id) {
            let kind: Chip.Kind, elapsed: Double?
            switch s.state {
            case "waiting": kind = .waiting; elapsed = now - s.since
            case "done": kind = .done; elapsed = now - s.since
            case "working" where now - s.updated < Self.staleWorking: kind = .working; elapsed = nil
            default: kind = .idle; elapsed = nil
            }
            let (project, short) = SessionMeta.names(s.id)
            let name = SessionTitles.title(sessionId: s.id) ?? short
            out.append((Chip(sessionId: s.id, kind: kind, name: name, elapsed: elapsed), s.since, project))
        }
        // Projects sharing a prefix ("datadingo-app", "datadingo-api") show only what differs.
        // Each project drops the longest prefix it shares with any other one.
        let projects = Array(Set(out.map(\.project).filter { !$0.isEmpty }))
        var short: [String: String] = [:]
        for p in projects {
            let cut = projects.filter { $0 != p }.map { Self.sharedPrefix([p, $0]) }.max() ?? 0
            short[p] = String(p.dropFirst(cut))
        }
        for i in out.indices where out[i].chip.name == out[i].project {
            out[i].chip.name = short[out[i].project] ?? out[i].project
        }
        // The same label twice: first add the project (one branch in two repos), then number them.
        var counts = Dictionary(grouping: out, by: { $0.chip.name }).mapValues(\.count)
        for i in out.indices where counts[out[i].chip.name, default: 0] > 1 && (short[out[i].project] ?? out[i].project) != out[i].chip.name {
            out[i].chip.name = "\(short[out[i].project] ?? out[i].project) · \(out[i].chip.name)"
        }
        counts = Dictionary(grouping: out, by: { $0.chip.name }).mapValues(\.count)
        var seen: [String: Int] = [:]
        for i in out.indices.sorted(by: { out[$0].chip.sessionId < out[$1].chip.sessionId })
        where counts[out[i].chip.name, default: 0] > 1 {
            let n = seen[out[i].chip.name, default: 0] + 1
            seen[out[i].chip.name] = n
            if n > 1 { out[i].chip.name += " \(n)" }
        }
        // Within a group, the one that has been in that state longest comes first.
        return out.sorted { a, b in
            if a.chip.kind != b.chip.kind { return a.chip.kind.rawValue < b.chip.kind.rawValue }
            if a.since != b.since { return a.since < b.since }
            return a.chip.sessionId < b.chip.sessionId
        }.map(\.chip)
    }

    /// Length of the prefix all names share, cut back to just after a "-", "_" or "." (0 if none,
    /// or fewer than two names, or the cut would leave a name empty).
    static func sharedPrefix(_ names: [String]) -> Int {
        guard names.count >= 2, var p = names.first else { return 0 }
        for n in names.dropFirst() { while !n.hasPrefix(p) { p.removeLast() } }
        guard let sep = p.lastIndex(where: { "-_.".contains($0) }) else { return 0 }
        let len = p.distance(from: p.startIndex, to: sep) + 1
        return names.allSatisfy({ $0.count > len }) ? len : 0
    }
}

// MARK: - Drawing

enum ChipsRenderer {
    private static let nameFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    private static let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    private static let h: CGFloat = 24, pad: CGFloat = 8, dot: CGFloat = 8, gap: CGFloat = 6
    private static let spacing: CGFloat = 6, maxW: CGFloat = 190, minW: CGFloat = 72, moreW: CGFloat = 34

    private static func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: a)
    }
    private static let clay: UInt32 = 0xD97757, green: UInt32 = 0x8BD17C

    /// Draws the chips between `x0` and `maxX`; returns each chip's rect and session id for tapping.
    static func draw(_ c: CGContext, from x0: CGFloat, to maxX: CGFloat, bounds: CGRect, chips: [Chip],
                     pressed: String? = nil, pressLevel: Double = 0) -> [(CGRect, String)] {
        guard !chips.isEmpty else { return [] }
        let avail = maxX - x0
        let natural = chips.map { min(maxW, pad + dot + gap + width($0.name, nameFont) + timeWidth($0) + pad) }
        var shown = chips.count
        var widths = natural
        if natural.reduce(0, +) + spacing * CGFloat(chips.count - 1) > avail {
            // Not enough room: keep as many as fit at the minimum width, the rest go in a "+N" chip.
            if CGFloat(chips.count) * (minW + spacing) - spacing > avail {
                shown = max(1, Int((avail - moreW) / (minW + spacing)))
            }
            let room = avail - (shown < chips.count ? moreW + spacing : 0) - spacing * CGFloat(shown - 1)
            widths = fit(Array(natural.prefix(shown)), room: room)
        }

        let t = CACurrentMediaTime()
        var hits: [(CGRect, String)] = []
        var x = x0
        for (i, chip) in chips.prefix(shown).enumerated() {
            let r = CGRect(x: x, y: bounds.midY - h / 2, width: widths[i], height: h)
            c.setFillColor(background(chip.kind, t))
            c.addPath(CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil))
            c.fillPath()
            indicator(c, chip.kind, center: CGPoint(x: r.minX + pad + dot / 2, y: r.midY), t: t)
            let tx = r.minX + pad + dot + gap
            let tw = timeWidth(chip)
            text(chip.name, nameFont, NSColor(white: 1, alpha: chip.kind == .idle ? 0.6 : 1),
                 x: tx, midY: r.midY, width: r.maxX - pad - tw - tx)
            if let e = chip.elapsed {
                text(elapsedText(e), timeFont, NSColor(white: 1, alpha: 0.6), x: r.maxX - pad - tw + 5, midY: r.midY, width: tw - 5)
            }
            if chip.sessionId == pressed, pressLevel > 0 {   // pressed: a light wash and a bright edge
                let a = CGFloat(pressLevel)
                let path = CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil)
                c.setFillColor(CGColor(gray: 1, alpha: 0.28 * a))
                c.addPath(path); c.fillPath()
                c.setStrokeColor(CGColor(gray: 1, alpha: 0.9 * a))
                c.setLineWidth(1.5)
                c.addPath(CGPath(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), cornerWidth: 5.5, cornerHeight: 5.5, transform: nil))
                c.strokePath()
            }
            hits.append((r, chip.sessionId))
            x = r.maxX + spacing
        }
        if shown < chips.count {
            let r = CGRect(x: x, y: bounds.midY - h / 2, width: moreW, height: h)
            c.setFillColor(CGColor(gray: 1, alpha: 0.08))
            c.addPath(CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil))
            c.fillPath()
            text("+\(chips.count - shown)", nameFont, NSColor(white: 1, alpha: 0.7), x: r.minX + 6, midY: r.midY, width: r.width - 8)
        }
        return hits
    }

    /// Shares `room` out: chips that need less keep their natural width, the rest split what's left.
    private static func fit(_ nat: [CGFloat], room: CGFloat) -> [CGFloat] {
        var left = room, rest = nat.count, out = nat
        for i in nat.indices.sorted(by: { nat[$0] < nat[$1] }) {
            out[i] = min(nat[i], left / CGFloat(rest))
            left -= out[i]; rest -= 1
        }
        return out
    }

    private static func background(_ k: Chip.Kind, _ t: Double) -> CGColor {
        switch k {
        case .waiting: return rgb(clay, 0.45 + 0.2 * CGFloat(sin(t * 4)))   // pulses: needs you
        case .done: return rgb(green, 0.22)
        case .working: return CGColor(gray: 1, alpha: 0.10)
        case .idle: return CGColor(gray: 1, alpha: 0.05)
        }
    }

    private static func indicator(_ c: CGContext, _ k: Chip.Kind, center p: CGPoint, t: Double) {
        let r = dot / 2
        switch k {
        case .waiting:
            c.setFillColor(rgb(0xFFFFFF))
            c.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: dot, height: dot))
            c.setFillColor(rgb(clay))
            c.fill(CGRect(x: p.x - 0.75, y: p.y - 2.75, width: 1.5, height: 3.5))
            c.fill(CGRect(x: p.x - 0.75, y: p.y + 1.5, width: 1.5, height: 1.5))
        case .done:
            c.setStrokeColor(rgb(green))
            c.setLineWidth(1.8)
            c.setLineCap(.round); c.setLineJoin(.round)
            c.move(to: CGPoint(x: p.x - r, y: p.y))
            c.addLine(to: CGPoint(x: p.x - r / 3, y: p.y + r * 0.75))
            c.addLine(to: CGPoint(x: p.x + r, y: p.y - r * 0.75))
            c.strokePath()
        case .working:
            let a = CGFloat(fmod(t * 6, 2 * .pi))
            c.setStrokeColor(CGColor(gray: 1, alpha: 0.9))
            c.setLineWidth(1.6)
            c.setLineCap(.round)
            c.addArc(center: p, radius: r - 0.8, startAngle: a, endAngle: a + 4.2, clockwise: false)
            c.strokePath()
        case .idle:
            c.setStrokeColor(CGColor(gray: 1, alpha: 0.4))
            c.setLineWidth(1.2)
            c.strokeEllipse(in: CGRect(x: p.x - r + 0.6, y: p.y - r + 0.6, width: dot - 1.2, height: dot - 1.2))
        }
    }

    /// Minutes only, so the text doesn't shift every second.
    private static func elapsedText(_ s: Double) -> String {
        let m = Int(max(0, s)) / 60
        if m < 1 { return "<1m" }
        return m < 60 ? "\(m)m" : "\(m / 60)h"
    }

    private static func timeWidth(_ chip: Chip) -> CGFloat {
        guard let e = chip.elapsed else { return 0 }
        return ceil(width(elapsedText(e), timeFont)) + 5
    }

    private static func width(_ s: String, _ f: NSFont) -> CGFloat {
        NSAttributedString(string: s, attributes: [.font: f]).size().width
    }

    private static func text(_ s: String, _ f: NSFont, _ col: NSColor, x: CGFloat, midY: CGFloat, width w: CGFloat) {
        guard w > 8 else { return }
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail   // a label's start says the most: "pipedrive-a…"
        let a = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: col, .paragraphStyle: para])
        let lh = a.size().height
        a.draw(with: NSRect(x: x, y: midY - lh / 2, width: w, height: lh), options: [.usesLineFragmentOrigin])
    }
}

// MARK: - Session names

/// The session's name, as Claude Code shows it (and sets as the terminal tab's title): a name you
/// gave it, else its agent name, else its AI-written title. Read from the transcript, only the
/// bytes added since the last read, at most every 2 seconds per session.
enum SessionTitles {
    private struct Entry { var offset: UInt64 = 0; var tail = Data(); var custom = "", agent = "", ai = ""; var checked = -10.0 }
    private static var cache: [String: Entry] = [:]
    private static let needles = ["\"custom-title\"", "\"agent-name\"", "\"ai-title\""].map { Data($0.utf8) }

    static func title(sessionId sid: String) -> String? {
        if Demo.active { return Demo.title(sid) }
        if let j = jobName(sid) { return j }
        guard let path = SessionMeta.lines(sid).first, !path.isEmpty else { return nil }
        var e = cache[path] ?? Entry()
        let now = CACurrentMediaTime()
        if now - e.checked >= 2 {
            e.checked = now
            read(path, &e)
            cache[path] = e
        }
        let t = !e.custom.isEmpty ? e.custom : !e.agent.isEmpty ? e.agent : e.ai
        return t.isEmpty ? nil : t
    }

    /// A background session's job name (`~/.claude/jobs/<first 8 of the id>/state.json`). It is
    /// what `claude agents` puts in the title of the Terminal tab showing the session, and some
    /// sessions have no name in their transcript at all.
    private static var jobCache: [String: (at: Double, name: String?)] = [:]
    static func jobName(_ sid: String) -> String? {
        let now = CACurrentMediaTime()
        if let c = jobCache[sid], now - c.at < 2 { return c.name }
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/jobs/\(sid.prefix(8))/state.json")
        var name: String?
        if let d = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           (o["sessionId"] as? String) == sid, let n = o["name"] as? String, !n.isEmpty {
            name = n
        }
        jobCache[sid] = (now, name)
        return name
    }

    private static func read(_ path: String, _ e: inout Entry) {
        guard let fh = FileHandle(forReadingAtPath: path) else { return }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        if size < e.offset { e = Entry(checked: e.checked) }   // file was rewritten
        guard size > e.offset else { return }
        try? fh.seek(toOffset: e.offset)
        let new = fh.readDataToEndOfFile()
        e.offset += UInt64(new.count)
        var lines = (e.tail + new).split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        e.tail = Data(lines.removeLast())   // a half-written last line waits for the next read
        for line in lines where needles.contains(where: { line.range(of: $0) != nil }) {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
            switch o["type"] as? String {
            case "custom-title": e.custom = (o["customTitle"] as? String) ?? (o["title"] as? String) ?? e.custom
            case "agent-name": e.agent = (o["agentName"] as? String) ?? e.agent
            case "ai-title": e.ai = (o["aiTitle"] as? String) ?? e.ai
            default: break
            }
        }
    }
}

// MARK: - Jumping to the exact Terminal tab

enum TerminalTabs {
    /// The terminal device (e.g. "ttys003") of the first live process in the hook's pid chain.
    /// For a session run straight in a Terminal tab, it names that tab. (A background session
    /// shown by `claude agents` runs on its own pseudo-terminal, which no tab has.)
    static func tty(pids: [pid_t]) -> String? {
        for pid in pids where kill(pid, 0) == 0 {
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.stride
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { continue }
            let dev = info.kp_eproc.e_tdev
            guard dev != -1, let name = devname(dev, mode_t(S_IFCHR)) else { continue }
            let s = String(cString: name)
            if s.hasPrefix("ttys") { return s }
        }
        return nil
    }

    /// Whether macOS lets this app control Terminal, checked without asking you.
    static func permissionStatus() -> String {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.Terminal")
        let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false)
        switch status {
        case noErr: return "allowed: Touchbar Claude may control Terminal"
        case OSStatus(errAEEventNotPermitted): return "denied: turn it on in System Settings > Privacy & Security > Automation"
        case OSStatus(errAEEventWouldRequireUserConsent): return "not asked yet: macOS will ask on your first tap"
        case OSStatus(procNotFound): return "unknown: Terminal isn't running"
        default: return "unknown (status \(status))"
        }
    }

    private struct Tab { var window: Int32; var index: Int32; var tty: String; var title: String }

    /// Every Terminal tab. The scripts take no input, so nothing from a session ends up in them.
    /// Asks Terminal for every window's id, tab ttys and tab titles in three bulk requests (~0.2 s);
    /// walking tab by tab costs one request per tab, which took 2-5 s with ~25 windows open,
    /// longer while Terminal is busy printing. The walk stays as the fallback.
    private static func tabs() -> [Tab] {
        let bulk = """
        tell application "Terminal"
            return {id of windows, tty of tabs of windows, custom title of tabs of windows}
        end tell
        """
        var err: NSDictionary?
        if let r = NSAppleScript(source: bulk)?.executeAndReturnError(&err), err == nil, r.numberOfItems == 3,
           let ids = r.atIndex(1), let ttys = r.atIndex(2), let titles = r.atIndex(3),
           ids.numberOfItems == ttys.numberOfItems, ids.numberOfItems == titles.numberOfItems {
            var out: [Tab] = []
            var ok = true
            for wi in stride(from: 1, through: ids.numberOfItems, by: 1) {
                guard let w = ids.atIndex(wi)?.int32Value, let ts = ttys.atIndex(wi), let ns = titles.atIndex(wi),
                      ts.numberOfItems == ns.numberOfItems else { ok = false; break }
                for ti in stride(from: 1, through: ts.numberOfItems, by: 1) {
                    out.append(Tab(window: w, index: Int32(ti), tty: ts.atIndex(ti)?.stringValue ?? "",
                                   title: ns.atIndex(ti)?.stringValue ?? ""))
                }
            }
            if ok { return out }
        }
        return slowTabs()
    }

    private static func slowTabs() -> [Tab] {
        let source = """
        set out to {}
        tell application "Terminal"
            repeat with w in windows
                try -- some windows (Settings, panels) have no tabs
                    set wid to id of w
                    set i to 0
                    repeat with t in tabs of w
                        set i to i + 1
                        set end of out to {wid, i, tty of t, custom title of t}
                    end repeat
                end try
            end repeat
        end tell
        return out
        """
        var err: NSDictionary?
        guard let list = NSAppleScript(source: source)?.executeAndReturnError(&err), err == nil,
              list.numberOfItems > 0 else { return [] }
        return (1...list.numberOfItems).compactMap { i in
            guard let d = list.atIndex(i), d.numberOfItems >= 4,
                  let w = d.atIndex(1)?.int32Value, let n = d.atIndex(2)?.int32Value else { return nil }
            return Tab(window: w, index: n, tty: d.atIndex(3)?.stringValue ?? "", title: d.atIndex(4)?.stringValue ?? "")
        }
    }

    /// A tab title without Claude's leading status mark ("✳ name", "◑ name").
    private static func bareTitle(_ t: String) -> String {
        guard let sp = t.firstIndex(of: " ") else { return t }
        let mark = t[..<sp]
        return mark.count <= 2 && !mark.contains(where: { $0.isLetter || $0.isNumber }) ? String(t[t.index(after: sp)...]) : t
    }

    /// Selects the session's Terminal tab, found by its terminal device, else by its title (the
    /// session's name), and brings its window to the front. The first time, macOS asks whether
    /// Touchbar Claude may control Terminal; if you say no, this returns false.
    static func select(tty: String?, title: String?) -> Bool {
        let all = tabs()
        var match = tty.flatMap { t in all.first { $0.tty == "/dev/\(t)" } }
        if match == nil, let title, !title.isEmpty {
            match = all.first { bareTitle($0.title) == title }
                ?? (title.count >= 8 ? all.first { $0.title.contains(title) } : nil)
        }
        guard let m = match else { return false }
        let source = """
        tell application "Terminal"
            set w to window id \(m.window)
            set selected of tab \(m.index) of w to true
            set index of w to 1
            activate
        end tell
        """
        var err: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&err)
        return err == nil
    }
}
