import Cocoa
import ApplicationServices

/// The buttons next to the mascot: New session, Open folder, and (only while exactly one Terminal
/// session is asking for permission) Approve and Deny.
enum Controls {
    static let newId = NSTouchBarItem.Identifier("com.touchbarclaude.new")
    static let folderId = NSTouchBarItem.Identifier("com.touchbarclaude.folder")
    static let approveId = NSTouchBarItem.Identifier("com.touchbarclaude.approve")
    static let denyId = NSTouchBarItem.Identifier("com.touchbarclaude.deny")

    /// The project folder of a session (from the hook's meta file), if it still exists.
    static func folder(of sid: String?) -> String? {
        guard let sid else { return nil }
        let l = SessionMeta.lines(sid)
        guard l.count > 1, !l[1].isEmpty, FileManager.default.fileExists(atPath: l[1]) else { return nil }
        return l[1]
    }

    static func openFolder(of sid: String?) {
        guard let dir = folder(of: sid) else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: dir))
    }

    /// A new Terminal tab running `claude` in the session's folder (or the home folder).
    static func newSession(in sid: String?) {
        let dir = folder(of: sid) ?? NSHomeDirectory()
        // Single-quote the path for the shell, then escape it for the AppleScript string.
        let quoted = "'" + dir.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let cmd = "cd \(quoted) && claude"
        let esc = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = """
        tell application "Terminal"
            activate
            do script "\(esc)"
        end tell
        """
        var err: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&err)
    }

    /// The one session Approve / Deny would act on: exactly one session is waiting and it runs in a
    /// Terminal tab we can find. With several waiting, or one elsewhere, the buttons stay hidden,
    /// so a press can never land on a session you didn't mean.
    static func approvable(_ model: StatusModel) -> StatusModel.Session? {
        guard model.mood == .waiting, model.waiting.count == 1, let s = model.waiting.first else { return nil }
        let lines = SessionMeta.lines(s.id)
        let pids = (lines.count > 3 ? lines[3] : "").split(separator: " ").compactMap { pid_t($0) }
        guard TerminalTabs.tty(pids: pids) != nil else { return nil }
        return s
    }

    enum Answer { case approve, deny }

    /// Brings the session's Terminal tab forward and presses Return (approve: the default "Yes")
    /// or Escape (deny). Needs the Accessibility permission to press keys; asks for it the first
    /// time. Nothing is sent unless Terminal is really in front.
    static func answer(_ a: Answer, session s: StatusModel.Session) {
        let opts = ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(opts) else { return }
        let lines = SessionMeta.lines(s.id)
        let pids = (lines.count > 3 ? lines[3] : "").split(separator: " ").compactMap { pid_t($0) }
        guard TerminalTabs.select(tty: TerminalTabs.tty(pids: pids), title: nil) else { return }
        let key: CGKeyCode = a == .approve ? 36 : 53   // Return, Escape
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.Terminal" else { return }
            for down in [true, false] {
                CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)?.post(tap: .cghidEventTap)
            }
        }
    }

    static func button(_ id: NSTouchBarItem.Identifier, title: String, symbol: String?, tint: NSColor? = nil,
                       target: AnyObject, action: Selector) -> NSCustomTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: id)
        let b = NSButton(title: title, target: target, action: action)
        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            b.image = img
            b.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        }
        b.bezelColor = tint
        item.view = b
        return item
    }
}
