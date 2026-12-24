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
    struct Session {
        var id: String; var state: String; var since: Double; var workStart: Double; var updated: Double; var tool: String
        var running = false        // the tool is still going (between its PreToolUse and PostToolUse)
    }

    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/sessions")
    static let doneHold: Double = 60         // wave the flag this long, then go back to idle
    static let staleWorking: Double = 20 * 60

    private(set) var mood: Mood = .idle
    private(set) var animStart = CACurrentMediaTime()
    private(set) var sessions: [Session] = []
    private var lastPoll = 0.0
    /// False when a tap would start a new session instead of jumping to one.
    private var canJump = false
    /// With no session the mascot roams without text; a tap shows the text for a few seconds.
    var roaming: Bool { mood == .idle && !canJump && clock >= promptUntil }
    /// While the mascot is being petted the idle animation is paused, so it stays under your finger.
    private var petStart: Double?
    private var petEnd = 0.0
    /// After this long with nothing happening the mascot dozes off. The idle animation pauses too,
    /// so it sleeps (and wakes up) where it stopped.
    static let napAfter: Double = 2 * 60
    private var napStart: Double?
    private var lastActivity = CACurrentMediaTime()
    private var clock: Double { petStart ?? napStart ?? CACurrentMediaTime() }
    var isPetted: Bool { petStart != nil }
    private var wasRoaming = false
    private var roamStart = 0.0
    private var promptStart = 0.0
    private var promptUntil = 0.0
    private var slideFrom: CGFloat = 0
    private var preview: (mood: Mood, warning: Warning?, until: Double)?
    private var warning: Warning?
    private var lastWarningCheck = 0.0
    /// Little moments: a stretch after an hour of Claude working, a yawn on the first idle look each morning.
    enum Moment { case stretch, yawn }
    private var moment: (kind: Moment, start: Double)?
    private var workedFor = 0.0
    private var lastFrame = CACurrentMediaTime()
    static let stretchEvery: Double = 60 * 60
    /// The "Stretch timer?" prompt: when it was shown, and when the countdown the user started ends.
    private(set) var stretchOffer: Double?
    private(set) var stretchEnds: Double?
    static let offerFor: Double = 20          // seconds before an ignored prompt goes away
    static let stretchCycle: Double = 30      // while a timer runs, the mascot stretches this often
    var onAlert: (() -> Void)?                // asks the app to show the bar
    var offeringStretch: Bool { stretchOffer != nil }
    var stretchRunning: Bool { stretchEnds != nil }
    var onMoodChange: ((Mood) -> Void)?
    /// Called each time the session files have been read again (every ~0.4 s).
    var onPoll: (() -> Void)?
    /// Sessions whose process is still running.
    private var live: [Session] = []
    /// What to call each running session when there are several (its title, branch or project).
    private var names: [String: String] = [:]
    /// The latest reaction-worthy moment per session (from the hook's events folder), and the
    /// states and moments already heard, so each one plays its sound once.
    private var events: [String: (kind: ReactionKind, at: Double, count: Int)] = [:]
    /// When a session last ended (the hook leaves a note), for the goodbye wave.
    private var byeAt = 0.0
    private var lastEventSeen = 0.0
    private var heardStates: [String: String]?
    private var heardEvents: [String: Double] = [:]
    /// Previews of the new animations, cleared when the preview ends.
    private var previewTool: ToolKind?
    /// Preview of the done mood's length (a quick or a long turn), and of a marathon turn.
    private var previewTurn: Double?
    private var marathonPreview = false
    private var previewReaction: (kind: ReactionKind, start: Double)?
    private var buddiesPreview: Double?
    /// The session the big mascot is about (a running one when there is one), and each session's colour.
    private var mainId: String?
    /// The session you picked by tapping its buddy: it stays the big mascot until it ends, giving way
    /// only while another session needs you.
    private var pinned: String?
    /// Pinned by holding its buddy: switching windows and tapping other buddies leave it on stage.
    private(set) var locked = false
    private var pinnedSession: Session? {
        guard let p = pinned else { return nil }
        return live.first { $0.id == p }
    }
    private var colors: [String: Int]?

    // Away (from @BlueCheeseburger's fork): no keyboard or mouse for a while and the mascot curls up
    // with zzz (only while Claude is idle). When you're back it wakes up, and waves with a check if a
    // session finished while you were gone. Touch Bar taps count as being here. This is on top of
    // the quiet-spell doze above, which needs no input at all to be silent for `napAfter`.
    static var awayAfter: Double { (UserDefaults.standard.object(forKey: "awayMinutes") as? Double ?? 5) * 60 }
    private var awaySince: Double?                          // wall clock: when you went quiet
    private var awayStart = 0.0                             // CACurrentMediaTime when the curl-up began
    private var lastTouch = 0.0                             // wall clock of the last Touch Bar touch
    private var welcome: (start: Double, until: Double, finished: [Session])?
    /// The Mac reports it's running warm or hotter (ProcessInfo thermal state "fair" and up).
    private(set) var hot = false
    private var compaction: (start: Double, sid: String, pre: Int?, post: Int?)?
    private var celebrated = Set<String>()                  // compactions already played
    private var lastCompactCheck = 0.0
    private var awayPreview: (start: Double, welcome: Bool)?
    private var awayShown = false                           // the curled-up mascot is on screen
    private static let colorDir = dir.deletingLastPathComponent().appendingPathComponent("colors")

    func tick() {
        defer {
            if roaming && !wasRoaming { roamStart = CACurrentMediaTime() }   // always set off from home
            wasRoaming = roaming
        }
        let now = CACurrentMediaTime()
        if petStart != nil, now >= petEnd { endPet() }
        updateMoments(now)
        // Every 0.4 s, or every second while it dozes (waking up a moment later is fine).
        guard now - lastPoll >= (napStart == nil ? 0.4 : 1.0) else { return }
        lastPoll = now
        Self.metaCache = [:]                     // re-read each session's details once per poll
        sessions = Self.readSessions()
        checkRemote(now)
        detectInterrupts(now)
        cleanUp(now)
        keepBusyForSubagents()
        live = sessions.filter { Self.hostApp(of: $0.id) != nil && !SessionNames.isSpare($0) }
        names = live.count > 1 ? SessionNames.names(for: live.map(\.id)) : [:]
        // Remember the terminal of the session you used last, so "Tap to start Claude" opens that one
        // (with sessions in two terminals, not whichever happened to be checked last).
        if let newest = live.max(by: { $0.updated < $1.updated }),
           let b = Self.hostApp(of: newest.id)?.bundleIdentifier, TerminalTyper.canFocus(b) { Self.usualTerminal = b }
        events = Self.readEvents(for: sessions)
        let byeFile = Self.dir.deletingLastPathComponent().appendingPathComponent("events/_bye")
        if let text = try? String(contentsOf: byeFile, encoding: .utf8),
           let at = text.split(separator: " ").dropFirst().first.flatMap({ Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) {
            byeAt = at
        }
        // Something new happened (a hello, a bye, a reaction): wake up to show it.
        let newest = max(byeAt, events.values.map(\.at).max() ?? 0)
        if newest > lastEventSeen {
            if lastEventSeen > 0 { wake() }
            lastEventSeen = newest
        }
        playSounds()
        if preview == nil { checkSixSeven() }
        followFocus()
        let couldJump = canJump
        canJump = !live.isEmpty
        if canJump != couldJump { wake() }          // a session started or ended
        var m = computeMood()
        if let p = preview {
            if now < p.until { m = p.mood } else { endPreview() }
        }
        setMood(m)
        updatePresence(now)
        checkCompactions(now)
        hot = UserDefaults.standard.bool(forKey: "forceHot")
            || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.fair.rawValue
        let focus = focusSession.flatMap { f in live.contains { $0.id == f.id } ? f : nil }
        mainId = (focus ?? live.max { $0.updated < $1.updated } ?? focusSession)?.id
        assignColors()
        refreshControls()
        if let p = preview {
            warning = p.warning
            lastWarningCheck = 0          // go back to the real value as soon as the preview ends
        } else if now - lastWarningCheck >= 2 {
            lastWarningCheck = now
            warning = currentWarning()
        }
        if preview == nil { updateNap(now) }
        onPoll?()
    }

    private func updateMoments(_ now: Double) {
        let dt = now - lastFrame
        lastFrame = now
        guard dt < 5 else { return }                 // the Mac was asleep: don't count the gap
        if mood == .working { workedFor += dt }
        if let ends = stretchEnds, now >= ends {     // the user's countdown finished
            stretchEnds = nil
            moment = (.stretch, now)
            onAlert?()
        }
        if let m = moment {
            if now - m.start > (m.kind == .stretch ? stretchDuration : yawnDuration) { moment = nil }
            return
        }
        if let offer = stretchOffer {
            if mood != .idle {                       // Claude got busy: ask again at the next quiet moment
                stretchOffer = nil
                workedFor = Self.stretchEvery
            } else if now - offer > Self.offerFor {  // ignored: wait another hour
                stretchOffer = nil
            }
            return
        }
        guard mood == .idle, preview == nil, petStart == nil, napStart == nil else { return }
        if workedFor >= Self.stretchEvery {
            workedFor = 0
            stretchOffer = now
            onAlert?()
        } else if Self.yawnDue() {
            Self.markYawned()
            moment = (.yawn, now)
        }
    }

    private static func yawnDue() -> Bool {
        let cal = Calendar.current
        guard (6..<11).contains(cal.component(.hour, from: Date())) else { return false }
        let today = cal.startOfDay(for: Date()).timeIntervalSince1970
        return UserDefaults.standard.double(forKey: "yawnDay") != today
    }

    private static func markYawned() {
        UserDefaults.standard.set(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970, forKey: "yawnDay")
    }

    /// The user's answer to the prompt. 0 minutes skips it.
    func chooseStretch(minutes: Int) {
        stretchOffer = nil
        if minutes > 0 { stretchEnds = CACurrentMediaTime() + Double(minutes) * 60 }
    }

    func cancelStretchTimer() { stretchEnds = nil }

    func previewStretchOffer() {
        startPreview(.idle)
        stretchOffer = CACurrentMediaTime()
    }

    /// m:ss, rounded up so the last second still shows.
    static func mmss(_ seconds: Double) -> String {
        let s = Int(max(0, seconds).rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    func previewMoment(_ kind: Moment) {
        startPreview(.idle)
        moment = (kind, CACurrentMediaTime())
    }

    private func updateNap(_ now: Double) {
        // A warning shown next to an open session matters more than a nap.
        if canJump && warning != nil { wake(); return }
        if mood == .idle, petStart == nil, napStart == nil, now - lastActivity >= Self.napAfter {
            napStart = now
        }
    }

    /// Something happened: wake up if dozing, and start counting the quiet time again.
    func wake() {
        lastActivity = CACurrentMediaTime()
        guard let start = napStart else { return }
        shiftClocks(by: lastActivity - start)
        napStart = nil
    }

    func previewNap() {
        startPreview(.idle)
        napStart = CACurrentMediaTime()
    }

    // MARK: Away, welcome back and compaction (from @BlueCheeseburger's fork)

    /// The Touch Bar was touched: that counts as being here.
    func noteTouch() { lastTouch = Date().timeIntervalSince1970 }

    /// Seconds since the last key press, click, scroll or mouse move anywhere. macOS gives only the
    /// time, never which key, and it needs no permission.
    static func secondsSinceInput() -> Double {
        let kinds: [CGEventType] = [.keyDown, .flagsChanged, .mouseMoved, .leftMouseDown, .rightMouseDown,
                                    .otherMouseDown, .leftMouseDragged, .scrollWheel]
        return kinds.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }

    private func updatePresence(_ now: Double) {
        guard preview == nil else { return }
        let wall = Date().timeIntervalSince1970
        let quiet = min(Self.secondsSinceInput(), wall - lastTouch)
        if quiet >= Self.awayAfter {
            if awaySince == nil { awaySince = wall - quiet }
            let showing = mood == .idle
            if showing && !awayShown { awayStart = now }     // (re)start the curl-up
            awayShown = showing
        } else if let since = awaySince {
            awaySince = nil
            let wasShown = awayShown
            awayShown = false
            guard wasShown else { return }                   // only a napping mascot needs waking
            wake()
            let finished = sessions.filter { $0.state == "done" && $0.since >= since }
            welcome = (now, now + (finished.isEmpty ? welcomeShort : welcomeLong), finished)
        }
    }

    /// Looks for a fresh "compact_boundary" in recently active sessions' transcripts (once a second).
    /// Claude writes it right after compacting, in the desktop app and in Terminal alike.
    private func checkCompactions(_ now: Double) {
        guard preview == nil, now - lastCompactCheck >= 1 else { return }
        lastCompactCheck = now
        let wall = Date()
        for s in sessions where wall.timeIntervalSince1970 - s.updated < 3600 {
            guard let path = Self.metaLines(s.id).first, !path.isEmpty,
                  let lc = transcriptInfo(path)?.lastCompact else { continue }
            let key = "\(s.id)@\(lc.at.timeIntervalSince1970)"
            guard !celebrated.contains(key) else { continue }
            celebrated.insert(key)
            if wall.timeIntervalSince(lc.at) < 60 { compaction = (now, s.id, lc.pre, lc.post) }
        }
    }

    /// Previews: curled up asleep, or waking up and waving with a check.
    func previewAway(welcome: Bool) {
        startPreview(.idle)
        awayPreview = (CACurrentMediaTime(), welcome)
    }

    func previewCompaction() {
        startPreview(.working)
        compaction = (CACurrentMediaTime(), "", 168_000, 41_000)
    }

    static func minutes(_ s: Double) -> String {
        let m = max(1, Int(max(0, s) / 60))
        return m < 60 ? "\(m)m" : "\(m / 60)h \(m % 60)m"
    }

    // MARK: 6 7

    /// "6 7!": the mascot does the six-seven hands when a session's context crosses 67%, or when
    /// Claude finishes a turn in exactly 1m 7s.
    private var sixSeven: (start: Double, why: String)?
    private var lastContext: [String: Double] = [:]
    private var sixSevenSeen: Set<String> = []

    private func playSixSeven(_ why: String) {
        sixSeven = (CACurrentMediaTime(), why)
        wake()
        SoundFX.win.play()
    }

    func previewSixSeven() {
        startPreview(.idle)
        sixSeven = (CACurrentMediaTime(), "Context just hit 67%")
    }

    private func checkSixSeven() {
        let wall = Date().timeIntervalSince1970
        for s in sessions where s.state == "done" && s.workStart > 0 && wall - s.since < 5 {
            let key = "\(s.id) \(s.since)"
            guard !sixSevenSeen.contains(key) else { continue }
            sixSevenSeen.insert(key)
            if Int((s.since - s.workStart).rounded()) == 67 { playSixSeven("Finished in 1m 7s") }
        }
        if sixSevenSeen.count > 200 { sixSevenSeen.removeAll() }
    }

    private func currentWarning() -> Warning? {
        // Context belongs to one session, so only warn while that session is still running.
        let (_, limits) = detailInfo()
        latestLimits = liveSession != nil ? limits : nil
        if let sid = liveSession?.id, let c = limits?.context {
            // Crossing 67% (not already past it when the bar first looks).
            if let before = lastContext[sid], before < 67, c >= 67, c < 75 { playSixSeven("Context just hit 67%") }
            lastContext[sid] = c
        }
        guard let l = limits else { return nil }
        return Warning.from(l, context: liveSession != nil ? l.context : nil)
    }

    func startPreview(_ m: Mood, warning: Warning? = nil) {
        previewTurn = nil; marathonPreview = false
        previewTool = nil; previewReaction = nil; buddiesPreview = nil; controlsPreview = nil; awayPreview = nil
        if m == .waiting { SoundFX.needsYou.play() }
        if m == .done { SoundFX.done.play() }
        preview = (m, warning, CACurrentMediaTime() + (m == .done ? 20 : 12))
        mood = m == .idle ? .working : .idle   // force a change so the animation restarts
        lastPoll = 0
        tick()
    }

    private func endPreview() {
        preview = nil
        previewTurn = nil; marathonPreview = false
        previewTool = nil; previewReaction = nil; buddiesPreview = nil; controlsPreview = nil; awayPreview = nil
        wake()
    }

    /// The done mood after a quick turn (thumbs up) or a long one (trophy).
    func previewDone(turn: Double) {
        startPreview(.done)
        previewTurn = turn
    }

    /// Building, a long way into a turn.
    func previewMarathon() {
        startPreview(.working)
        marathonPreview = true
    }

    func previewTool(_ kind: ToolKind) {
        startPreview(.working)
        previewTool = kind
    }

    func previewReaction(_ kind: ReactionKind) {
        startPreview(.working)
        previewReaction = (kind, CACurrentMediaTime())
        switch kind {
        case .oops, .denied: SoundFX.oops.play()
        case .hello, .bye: break
        default: SoundFX.win.play()
        }
    }

    // MARK: Remote Control

    /// Sessions with Remote Control on. Claude Code keeps a file per running session in
    /// ~/.claude/sessions/<pid>.json and adds a bridgeSessionId to it while Remote Control is on.
    private(set) var remoteIds: Set<String> = []
    /// When Remote Control came on for a session (only once the app has seen it off): plays the hello.
    private var remoteSince: [String: Double] = [:]
    private var lastRemoteCheck = 0.0
    private var remoteScanned = false
    private var remotePreview = 0.0
    static let remoteLinkTime = 3.2
    private static let claudeSessions = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions")

    private func checkRemote(_ now: Double) {
        guard now - lastRemoteCheck >= 2 else { return }
        lastRemoteCheck = now
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.claudeSessions, includingPropertiesForKeys: nil)) ?? []
        var ids = Set<String>()
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let sid = j["sessionId"] as? String,
                  let bridge = j["bridgeSessionId"] as? String, !bridge.isEmpty,
                  let pid = j["pid"] as? Int,
                  kill(pid_t(pid), 0) == 0 || errno == EPERM      // a file left behind by a crash doesn't count
            else { continue }
            ids.insert(sid)
        }
        for id in ids.subtracting(remoteIds) where remoteScanned { remoteSince[id] = now; wake() }
        for id in remoteIds.subtracting(ids) { remoteSince[id] = nil }
        remoteIds = ids
        remoteScanned = true
    }

    /// Plays Remote Control coming on, then holding the phone, whatever is really on.
    func previewRemote() {
        startPreview(.idle)
        remotePreview = CACurrentMediaTime() + 12
    }

    /// Shows the nightcap for a while, whatever the time.
    private var nightcapPreview = 0.0
    func previewNightcap() {
        startPreview(.idle)
        nightcapPreview = CACurrentMediaTime() + 12
    }

    /// The permission question or the Stop button, with nothing behind them: taps just play along.
    private var controlsPreview: Bool?
    func previewControls(ask: Bool) {
        startPreview(ask ? .waiting : .working)
        if !ask { previewTool = .terminal }
        controlsPreview = ask
        refreshControls()
    }

    func previewBuddies() {
        startPreview(.working)
        buddiesPreview = CACurrentMediaTime()
    }

    // MARK: Reactions and sounds

    private static func readEvents(for sessions: [Session]) -> [String: (kind: ReactionKind, at: Double, count: Int)] {
        let dir = Self.dir.deletingLastPathComponent().appendingPathComponent("events")
        var out: [String: (kind: ReactionKind, at: Double, count: Int)] = [:]
        for s in sessions {
            guard let text = try? String(contentsOf: dir.appendingPathComponent(s.id), encoding: .utf8) else { continue }
            let parts = text.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 2, let kind = ReactionKind(rawValue: String(parts[0])), let at = Double(parts[1]) else { continue }
            out[s.id] = (kind, at, parts.count > 2 ? Int(parts[2]) ?? 1 : 1)
        }
        return out
    }

    /// A session's reaction, while it's still playing.
    private func reaction(of sid: String) -> Reaction? {
        guard let e = events[sid] else { return nil }
        let t = Date().timeIntervalSince1970 - e.at
        return t >= 0 && t < e.kind.duration ? Reaction(kind: e.kind, t: t, count: e.count) : nil
    }

    /// One sound per poll at most, the most important first. Nothing plays for what was
    /// already there when the app started.
    private func playSounds() {
        var states: [String: String] = [:]
        for s in sessions { states[s.id] = s.state }
        defer { heardStates = states }
        let fresh = events.filter { heardEvents[$0.key] != $0.value.at }
        for (sid, e) in events { heardEvents[sid] = e.at }
        guard let before = heardStates else { return }
        let changed = sessions.filter { before[$0.id] != $0.state }.map(\.state)
        let now = Date().timeIntervalSince1970
        let kinds = fresh.values.filter { now - $0.at < 10 && $0.kind != .hello && $0.kind != .bye }.map(\.kind)
        if changed.contains("waiting") { SoundFX.needsYou.play() }
        else if kinds.contains(.oops) || kinds.contains(.denied) { SoundFX.oops.play() }
        else if changed.contains("done") { SoundFX.done.play() }
        else if !kinds.isEmpty { SoundFX.win.play() }
    }

    private func sessionMood(_ s: Session) -> Mood {
        let now = Date().timeIntervalSince1970
        switch s.state {
        case "waiting": return .waiting
        case "working": return now - s.updated < Self.staleWorking ? .working : .idle
        case "done": return now - s.since < Self.doneHold ? .done : .idle
        default: return .idle
        }
    }

    /// Gives each running session a colour no other running session has, and saves it to
    /// colors/<session> ("index r g b name") for the status line to show in Terminal.
    private func assignColors() {
        let fm = FileManager.default
        var colors = self.colors ?? [:]
        if self.colors == nil {                     // first run: pick up the colours from before a restart
            for f in (try? fm.contentsOfDirectory(atPath: Self.colorDir.path)) ?? [] where !f.hasPrefix(".") {
                let text = try? String(contentsOf: Self.colorDir.appendingPathComponent(f), encoding: .utf8)
                if let i = text?.split(separator: " ").first.flatMap({ Int($0) }) { colors[f] = i }
            }
        }
        let ids = Set(sessions.map(\.id))
        for sid in colors.keys where !ids.contains(sid) {
            colors[sid] = nil
            try? fm.removeItem(at: Self.colorDir.appendingPathComponent(sid))
        }
        for s in live.sorted(by: { $0.since < $1.since }) where colors[s.id] == nil {
            let used = Set(live.compactMap { colors[$0.id] })
            let i = (0..<SessionColor.all.count).first { !used.contains($0) } ?? live.count % SessionColor.all.count
            colors[s.id] = i
            let c = SessionColor.all[i]
            let line = "\(i) \(c.rgb >> 16 & 0xFF) \(c.rgb >> 8 & 0xFF) \(c.rgb & 0xFF) \(c.name)\n"
            try? fm.createDirectory(at: Self.colorDir, withIntermediateDirectories: true)
            try? line.write(to: Self.colorDir.appendingPathComponent(s.id), atomically: true, encoding: .utf8)
        }
        self.colors = colors
    }

    private func color(of sid: String?) -> Int { sid.flatMap { colors?[$0] } ?? 0 }

    /// Every running session except the one the big mascot is about, in a steady order.
    private func buddies() -> [Buddy] {
        if let start = buddiesPreview {
            let t = CACurrentMediaTime() - start
            return [Buddy(id: "", mood: .waiting, t: t, color: 1), Buddy(id: "", mood: .done, t: t, color: 2),
                    Buddy(id: "", mood: .idle, t: t + 50, color: 3), Buddy(id: "", mood: .idle, t: t, color: 4, remote: true)]
        }
        let now = Date().timeIntervalSince1970
        return live.filter { $0.id != mainId }.sorted { color(of: $0.id) < color(of: $1.id) }.prefix(4).map {
            Buddy(id: $0.id, mood: sessionMood($0), t: now - $0.since, reaction: reaction(of: $0.id), color: color(of: $0.id),
                  remote: remoteIds.contains($0.id))
        }
    }

    /// Where a slash command should go: the session in the app you're using (its most recent one),
    /// else the session the bar is about.
    func commandTarget() -> (sid: String?, app: NSRunningApplication?, meta: [String]) {
        if let front = NSWorkspace.shared.frontmostApplication {
            for s in live.sorted(by: { $0.updated > $1.updated })
            where Self.hostApp(of: s.id)?.processIdentifier == front.processIdentifier {
                return (s.id, front, Self.metaLines(s.id))
            }
        }
        guard let s = liveSession else { return (nil, nil, []) }
        return (s.id, Self.hostApp(of: s.id), Self.metaLines(s.id))
    }

    private var usageCache: (at: Double, usage: AccountUsage?)?
    /// Plan usage from the newest status line snapshot of any session (account-wide).
    func accountUsage() -> AccountUsage? {
        let now = CACurrentMediaTime()
        if let c = usageCache, now - c.at < 2 { return c.usage }
        let u = AccountUsage.latest()
        usageCache = (now, u)
        return u
    }

    // MARK: Following the window you're in

    /// Make the session in the window you switch to the big mascot.
    static var followsFocus: Bool {
        get { UserDefaults.standard.object(forKey: "followFocus") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "followFocus") }
    }
    private var lastFocus = ""
    private var askingTTY = false

    /// Checks, each poll, which window is in front. Only when that changes does it work out which
    /// session lives there (from the window title in an editor, or the selected tab's tty in Terminal
    /// or iTerm2) and swaps it in. Windows without a session leave the big mascot alone.
    private func followFocus() {
        guard Self.followsFocus, !locked, live.count > 1, let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != getpid(), let bundle = front.bundleIdentifier else { return }
        let here = live.filter { Self.hostApp(of: $0.id)?.processIdentifier == front.processIdentifier }
        guard !here.isEmpty else { return }
        let title = EditorWindows.focusedTitle(front.processIdentifier) ?? ""
        let key = "\(front.processIdentifier)|\(title)"
        guard key != lastFocus else { return }
        lastFocus = key
        if EditorWindows.isEditor(bundle) {
            let parts = EditorWindows.titleParts(title)
            // The most specific match: the session's own folder beats its project, which beats a folder above it.
            let scored = here.compactMap { s -> (Session, Int)? in
                let m = Self.metaLines(s.id)
                let names = EditorWindows.names(project: m.count > 4 ? m[4] : "", cwd: m.count > 1 ? m[1] : "")
                return names.firstIndex(where: parts.contains).map { (s, $0) }
            }
            guard let best = scored.map(\.1).min() else { return }
            let matches = scored.filter { $0.1 == best }.map(\.0)
            if matches.contains(where: { $0.id == mainId }) { return }   // already showing one from this window
            pick(matches.max { $0.updated < $1.updated }?.id)
        } else if TerminalTyper.canFocus(bundle), !askingTTY {
            askingTTY = true
            TerminalTyper.selectedTTY(in: bundle) { [weak self] tty in
                guard let self else { return }
                self.askingTTY = false
                guard let tty else { return }
                self.pick(here.first { Self.claudePid(of: $0.id).flatMap(TerminalTyper.tty(of:)) == tty }?.id)
            }
        }
    }

    /// Holding a buddy: lock it on the main stage.
    func pin(_ sid: String) {
        guard live.contains(where: { $0.id == sid }) else { return }
        pinned = sid
        locked = true
        lastPoll = 0
        wake()
    }

    /// More than one session running, so there's something to pin against.
    var canPin: Bool { live.count > 1 }

    /// Holding the big mascot: pin the session it's showing, or unpin it if it already is.
    func togglePinMain() {
        if locked { unpin() } else if let id = mainId { pin(id) }
    }

    func unpin() {
        locked = false
        lastFocus = ""                 // follow the window you're in again straight away
        wake()
    }

    private func pick(_ sid: String?) {
        guard let sid, sid != pinned else { return }
        pinned = sid
        lastPoll = 0
        wake()
    }

    /// A tap on a buddy: bring its session forward.
    func jump(to sid: String) {
        if !locked {                   // a pinned session keeps the stage
            pinned = sid
            lastPoll = 0               // swap it in on the next frame
        }
        wake()
        bringForward(sid)
    }

    /// Brings a session forward: its own window and tab in Terminal or iTerm2, its project's
    /// window in VS Code (by its title, for both the terminal and the extension panel). Other apps
    /// come forward as a whole.
    private func bringForward(_ sid: String) {
        guard let app = Self.hostApp(of: sid) else { return }
        let activate = { _ = app.activate(options: [.activateAllWindows]) }
        let tty = Self.claudePid(of: sid).flatMap(TerminalTyper.tty(of:))
        let bundle = app.bundleIdentifier ?? ""
        if let tty, TerminalTyper.canFocus(bundle) {
            TerminalTyper.focus(tty: tty, in: bundle) { ok in if !ok { activate() } }
            return
        }
        guard EditorWindows.isEditor(bundle) else { activate(); return }
        let lines = Self.metaLines(sid)
        let cwd = lines.count > 1 ? lines[1] : ""
        if EditorWindows.raise(app, matching: EditorWindows.names(project: lines.count > 4 ? lines[4] : "", cwd: cwd)) {
            activate()
        } else if let window = EditorWindows.openWindow(for: cwd, bundle: bundle), let appURL = app.bundleURL {
            // On another Space or full screen: the editor switches to the window that has it open.
            NSWorkspace.shared.open([window], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            activate()
        }
        // Not the Claude Code extension's "open session" link: it opens in whichever window is
        // in front, and a window that doesn't hold the conversation resumes it as a second copy.
    }

    private func setMood(_ m: Mood) {
        guard m != mood else { return }
        endPet()
        wake()
        mood = m
        animStart = CACurrentMediaTime()
        onMoodChange?(m)
    }

    /// Called while a finger strokes the mascot. It stays happy for a moment after the last stroke.
    func pet() {
        guard mood == .idle else { return }          // not while it's busy
        wake()
        let now = CACurrentMediaTime()
        if petStart == nil { petStart = now }
        petEnd = now + 2
    }

    /// Moves the animation clocks forward by the pause, so it carries on from where it stopped.
    private func endPet() {
        guard let start = petStart else { return }
        shiftClocks(by: CACurrentMediaTime() - start)
        petStart = nil
        lastActivity = CACurrentMediaTime()
    }

    private func shiftClocks(by paused: Double) {
        animStart += paused
        roamStart += paused
        promptStart += paused
        promptUntil += paused
    }

    private static func readSessions() -> [Session] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let now = Date().timeIntervalSince1970
        var out: [Session] = []
        for f in files where !f.hasPrefix(".") {
            let url = dir.appendingPathComponent(f)
            guard let s = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let parts = s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").map(String.init)
            guard parts.count >= 4, let since = Double(parts[1]), let ws = Double(parts[2]), let up = Double(parts[3]) else { continue }
            if now - up > 12 * 3600 { try? fm.removeItem(at: url); continue }   // abandoned session (cleanUp takes the rest)
            let tool = parts.count > 4 && parts[4] != "-" ? parts[4] : ""
            out.append(Session(id: f, state: parts[0], since: since, workStart: ws, updated: up, tool: tool,
                               running: parts.count > 5 && parts[5] == "1"))
        }
        return out
    }

    var working: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "working" && now - $0.updated < Self.staleWorking }
    }
    var waiting: [Session] { sessions.filter { $0.state == "waiting" } }
    var done: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "done" && now - $0.since < Self.doneHold }
    }

    private func computeMood() -> Mood {
        if pinned != nil, pinnedSession == nil { pinned = nil; locked = false }   // that session has ended
        if let p = pinnedSession, !waiting.contains(where: { $0.id != p.id }) { return sessionMood(p) }
        if !waiting.isEmpty { return .waiting }
        if !working.isEmpty { return .working }
        if !done.isEmpty { return .done }
        return .idle
    }

    // MARK: Details (shown when you tap the mascot)

    private let reader = TranscriptReader()
    /// Transcripts are read on a background queue (a long one can take a moment the first time);
    /// the bar uses the latest result meanwhile.
    private let readerQueue = DispatchQueue(label: "touchbarclaude.transcripts", qos: .utility)
    private var transcriptDetails: [String: SessionDetails] = [:]
    private var reading: Set<String> = []

    /// Claude Code finishes its turn ("done") while background subagents carry on. Until the last
    /// one reports back, the session counts as working on them. The transcripts of finished
    /// sessions are read as they grow (only the new bytes) to know.
    private func keepBusyForSubagents() {
        // Working sessions are followed too, so the count is already known the moment Claude stops.
        // Only recent ones: a session quiet for longer than that can't count as working anyway.
        let wall = Date().timeIntervalSince1970
        for i in sessions.indices where (sessions[i].state == "done" || sessions[i].state == "working")
            && wall - sessions[i].updated < Self.staleWorking {
            guard let path = Self.metaLines(sessions[i].id).first, !path.isEmpty,
                  let n = transcriptInfo(path)?.runningAgents, n > 0, sessions[i].state == "done" else { continue }
            sessions[i].state = "working"
            sessions[i].tool = "Agent"
            sessions[i].running = true
        }
    }

    private func transcriptInfo(_ path: String) -> SessionDetails? {
        if !reading.contains(path) {
            reading.insert(path)
            let reader = self.reader
            readerQueue.async { [weak self] in
                let d = reader.details(transcript: path)
                DispatchQueue.main.async {
                    self?.reading.remove(path)
                    if let d { self?.transcriptDetails[path] = d }
                }
            }
        }
        return transcriptDetails[path]
    }
    private var detailCache: (at: Double, sid: String?, details: SessionDetails?, limits: Limits?)?

    /// The session the bar is currently about: the one driving the mood, else the most recent.
    var focusSession: Session? {
        if let p = pinnedSession, mood != .waiting || p.state == "waiting" { return p }
        let group: [Session]
        switch mood {
        case .waiting: group = waiting
        case .working: group = working
        case .done: group = done
        case .idle: group = sessions
        }
        return (group.isEmpty ? sessions : group).max { $0.updated < $1.updated }
    }

    private var barsCache: (at: Double, bars: PlanBars?)?
    /// Plan usage for the thin bars, re-read at most every 2 seconds.
    func planBars() -> PlanBars? {
        let now = CACurrentMediaTime()
        if let c = barsCache, now - c.at < 2 { return c.bars }
        let b = PlanBars(AccountUsage.latest())
        barsCache = (now, b)
        return b
    }

    func detailInfo() -> (SessionDetails?, Limits?) {
        let now = CACurrentMediaTime()
        let sid = (liveSession ?? focusSession)?.id
        if let c = detailCache, now - c.at < 1, c.sid == sid { return (c.details, c.limits) }
        var d: SessionDetails?
        if let sid {
            let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
            if let lines = (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n"), lines.count > 1 {
                var info = transcriptInfo(lines[0]) ?? SessionDetails()
                // Lines 5-6 come from the hook; a session last seen by an older hook only has its folder.
                info.project = lines.count > 5 ? lines[4] : (lines[1] as NSString).lastPathComponent
                info.branch = lines.count > 5 ? lines[5] : ""
                d = info
            }
        }
        var l: Limits?
        if let sid, let d { l = Limits.read(sessionId: sid, details: d) }
        detailCache = (now, sid, d, l)
        return (d, l)
    }

    // MARK: Jump to the session (tap)

    /// A tap on the full bar. While roaming, the first tap only shows "Tap to start Claude";
    /// a tap after that opens Claude.
    func tap() {
        wake()
        guard roaming else { openClaude(); return }
        promptStart = CACurrentMediaTime()
        promptUntil = promptStart + 6
        slideFrom = Renderer.roamX
        wasRoaming = false
    }

    /// Brings the app running a Claude session to the front (Terminal, iTerm, VS Code, Claude...).
    /// With no session running, starts a new one in Terminal.
    func openClaude() {
        wake()
        if let s = liveSession {
            bringForward(s.id)
            return
        }
        startSession()
    }

    /// The running session the bar acts on: the one it is about, else the newest.
    var liveSession: Session? {
        let focus = focusSession
        let others = sessions.filter { $0.id != focus?.id }.sorted { $0.updated > $1.updated }
        return ((focus.map { [$0] } ?? []) + others).first { Self.hostApp(of: $0.id) != nil }
    }

    /// Types `/model x` or `/effort x` into a session's Terminal tab. `report` gets a line for the bar.
    func send(_ choice: Choice, _ option: String, to sid: String, report: @escaping (String) -> Void) {
        sessions = Self.readSessions()          // the state must be current before typing anything
        guard let s = sessions.first(where: { $0.id == sid }), let app = Self.hostApp(of: sid),
              let pid = Self.claudePid(of: sid) else { return report("That session has ended") }
        // Only at the prompt: typing into a permission question could answer it.
        guard s.state == "idle" || s.state == "done" else { return report("Claude is busy · try when it's done") }
        let bundle = app.bundleIdentifier ?? ""
        guard TerminalTyper.canFocus(bundle), let tty = TerminalTyper.tty(of: pid) else {
            return report("Switching works in Terminal, iTerm2 and Ghostty")
        }
        let line = "/\(choice.rawValue) \(option)"
        TerminalTyper.type(line, tty: tty, in: bundle) { error in report(error ?? "Sent \(line)") }
    }

    /// The Claude process of a session, or nil if it has exited. It is the first pid recorded
    /// by the hook; the rest are its ancestors (shell, terminal app).
    private static func claudePid(of sid: String) -> pid_t? {
        let lines = metaLines(sid)
        let first = (lines.count > 3 ? lines[3] : "").split(separator: " ").first.flatMap { pid_t($0) }
        return first.flatMap { kill($0, 0) == 0 ? $0 : nil }
    }

    /// Each session's details file, read at most once per poll (it's asked for many times a poll).
    fileprivate static var metaCache: [String: [String]] = [:]
    static func metaLines(_ sid: String) -> [String] {
        if let lines = metaCache[sid] { return lines }
        let meta = dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
        let lines = (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n") ?? []
        metaCache[sid] = lines
        return lines
    }

    // MARK: Answering and stopping from the bar

    /// A permission question Claude Code is asking (the hook's requests/<session>), answered with
    /// Allow, Always or Deny on the bar while the same dialog is up in Claude Code.
    struct Ask { let sid: String; let id: String; let tool: String; let what: String; let canAlways: Bool }
    private(set) var ask: Ask?
    static let requestDir = dir.deletingLastPathComponent().appendingPathComponent("requests")

    // MARK: For the menu bar bubbles

    /// The project the hook recorded for a session, or "".
    static func project(of sid: String) -> String {
        let m = metaLines(sid)
        return m.count > 4 ? m[4] : ""
    }

    /// Goes back through the main conversation's records in the last 256 KB of a session's
    /// transcript, newest first, and returns the first thing `pick` finds; lines older than that
    /// aren't parsed. Read straight from the transcript: nothing of what Claude said is copied anywhere.
    private static func latest<T>(_ sid: String, _ pick: ([String: Any]) -> T?) -> T? {
        guard let path = metaLines(sid).first, !path.isEmpty, let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        let chunk: UInt64 = 256 * 1024
        try? fh.seek(toOffset: size > chunk ? size - chunk : 0)
        var lines = fh.readDataToEndOfFile().split(separator: UInt8(ascii: "\n"))
        if size > chunk, !lines.isEmpty { lines.removeFirst() }        // cut off part-way
        for line in lines.reversed() {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  (o["isSidechain"] as? Bool) != true, o["type"] as? String == "assistant" else { continue }
            if let found = pick(o) { return found }
        }
        return nil
    }

    /// Claude's last reply in a session, as plain text (for the "done" bubble).
    static func lastReply(_ sid: String) -> String {
        latest(sid) { o in
            let content = (o["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            let text = content.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: "\n")
            return text.isEmpty ? nil : plainReply(text)
        } ?? ""
    }

    /// The question Claude is asking right now (AskUserQuestion), for the "question" bubble.
    static func pendingQuestion(_ sid: String) -> String {
        latest(sid) { o in
            let content = (o["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            guard let b = content.last(where: { $0["type"] as? String == "tool_use" && $0["name"] as? String == "AskUserQuestion" })
            else { return nil }
            let qs = (b["input"] as? [String: Any])?["questions"] as? [[String: Any]] ?? []
            return qs.first?["question"] as? String ?? ""
        } ?? ""
    }

    /// The bubble's second line for a session that needs you.
    static func bubbleNote(_ kind: NeedKind, sid: String) -> String {
        switch kind {
        case .permission:
            guard let a = readAsk(sid) else { return "" }
            let q = question(for: a.tool)
            return a.what.isEmpty ? q : String(q.dropLast()) + ": " + a.what     // "Run this: npm test"
        case .question: return pendingQuestion(sid)
        case .plan: return ""
        case .done: return lastReply(sid)
        }
    }

    static func readAsk(_ sid: String) -> Ask? {
        guard let text = try? String(contentsOf: requestDir.appendingPathComponent(sid), encoding: .utf8) else { return nil }
        let l = text.components(separatedBy: "\n")
        guard l.count >= 3, !l[0].isEmpty else { return nil }
        // The id is "<time>.<hook pid>". A hook that was killed (you answered in Claude Code) left its
        // question behind: don't offer buttons nobody is waiting on.
        if let pid = Int32(l[0].split(separator: ".").last ?? ""), kill(pid, 0) != 0, errno == ESRCH { return nil }
        return Ask(sid: sid, id: l[0], tool: l[1], what: l[2], canAlways: l.count > 3 && l[3].hasPrefix("["))
    }

    /// The session Stop would stop and the terminal it runs in (Terminal, iTerm2 or Ghostty only),
    /// worked out each poll so drawing a frame stays cheap.
    private var stopTarget: (sid: String, bundle: String)?
    /// Stop takes two taps: the first turns it into a red "Stop?" for a few seconds.
    private var stopArmedUntil = 0.0
    /// A word of feedback after a tap ("Allowed", "Stopping..."), shown in place of the status.
    private var flash: (title: String, subtitle: String, until: Double)?

    private func refreshControls() {
        if let asking = controlsPreview {
            ask = asking ? Ask(sid: "", id: "", tool: "Bash", what: "npm install --save-dev vitest", canAlways: true) : nil
            stopTarget = asking ? nil : ("", "")
            return
        }
        let main = focusSession
        ask = preview == nil && mood == .waiting ? main.flatMap { $0.state == "waiting" ? Self.readAsk($0.id) : nil } : nil
        stopTarget = nil
        if preview == nil, mood == .working,
           let s = working.first(where: { $0.id == mainId }) ?? working.max(by: { $0.updated < $1.updated }),
           let b = Self.hostApp(of: s.id)?.bundleIdentifier, TerminalTyper.canFocus(b) {
            stopTarget = (s.id, b)
        }
    }

    /// The buttons to show right now, and the text that goes with a question.
    private func controls(_ s: inout Scene) {
        if let f = flash {
            if CACurrentMediaTime() < f.until { s.title = f.title; s.subtitle = f.subtitle; return } else { flash = nil }
        }
        if let a = ask, s.mood == .waiting {
            s.title = Self.question(for: a.tool)
            s.subtitle = tagged(a.what.isEmpty ? Self.label(for: a.tool) : a.what)
            s.buttons = a.canAlways ? [.allow, .always, .deny] : [.allow, .deny]
            s.buddies = []                         // the buttons need the room
        } else if stopTarget != nil, s.mood == .working {
            s.buttons = [CACurrentMediaTime() < stopArmedUntil ? .confirmStop : .stop]
        }
    }

    static func question(for tool: String) -> String {
        switch tool {
        case "Bash": return "Run this?"
        case "Edit", "MultiEdit", "NotebookEdit": return "Edit this?"
        case "Write": return "Write this?"
        case "Read": return "Read this?"
        case "WebFetch": return "Open this page?"
        case "WebSearch": return "Search the web?"
        default:
            if tool.hasPrefix("mcp__") { return "Use \(tool.split(separator: "_").last.map(String.init) ?? "this tool")?" }
            return "Allow \(tool)?"
        }
    }

    func press(_ b: BarButton) {
        wake()
        switch b {
        case .allow, .always, .deny:
            guard let a = ask else { return }
            if a.sid.isEmpty {                       // a preview: nothing to answer
                ask = nil; controlsPreview = nil
                flash = b == .deny ? ("Denied", "Claude was told no", CACurrentMediaTime() + 1.5) : ("Allowed", "Claude carries on", CACurrentMediaTime() + 1.5)
                return
            }
            let word = b == .deny ? "deny" : b == .always ? "always" : "allow"
            let url = Self.requestDir.appendingPathComponent("\(a.sid).\(a.id).answer")
            let tmp = Self.requestDir.appendingPathComponent(".\(a.sid).\(a.id).tmp")
            do {
                try (word + "\n").write(to: tmp, atomically: false, encoding: .utf8)
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
            } catch {
                try? FileManager.default.moveItem(at: tmp, to: url)
            }
            ask = nil
            flash = b == .deny ? ("Denied", "Claude was told no", CACurrentMediaTime() + 1.5)
                : b == .always ? ("Allowed", "and it won't ask again for this", CACurrentMediaTime() + 1.5)
                : ("Allowed", "Claude carries on", CACurrentMediaTime() + 1.2)
        case .stop:
            stopArmedUntil = CACurrentMediaTime() + 3
        case .confirmStop:
            stopArmedUntil = 0
            if stopTarget?.sid == "" { flash = ("Stopping...", "Sent Esc to Claude", CACurrentMediaTime() + 1.5); return }
            guard let t = stopTarget, let pid = Self.claudePid(of: t.sid), let tty = TerminalTyper.tty(of: pid) else {
                flash = ("Couldn't stop it", "That session's tab wasn't found", CACurrentMediaTime() + 2.5); return
            }
            flash = ("Stopping...", "Sent Esc to Claude", CACurrentMediaTime() + 1.5)
            TerminalTyper.pressEscape(tty: tty, in: t.bundle) { [weak self] error in
                if let error { self?.flash = ("Couldn't stop it", error, CACurrentMediaTime() + 3) }
            }
        }
    }

    // MARK: Interrupts and clean-up

    /// Sessions you stopped with Esc: Claude Code runs no Stop hook then, so the session would look
    /// busy until it went stale. A session marked working that the hook hasn't heard from in a while
    /// is checked: if the last thing in its transcript is the interruption notice, it's idle.
    private var interruptChecked: [String: Double] = [:]
    private var interrupted: Set<String> = []
    private func detectInterrupts(_ now: Double) {
        let wall = Date().timeIntervalSince1970
        var still: Set<String> = []
        // A permission question you answered with Esc in Claude Code: the transcript ends with the
        // interruption, and the question is withdrawn (so the hook stops waiting and the bar clears).
        for s in sessions where s.state == "waiting" && Self.readAsk(s.id) != nil {
            if let at = interruptChecked[s.id], now - at < 3 { continue }
            interruptChecked[s.id] = now
            if let path = Self.metaLines(s.id).first, !path.isEmpty, Self.endsInInterrupt(path) {
                // Claude Code stops the hook on Esc, so nothing else will move the session on.
                try? FileManager.default.removeItem(at: Self.requestDir.appendingPathComponent(s.id))
                let now = Int(wall)
                try? "idle \(now) \(now) \(now) - 0\n".write(to: Self.dir.appendingPathComponent(s.id), atomically: true, encoding: .utf8)
                if let i = sessions.firstIndex(where: { $0.id == s.id }) { sessions[i].state = "idle" }
            }
        }
        for s in sessions where s.state == "working" && wall - s.updated > 4 {
            if interrupted.contains(s.id) { still.insert(s.id); continue }
            if let at = interruptChecked[s.id], now - at < 3 { continue }
            interruptChecked[s.id] = now
            let lines = Self.metaLines(s.id)
            if let path = lines.first, !path.isEmpty, Self.endsInInterrupt(path) { still.insert(s.id) }
        }
        interrupted = still
        interruptChecked = interruptChecked.filter { id, _ in sessions.contains { $0.id == id && ($0.state == "working" || $0.state == "waiting") } }
        for i in sessions.indices where interrupted.contains(sessions[i].id) { sessions[i].state = "idle" }
    }

    /// Whether the last message in a transcript is "[Request interrupted by user...]". Only the end of
    /// the file is read.
    static func endsInInterrupt(_ path: String) -> Bool {
        guard let fh = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        let chunk: UInt64 = 64 * 1024
        try? fh.seek(toOffset: size > chunk ? size - chunk : 0)
        let data = fh.readDataToEndOfFile()
        var lines = data.split(separator: UInt8(ascii: "\n"))
        if size > chunk, !lines.isEmpty { lines.removeFirst() }        // cut off part-way
        for line in lines.reversed() {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let type = o["type"] as? String, type == "user" || type == "assistant" else { continue }
            if (o["isSidechain"] as? Bool) == true { continue }
            guard type == "user", let msg = o["message"] as? [String: Any] else { return false }
            let parts = msg["content"] as? [[String: Any]] ?? []
            let text = (msg["content"] as? String) ?? parts.compactMap { $0["text"] as? String }.first ?? ""
            return text.hasPrefix("[Request interrupted by user")
        }
        return false
    }

    /// Every ten minutes, removes what sessions that are long gone left behind (a session that
    /// crashed never runs its end hook): details, reactions, colours and status line snapshots.
    private var lastCleanUp = 0.0
    private func cleanUp(_ now: Double) {
        guard now - lastCleanUp > 600 else { return }
        lastCleanUp = now
        let base = Self.dir.deletingLastPathComponent(), fm = FileManager.default
        let known = Set(sessions.map(\.id)), cutoff = Date().addingTimeInterval(-12 * 3600)
        for sub in ["meta", "events", "colors", "status", "requests"] {
            let folder = base.appendingPathComponent(sub)
            for f in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where !f.hasPrefix(".") {
                let sid = f.components(separatedBy: ".").first ?? f
                let url = folder.appendingPathComponent(f)
                guard !known.contains(sid),
                      let modified = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
                      modified < cutoff else { continue }
                try? fm.removeItem(at: url)
            }
        }
    }

    /// The terminal app your sessions run in, so "Tap to start Claude" opens the same one.
    static var usualTerminal: String {
        get { UserDefaults.standard.string(forKey: "usualTerminal") ?? TerminalTyper.terminal }
        set { if newValue != usualTerminal { UserDefaults.standard.set(newValue, forKey: "usualTerminal") } }
    }

    /// The app hosting a session, or nil if that session's process has exited.
    static func hostApp(of sid: String) -> NSRunningApplication? {
        guard let claude = claudePid(of: sid) else { return nil }
        let lines = metaLines(sid)
        if let app = guiApp(above: claude) { return app }
        guard lines.count > 2, !lines[2].isEmpty else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: lines[2]).first
    }

    private var lastStart = -Double.infinity

    /// Opens a new Terminal window in the home folder and runs `claude`. Uses a .command
    /// file, so macOS doesn't ask for Automation permission.
    func startSession() {
        // A new session takes a moment to report in; don't open a second window meanwhile.
        let now = CACurrentMediaTime()
        guard now - lastStart >= 5 else { return }
        lastStart = now

        // In Ghostty when that's where your sessions run (its shell is already a login shell).
        if Self.usualTerminal == TerminalTyper.ghostty,
           NSWorkspace.shared.urlForApplication(withBundleIdentifier: TerminalTyper.ghostty) != nil {
            TerminalTyper.startInGhostty("claude" + Choice.launchFlags) { ok in if !ok { Self.startInTerminal() } }
            return
        }
        Self.startInTerminal()
    }

    /// Opens a new Terminal window in the home folder and runs `claude`, from a .command file, so
    /// macOS doesn't ask for Automation permission.
    private static func startInTerminal() {
        let script = Self.dir.deletingLastPathComponent().appendingPathComponent("new-session.command")
        // Login + interactive shell so `claude` is on PATH; the window stays usable after it exits.
        let body = "#!/bin/zsh -il\ncd ~\nclear\nclaude\(Choice.launchFlags)\nexec /bin/zsh -il\n"
        do {
            try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
            try body.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        } catch {
            NSLog("Touchbar Claude: couldn't write %@: %@", script.path, error.localizedDescription)
            return
        }
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { NSLog("Touchbar Claude: couldn't open Terminal: %@", error.localizedDescription) }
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

    // MARK: How often to draw

    /// Frames a second the bar needs. Busy animations get a smooth rate; standing about, and above
    /// all dozing, need far fewer, which is most of the battery saving.
    var frameRate: Double {
        if preview != nil || petStart != nil || moment != nil || stretchOffer != nil { return 30 }
        if Me.enabled && (Me.busy || typingLevel() > 0) { return 24 }   // the coder reacting or typing along
        let tnow = CACurrentMediaTime()
        if compaction != nil || welcome.map({ tnow < $0.until }) == true { return 30 }
        if awayShown { return tnow - awayStart < 3 ? 24 : 8 }     // curling up needs a smooth rate, sleeping doesn't
        if napStart != nil { return 8 }
        if hot && !working.isEmpty { return 30 }
        let wall = Date().timeIntervalSince1970
        if wall - byeAt < 3 || events.values.contains(where: { wall - $0.at < $0.kind.duration + 0.5 }) { return 30 }
        if mood != .idle || !working.isEmpty || !waiting.isEmpty || !done.isEmpty { return 24 }
        return roaming || clock < promptUntil ? 20 : 15
    }

    // MARK: Text for the bar

    /// With several sessions running, which one the big mascot is about: the name Claude Code gives
    /// it (what its terminal tab is called), else its branch or project.
    private var projectTag: String? {
        guard live.count > 1, let id = mainId, let name = names[id], !name.isEmpty else { return nil }
        return name.count > 28 ? name.prefix(27) + "…" : name
    }

    /// The session's latest numbers (context used, cost so far), refreshed with the warning check.
    private var latestLimits: Limits?

    /// "Ready" line: what's worth knowing at a glance while Claude waits for you.
    private func readyLine() -> String {
        var parts: [String] = []
        if let p = projectTag { parts.append(p) }
        if let c = latestLimits?.context { parts.append("\(Int(c.rounded()))% context") }
        if let cost = latestLimits?.cost, cost >= 0.01 { parts.append(String(format: "$%.2f", cost)) }
        if parts.count == (projectTag == nil ? 0 : 1) { parts.append("Waiting for your prompt") }
        return parts.joined(separator: " · ")
    }

    private func tagged(_ text: String) -> String { projectTag.map { "\($0) · \(text)" } ?? text }

    // MARK: Typing (the coder types along while you type to Claude)

    private var typingStart = 0.0, lastTyped = -100.0
    private var typingApp: (pid: pid_t, isClaude: Bool, at: Double) = (0, false, -100)
    private var keyMonitor: Any?
    static let typingHold = 1.4, typingFade = 0.3

    /// Watches keystrokes (only their timing, never which keys) to know when you're typing into an
    /// app running a Claude session. macOS only delivers them with the Accessibility permission,
    /// which window switching and slash commands already ask for; this never asks on its own, it
    /// checks again now and then until it's been given. Only while the coder is on: he's the only
    /// one who uses it.
    func watchTyping() {
        guard keyMonitor == nil, Me.enabled else { return }
        guard AXIsProcessTrusted() else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.watchTyping() }
            return
        }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, !e.modifierFlags.contains(.command) else { return }
            self.noteKey()
        }
    }

    /// The coder was turned off: no more watching keystrokes.
    func stopWatchingTyping() {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
        lastTyped = -100
    }

    private func noteKey() {
        let now = CACurrentMediaTime()
        guard let front = NSWorkspace.shared.frontmostApplication else { return }
        let pid = front.processIdentifier
        if pid != typingApp.pid || now - typingApp.at > 5 {     // checked again every few seconds
            typingApp = (pid, live.contains { Self.hostApp(of: $0.id)?.processIdentifier == pid }, now)
        }
        guard typingApp.isClaude else { return }
        if now - lastTyped > Self.typingHold + Self.typingFade { typingStart = now }
        lastTyped = now
    }

    /// 0...1: how much you're typing right now (eases in, holds a moment after the last key, fades).
    private func typingLevel() -> Double {
        let now = CACurrentMediaTime(), since = now - lastTyped
        guard since < Self.typingHold + Self.typingFade else { return 0 }
        let up = min(1, (now - typingStart) / 0.28)
        let down = 1 - max(0, min(1, (since - Self.typingHold) / Self.typingFade))
        return min(up, down)
    }

    func scene() -> Scene {
        var s = moodScene()
        s.typing = typingLevel()
        let hour = Calendar.current.component(.hour, from: Date())
        s.nightcap = (0..<5).contains(hour) || CACurrentMediaTime() < nightcapPreview
        // A session just ended and nothing else is going on: wave it goodbye.
        let byeT = Date().timeIntervalSince1970 - byeAt
        // Only once no session is left: with others still open the bar is about them.
        if s.mood == .idle, preview == nil, live.isEmpty, byeT >= 0, byeT < ReactionKind.bye.duration {
            let r = Reaction(kind: .bye, t: byeT)
            s.reaction = r
            s.roaming = false
            s.slideFrom = 0
            (s.title, s.subtitle) = Self.reactionText(r, tool: "")
        }
        if !s.roaming { s.buddies = buddies() }
        if preview == nil {
            s.color = color(of: mainId)
            s.pinned = locked && mainId == pinned
        }
        controls(&s)
        let now = CACurrentMediaTime()
        let previewingRemote = now < remotePreview
        s.remote = previewingRemote || (preview == nil && mainId.map(remoteIds.contains) == true)
        if ask != nil && s.mood == .waiting { return s }
        let tnow = CACurrentMediaTime()
        // A fresh compaction: smack the stack flat, whatever else it was doing (never over a question).
        if let c = compaction, s.mood != .waiting {
            let t = tnow - c.start
            if t < compactLength {
                s.compaction = t
                if s.roaming { s.roaming = false; s.slideFrom = 0; s.buddies = buddies() }
                s.still = false
                if t < 2.6 {
                    s.title = "Compacting..."
                    s.subtitle = c.pre.map { "The conversation hit \(compactTokens($0)) tokens" } ?? "Making room in the conversation"
                } else {
                    s.title = "Compacted!"
                    s.subtitle = "Made room in the conversation"
                    if let pre = c.pre, let post = c.post { s.subtitle = "\(compactTokens(pre)) → \(compactTokens(post)) tokens" }
                }
                return s
            }
            compaction = nil
        }
        // Away: curled up with zzz. Back again: wakes with a jolt, and waves if something finished.
        if s.mood == .idle, s.reaction == nil {
            var awayT: Double?, wakeT: Double?, wave = false, sub = ""
            if let p = awayPreview {
                if p.welcome { wakeT = fmod(tnow - p.start, welcomeLong + 1.5); wave = true; sub = "Finished while you were away · 3m ago" }
                else { awayT = tnow - p.start; sub = "Away for 12m · wake me if you need me" }
            } else if awayShown, awaySince != nil {
                awayT = tnow - awayStart
                sub = "Away for \(Self.minutes(Date().timeIntervalSince1970 - (awaySince ?? 0))) · wake me if you need me"
            } else if let w = welcome {
                if tnow < w.until {
                    wakeT = tnow - w.start
                    let f = w.finished
                    wave = !f.isEmpty
                    sub = "Ready when you are"
                    if f.count > 1 { sub = "\(f.count) sessions finished while you were away" }
                    else if let one = f.first { sub = "Finished while you were away · \(Self.minutes(Date().timeIntervalSince1970 - one.since)) ago" }
                } else { welcome = nil }
            }
            if awayT != nil || wakeT != nil {
                s.away = awayT; s.welcome = wakeT; s.wave = wave
                if !s.roaming { s.title = awayT != nil ? "Napping" : "Welcome back!"; s.subtitle = sub }
                s.nap = nil
                return s
            }
        }
        // Remote Control just came on: holds up the phone and waves for a moment.
        let linkStart = previewingRemote ? remotePreview - 12 : mainId.flatMap { remoteSince[$0] }
        if s.remote, s.mood != .waiting, let start = linkStart, now - start < Self.remoteLinkTime {
            s.remoteLink = now - start
            s.roaming = false; s.slideFrom = 0; s.still = false
            s.title = "Remote Control on"; s.subtitle = "Claude's on your phone too"
            return s
        }
        // Stays put (no strolling) while a prompt, a timer or the end-of-timer stretch is on screen.
        if s.mood == .idle && (stretchEnds != nil || stretchOffer != nil || moment?.kind == .stretch) { s.still = true }
        if let six = sixSeven {
            let t = CACurrentMediaTime() - six.start
            if t >= ReactionKind.sixSeven.duration {
                sixSeven = nil
            } else if s.mood != .waiting {             // never over a question that needs you
                s.reaction = Reaction(kind: .sixSeven, t: t)
                s.roaming = false; s.slideFrom = 0; s.still = false
                s.title = "6 7!"; s.subtitle = six.why
                return s
            }
        }
        if let start = napStart {
            s.nap = CACurrentMediaTime() - start
            if !s.roaming { s.title = "Napping"; s.subtitle = "Tap to wake Claude" }
            return s
        }
        if let start = petStart {
            s.pet = CACurrentMediaTime() - start
            if !s.roaming { s.title = "Hehe!"; s.subtitle = "Claude loves the pats" }
            return s                   // too happy to be tired or stressed
        }
        if let m = moment {
            let elapsed = CACurrentMediaTime() - m.start
            switch m.kind {
            case .stretch:
                s.stretch = elapsed
                if !s.roaming { s.title = "Stretch break"; s.subtitle = "Rest your eyes and roll your shoulders" }
            case .yawn:
                s.yawn = elapsed
                if !s.roaming { s.title = "Good morning"; s.subtitle = "Yawn... let's get going" }
            }
            return s
        }
        if stretchOffer != nil {
            s.title = "Stretch timer?"; s.subtitle = ""; s.roaming = false
            s.buddies = []             // the buttons need the room
            return s
        }
        if let ends = stretchEnds {
            let left = Self.mmss(ends - CACurrentMediaTime())
            if s.mood == .working { s.subtitle += " · stretch in \(left)" }
            if s.mood == .idle {
                s.title = "Stretch timer"; s.subtitle = "\(left) left"; s.roaming = false
                let phase = CACurrentMediaTime().truncatingRemainder(dividingBy: Self.stretchCycle)
                if phase < stretchDuration { s.stretch = phase }     // a stretch every cycle
            }
        }
        guard let w = warning else { return s }
        s.health = w.health
        switch s.mood {
        case .idle where canJump || preview != nil:
            s.title = w.health == .tired ? "Tired" : "Stressed"
            s.subtitle = w.text
            s.roaming = false
        case .working:
            s.subtitle += " · " + w.short
        default:
            break                      // keep "Needs you", "Done!" and "Tap to start Claude"
        }
        return s
    }

    private func moodScene() -> Scene {
        let t = clock - animStart
        let now = Date().timeIntervalSince1970
        let isPreview = preview != nil
        switch mood {
        case .idle:
            if canJump {
                var s = Scene(mood: .idle, t: t, title: "Ready", subtitle: isPreview ? "Waiting for your prompt" : readyLine())
                if !isPreview, let id = mainId, let r = reaction(of: id), r.kind == .hello {
                    s.reaction = r
                    (s.title, s.subtitle) = Self.reactionText(r, tool: "")
                    if let p = projectTag ?? Self.metaLines(id).dropFirst(4).first, !p.isEmpty { s.subtitle = "New session · \(p)" }
                }
                return s
            }
            let prompting = clock < promptUntil
            return Scene(mood: .idle, t: clock - (prompting ? promptStart : roamStart), title: "Ready",
                         subtitle: "Tap to start Claude", roaming: !prompting,
                         slideFrom: prompting ? slideFrom : 0)
        case .waiting:
            let n = waiting.count
            var ask = n > 1 ? "\(n) sessions need you" : "Claude is waiting on you"
            if n == 1, !isPreview, let w = waiting.first, now - w.since >= 15 { ask += " · \(SessionNames.waited(now - w.since))" }
            return Scene(mood: .waiting, t: t, title: "Needs you", subtitle: isPreview || n > 1 ? ask : tagged(ask))
        case .working:
            let dots = String(repeating: ".", count: Int(t * 2.5) % 4)
            // The big mascot's own session first.
            let w = working.sorted { ($0.id == mainId ? 1 : 0, $0.updated) > ($1.id == mainId ? 1 : 0, $1.updated) }
            var sub: String
            // A command that's been running a while: time for a coffee.
            // Only while the command is still going: after it finishes Claude may write for a while.
            let marathon = marathonPreview || (!isPreview && w.first.map { $0.workStart > 0 && now - $0.workStart > Scene.longTurn } == true)
            let longWait = !isPreview && w.first.map { $0.running && ToolKind.of($0.tool) == .terminal && now - $0.updated > 30 } == true
            if let s = w.first, !isPreview {
                let what = longWait ? "Waiting on a long command" : Self.label(for: s.tool)
                sub = "\(what) · \(Self.duration(now - s.workStart))"
                if w.count > 1 { sub += " · \(w.count) sessions" }
                if marathon { sub = "Still going · " + sub }
                sub = tagged(sub)
            } else {
                sub = "\(Self.sampleLabel(previewTool ?? .build)) · \(Self.duration(marathonPreview ? Scene.longTurn + t : t))"
                if marathonPreview { sub = "Still going · " + sub }
            }
            // A new spinner verb every few seconds, starting somewhere different each prompt.
            let seed = Int(w.first?.workStart ?? 0) % SpinnerVerbs.all.count
            let verb = SpinnerVerbs.all[(seed + Int(t / 3.2) * 11) % SpinnerVerbs.all.count]  // 11 is coprime with the count, so every verb comes up
            var s = Scene(mood: .working, t: t, title: verb + dots, subtitle: sub)
            s.marathon = marathon
            s.tool = previewTool ?? (isPreview ? .build : longWait ? .coffee : ToolKind.of(w.first?.tool ?? ""))
            if let p = previewReaction {
                let rt = CACurrentMediaTime() - p.start
                if rt < p.kind.duration { s.reaction = Reaction(kind: p.kind, t: rt) }
            } else if !isPreview, let sid = w.first?.id {
                s.reaction = reaction(of: sid)
            }
            if var r = s.reaction {
                if isPreview && r.kind == .streak { r.count = 3; s.reaction = r }
                (s.title, s.subtitle) = Self.reactionText(r, tool: isPreview ? "Bash" : w.first?.tool ?? "")
            } else if hot && !isPreview && [.build, .think, .terminal].contains(s.tool) {
                // The Mac runs warm: the hammer gives way to a fan (a long command's coffee break stays).
                s.tool = .build
                s.hot = true
                s.title = "Phew, it's hot"
                s.subtitle = "Your Mac is running warm · " + sub
            }
            return s
        case .done:
            var sub = "All finished"
            var turn = previewTurn ?? 0
            if let s = done.first(where: { $0.id == mainId }) ?? done.max(by: { $0.since < $1.since }), !isPreview, s.workStart > 0, s.since > s.workStart {
                turn = s.since - s.workStart
                sub = "Finished in \(Self.duration(turn))"
            } else if turn > 0 {
                sub = "Finished in \(Self.duration(turn))"
            }
            if !isPreview { sub = tagged(sub) }
            var scene = Scene(mood: .done, t: t, title: "Done!", subtitle: sub)
            scene.turn = turn
            if scene.finish == .trophy { scene.title = "Victory!" }
            return scene
        }
    }

    static func label(for tool: String) -> String {
        switch tool {
        case "": return "Thinking"
        case "Bash", "BashOutput", "KillShell": return "Running a command"
        case "Edit", "MultiEdit", "NotebookEdit": return "Editing files"
        case "Write": return "Writing a new file"
        case "Bash.build": return "Building the project"
        case "Compact": return "Compacting context"
        case "TaskCreate", "TaskUpdate", "TaskList", "TaskGet", "EnterPlanMode", "ExitPlanMode": return "Planning"
        case "Read": return "Reading files"
        case "Grep", "Glob", "LS": return "Searching the code"
        case "WebFetch", "WebSearch": return "Browsing the web"
        case "Task", "Agent": return "Running a subagent"
        case "TodoWrite": return "Planning"
        default: return tool.hasPrefix("mcp__") ? "Using a tool" : tool
        }
    }

    /// The status text for a costume, for previews.
    static func sampleLabel(_ kind: ToolKind) -> String {
        switch kind {
        case .build: return "Editing files"
        case .read: return "Reading files"
        case .search: return "Searching the code"
        case .terminal: return "Running a command"
        case .think: return "Thinking"
        case .subagent: return "Running a subagent"
        case .web: return "Browsing the web"
        case .write: return "Writing a new file"
        case .plan: return "Planning"
        case .mcp: return "Using a tool"
        case .blocks: return "Building the project"
        case .compact: return "Compacting context"
        case .coffee: return "Waiting on a long command"
        }
    }

    /// What went wrong, for "… failed".
    static func failed(_ tool: String) -> String {
        switch ToolKind.of(tool) {
        case .terminal: return "A command"
        case .read: return "Reading a file"
        case .search: return "A search"
        case .build: return tool.isEmpty ? "A tool" : "An edit"
        case .mcp: return "A tool"
        case .web: return "A web request"
        case .write: return "Writing a file"
        case .blocks: return "The build"
        case .compact: return "Compacting"
        case .coffee: return "A command"
        case .think, .subagent, .plan: return "A step"
        }
    }

    /// Title and subtitle for a reaction.
    static func reactionText(_ r: Reaction, tool: String) -> (String, String) {
        switch r.kind {
        case .commit: return ("Committed!", "Nice one")
        case .tests: return ("Tests passed!", "All green")
        case .oops: return ("Oops", failed(tool) + " failed · Claude's on it")
        case .push: return ("Pushed!", "Off it goes")
        case .streak: return ("On a roll!", "\(r.count) commits in a row")
        case .denied: return ("Okay, not that", "Claude will find another way")
        case .hello: return ("Hello!", "New session")
        case .bye: return ("Bye!", "Session ended")
        case .sixSeven: return ("6 7!", "")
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

// MARK: - Do not disturb (no sounds, and the bar doesn't pop up by itself)

enum DoNotDisturb {
    /// When it ends, as seconds since 1970 (`forever`: until turned off). 0: off.
    static let forever: Double = 4_000_000_000     // the year 2096: plists can't hold infinity
    static var until: Double {
        get { UserDefaults.standard.double(forKey: "dndUntil") }
        set { UserDefaults.standard.set(newValue, forKey: "dndUntil") }
    }
    static var on: Bool { until > Date().timeIntervalSince1970 }

    /// For the menu: "Do not disturb · until 15:30".
    static var menuTitle: String {
        guard on else { return "Do not disturb" }
        if until >= forever { return "Do not disturb · on" }
        let f = DateFormatter()
        f.dateStyle = Calendar.current.isDateInToday(Date(timeIntervalSince1970: until)) ? .none : .short
        f.timeStyle = .short
        return "Do not disturb · until \(f.string(from: Date(timeIntervalSince1970: until)))"
    }
}

// MARK: - Sound effects (macOS system sounds, off until turned on in the menu)

enum SoundFX {
    case needsYou, done, win, oops

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "soundEffects") }
        set { UserDefaults.standard.set(newValue, forKey: "soundEffects") }
    }
    private static var playing: NSSound?        // keeps the sound alive until it finishes

    func play() {
        guard Self.enabled, !DoNotDisturb.on else { return }
        let (name, volume): (String, Float)
        switch self {
        case .needsYou: (name, volume) = ("Glass", 0.5)
        case .done: (name, volume) = ("Hero", 0.45)
        case .win: (name, volume) = ("Pop", 0.6)
        case .oops: (name, volume) = ("Funk", 0.35)
        }
        guard let sound = NSSound(named: NSSound.Name(name))?.copy() as? NSSound else { return }
        sound.volume = volume
        Self.playing?.stop()
        Self.playing = sound
        sound.play()
    }
}

// MARK: - Views

/// The page button on the right of the bar. A plain view rather than an NSButton: a button's own
/// touch tracking keeps a press-and-hold gesture from ever seeing the touch.
final class NavButton: NSView {
    var image: NSImage? { didSet { needsDisplay = true } }
    var onTap: (() -> Void)?
    var onHold: (() -> Void)?
    private var swallowTap = false
    private var lit = false { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
        let hold = NSPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.allowedTouchTypes = .direct
        hold.minimumPressDuration = 0.4
        addGestureRecognizer(hold)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: lit ? 0.36 : 0.21, alpha: 1).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        guard let img = image else { return }
        img.draw(in: NSRect(x: (bounds.width - img.size.width) / 2, y: (bounds.height - img.size.height) / 2,
                            width: img.size.width, height: img.size.height))
    }

    @objc private func tapped(_ g: NSClickGestureRecognizer) {
        if swallowTap { swallowTap = false; return }   // the finger-up that ended a press and hold
        lit = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.lit = false }
        onTap?()
    }

    @objc private func held(_ g: NSPressGestureRecognizer) {
        guard g.state == .began else { return }
        swallowTap = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.swallowTap = false }
        onHold?()
    }
}

