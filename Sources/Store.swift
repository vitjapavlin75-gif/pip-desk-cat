import AppKit
import Combine

enum SessionStatus { case working, done, attention }

struct SessionInfo: Identifiable {
    let id: String
    var project: String
    var status: SessionStatus
    var message: String
    var app: String?
    var hostSession: String?
    var updated: Date
}

struct QOption: Hashable { let label: String; let detail: String }
struct QItem { let header: String; let question: String; let options: [QOption]; let multi: Bool }

enum PendingKind {
    case ask([QItem])
    case permission(tool: String, detail: String)
    case reply(question: String, options: [String])   // the short question at the end of a Claude reply
}

final class Pending: Identifiable {
    let id = UUID()
    let session: String
    let project: String
    let kind: PendingKind
    let rawInput: [String: Any]
    let request: HookRequest
    init(session: String, project: String, kind: PendingKind, rawInput: [String: Any], request: HookRequest) {
        self.session = session; self.project = project; self.kind = kind; self.rawInput = rawInput; self.request = request
    }
}

enum Mood { case idle, sleepy, working, happy, asking, alert }

final class PetStore: ObservableObject {
    @Published var sessions: [String: SessionInfo] = [:]
    @Published var pending: [Pending] = []
    @Published var celebrateAt: Date = .distantPast
    @Published var lastActivity: Date = Date()
    /// Short end-of-reply question (Claude desktop app), remembered until that turn stops.
    var endQuestion: [String: (question: String, options: [String])] = [:]

    @Published var catchQuestions: Bool = PetStore.pref("catchQuestions", true) { didSet { save("catchQuestions", catchQuestions) } }
    @Published var onlyWhenAway: Bool = PetStore.pref("onlyWhenAway2", false) { didSet { save("onlyWhenAway2", onlyWhenAway) } }
    @Published var sounds: Bool = PetStore.pref("sounds", true) { didSet { save("sounds", sounds) } }

    private static func pref(_ k: String, _ d: Bool) -> Bool { UserDefaults.standard.object(forKey: k) as? Bool ?? d }
    private func save(_ k: String, _ v: Bool) { UserDefaults.standard.set(v, forKey: k) }

    // MARK: derived state

    var notices: [SessionInfo] {
        sessions.values.filter { $0.status != .working }.sorted { $0.updated > $1.updated }
    }
    var working: [SessionInfo] {
        sessions.values.filter { $0.status == .working }.sorted { $0.updated > $1.updated }
    }

    func mood(at now: Date) -> Mood {
        if !pending.isEmpty { return .asking }
        if notices.contains(where: { $0.status == .attention }) { return .alert }
        if now.timeIntervalSince(celebrateAt) < 3.5 { return .happy }
        if !working.isEmpty { return .working }
        if now.timeIntervalSince(lastActivity) > 15 * 60 { return .sleepy }
        return .idle
    }

    // MARK: hook events

