import Cocoa

/// What we know about one Claude Code session, read from its transcript (.jsonl).
/// Anything that isn't known for sure stays empty, and the details view hides it.
struct SessionDetails: Equatable {
    var model = ""            // e.g. "claude-opus-5-5", from the latest reply
    var effort = ""           // e.g. "medium", from the latest reply
    var contextTokens = 0     // tokens in the context window as of the latest reply
    var lastReply: Date?
    var project = ""
    var branch = ""
    var runningAgents = 0     // subagents still running, background ones included
    var lastCompact: Compaction?   // the latest time the conversation was compacted

    struct Compaction: Equatable { var at: Date; var pre: Int?; var post: Int? }

    var modelName: String { Self.prettyModel(model) }

    /// The model id without its "[1m]" marker or release date ("-20251001", or "@20251001" on Vertex).
    static func baseModel(_ id: String) -> String {
        id.replacingOccurrences(of: "[1m]", with: "")
            .replacingOccurrences(of: "[-@][0-9]{8}$", with: "", options: .regularExpression)
    }

    static func prettyModel(_ id: String) -> String {
        guard id.hasPrefix("claude-") else { return id }
        // The family may come before or after the version: claude-opus-5-5, claude-3-5-sonnet.
        let parts = baseModel(id).dropFirst(7).split(separator: "-").map(String.init)
        let isNumber = { (p: String) in p.allSatisfy { $0.isNumber || $0 == "." } }
        guard let family = parts.first(where: { !isNumber($0) }) else { return id }
        let version = parts.filter { isNumber($0) && $0.count <= 3 }.joined(separator: ".")
        return family.prefix(1).uppercased() + family.dropFirst() + (version.isEmpty ? "" : " " + version)
    }
}