final class MascotView: NSView {
    let model: StatusModel
    let compact: Bool
    var onTap: ((CGFloat) -> Void)?     // x position of the tap
    var onLongPress: (() -> Void)?
    private var swallowTap = false
    /// The current finger drag: the furthest point in this direction, and how often it has turned.
    private var stroke = (edge: CGFloat(0), direction: CGFloat(0), turns: 0)
    /// Full bar only: show model / context / usage instead of the status text.
    var detailsUntil: Double = 0
    var showingDetails: Bool { !compact && CACurrentMediaTime() < detailsUntil }
    func toggleDetails() { picker = nil; notice = nil; detailsUntil = showingDetails ? 0 : CACurrentMediaTime() + 15 }
    private var picker: Picker?
    private var notice: (text: String, until: Double)?
    /// The Allow / Deny or Stop buttons as last drawn, so a tap can find them.
    private(set) var buttons: [(button: BarButton, rect: CGRect)] = []

    /// A tap in the details view: the model opens the picker, anywhere else goes to Claude.
    func detailsTap(_ x: CGFloat) {
        detailsUntil = CACurrentMediaTime() + 15
        notice = nil
        if var p = picker {
            let hit = p.buttons(in: bounds, details: model.detailInfo().0).first { x >= $0.rect.minX && x < $0.rect.maxX }
            switch hit?.action {
            case .page(let page): p.page = page; picker = p
            case .choose(let option):
                picker = nil
                if let sid = p.sessionId, let option {
                    model.send(p.page, option, to: sid) { [weak self] text in
                        self?.notice = (text, CACurrentMediaTime() + 4)
                    }
                } else {
                    p.page.next = option
                }
            case .close: picker = nil
            case nil: break
            }
            return
        }
        let live = model.liveSession
        let chipEnd: CGFloat = live == nil ? DetailsRenderer.nextChipEnd : DetailsRenderer.modelChipEnd
        if x >= 54 && x < chipEnd { picker = Picker(sessionId: live?.id) } else { model.openClaude() }
    }

