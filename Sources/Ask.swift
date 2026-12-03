import Cocoa

/// A permission request or question Claude Code is waiting on, handed over by the hook as
/// ask/<session>.<hook pid>.json. Tapping a choice writes the matching .answer file, which that hook
/// prints as its PermissionRequest decision. Claude Code keeps its own dialog up meanwhile: the first
/// answer wins.
struct PendingAsk {
    struct Choice { let label: String; let output: [String: Any]; let primary: Bool }

    let key: String          // file name + date: a new request gets new buttons
    let path: URL
    let title: String        // shown before the buttons
    let choices: [Choice]

    static var dir: URL { StatusModel.base.appendingPathComponent("ask") }

    /// The session's pending requests, newest first, with the key each would be shown under.
    static func pending(sid: String) -> [(url: URL, key: String)] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let found = names.filter { $0.hasPrefix(sid + ".") && $0.hasSuffix(".json") }.compactMap { name -> (URL, Date)? in
            let url = dir.appendingPathComponent(name)
            guard let date = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return nil }
            return (url, date)
        }
        return found.sorted { $0.1 > $1.1 }.map { ($0.0, "\($0.0.lastPathComponent) \($0.1.timeIntervalSince1970)") }
    }

    static func load(_ url: URL, key: String) -> PendingAsk? {
        guard let data = try? Data(contentsOf: url),
              let p = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let tool = p["tool_name"] as? String ?? ""
        let input = p["tool_input"] as? [String: Any] ?? [:]
        func decision(_ d: [String: Any]) -> [String: Any] {
            ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": d]]
        }

        if tool == "AskUserQuestion" {
            // One single-choice question fits on the Touch Bar; anything else is answered in Claude.
            guard let qs = input["questions"] as? [[String: Any]], qs.count == 1, let q = qs.first,
                  (q["multiSelect"] as? Bool) != true, let text = q["question"] as? String,
                  let opts = q["options"] as? [[String: Any]], !opts.isEmpty else { return nil }
            let choices = opts.prefix(4).compactMap { o -> Choice? in
                guard let label = o["label"] as? String else { return nil }
                var answered = input
                answered["answers"] = [text: label]
                return Choice(label: label, output: decision(["behavior": "allow", "updatedInput": answered]), primary: false)
            }
            return PendingAsk(key: key, path: url, title: text, choices: choices)
        }

        let deny = decision(["behavior": "deny", "message": "The user denied this from the Touch Bar."])
        if tool == "ExitPlanMode" {
            return PendingAsk(key: key, path: url, title: "Claude's plan is ready", choices: [
                Choice(label: "Approve plan", output: decision(["behavior": "allow"]), primary: true),
                Choice(label: "Keep planning", output: deny, primary: false),
            ])
        }
        var choices = [Choice(label: "Allow", output: decision(["behavior": "allow"]), primary: true)]
        if let suggestions = p["permission_suggestions"] as? [Any], !suggestions.isEmpty {
            choices.append(Choice(label: "Always allow",
                                  output: decision(["behavior": "allow", "updatedPermissions": suggestions]), primary: false))
        }
        choices.append(Choice(label: "Deny", output: deny, primary: false))
        return PendingAsk(key: key, path: url, title: summary(tool: tool, input: input), choices: choices)
    }

    /// What Claude wants to do, in a few words: the command, the file, the address.
    private static func summary(tool: String, input: [String: Any]) -> String {
        var detail = ""
        if let c = input["command"] as? String {
            detail = c.split(separator: "\n").first.map(String.init) ?? c
        } else if let f = (input["file_path"] ?? input["notebook_path"] ?? input["path"]) as? String {
            detail = (f as NSString).lastPathComponent
        } else if let u = input["url"] as? String {
            detail = URL(string: u)?.host ?? u
        }
        let name = tool.hasPrefix("mcp__") ? (tool.components(separatedBy: "__").last ?? tool) : tool
        return detail.isEmpty ? name : "\(name): \(detail)"
    }

    func answer(_ c: Choice) {
        guard let data = try? JSONSerialization.data(withJSONObject: c.output) else { return }
        let base = path.deletingPathExtension()
        let tmp = base.appendingPathExtension("answer.tmp"), dst = base.appendingPathExtension("answer")
        guard (try? data.write(to: tmp)) != nil else { return }
        rename(tmp.path, dst.path)   // the hook sees the whole answer or nothing
    }
}

/// The Touch Bar row for a pending ask: small Claude, what it's asking, and one button per choice.
final class AskRow: NSStackView {
    let mascot: MascotView
    private let label = NSTextField(labelWithString: "")
    private var ask: PendingAsk?
    var onAnswer: ((PendingAsk, PendingAsk.Choice) -> Void)?

    init(model: StatusModel) {
        mascot = MascotView(model: model, compact: true)
        super.init(frame: .zero)
        orientation = .horizontal
        spacing = 8
        label.font = .systemFont(ofSize: 13)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.widthAnchor.constraint(lessThanOrEqualToConstant: 320).isActive = true
        mascot.widthAnchor.constraint(equalToConstant: 46).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ a: PendingAsk) {
        ask = a
        arrangedSubviews.forEach { removeArrangedSubview($0); $0.removeFromSuperview() }
        label.stringValue = a.title
        addArrangedSubview(mascot)
        addArrangedSubview(label)
        for (i, c) in a.choices.enumerated() {
            let b = NSButton(title: c.label, target: self, action: #selector(tapped(_:)))
            b.tag = i
            if c.primary { b.bezelColor = .systemBlue }
            b.setContentCompressionResistancePriority(.required, for: .horizontal)
            addArrangedSubview(b)
        }
    }

    @objc private func tapped(_ b: NSButton) {
        guard let a = ask, a.choices.indices.contains(b.tag) else { return }
        onAnswer?(a, a.choices[b.tag])
    }
}
