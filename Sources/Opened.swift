import Foundation

/// Notices when you open a finished session's chat in the Claude app yourself, so its button goes
/// grey just as if you had tapped it. The app keeps a file per session, which says when you last
/// opened it (`lastFocusedAt`). That isn't a documented format: if it ever changes, nothing is
/// noticed and a tap still works. Sessions in Terminal aren't covered.
enum OpenedChats {
    static let base = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")

    // Files are read on this queue, so a slow disk can't hold up the animation.
    private static let queue = DispatchQueue(label: "opened-chats", qos: .utility)
    private static var busy = false, lastCheck = -10.0                       // main thread only
    private static var read: [String: (changed: Date, opened: Double?)] = [:]   // `queue` only

    /// Looks up when each of `sessions` (finished ones not yet looked at) was last opened, at most
    /// once a second, and calls `found` on the main thread for those opened since they finished.
    static func check(_ sessions: [StatusModel.Session], now: Double, found: @escaping (StatusModel.Session, Double) -> Void) {
        guard !Demo.active, !busy, now - lastCheck >= 1 else { return }
        lastCheck = now
        let wanted: [(StatusModel.Session, String)] = sessions.compactMap { s in
            let l = SessionMeta.lines(s.id)   // line 7: the app's own id, for sessions the app runs
            guard l.count > 6, l[6].range(of: ClaudeAppSessions.idPattern, options: .regularExpression) != nil else { return nil }
            return (s, l[6])
        }
        guard !wanted.isEmpty else { return }
        busy = true
        queue.async {
            let opened = wanted.compactMap { s, id in
                lastOpened(id).flatMap { wasOpened(at: $0, afterFinishing: s.since) ? (s, $0) : nil }
            }
            DispatchQueue.main.async {
                busy = false
                for (s, at) in opened { found(s, at) }
            }
        }
    }

    /// `since` is in whole seconds, rounded down, so opening it within that second doesn't count.
    static func wasOpened(at opened: Double, afterFinishing since: Double) -> Bool { opened >= since + 1 }

    /// When the chat was last opened, in seconds since 1970. The file is only read again once it has changed.
    static func lastOpened(_ id: String, in base: URL = base) -> Double? {
        guard let (url, date) = find(id, in: base) else { return nil }
        if let r = read[id], r.changed == date { return r.opened }
        // Unreadable (say, half written): try again next time.
        guard let d = try? Data(contentsOf: url),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        let opened = (o["lastFocusedAt"] as? NSNumber).map { $0.doubleValue / 1000 }
        read[id] = (date, opened)
        return opened
    }

    /// The session's file, two folders down: <account>/<org>/local_....json. The same session can be
    /// in more than one of those folders, so this is the most recently changed copy. Looked up every
    /// time, as a newer copy may turn up later; there are only a few folders to look in.
    private static func find(_ id: String, in base: URL) -> (url: URL, changed: Date)? {
        let fm = FileManager.default
        func list(_ u: URL) -> [URL] { (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] }
        let copies: [(url: URL, changed: Date)] = list(base).flatMap(list).compactMap {
            let u = $0.appendingPathComponent("\(id).json")
            return ((try? fm.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date).map { (u, $0) }
        }
        return copies.max { $0.changed < $1.changed }
    }
}