    init(model: StatusModel, compact: Bool) {
        self.model = model
        self.compact = compact
        super.init(frame: NSRect(x: 0, y: 0, width: compact ? 46 : MascotView.fullWidth, height: 30))
        wantsLayer = true
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
        let hold = NSPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.allowedTouchTypes = .direct
        hold.minimumPressDuration = 0.45
        addGestureRecognizer(hold)
        if !compact {
            let pan = NSPanGestureRecognizer(target: self, action: #selector(stroked(_:)))
            pan.allowedTouchTypes = .direct
            addGestureRecognizer(pan)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Room for a page, leaving space on the right for the page switcher (44). The 15"/16" Touch Bar
    /// has about 660 pt for apps, the 13" one (2008 px, not 2170) about 81 pt less.
    /// Override with `defaults write com.touchbarclaude.app pageWidth -float <pt>`.
    static let fullWidth: CGFloat = {
        if let w = UserDefaults.standard.object(forKey: "pageWidth") as? Double, w >= 300 { return CGFloat(w) }
        return smallTouchBar ? 616 : 645   // 13": 51 pt wider now that the ✕ is gone (nokzon#18); 621+ squeezes the page button
    }()

    /// 13-inch MacBook Pros with a Touch Bar (2016-2022).
    static var smallTouchBar: Bool {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        return ["MacBookPro13,2", "MacBookPro13,1", "MacBookPro14,2", "MacBookPro15,2", "MacBookPro15,4",
                "MacBookPro16,2", "MacBookPro16,3", "MacBookPro17,1", "Mac14,7"].contains(String(cString: buf))
    }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: compact ? 46 : Self.fullWidth, height: 30) }

    @objc private func tapped(_ g: NSClickGestureRecognizer) {
        model.noteTouch()                              // a touch counts as being here
        if swallowTap { swallowTap = false; return }   // the finger-up that ended a long press
        // The coder on the right has his own reactions, whatever Claude is doing.
        if onCoder(g.location(in: self)) { Me.tap(); return }
        onTap?(g.location(in: self).x)
    }

    /// Is this point on the coder in the right corner (Status page, not the details view)?
    private func onCoder(_ p: CGPoint) -> Bool {
        !compact && !showingDetails && Me.enabled && Me.hit(p, bounds: bounds)
    }
    private var strokeOnCoder = false

    @objc private func held(_ g: NSPressGestureRecognizer) {
        if g.state == .began { model.noteTouch() }
        guard g.state == .began, !model.isPetted, !onCoder(g.location(in: self)) else { return }
        swallowTap = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.swallowTap = false }
        model.wake()
        let x = g.location(in: self).x
        if !compact && !showingDetails {
            if let sid = Renderer.buddy(at: x) {               // hold a buddy: pin it to the main stage
                if !sid.isEmpty { model.pin(sid) }
                return
            }
            if model.canPin && x < Renderer.mascotZone {       // hold the big mascot: pin or unpin it
                model.togglePinMain()
                return
            }
        }
        onLongPress?()
    }

