import Cocoa

// Session names: what to call each running session, and which "sessions" aren't real ones.
// (Ported from nokzon's session chips, nokzon/touchbar-claude#9, Sources/Sessions.swift: the
// transcript-title reader, the label shortening and the spare-process check. The chips themselves
// aren't used here: the buddies stay.)

/// The session's name, as Claude Code shows it (and sets as the terminal tab's title): a name you
/// gave it, else its agent name, else its AI-written title. Read from the transcript, only the
/// bytes added since the last read, at most every 2 seconds per session.
enum SessionTitles {
    private struct Entry { var offset: UInt64 = 0; var tail = Data(); var custom = "", agent = "", ai = ""; var checked = -10.0 }
    private static var cache: [String: Entry] = [:]
    private static let needles = ["\"custom-title\"", "\"agent-name\"", "\"ai-title\""].map { Data($0.utf8) }

    static func title(sessionId sid: String) -> String? {
        if let j = jobName(sid) { return j }
        guard let path = StatusModel.metaLines(sid).first, !path.isEmpty else { return nil }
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

enum SessionNames {
    /// A spare process Claude Code starts ahead of the next background job: it reports a session
    /// start but has no transcript and no tab, so it would show up as a buddy that is nothing.
    /// A session you have just opened has no transcript yet either (it is written from the first
    /// message), so the two are told apart by who started them: a spare is started by another
    /// `claude` process, while a session you open is started by a shell or by the Claude app.
    /// A background job, which has a job file, is kept either way.
    static func isSpare(_ s: StatusModel.Session) -> Bool {
        guard s.state == "idle", let path = StatusModel.metaLines(s.id).first, !path.isEmpty,
              !FileManager.default.fileExists(atPath: path) else { return false }
        return startedByClaude(pids(s.id)) && SessionTitles.jobName(s.id) == nil
    }

    /// The hook's pid chain: the session's process, then its ancestors.
    private static func pids(_ sid: String) -> [pid_t] {
        let l = StatusModel.metaLines(sid)
        return (l.count > 3 ? l[3] : "").split(separator: " ").compactMap { pid_t($0) }
    }

    /// Whether the session's own `claude` process (the first one in its pid chain) has another
    /// `claude` process above it.
    private static func startedByClaude(_ chain: [pid_t]) -> Bool {
        guard let own = chain.firstIndex(where: { isClaude($0) }) else { return false }
        return chain[(own + 1)...].contains { isClaude($0) }
    }

    private static func isClaude(_ pid: pid_t) -> Bool {
        guard kill(pid, 0) == 0 else { return false }
        var buf = [CChar](repeating: 0, count: 1024)
        guard proc_name(pid, &buf, UInt32(buf.count)) > 0 else { return false }
        // "claude" for the native install; installed with npm, Claude Code runs as "node".
        return ["claude", "node"].contains(String(cString: buf))
    }

    /// The branch's last part, or the project when on main/master (or not in a repository).
    private static func fallback(_ sid: String) -> (project: String, label: String) {
        let l = StatusModel.metaLines(sid)
        var project = l.count > 4 ? l[4] : ""
        if project.isEmpty, l.count > 1 { project = (l[1] as NSString).lastPathComponent }
        let branch = l.count > 5 ? l[5] : ""
        if !branch.isEmpty, branch != "main", branch != "master" {
            return (project, String(branch.split(separator: "/").last ?? Substring(branch)))
        }
        return (project, project)
    }

    /// A name for each of the given sessions, told apart from each other: the session's own title
    /// when it has one, else its branch or project. Projects sharing a prefix ("shop-app",
    /// "shop-api") show only what differs; two with the same name get the project added, then
    /// a number.
    static func names(for ids: [String]) -> [String: String] {
        var out: [String: (project: String, name: String)] = [:]
        for id in ids {
            let (project, label) = fallback(id)
            out[id] = (project, SessionTitles.title(sessionId: id) ?? label)
        }
        let projects = Array(Set(out.values.map(\.project).filter { !$0.isEmpty }))
        var short: [String: String] = [:]
        for p in projects {
            let cut = projects.filter { $0 != p }.map { sharedPrefix([p, $0]) }.max() ?? 0
            short[p] = String(p.dropFirst(cut))
        }
        for id in ids where out[id]!.name == out[id]!.project { out[id]!.name = short[out[id]!.project] ?? out[id]!.project }
        var counts = Dictionary(grouping: ids, by: { out[$0]!.name }).mapValues(\.count)
        for id in ids where counts[out[id]!.name, default: 0] > 1 && (short[out[id]!.project] ?? out[id]!.project) != out[id]!.name {
            out[id]!.name = "\(short[out[id]!.project] ?? out[id]!.project) · \(out[id]!.name)"
        }
        counts = Dictionary(grouping: ids, by: { out[$0]!.name }).mapValues(\.count)
        var seen: [String: Int] = [:]
        for id in ids.sorted() where counts[out[id]!.name, default: 0] > 1 {
            let n = seen[out[id]!.name, default: 0] + 1
            seen[out[id]!.name] = n
            if n > 1 { out[id]!.name += " \(n)" }
        }
        return out.mapValues(\.name)
    }

    /// Length of the prefix all names share, cut back to just after a "-", "_" or "." (0 if none,
    /// or fewer than two names, or the cut would leave a name empty).
    private static func sharedPrefix(_ names: [String]) -> Int {
        guard names.count >= 2, var p = names.first else { return 0 }
        for n in names.dropFirst() { while !n.hasPrefix(p) { p.removeLast() } }
        guard let sep = p.lastIndex(where: { "-_.".contains($0) }) else { return 0 }
        let len = p.distance(from: p.startIndex, to: sep) + 1
        return names.allSatisfy({ $0.count > len }) ? len : 0
    }

    /// How long a session has waited on you, for the bar: "45s", "3m", "1h 5m".
    static func waited(_ s: Double) -> String {
        let s = Int(max(0, s))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m" }
        return "\(s / 3600)h \(s % 3600 / 60)m"
    }
}