/// Reads transcripts incrementally (only the bytes appended since the last read).
final class TranscriptReader {
    private struct Cache {
        var offset: UInt64 = 0
        var details = SessionDetails()
        var tail = Data()
        var agents: [String: Date] = [:]  // subagent tool_use ids still running, and when each started
    }
    /// Transcripts can reach hundreds of MB. The first time, only the latest few MB are read.
    static let firstReadLimit: UInt64 = 4 << 20
    /// How long a subagent counts as running at most (the bar's own limit for a working session).
    static let agentGiveUp: TimeInterval = 20 * 60
    /// A background subagent's end: Claude Code reports it with a task notification.
    private static let finishedTask = try! NSRegularExpression(pattern:
        "<tool-use-id>([^<]+)</tool-use-id>[\\s\\S]*?<status>\\w+</status>")
    private var cache: [String: Cache] = [:]
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// nil until the session's first message, when its transcript is created.
    func details(transcript path: String) -> SessionDetails? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        var c = cache[path] ?? Cache()
        let size = (try? fh.seekToEnd()) ?? 0
        if size < c.offset { c = Cache() }   // file was rewritten
        // The first time, a long transcript is read from its last few MB (what the bar needs is
        // recent), starting at the next whole line. After that only what's been appended.
        var skipPartial = false
        if c.offset == 0 && size > Self.firstReadLimit {
            c.offset = size - Self.firstReadLimit
            skipPartial = true
        }
        if size > c.offset {
            try? fh.seek(toOffset: c.offset)
            let new = fh.readDataToEndOfFile()
            c.offset += UInt64(new.count)
            var lines = (c.tail + new).split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            if skipPartial && lines.count > 1 { lines.removeFirst() }
            c.tail = Data(lines.removeLast())   // keep any half-written last line for next time
            for line in lines where !line.isEmpty { apply(Data(line), to: &c) }
        }
        // A subagent whose end was never recognised would keep its session busy for good: give up
        // on any that started longer ago than a working session is trusted for.
        let giveUp = Date().addingTimeInterval(-Self.agentGiveUp)
        c.agents = c.agents.filter { $0.value > giveUp }
        c.details.runningAgents = c.agents.count
        cache[path] = c
        return c.details
    }

    private func apply(_ line: Data, to c: inout Cache) {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        noteAgents(obj, line, &c)
        if (obj["isSidechain"] as? Bool) == true { return }   // subagent traffic: not the main context
        if obj["subtype"] as? String == "compact_boundary" {
            c.details.contextTokens = 0   // unknown until the next reply
            let m = obj["compactMetadata"] as? [String: Any]
            if let at = (obj["timestamp"] as? String).flatMap(iso.date) {
                c.details.lastCompact = SessionDetails.Compaction(at: at, pre: m?["preTokens"] as? Int, post: m?["postTokens"] as? Int)
            }
        }
        guard obj["type"] as? String == "assistant", let msg = obj["message"] as? [String: Any],
              let model = msg["model"] as? String, model != "<synthetic>" else { return }   // synthetic: error notices, not replies
        let u = msg["usage"] as? [String: Any] ?? [:]
        let n = { (k: String) in (u[k] as? Int) ?? 0 }
        c.details.model = model
        c.details.effort = obj["effort"] as? String ?? ""
        c.details.lastReply = (obj["timestamp"] as? String).flatMap(iso.date)
        let ctx = n("input_tokens") + n("cache_read_input_tokens") + n("cache_creation_input_tokens")
        if ctx > 0 { c.details.contextTokens = ctx }
    }

    /// Keeps count of running subagents (from @Varun1102's fork). A subagent starts with a Task or
    /// Agent tool call. An ordinary one ends when its result comes back; a background one answers
    /// at once ("Async agent launched") and ends with a task notification, which can appear in
    /// several kinds of record, so that is looked for in the raw line.
    private func noteAgents(_ obj: [String: Any], _ line: Data, _ c: inout Cache) {
        defer { c.details.runningAgents = c.agents.count }
        if !c.agents.isEmpty, var raw = String(data: line, encoding: .utf8), raw.contains("tool-use-id") {
            raw = raw.replacingOccurrences(of: "\\u003c", with: "<").replacingOccurrences(of: "\\u003e", with: ">")
                .replacingOccurrences(of: "\\/", with: "/")      // some JSON writers escape slashes
            for m in Self.finishedTask.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)) {
                if let r = Range(m.range(at: 1), in: raw) { c.agents[String(raw[r])] = nil }
            }
        }
        if (obj["isSidechain"] as? Bool) == true { return }
        guard let msg = obj["message"] as? [String: Any], let content = msg["content"] as? [[String: Any]] else { return }
        switch obj["type"] as? String {
        case "assistant":
            for b in content where b["type"] as? String == "tool_use" {
                let name = b["name"] as? String ?? ""
                if name == "Task" || name == "Agent", let id = b["id"] as? String {
                    c.agents[id] = (obj["timestamp"] as? String).flatMap(iso.date) ?? Date()
                }
            }
        case "user":
            for b in content where b["type"] as? String == "tool_result" {
                guard let id = b["tool_use_id"] as? String, c.agents[id] != nil else { continue }
                let text = (b["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined()
                    ?? b["content"] as? String ?? ""
                if !text.hasPrefix("Async agent launched") { c.agents[id] = nil }
            }
        default:
            break
        }
        if c.agents.count > 50 { c.agents.removeAll() }   // something went wrong: don't keep it busy forever
    }
}

func compactTokens(_ n: Int) -> String {
    if n >= 1_000_000 { return String(format: n % 1_000_000 == 0 ? "%.0fM" : "%.1fM", Double(n) / 1_000_000) }
    if n >= 1000 { return "\(Int((Double(n) / 1000).rounded()))k" }
    return "\(n)"
}

/// Plan usage and context limit for one session, captured by the Touchbar Claude status line.
/// Only Claude Code in Terminal runs a status line, so other sessions have none of this.
struct Limits {
    static let freshFor: Double = 5 * 60   // plan usage is account-wide, so it goes out of date while you work elsewhere

    var fiveHour: Double?, fiveReset: Double?
    var week: Double?, weekReset: Double?
    var contextLimit: Int?
    var cost: Double?             // this session's spend so far, in USD
    var context: Double?          // how full this session's context window is, 0...100