    /// Petting: drag a finger back and forth over the mascot.
    @objc private func stroked(_ g: NSPanGestureRecognizer) {
        let x = g.location(in: self).x
        switch g.state {
        case .began:
            model.noteTouch()
            stroke = (x, 0, 0)
            swallowTap = true              // a stroke is not a tap
            strokeOnCoder = onCoder(g.location(in: self))
            if strokeOnCoder { Me.shake() }   // shake the coder: he gets up for a stretch
        case .changed:
            if strokeOnCoder { return }
            let moved = x - stroke.edge
            if stroke.direction == 0 {
                if abs(moved) > 5 { stroke = (x, moved > 0 ? 1 : -1, 0) }
            } else if moved * stroke.direction > 0 {
                stroke.edge = x
            } else if abs(moved) > 5 {
                stroke = (x, -stroke.direction, stroke.turns + 1)
            }
            // Two turns (there, back and there again), close to the mascot.
            if stroke.turns >= 2, !showingDetails, abs(x - Renderer.mascotCentre) < 45 { model.pet() }
        case .ended, .cancelled, .failed:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.swallowTap = false }
        default:
            break
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        if showingDetails {
            buttons = []
            Renderer.draw(c, bounds: NSRect(x: 0, y: 0, width: 46, height: bounds.height), scene: model.scene(), compact: true)
            let (d, l) = model.detailInfo()
            if let n = notice, CACurrentMediaTime() < n.until {
                DetailsRenderer.drawNotice(bounds: bounds, n.text)
            } else if let picker {
                picker.draw(c, bounds: bounds, details: d)
            } else if model.liveSession == nil {
                DetailsRenderer.drawNext(c, bounds: bounds)
            } else {
                DetailsRenderer.draw(c, bounds: bounds, details: d, limits: l)
            }
        } else {
            picker = nil
            let scene = model.scene()
            if !compact, !scene.roaming, PlanBars.enabled {
                // Stop short of the buddies and the coder's corner, and where the Control Strip covers the bar.
                let maxX = min(bounds.maxX, visibleRect.isEmpty ? bounds.maxX : visibleRect.maxX) - 4
                    - Renderer.buddiesWidth(scene.buddies.count) - Renderer.rightReserve
                model.planBars()?.draw(c, from: Renderer.textX(bounds), to: maxX, bounds: bounds)
            }
            Renderer.draw(c, bounds: bounds, scene: scene, compact: compact)
            if !compact && model.offeringStretch { StretchPrompt.draw(c, bounds: bounds) }
            buttons = compact || scene.roaming ? [] : BarButton.layout(scene.buttons, in: bounds, rightInset: Renderer.buddiesWidth(scene.buddies.count) + Renderer.rightReserve)
            BarButton.draw(c, buttons)
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate, NSMenuDelegate {
    let model = StatusModel()
    let trayId = NSTouchBarItem.Identifier("com.touchbarclaude.tray")
    let mainId = NSTouchBarItem.Identifier("com.touchbarclaude.main")
    let navId = NSTouchBarItem.Identifier("com.touchbarclaude.nav")
    let noCloseId = NSTouchBarItem.Identifier("com.touchbarclaude.noclose")
    var bar: NSTouchBar!

    // Pages: the mascot (status), "/" (slash commands) and stats, cycled by one button on the right of the bar.
    enum Page: Int, CaseIterable {
        case status, commands, stats
        var next: Page { Page(rawValue: (rawValue + 1) % Page.allCases.count)! }
    }
    private(set) var page: Page = .status
    let pageHost = NSView()
    let commandsPage = CommandsPage(frame: .zero)
    let today = TodayStats()
    var statsView: StatsView!
    var nav: NavButton!
    static let navWidth: CGFloat = 44
    /// Press and hold the page button: all three pages laid over the page area, to pick from.
    /// (Drawn in the page itself: an NSPopoverTouchBarItem never opens on this system-modal bar.)
    let pagePicker = NSStackView()
    var pickButtons: [NSButton] = []
    private var pickerTimeout: DispatchWorkItem?

    /// Press Return after typing a command (off: it's typed and you press Return yourself).
    var runCommands: Bool {
        get { UserDefaults.standard.object(forKey: "runCommands") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "runCommands") }
    }
    var trayView: MascotView!
    var fullView: MascotView!
    var statusItem: NSStatusItem!
    var timer: Timer?
    let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let needs = NeedTracker()
    private var bubbles: BubbleController?

    /// Speech bubbles under the menu bar mascot when a session needs you or finishes a long turn.
    var showBubbles: Bool {
        get { UserDefaults.standard.object(forKey: "showBubbles") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "showBubbles") }
    }
    let stretchItem = NSMenuItem(title: "Cancel stretch timer", action: nil, keyEquivalent: "")
    let dndItem = NSMenuItem(title: "Do not disturb", action: nil, keyEquivalent: "")
    let dndOff = NSMenuItem(title: "Turn off", action: nil, keyEquivalent: "")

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
    /// The screenshot apps' process ids are looked up once a poll, not once per window.
    private static func screenshotOnScreen() -> Bool {
        let pids = Set(screenshotApps.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }.map(\.processIdentifier))
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return list.contains { w in
            if let pid = w[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid) { return true }
            let name = (w[kCGWindowOwnerName as String] as? String ?? "").lowercased()
            return name.contains("screencapture") || name == "screenshot"
        }
    }