    func handle(_ req: HookRequest) {
        let b = req.body
        let sid = b["session_id"] as? String ?? "unknown"
        let cwd = b["cwd"] as? String ?? ""
        let project = cwd.isEmpty ? "Claude" : (cwd as NSString).lastPathComponent
        lastActivity = Date()
        PipLog.write("\(req.event) tool=\(b["tool_name"] as? String ?? "-") project=\(project) app=\(req.app ?? "-") host=\(req.hostSession ?? "-")")

        func upsert(_ status: SessionStatus, _ msg: String) {
            var s = sessions[sid] ?? SessionInfo(id: sid, project: project, status: status, message: msg, app: req.app, updated: Date())
            s.status = status
            s.message = msg
            s.project = project
            s.updated = Date()
            if let a = req.app { s.app = a }
            if let h = req.hostSession { s.hostSession = h }
            sessions[sid] = s
        }

        switch req.event {
        case "UserPromptSubmit":
            req.respond(nil)
            endQuestion[sid] = nil
            upsert(.working, Self.clean(b["prompt"] as? String ?? "", limit: 90))

        case "Stop":
            let q = endQuestion.removeValue(forKey: sid)
            let text = (b["last_assistant_message"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? Self.lastAssistantText(b["transcript_path"] as? String)
                ?? "Finished."
            if let q, catchQuestions,
               NSWorkspace.shared.frontmostApplication?.bundleIdentifier != req.app || req.app == nil {
                // You're away: keep the turn open and answer from the cat.
                upsert(.done, Self.clean(text, limit: 220))
                enqueue(Pending(session: sid, project: project, kind: .reply(question: q.question, options: q.options), rawInput: [:], request: req))
                return
            }
            req.respond(nil)
            if let q {
                upsert(.attention, Self.clean(q.question, limit: 220))  // shown as "needs you"
                play("Funk")
                return
            }
            upsert(.done, Self.clean(text, limit: 220))
            celebrateAt = Date()
            play("Glass")

        case "Notification":
            req.respond(nil)
            let type = b["notification_type"] as? String ?? ""
            // Already showing something better for this session.
            if pending.contains(where: { $0.session == sid }) { return }
            if type == "idle_prompt" && sessions[sid]?.status == .done { return }
            if type == "auth_success" { return }
            upsert(.attention, Self.clean(b["message"] as? String ?? "Claude needs you", limit: 160))
            play("Funk")

        case "SessionEnd":
            req.respond(nil)
            sessions[sid] = nil
            for p in pending where p.session == sid { p.request.respond(nil) }
            pending.removeAll { $0.session == sid }

        case "PreToolUse":
            if let tool = b["tool_name"] as? String, tool.hasSuffix("ccd_turn__wrap_up") {
                req.respond(nil)
                let input = b["tool_input"] as? [String: Any] ?? [:]
                if let ask = input["ask"] as? String, !ask.isEmpty {
                    let opts = (input["actions"] as? [[String: Any]] ?? []).compactMap { a -> String? in
                        if let l = a["label"] as? String, !l.isEmpty { return l }
                        return (a["action"] as? String).map { $0.replacingOccurrences(of: "_", with: " ").capitalized }
                    }
                    endQuestion[sid] = (ask, opts)
                }
                return
            }
            guard b["tool_name"] as? String == "AskUserQuestion",
                  shouldCatch(app: req.app),
                  let input = b["tool_input"] as? [String: Any],
                  let items = Self.parseQuestions(input), !items.isEmpty
            else { req.respond(nil); return }
            enqueue(Pending(session: sid, project: project, kind: .ask(items), rawInput: input, request: req))

        case "PermissionRequest":
            let tool = b["tool_name"] as? String ?? "a tool"
            let input = b["tool_input"] as? [String: Any] ?? [:]
            guard tool != "AskUserQuestion" else { req.respond(nil); return }
            guard shouldCatch(app: req.app) else {
                // Let Claude show its own prompt, but still tell you about it.
                req.respond(nil)
                upsert(.attention, "Waiting for your OK: " + Self.clean(Self.describe(tool, input), limit: 120))
                play("Funk")
                PipLog.write("  -> passed to Claude (catching off or Claude in front)")
                return
            }
            enqueue(Pending(session: sid, project: project, kind: .permission(tool: tool, detail: Self.describe(tool, input)), rawInput: input, request: req))

        default:
            req.respond(nil)
        }
    }

    private func shouldCatch(app: String?) -> Bool {
        guard catchQuestions else { return false }
        if onlyWhenAway, let app, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == app {
            return false // you're looking at Claude right now, answer it there
        }
        return true
    }

    private func enqueue(_ p: Pending) {
        PipLog.write("  -> shown on Pip")
        p.request.onClientGone = { [weak self, id = p.id] in
            self?.pending.removeAll { $0.id == id }
        }
        pending.append(p)
        if var s = sessions[p.session] { s.updated = Date(); sessions[p.session] = s }
        play("Ping")
    }

    // MARK: answering from the pet

    func answer(_ p: Pending, answers: [String: String]) {
        var input = p.rawInput
        input["answers"] = answers
        finish(p, ["hookSpecificOutput": [
            "hookEventName": "PreToolUse",
            "permissionDecision": "allow",
            "permissionDecisionReason": "Answered from Pip",
            "updatedInput": input,
        ]])
    }

    /// Reply to an end-of-reply question: Claude carries on as if you'd typed it.
    func reply(_ p: Pending, text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        finish(p, ["decision": "block",
                   "reason": "The user answered your question from Pip, their desk pet: \"\(t)\". Treat this as their reply and continue."])
    }

    func allow(_ p: Pending) {
        finish(p, ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": ["behavior": "allow"]]])
    }

    func deny(_ p: Pending, reason: String) {
        let msg = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        finish(p, ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": [
            "behavior": "deny",
            "message": msg.isEmpty ? "The user denied this from Pip." : "The user denied this and said: \(msg)",
        ]]])
    }