    /// The context window a session really has. `context_window_size` is the model's largest window
    /// (1M), even when a smaller one is set (say 400k for auto-compact); `used_percentage` is
    /// measured against the real one. So the window is worked back from the percentage: a whole
    /// number, so it's snapped to the roundest size that fits (400k rather than 398.9k).
    static func windowSize(_ w: [String: Any]) -> Int? {
        let size = (w["context_window_size"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        guard let pct = (w["used_percentage"] as? NSNumber)?.doubleValue, pct >= 2,
              let u = w["current_usage"] as? [String: Any] else { return size }
        let used = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
            .compactMap { (u[$0] as? NSNumber)?.intValue }.reduce(0, +)
        guard used > 0 else { return size }
        // Every window that rounds to this percentage.
        let lo = Double(used) * 100 / (pct + 0.5), hi = Double(used) * 100 / max(pct - 0.5, 0.5)
        if let size, Double(size) >= lo, Double(size) <= hi { return size }   // the reported size fits: keep it
        let guess = Double(used) * 100 / pct
        for step in [100_000.0, 50_000, 10_000, 1_000] {
            let first = (lo / step).rounded(.up), last = (hi / step).rounded(.down)
            guard first <= last else { continue }
            let pick = min(max((guess / step).rounded(), first), last) * step
            return min(Int(pick), size ?? Int.max)
        }
        return min(Int(guess.rounded()), size ?? Int.max)
    }

    /// This session's own status line numbers, topped up from other sessions where it has none
    /// (the VS Code extension panel and the Claude app never run a status line): plan usage is
    /// account-wide, so a Terminal session's fresh numbers hold for every session; the context
    /// limit comes from one on the same model.
    static func read(sessionId: String, details d: SessionDetails, now: Date = Date(),
                     dir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/status")) -> Limits? {
        var l = own(sessionId: sessionId, details: d, now: now, dir: dir)
        if l?.fiveHour == nil, l?.week == nil, let u = AccountUsage.latest(now: now, dir: dir),
           now.timeIntervalSince(u.at) <= freshFor {
            if l == nil { l = Limits() }
            l?.fiveHour = u.fiveHour; l?.fiveReset = u.fiveReset
            l?.week = u.week; l?.weekReset = u.weekReset
        }
        if l?.contextLimit == nil, d.contextTokens > 0,
           let size = AccountUsage.contextLimit(model: d.model, tokens: d.contextTokens, dir: dir) {
            if l == nil { l = Limits() }
            l?.contextLimit = size
        }
        if let limit = l?.contextLimit, d.contextTokens > 0 { l?.context = Double(d.contextTokens) / Double(limit) * 100 }
        return l
    }

    private static func own(sessionId: String, details d: SessionDetails, now: Date, dir: URL) -> Limits? {
        let url = dir.appendingPathComponent("\(sessionId).json")
        let mine = ClaudeAccount.owns(url)   // plan usage from another account (before you switched) doesn't count
        guard let reply = d.lastReply,
              let saved = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
              saved > reply.addingTimeInterval(-10),   // else left over from before the session moved elsewhere
              let data = try? Data(contentsOf: url),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var l = Limits()
        if let w = o["context_window"] as? [String: Any], !(w["current_usage"] is NSNull),
           let id = (o["model"] as? [String: Any])?["id"] as? String,
           SessionDetails.baseModel(id) == SessionDetails.baseModel(d.model) {
            l.contextLimit = windowSize(w)
        }
        l.cost = ((o["cost"] as? [String: Any])?["total_cost_usd"] as? NSNumber)?.doubleValue
        // Replies bring new numbers, so they must be saved after the latest one. The file is also rewritten
        // without new numbers, so their age counts from that reply.
        if mine, saved >= reply, now.timeIntervalSince(reply) <= freshFor, let rl = o["rate_limits"] as? [String: Any] {
            func window(_ key: String) -> (Double, Double)? {
                guard let w = rl[key] as? [String: Any], let used = (w["used_percentage"] as? NSNumber)?.doubleValue,
                      let reset = (w["resets_at"] as? NSNumber)?.doubleValue, reset > now.timeIntervalSince1970 else { return nil }
                return (used, reset)
            }
            if let (used, reset) = window("five_hour") { l.fiveHour = used; l.fiveReset = reset }
            if let (used, reset) = window("seven_day") { l.week = used; l.weekReset = reset }
        }
        return l
    }
}

/// Why the mascot looks tired (context nearly full) or stressed (a plan limit nearly used up).
struct Warning {
    static let threshold = 80.0   // percent

    var health: Health
    var text: String              // shown when idle
    var short: String             // added to the subtitle while working

    /// A plan limit comes first: it stops everything, a full context only needs /compact.
    /// `context` is nil when there's no running session to warn about.
    static func from(_ l: Limits, context: Double?) -> Warning? {
        let now = Date().timeIntervalSince1970
        let plan = [("5h limit", l.fiveHour, l.fiveReset), ("weekly limit", l.week, l.weekReset)]
        let hit = plan.compactMap { name, used, reset -> (String, Double, Double?)? in
            // A limit whose reset time has passed is old data.
            guard let used, used >= threshold, (reset ?? .infinity) > now else { return nil }
            return (name, used, reset)
        }.max { $0.1 < $1.1 }
        if let (name, used, reset) = hit {
            let short = "\(name) \(Int(used.rounded()))%"
            var text = short.prefix(1).uppercased() + short.dropFirst() + " used"
            if let reset { text += " · resets in " + DetailsRenderer.resetIn(reset) }
            return Warning(health: .stressed, text: text, short: short)
        }
        if let context, context >= threshold {
            let short = "context \(Int(context.rounded()))%"
            return Warning(health: .tired, text: "Context \(Int(context.rounded()))% full · try /compact", short: short)
        }
        return nil
    }
}

/// Plan usage as two thin bars along the Status page: the 5-hour window on the top edge, the weekly
/// one on the bottom edge, in the same colours as the details view. (From nokzon/touchbar-claude#19.)
struct PlanBars {
    static let staleAfter: Double = 15 * 60   // nothing saved for this long: the bars dim
    static let height: CGFloat = 2

    var fiveHour: Double?, week: Double?      // percent used; nil = unknown, or the window has reset
    var stale = false

    init?(_ u: AccountUsage?, now: Date = Date()) {
        guard let u else { return nil }
        fiveHour = u.fiveHour; week = u.week
        stale = now.timeIntervalSince(u.at) > Self.staleAfter
    }

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "planBars") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "planBars") }
    }

    func draw(_ c: CGContext, from x0: CGFloat, to maxX: CGFloat, bounds: CGRect) {
        guard maxX > x0 else { return }
        c.saveGState()
        if stale { c.setAlpha(0.45) }
        for (used, y) in [(fiveHour, bounds.minY), (week, bounds.maxY - Self.height)] {
            DetailsRenderer.gauge(c, x: x0, y: y, pct: (used ?? 0) / 100, width: maxX - x0, height: Self.height)
        }
        c.restoreGState()
    }
}