    private func checkScreenshot() {
        let now = CACurrentMediaTime()
        guard now - lastScreenshotCheck > (fps > 15 ? 0.5 : 1.0) else { return }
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

    var autoShow: Bool {
        get { UserDefaults.standard.object(forKey: "autoShow") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoShow") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let titleFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
        Renderer.workingTitleWidth = SpinnerVerbs.all
            .map { NSAttributedString(string: $0 + "...", attributes: [.font: titleFont]).size().width }
            .max() ?? 82
        fullView = MascotView(model: model, compact: false)
        fullView.widthAnchor.constraint(equalToConstant: MascotView.fullWidth).isActive = true
        trayView = MascotView(model: model, compact: true)
        trayView.widthAnchor.constraint(equalToConstant: 46).isActive = true
        // Tap: jump to the running Claude session, or start one. Long-press: model / context / usage details.
        trayView.onTap = { [weak self] _ in self?.showBar() }
        trayView.onLongPress = { [weak self] in
            self?.showBar()
            self?.setPage(.status)
            self?.fullView.detailsUntil = CACurrentMediaTime() + 15
        }
        fullView.onTap = { [weak self] x in
            guard let self else { return }
            if self.fullView.showingDetails {
                self.fullView.detailsTap(x)
            } else if let b = BarButton.hit(x, in: self.fullView.buttons) {
                self.model.press(b)
                self.fullView.needsDisplay = true
            } else if self.model.offeringStretch, let minutes = StretchPrompt.minutes(at: x, in: self.fullView.bounds) {
                self.model.chooseStretch(minutes: minutes)
            } else if let sid = Renderer.buddy(at: x) {
                if !sid.isEmpty { self.model.jump(to: sid) }   // preview buddies have no session
            } else {
                self.model.tap()
            }
        }
        fullView.onLongPress = { [weak self] in self?.fullView.toggleDetails() }
        setupPages()

        bar = NSTouchBar()
        bar.delegate = self
        // Flexible space pushes the page buttons to the far right, next to the Control Strip.
        bar.defaultItemIdentifiers = [mainId, .flexibleSpace, navId]
        // Newer macOS shows the ✕ despite showCloseBox(false); an empty item in its place removes it
        // (from nokzon/touchbar-claude#18).
        bar.escapeKeyReplacementItemIdentifier = noCloseId

        let tray = NSCustomTouchBarItem(identifier: trayId)
        tray.view = trayView
        PrivateTouchBar.addSystemTrayItem(tray)
        PrivateTouchBar.setControlStripPresence(trayId, true)
        PrivateTouchBar.showCloseBox(false)   // no ✕: hide the bar from the menu bar icon instead

        PixelFont.register()
        setupMenuBar()
        bubbles = BubbleController(statusItem: statusItem)
        model.onPoll = { [weak self] in self?.checkNeeds() }

        model.watchTyping()
        model.onMoodChange = { [weak self] m in
            guard let self, !self.steppedAside, !DoNotDisturb.on else { return }
            if self.keepShowing || (self.autoShow && m != .idle) { self.showBar() }
            if m == .waiting { self.setPage(.status) }   // Claude needs you: show that, whatever page is up
        }
        model.onAlert = { [weak self] in
            guard !DoNotDisturb.on else { return }
            self?.showBar(); self?.setPage(.status)
        }
        model.tick()
        // Keeping up with Claude never stops, even while nothing is drawn (screen locked, display
        // asleep, bar hidden): "Needs you" sounds, pop-ups and stretch offers matter most when you're
        // away. Drawing runs on its own timer, and only while someone can see the bar.
        let watch = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.timer == nil else { return }    // while drawing, each frame ticks
            self.model.tick()
        }
        watch.tolerance = 0.3
        RunLoop.main.add(watch, forMode: .common)
        if onlyWithClaude && !ClaudePresence.isRunning() {
            sleep()   // started at login with no Claude around: stay out of sight until one starts
        } else {
            startAnimating()
            showBar()
        }
        watchForClaude()
        watchScreen()
    }

    // MARK: Only while Claude is running

    /// Show the bar, the Control Strip mascot and the menu bar icon only while the Claude app or
    /// Claude Code (terminal or editor) is running. Otherwise everything is hidden and the animation stops.
    var onlyWithClaude: Bool {
        get { UserDefaults.standard.object(forKey: "onlyWithClaude") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "onlyWithClaude") }
    }
    private(set) var asleep = false
    private var goneSince: Double?
    private var presenceTimer: Timer?