    /// Let the normal prompt show up in the terminal / Claude app instead.
    func passToTerminal(_ p: Pending) {
        finish(p, nil)
        if let s = sessions[p.session] { focus(s) }
    }

    private func finish(_ p: Pending, _ json: [String: Any]?) {
        p.request.respond(json)
        pending.removeAll { $0.id == p.id }
        if var s = sessions[p.session] { s.status = .working; s.updated = Date(); sessions[p.session] = s }
    }

    // MARK: notices

    func open(_ s: SessionInfo) {
        focus(s)
        if s.status != .working { sessions[s.id] = nil }
    }

    func dismiss(_ s: SessionInfo) { if s.status != .working { sessions[s.id] = nil } }

    func clearNotices() { for s in notices { sessions[s.id] = nil } }

    private func focus(_ s: SessionInfo) {
        // Claude desktop app: open the exact chat this came from.
        if s.app == "com.anthropic.claudefordesktop", let host = s.hostSession,
           host.range(of: "^local_[A-Za-z0-9-]{1,64}$", options: .regularExpression) != nil,
           let url = URL(string: "claude://code/continue?session=\(host)") {
            NSWorkspace.shared.open(url)
            return
        }
        guard let app = s.app,
              let r = NSRunningApplication.runningApplications(withBundleIdentifier: app).first else { return }
        r.activate(options: [.activateAllWindows])
    }

    private func play(_ name: String) {
        guard sounds else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }

    // MARK: helpers

    static func parseQuestions(_ input: [String: Any]) -> [QItem]? {
        guard let qs = input["questions"] as? [[String: Any]] else { return nil }
        return qs.compactMap { q in
            guard let text = q["question"] as? String else { return nil }
            let opts = (q["options"] as? [[String: Any]] ?? []).compactMap { o -> QOption? in
                guard let l = o["label"] as? String else { return nil }
                return QOption(label: l, detail: o["description"] as? String ?? "")
            }
            return QItem(header: q["header"] as? String ?? "", question: text, options: opts, multi: q["multiSelect"] as? Bool ?? false)
        }
    }

    static func describe(_ tool: String, _ input: [String: Any]) -> String {
        func s(_ k: String) -> String? { (input[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        let home = NSHomeDirectory()
        func short(_ p: String) -> String { p.hasPrefix(home) ? "~" + p.dropFirst(home.count) : p }
        switch tool {
        case "Bash":
            let cmd = s("command") ?? ""
            if let d = s("description") { return "\(d)\n$ \(cmd)" }
            return "$ \(cmd)"
        case "Edit", "MultiEdit", "Write", "Read", "NotebookEdit":
            return short(s("file_path") ?? s("notebook_path") ?? "")
        case "WebFetch": return s("url") ?? ""
        case "WebSearch": return s("query") ?? ""
        case "ExitPlanMode": return clean(s("plan") ?? "Approve the plan?", limit: 600)
        default:
            if let d = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]) {
                return String(String(decoding: d, as: UTF8.self).prefix(400))
            }
            return ""
        }
    }

    static func clean(_ text: String, limit: Int) -> String {
        var t = text
        for token in ["**", "__", "`", "### ", "## ", "# "] { t = t.replacingOccurrences(of: token, with: "") }
        t = t.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return t.count > limit ? String(t.prefix(limit - 1)) + "…" : t
    }

    static func lastAssistantText(_ path: String?) -> String? {
        guard let path, let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        let size = fh.seekToEndOfFile()
        fh.seek(toFileOffset: size > 400_000 ? size - 400_000 : 0)
        let text = String(decoding: fh.readDataToEndOfFile(), as: UTF8.self)
        for line in text.split(separator: "\n").reversed() {
            guard let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  obj["type"] as? String == "assistant",
                  let msg = obj["message"] as? [String: Any],
                  let content = msg["content"] as? [[String: Any]] else { continue }
            let texts = content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
            if !texts.isEmpty { return texts.joined(separator: "\n") }
        }
        return nil
    }
}

/// Small log of what Pip saw, for troubleshooting: ~/Library/Logs/Pip.log
enum PipLog {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Pip.log")
    static let fmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f }()
    static func write(_ line: String) {
        let data = Data("\(fmt.string(from: Date())) \(line)\n".utf8)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           (attrs[.size] as? Int ?? 0) > 1_000_000 { try? FileManager.default.removeItem(at: url) }
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() }
        else { try? data.write(to: url) }
    }
}