enum DetailsRenderer {
    private static let labelFont = NSFont.systemFont(ofSize: 9, weight: .semibold)
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)

    static let modelChipEnd: CGFloat = 162      // where the tappable areas end
    static let nextChipEnd: CGFloat = 260

    static func drawNotice(bounds: CGRect, _ s: String) {
        text(s, NSFont.systemFont(ofSize: 12, weight: .medium), .white, at: NSPoint(x: bounds.minX + 54, y: bounds.midY - 8))
    }

    /// With no session running: what the next one will start with.
    static func drawNext(_ c: CGContext, bounds: CGRect) {
        let x = bounds.minX + 54
        text("NEXT SESSION ▾", labelFont, NSColor(white: 1, alpha: 0.45), at: NSPoint(x: x, y: bounds.minY + 1))
        let model = Choice.model.next.map(Choice.title) ?? "Default model"
        let effort = Choice.effort.next.map { Choice.title($0) + " effort" } ?? "default effort"
        text(model + " · " + effort, valueFont, .white, at: NSPoint(x: x, y: bounds.minY + 13))
        text("Tap here to start Claude", NSFont.systemFont(ofSize: 12), NSColor(white: 1, alpha: 0.6),
             at: NSPoint(x: bounds.minX + nextChipEnd + 20, y: bounds.midY - 8))
    }

    static func draw(_ c: CGContext, bounds: CGRect, details d: SessionDetails?, limits l: Limits?) {
        var x = bounds.minX + 54
        guard let d, d != SessionDetails() else {
            text("No details for this session yet", NSFont.systemFont(ofSize: 12), .init(white: 1, alpha: 0.6),
                 at: NSPoint(x: x, y: bounds.midY - 8))
            return
        }
        var first = true
        func chip(_ label: String, _ value: String, gauge pct: Double? = nil, gaugeWidth: CGFloat = 32,
                  joined: Bool = false, maxWidth: CGFloat = .greatestFiniteMagnitude) {
            let room = min(maxWidth, bounds.maxX - 4 - x - (first ? 0 : joined ? 14 : 17))
            guard room > (pct == nil ? 24 : gaugeWidth + 6 + width(value, valueFont)) else { return }
            if joined && !first {   // same group as the previous one: no divider
                x += 14
            } else if !first {
                c.setFillColor(CGColor(gray: 1, alpha: 0.15))
                c.fill(CGRect(x: x + 8, y: bounds.minY + 5, width: 1, height: bounds.height - 10))
                x += 17
            }
            first = false
            let vx = x + (pct == nil ? 0 : gaugeWidth + 6)
            text(label, labelFont, NSColor(white: 1, alpha: 0.45), at: NSPoint(x: x, y: bounds.minY + 1), maxWidth: room)
            if let pct { gauge(c, x: x, y: bounds.minY + 18, pct: pct, width: gaugeWidth) }
            text(value, valueFont, .white, at: NSPoint(x: vx, y: bounds.minY + 13), maxWidth: room - (vx - x))
            x += min(room, ceil(max(width(label, labelFont), vx - x + width(value, valueFont))))
        }

        if !d.model.isEmpty { chip(d.effort.isEmpty ? "MODEL ▾" : "MODEL · \(d.effort.uppercased()) ▾", d.modelName, maxWidth: 110) }
        if d.contextTokens > 0 {
            if let limit = l?.contextLimit {
                chip("CONTEXT", "\(compactTokens(d.contextTokens))/\(compactTokens(limit))",
                     gauge: Double(d.contextTokens) / Double(limit))
            } else {
                chip("CONTEXT", compactTokens(d.contextTokens))
            }
        }
        // Plan limits: one group, each a progress bar with its label and reset time on top.
        func limit(_ name: String, _ used: Double, _ reset: Double, joined: Bool) {
            let label = "\(name) ↻\(resetIn(reset))", value = "\(Int(used.rounded()))%"
            let bar = max(44, ceil(width(label, labelFont) - width(value, valueFont)) - 6)
            chip(label, value, gauge: used / 100, gaugeWidth: bar, joined: joined)
        }
        if let used = l?.fiveHour, let reset = l?.fiveReset { limit("5 HOURS", used, reset, joined: false) }
        if let used = l?.week, let reset = l?.weekReset { limit("WEEK", used, reset, joined: l?.fiveHour != nil) }
        // No plan usage (e.g. API billing): show what the session has cost instead.
        if l?.fiveHour == nil, l?.week == nil, let cost = l?.cost { chip("COST", String(format: "$%.2f", cost)) }
        if !d.project.isEmpty { chip("PROJECT", d.project + (d.branch.isEmpty ? "" : " (\(d.branch))")) }
    }

    static func width(_ s: String, _ f: NSFont) -> CGFloat {
        NSAttributedString(string: s, attributes: [.font: f]).size().width
    }

    static func resetIn(_ epoch: Double) -> String {
        let m = Int(max(0, epoch - Date().timeIntervalSince1970) / 60)
        if m >= 24 * 60 { return "\(m / 1440)d\(m % 1440 / 60)h" }
        return m >= 60 ? "\(m / 60)h\(m % 60)m" : "\(m)m"
    }

    static func gauge(_ c: CGContext, x: CGFloat, y: CGFloat, pct: Double, width w: CGFloat = 32, height h: CGFloat = 6) {
        c.setFillColor(CGColor(gray: 1, alpha: 0.18))
        c.fill(CGRect(x: x, y: y, width: w, height: h))
        let p = min(1, max(0, pct))
        let color: CGColor = p < 0.6 ? CGColor(srgbRed: 0.55, green: 0.82, blue: 0.49, alpha: 1)
            : p < 0.85 ? CGColor(srgbRed: 0.95, green: 0.76, blue: 0.31, alpha: 1)
            : CGColor(srgbRed: 0.91, green: 0.40, blue: 0.36, alpha: 1)
        c.setFillColor(color)
        c.fill(CGRect(x: x, y: y, width: max(1, w * CGFloat(p)), height: h))
    }

    static func text(_ s: String, _ f: NSFont, _ col: NSColor, at p: NSPoint, maxWidth: CGFloat = .greatestFiniteMagnitude) {
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        let a = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: col, .paragraphStyle: para])
        if maxWidth < .greatestFiniteMagnitude {
            a.draw(with: NSRect(x: p.x, y: p.y, width: maxWidth, height: f.pointSize + 5), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        } else {
            a.draw(at: p)
        }
    }
}