    private func watchForClaude() {
        // The Claude app opening or quitting is announced; Claude Code is checked every 2 s.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == CommandCatalog.desktopBundleId { self?.checkForClaude() }
            }
        }
        presenceTimer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.checkForClaude() }
        RunLoop.main.add(presenceTimer!, forMode: .common)
    }

    private func checkForClaude() {
        if !onlyWithClaude || ClaudePresence.isRunning() {
            goneSince = nil
            if asleep { wakeUp() }
        } else if !asleep {
            // Wait a moment first, so quitting and restarting Claude doesn't make the bar flicker.
            let now = CACurrentMediaTime()
            if let since = goneSince, now - since >= 3 { sleep() } else if goneSince == nil { goneSince = now }
        }
    }

    private func sleep() {
        asleep = true
        goneSince = nil
        PrivateTouchBar.minimize(bar)
        PrivateTouchBar.setControlStripPresence(trayId, false)
        statusItem.isVisible = false
        stopAnimating()
        setPage(.status)
    }

    private func wakeUp() {
        asleep = false
        PrivateTouchBar.setControlStripPresence(trayId, true)
        statusItem.isVisible = true
        model.tick()
        startAnimating()
        showBar()
    }

    /// The display is asleep or the screen locked: nobody can see the bar, so nothing is drawn.
    private var screenOff = false
    private var fps = 0.0

    private func startAnimating() {
        guard timer == nil, !screenOff, !asleep else { return }
        fps = targetRate()
        let t = Timer(timeInterval: 1.0 / fps, repeats: true) { [weak self] _ in self?.frame() }
        t.tolerance = 0.2 / fps               // lets macOS bunch wake-ups together
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }

    /// The stats page and the details view are mostly still text: a few frames a second will do.
    private func targetRate() -> Double {
        page == .stats || fullView.showingDetails ? min(model.frameRate, 10) : model.frameRate
    }

    private func stopAnimating() {
        timer?.invalidate()
        timer = nil
    }

    private func watchScreen() {
        let ws = NSWorkspace.shared.notificationCenter
        let dnc = DistributedNotificationCenter.default()
        let off: (Notification) -> Void = { [weak self] _ in
            self?.screenOff = true
            self?.stopAnimating()
        }
        let on: (Notification) -> Void = { [weak self] _ in
            guard let self else { return }
            self.screenOff = false
            self.model.tick()
            self.startAnimating()
        }
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main, using: off)
        ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main, using: off)
        dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main, using: off)
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { n in
            // Waking the display can still leave the screen locked: wait for the unlock then.
            if CGSessionCopyCurrentDictionary().flatMap({ ($0 as NSDictionary)["CGSSessionScreenIsLocked"] as? Bool }) == true { return }
            on(n)
        }
        ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main, using: on)
        dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main, using: on)
    }

    @objc private func toggleOnlyWithClaude(_ sender: NSMenuItem) {
        onlyWithClaude.toggle()
        sender.state = onlyWithClaude ? .on : .off
        checkForClaude()
    }

    private func frame() {
        model.tick()
        checkScreenshot()
        // Draw only as often as what's on the bar needs; switch the timer when that changes.
        if targetRate() != fps {
            stopAnimating()
            startAnimating()
        }
        switch page {
        case .status: fullView.needsDisplay = true
        case .stats:
            today.refresh(ifOlderThan: 15)
            statsView.needsDisplay = true
        case .commands: break
        }
        trayView.needsDisplay = true
    }

    // MARK: Pages

    private func setupPages() {
        statsView = StatsView(model: model, today: today)
        commandsPage.onPick = { [weak self] cmd in self?.send(cmd) }
        pageHost.translatesAutoresizingMaskIntoConstraints = false
        pageHost.widthAnchor.constraint(equalToConstant: MascotView.fullWidth).isActive = true
        pageHost.heightAnchor.constraint(equalToConstant: 30).isActive = true
        fullView.removeConstraints(fullView.constraints)   // sized by the page host instead
        for v in [fullView!, commandsPage, statsView!] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            pageHost.addSubview(v)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: pageHost.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: pageHost.trailingAnchor),
                v.topAnchor.constraint(equalTo: pageHost.topAnchor),
                v.bottomAnchor.constraint(equalTo: pageHost.bottomAnchor),
            ])
        }
        nav = NavButton(frame: NSRect(x: 0, y: 0, width: Self.navWidth, height: 30))
        nav.translatesAutoresizingMaskIntoConstraints = false
        nav.widthAnchor.constraint(equalToConstant: Self.navWidth).isActive = true
        nav.heightAnchor.constraint(equalToConstant: 30).isActive = true
        nav.onTap = { [weak self] in
            guard let self else { return }
            if !self.pagePicker.isHidden { self.hidePagePicker(); return }   // a tap closes the picker
            self.setPage(self.page.next)
        }
        nav.onHold = { [weak self] in self?.showPagePicker() }

        for (p, name) in zip(Page.allCases, ["Mascot", "Commands", "Stats"]) {
            let b = NSButton(title: name, image: Self.navIcon(p, arrow: false), target: self, action: #selector(pagePicked(_:)))
            b.tag = p.rawValue
            b.imagePosition = .imageLeading
            b.imageHugsTitle = true
            pickButtons.append(b)
            pagePicker.addArrangedSubview(b)
        }
        pagePicker.orientation = .horizontal
        pagePicker.distribution = .fillEqually
        pagePicker.spacing = 8
        pagePicker.wantsLayer = true
        pagePicker.layer?.backgroundColor = NSColor.black.cgColor   // hides the page underneath
        pagePicker.isHidden = true
        pagePicker.translatesAutoresizingMaskIntoConstraints = false
        pageHost.addSubview(pagePicker)
        NSLayoutConstraint.activate([
            pagePicker.leadingAnchor.constraint(equalTo: pageHost.leadingAnchor),
            pagePicker.trailingAnchor.constraint(equalTo: pageHost.trailingAnchor),
            pagePicker.topAnchor.constraint(equalTo: pageHost.topAnchor),
            pagePicker.bottomAnchor.constraint(equalTo: pageHost.bottomAnchor),
        ])
        setPage(.status)
    }

    func setPage(_ p: Page) {
        page = p
        hidePagePicker()
        fullView.isHidden = p != .status
        commandsPage.isHidden = p != .commands
        statsView.isHidden = p != .stats
        // The button shows where a tap goes next.
        nav.image = Self.navIcon(p.next)
        nav.setAccessibilityLabel(["Show mascot", "Show slash commands", "Show stats"][p.next.rawValue])
        switch p {
        case .commands: loadCommands()
        case .stats: today.refresh(ifOlderThan: 5)
        case .status: break
        }
    }

    private func showPagePicker() {
        for b in pickButtons { b.bezelColor = b.tag == page.rawValue ? NSColor(white: 0.42, alpha: 1) : nil }   // the page you're on
        pagePicker.isHidden = false
        // Left alone, it closes by itself.
        pickerTimeout?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.hidePagePicker() }
        pickerTimeout = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    }

    private func hidePagePicker() {
        pickerTimeout?.cancel()
        pagePicker.isHidden = true
    }

    @objc private func pagePicked(_ sender: NSButton) {
        hidePagePicker()
        setPage(Page(rawValue: sender.tag) ?? .status)
    }

    /// The commands for the session you'd be typing into (its app decides which built-ins apply).
    private func loadCommands() {
        let target = model.commandTarget()
        let desktop = target.app?.bundleIdentifier == CommandCatalog.desktopBundleId
            || (target.meta.count > 2 && target.meta[2] == CommandCatalog.desktopBundleId)
            // No terminal in the VS Code / Cursor extension panel or the Claude app: leave out terminal-only commands.
            || (target.meta.count > 7 && ["claude-vscode", "claude-desktop"].contains(target.meta[7]))
        let project = target.meta.count > 6 ? target.meta[6].split(separator: " ").map(String.init) : []
        commandsPage.setCommands(CommandCatalog.load(desktop: desktop, projectCommands: project))
    }

    /// Types "/name" into the app running Claude (bringing that session forward first), and Return if that's on.
    private func send(_ cmd: SlashCommand) {
        guard KeyTyper.allowed else {
            KeyTyper.requestAccess()
            commandsPage.toast("Allow Touchbar Claude in Settings → Privacy & Security → Accessibility, then tap again", seconds: 5)
            return
        }
        let target = model.commandTarget()
        guard let sid = target.sid, let app = target.app else {
            model.startSession()
            commandsPage.toast("Opening Terminal with Claude. Tap the command again once it's ready")
            return
        }
        let text = "/" + cmd.name, run = runCommands
        let name = app.localizedName ?? "Claude"
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
            model.jump(to: sid)        // its own tab (Terminal, iTerm2) or project window (VS Code)
        }
        // Only type once that app is really in front, so keystrokes never land somewhere else.
        func attempt(_ n: Int) {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                DispatchQueue.main.asyncAfter(deadline: .now() + (n == 0 ? 0 : 0.15)) { [weak self] in
                    KeyTyper.type(text, pressReturn: run) {
                        self?.commandsPage.toast(run ? "Ran \(text) in \(name)" : "Typed \(text) in \(name). Press Return to run it")
                    }
                }
            } else if n < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt(n + 1) }
            } else {
                commandsPage.toast("Couldn't bring \(name) to the front. Click it, then tap again")
            }
        }
        attempt(0)
    }

    @objc func showBar() {
        guard !asleep else { return }
        PrivateTouchBar.present(bar, trayId: trayId)
    }

    /// The bar, on the mascot page (for previews and alerts).
    private func showStatus() {
        showBar()
        setPage(.status)
    }
    @objc func hideBar() { PrivateTouchBar.minimize(bar) }

    @objc private func toggleKeep(_ sender: NSMenuItem) {
        keepShowing.toggle()
        sender.state = keepShowing ? .on : .off
        if keepShowing { showBar() }
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let item = NSCustomTouchBarItem(identifier: id)
        switch id {
        case noCloseId:
            let empty = NSView()
            empty.widthAnchor.constraint(equalToConstant: 1).isActive = true
            item.view = empty
        case mainId: item.view = pageHost
        case navId: item.view = nav
        default: return nil
        }
        return item
    }

    // MARK: Menu bar

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.isVisible = true   // macOS remembers it hidden from the last time Claude wasn't running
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
        let sound = menu.addItem(withTitle: "Sound effects", action: #selector(toggleSound(_:)), keyEquivalent: "")
        sound.target = self
        sound.state = SoundFX.enabled ? .on : .off
        // Speech bubbles: on or off, then the text's font, size, and how much of the message to show.
        let textMenu = NSMenu()
        let bubbleItem = textMenu.addItem(withTitle: "Show speech bubbles", action: #selector(toggleBubbles(_:)), keyEquivalent: "")
        bubbleItem.target = self
        bubbleItem.state = showBubbles ? .on : .off
        textMenu.addItem(.separator())
        for (heading, key, options) in [("Font", "bubbleFont", BubbleText.fonts), ("Size", "bubbleTextSize", BubbleText.sizes),
                                        ("Length", "bubbleLength", BubbleText.lengths)] {
            if heading != "Font" { textMenu.addItem(.separator()) }
            let h = textMenu.addItem(withTitle: heading, action: nil, keyEquivalent: "")
            h.isEnabled = false
            for (title, value) in options {
                let it = textMenu.addItem(withTitle: title, action: #selector(setBubbleText(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = [key, value]
                it.indentationLevel = 1
                bubbleTextItems.append(it)
            }
        }
        textMenu.addItem(.separator())
        textMenu.addItem(withTitle: "Preview", action: #selector(previewBubbles), keyEquivalent: "").target = self
        menu.setSubmenu(textMenu, for: menu.addItem(withTitle: "Speech bubbles", action: nil, keyEquivalent: ""))
        let coder = menu.addItem(withTitle: "Pixel coder", action: #selector(toggleCoder(_:)), keyEquivalent: "")
        coder.target = self
        coder.state = Me.enabled ? .on : .off
        // Snow: from the dates (1 Dec to 19 Jan), or always on, or off.
        let snowMenu = NSMenu()
        for (title, tag) in [("Automatic (1 Dec to 19 Jan)", 0), ("Always on", 1), ("Off", 2)] {
            let it = snowMenu.addItem(withTitle: title, action: #selector(setSnow(_:)), keyEquivalent: "")
            it.target = self
            it.tag = tag
            snowItems.append(it)
        }
        menu.setSubmenu(snowMenu, for: menu.addItem(withTitle: "Snow", action: nil, keyEquivalent: ""))
        let dndMenu = NSMenu()
        for (title, tag) in [("For 1 hour", 1), ("For 3 hours", 3), ("Until tomorrow morning", 24), ("Until I turn it off", 0)] {
            let it = dndMenu.addItem(withTitle: title, action: #selector(startDND(_:)), keyEquivalent: "")
            it.target = self
            it.tag = tag
        }
        dndMenu.addItem(.separator())
        dndOff.action = #selector(stopDND)
        dndOff.target = self
        dndMenu.addItem(dndOff)
        menu.addItem(dndItem)
        menu.setSubmenu(dndMenu, for: dndItem)
        let follow = menu.addItem(withTitle: "Follow the window you're in", action: #selector(toggleFollow(_:)), keyEquivalent: "")
        follow.target = self
        follow.state = StatusModel.followsFocus ? .on : .off
        let run = menu.addItem(withTitle: "Run slash commands right away", action: #selector(toggleRun(_:)), keyEquivalent: "")
        run.target = self
        run.state = runCommands ? .on : .off
        let bars = menu.addItem(withTitle: "Plan usage bars", action: #selector(toggleBars(_:)), keyEquivalent: "")
        bars.target = self
        bars.state = PlanBars.enabled ? .on : .off
        let only = menu.addItem(withTitle: "Only while Claude is running", action: #selector(toggleOnlyWithClaude(_:)), keyEquivalent: "")
        only.target = self
        only.state = onlyWithClaude ? .on : .off
        menu.addItem(.separator())
        stretchItem.action = #selector(cancelStretch)
        stretchItem.target = self
        menu.addItem(stretchItem)
        let previewMenu = NSMenu()
        for (title, m) in [("Idle", Mood.idle), ("Building", .working), ("Needs you", .waiting), ("Done + flag", .done)] {
            let it = previewMenu.addItem(withTitle: title, action: #selector(preview(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = m.rawValue
        }
        for (title, key) in [("Done, quick turn (thumbs up)", "thumbs"), ("Done, long turn (trophy)", "trophy"), ("Building, a long way in (sweat)", "marathon")] {
            let it = previewMenu.addItem(withTitle: title, action: #selector(previewReacting(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = key
        }
        for (title, w) in [("Tired (context full)", Warning(health: .tired, text: "Context 85% full · try /compact", short: "context 85%")),
                           ("Stressed (limit)", Warning(health: .stressed, text: "5h limit 91% used · resets in 1h 20m", short: "5h limit 91%"))] {
            let it = previewMenu.addItem(withTitle: title, action: #selector(previewWarning(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = w
        }
        previewMenu.addItem(withTitle: "Napping", action: #selector(previewNap), keyEquivalent: "").target = self
        previewMenu.addItem(withTitle: "Away (curled up)", action: #selector(previewAway), keyEquivalent: "").target = self
        previewMenu.addItem(withTitle: "Welcome back (waves)", action: #selector(previewWelcome), keyEquivalent: "").target = self
        previewMenu.addItem(withTitle: "Compacted (smack the stack)", action: #selector(previewCompacted), keyEquivalent: "").target = self
        for (title, kind) in [("Stretch break", StatusModel.Moment.stretch), ("Morning yawn", .yawn)] {
            let it = previewMenu.addItem(withTitle: title, action: #selector(previewMoment(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = kind == .stretch ? "stretch" : "yawn"
        }
        let offer = previewMenu.addItem(withTitle: "Stretch timer prompt", action: #selector(previewMoment(_:)), keyEquivalent: "")
        offer.target = self
        offer.representedObject = "offer"
        for group in [[("Reading", "read"), ("Searching", "search"), ("Running a command", "terminal"),
                       ("Thinking", "think"), ("Subagent helper", "subagent")],
                      [("Browsing the web", "web"), ("Writing a new file", "write"), ("Planning", "plan"),
                       ("Using an MCP tool", "mcp"), ("Building the project", "blocks"), ("Compacting context", "compact"),
                       ("Long command (coffee)", "coffee")],
                      [("Committed!", "commit"), ("Tests passed!", "tests"), ("Oops", "oops"),
                       ("Pushed! (rocket)", "push"), ("Commit streak (fireworks)", "streak"), ("Permission denied", "denied"),
                       ("Hello (new session)", "hello"), ("Bye (session ended)", "bye")],
                      [("Nightcap (after midnight)", "nightcap"), ("Several sessions", "buddies"), ("Remote Control (phone)", "remote")],
                      [("Permission question (Allow / Deny)", "ask"), ("Stop button", "stop"), ("6 7", "sixseven")]] {
            previewMenu.addItem(.separator())
            for (title, key) in group {
                let it = previewMenu.addItem(withTitle: title, action: #selector(previewReacting(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = key
            }
        }
        previewMenu.addItem(.separator())
        previewMenu.addItem(withTitle: "Speech bubbles", action: #selector(previewBubbles), keyEquivalent: "").target = self
        let p = menu.addItem(withTitle: "Preview animation", action: nil, keyEquivalent: "")
        menu.setSubmenu(previewMenu, for: p)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Touchbar Claude", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    private var snowItems: [NSMenuItem] = []
    private var bubbleTextItems: [NSMenuItem] = []

    /// Stores one Bubble text choice; bubbles opened from now on use it.
    @objc private func setBubbleText(_ sender: NSMenuItem) {
        guard let kv = sender.representedObject as? [String], kv.count == 2 else { return }
        UserDefaults.standard.set(kv[1], forKey: kv[0])
    }

    /// The `winter` default: missing = follow the dates, YES = always, NO = never.
    @objc private func setSnow(_ sender: NSMenuItem) {
        let d = UserDefaults.standard
        switch sender.tag {
        case 1: d.set(true, forKey: "winter")
        case 2: d.set(false, forKey: "winter")
        default: d.removeObject(forKey: "winter")
        }
        fullView.needsDisplay = true
        trayView.needsDisplay = true
    }

    func menuWillOpen(_ menu: NSMenu) {
        let forced = UserDefaults.standard.object(forKey: "winter") as? Bool
        let mode = forced == nil ? 0 : (forced! ? 1 : 2)
        for it in snowItems { it.state = it.tag == mode ? .on : .off }
        let current = ["bubbleFont": BubbleText.font, "bubbleTextSize": BubbleText.size, "bubbleLength": BubbleText.length]
        for it in bubbleTextItems {
            guard let kv = it.representedObject as? [String] else { continue }
            it.state = current[kv[0]] == kv[1] ? .on : .off
        }
        stretchItem.isHidden = !model.stretchRunning
        dndItem.title = DoNotDisturb.menuTitle
        dndItem.state = DoNotDisturb.on ? .on : .off
        dndOff.isEnabled = DoNotDisturb.on
        let s = model.scene()
        statusLine.title = "\(s.title.trimmingCharacters(in: CharacterSet(charactersIn: "."))) — \(s.subtitle)"
    }

    /// Do not disturb: tag is hours (24: until 9 tomorrow morning, 0: until turned off).
    @objc private func startDND(_ sender: NSMenuItem) {
        switch sender.tag {
        case 0: DoNotDisturb.until = DoNotDisturb.forever
        case 24:
            // The next 9:00: tomorrow's, or this morning's when it's still before 9 (picked at 1 AM).
            let cal = Calendar.current, now = Date()
            let nine = cal.date(bySettingHour: 9, minute: 0, second: 0, of: now)!
            DoNotDisturb.until = (nine > now ? nine : cal.date(byAdding: .day, value: 1, to: nine)!).timeIntervalSince1970
        default: DoNotDisturb.until = Date().timeIntervalSince1970 + Double(sender.tag) * 3600
        }
    }

    @objc private func stopDND() { DoNotDisturb.until = 0 }

    @objc private func toggleFollow(_ sender: NSMenuItem) {
        StatusModel.followsFocus.toggle()
        sender.state = StatusModel.followsFocus ? .on : .off
    }

    @objc private func toggleBars(_ sender: NSMenuItem) {
        PlanBars.enabled.toggle()
        sender.state = PlanBars.enabled ? .on : .off
    }

    @objc private func toggleRun(_ sender: NSMenuItem) {
        runCommands.toggle()
        sender.state = runCommands ? .on : .off
    }

    /// One bubble of each kind, a moment apart, after the menu has closed.
    @objc private func previewBubbles() {
        let samples: [(NeedKind, String, Double)] = [
            (.permission, "Run this: npm test", 0), (.question, "Which database should the cache use?", 0),
            (.plan, "", 0), (.done, "I fixed the failing test and added a check for empty input, so the parser no longer crashes on a blank file. "
                + "All 42 tests pass. I also noticed the retry logic in the uploader swallows errors; want me to look at that next?", 154),
        ]
        for (i, (kind, note, took)) in samples.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4 + Double(i) * 0.9) { [weak self] in
                self?.bubbles?.show(sessionId: "preview-\(i)", kind: kind,
                                    copy: bubbleCopy(kind: kind, project: "my-project", duration: took),
                                    detail: bubbleDetail(kind: kind, note: note), onClick: {})
                self?.hop()
            }
        }
    }

    @objc private func toggleBubbles(_ sender: NSMenuItem) {
        showBubbles.toggle()
        sender.state = showBubbles ? .on : .off
    }

    // MARK: Menu bar bubbles

    /// A bubble for each session that has just started needing you (a permission prompt, a question,
    /// a plan to check) or finished a long turn; an early fade for one that has moved on. Quiet while
    /// that session's app is in front, during Do not disturb, and when turned off in the menu.
    private func checkNeeds() {
        let snaps = model.sessions.map {
            SessionSnapshot(id: $0.id, state: $0.state, since: $0.since, workStart: $0.workStart, tool: $0.tool, running: $0.running)
        }
        let (new, cleared) = needs.update(snaps)
        cleared.forEach { bubbles?.dismiss(sessionId: $0) }
        guard showBubbles, !DoNotDisturb.on, !asleep else { return }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        for e in new {
            let sid = e.sessionId
            if let host = StatusModel.hostApp(of: sid), host.processIdentifier == front { continue }
            // Claude's last words reach the transcript around the time the Stop hook runs, and a
            // permission prompt's details can land just after the session turns "waiting": give
            // them a moment before reading.
            let wait = e.kind == .done ? 0.6 : 0.3
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self, let bubbles = self.bubbles else { return }
                bubbles.show(sessionId: sid, kind: e.kind,
                             copy: bubbleCopy(kind: e.kind, project: StatusModel.project(of: sid), duration: e.duration),
                             detail: bubbleDetail(kind: e.kind, note: StatusModel.bubbleNote(e.kind, sid: sid)),
                             onClick: { [weak self] in self?.model.jump(to: sid) })
                self.hop()
            }
        }
    }

    /// The menu bar mascot hops twice as a bubble pops out of it (not with Reduce Motion).
    private func hop() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let offsets: [CGFloat] = [0, 1.5, 2, 1.5, 0, 1, 0.5, 0]
        for (i, dy) in offsets.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.7 / 8) { [weak self] in
                self?.statusItem.button?.image = Self.menuIcon(hop: dy)
            }
        }
    }

    @objc private func toggleCoder(_ sender: NSMenuItem) {
        Me.enabled.toggle()
        sender.state = Me.enabled ? .on : .off
        if Me.enabled { model.watchTyping() } else { model.stopWatchingTyping() }   // keystrokes only for him
        fullView.needsDisplay = true
    }

    @objc private func toggleSound(_ sender: NSMenuItem) {
        SoundFX.enabled.toggle()
        sender.state = SoundFX.enabled ? .on : .off
        SoundFX.done.play()             // a sample, so you know what it sounds like
    }

    @objc private func previewReacting(_ sender: NSMenuItem) {
        showStatus()
        switch sender.representedObject as? String {
        case "read": model.previewTool(.read)
        case "search": model.previewTool(.search)
        case "terminal": model.previewTool(.terminal)
        case "think": model.previewTool(.think)
        case "subagent": model.previewTool(.subagent)
        case "web": model.previewTool(.web)
        case "write": model.previewTool(.write)
        case "plan": model.previewTool(.plan)
        case "mcp": model.previewTool(.mcp)
        case "blocks": model.previewTool(.blocks)
        case "compact": model.previewTool(.compact)
        case "coffee": model.previewTool(.coffee)
        case "commit": model.previewReaction(.commit)
        case "tests": model.previewReaction(.tests)
        case "oops": model.previewReaction(.oops)
        case "push": model.previewReaction(.push)
        case "streak": model.previewReaction(.streak)
        case "denied": model.previewReaction(.denied)
        case "hello": model.previewReaction(.hello)
        case "bye": model.previewReaction(.bye)
        case "thumbs": model.previewDone(turn: 6)
        case "trophy": model.previewDone(turn: 14 * 60)
        case "marathon": model.previewMarathon()
        case "nightcap": model.previewNightcap()
        case "remote": model.previewRemote()
        case "ask": model.previewControls(ask: true)
        case "sixseven": model.previewSixSeven()
        case "stop": model.previewControls(ask: false)
        default: model.previewBuddies()
        }
    }

    @objc private func toggleAuto(_ sender: NSMenuItem) {
        autoShow.toggle()
        sender.state = autoShow ? .on : .off
    }

    @objc private func preview(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = Mood(rawValue: raw) else { return }
        showStatus()
        model.startPreview(m)
    }

    @objc private func cancelStretch() { model.cancelStretchTimer() }

    @objc private func previewMoment(_ sender: NSMenuItem) {
        showStatus()
        switch sender.representedObject as? String {
        case "offer": model.previewStretchOffer()
        case "yawn": model.previewMoment(.yawn)
        default: model.previewMoment(.stretch)
        }
    }

    @objc private func previewNap() {
        showStatus()
        model.previewNap()
    }

    @objc private func previewAway() {
        showStatus()
        model.previewAway(welcome: false)
    }

    @objc private func previewWelcome() {
        showStatus()
        model.previewAway(welcome: true)
    }

    @objc private func previewCompacted() {
        showStatus()
        model.previewCompaction()
    }

    @objc private func previewWarning(_ sender: NSMenuItem) {
        guard let w = sender.representedObject as? Warning else { return }
        showStatus()
        model.startPreview(.idle, warning: w)
    }

    /// 22 pt tall with the 18 pt mascot centred (where it sat in the old 18 pt icon), so it has
    /// 2 pt of room to hop when a bubble pops out.
    /// The page switcher's icon for `page`, in the mascot's pixel style, with a small "›" after it.
    private static func navIcon(_ page: Page, arrow: Bool = true) -> NSImage {
        let px: CGFloat = 2, glyph = NSColor(white: 0.88, alpha: 1), dim = NSColor(white: 0.5, alpha: 1)
        return NSImage(size: NSSize(width: arrow ? 34 : 22, height: 22), flipped: true) { _ in
            func dot(_ x: CGFloat, _ y: CGFloat, _ c: NSColor) { c.setFill(); NSRect(x: x, y: y, width: px, height: px).fill() }
            switch page {
            case .status:
                menuIcon().draw(in: NSRect(x: -2, y: 0, width: 26, height: 22))
            case .commands:   // a stepped "/", 5 × 9 pixels
                for (i, col) in [4, 4, 3, 3, 2, 1, 1, 0, 0].enumerated() { dot(6 + CGFloat(col) * px, 2 + CGFloat(i) * px, glyph) }
            case .stats:      // three bars on a baseline
                for (i, h) in [4, 9, 6].enumerated() {
                    let x = 3 + CGFloat(i) * 3 * px
                    for y in 0..<h { dot(x, 20 - CGFloat(y + 1) * px, glyph); dot(x + px, 20 - CGFloat(y + 1) * px, glyph) }
                }
            }
            if arrow { for (dx, dy) in [(0, 0), (1, 1), (2, 2), (1, 3), (0, 4)] { dot(26 + CGFloat(dx) * px, 6 + CGFloat(dy) * px, dim) } }
            return true
        }
    }

    static func menuIcon(hop: CGFloat = 0) -> NSImage {
        let img = NSImage(size: NSSize(width: 26, height: 22), flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            Renderer.draw(c, bounds: NSRect(x: 0, y: 2 - hop, width: r.width, height: 18), scene: Scene(mood: .idle, t: 0, title: "", subtitle: ""), compact: true, snow: false)
            return true
        }
        return img
    }
}

// `TouchbarClaude --write-icon out.png`: build.sh uses this to draw the app icon from the mascot,
// so Finder and menu bar managers show him instead of a blank placeholder.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--write-icon" {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor(white: 0.13, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185).fill()
    AppDelegate.menuIcon().draw(in: NSRect(x: 160, y: 247, width: 704, height: 596))   // the icon's 26:22
    NSGraphicsContext.current = nil
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
