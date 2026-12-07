import Cocoa

// Choosing the model and effort from the details view.
// A running session gets the matching slash command typed into its Terminal tab.
// With no session running, the choice is saved and used by the next one started from the bar.

enum Choice: String {
    case model, effort

    var options: [String] {
        switch self {
        case .model: return ["fable", "opus", "sonnet", "haiku"]
        case .effort: return ["low", "medium", "high", "xhigh", "max"]
        }
    }

    private var key: String { self == .model ? "nextModel" : "nextEffort" }

    /// What the next session started from the bar will use; nil means Claude Code's own default.
    var next: String? {
        get { UserDefaults.standard.string(forKey: key).flatMap { options.contains($0) ? $0 : nil } }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    static var launchFlags: String {
        [Choice.model, .effort].compactMap { c in c.next.map { " --\(c.rawValue) \($0)" } }.joined()
    }

    static func title(_ option: String) -> String {
        option == "xhigh" ? "XHigh" : option.prefix(1).uppercased() + option.dropFirst()
    }
}

struct Picker {
    enum Action { case page(Choice), choose(String?), close }
    struct Button { var rect: CGRect; var title: String; var selected: Bool; var action: Action }

    var sessionId: String?          // nil: choosing for the next session
    var page = Choice.model

    func buttons(in bounds: CGRect, details d: SessionDetails?) -> [Button] {
        var out: [Button] = []
        var x = bounds.minX + 54
        func add(_ title: String, _ width: CGFloat, _ selected: Bool, _ action: Action) {
            out.append(Button(rect: CGRect(x: x, y: bounds.minY, width: width, height: bounds.height),
                              title: title, selected: selected, action: action))
            x += width
        }
        add("Model", 54, page == .model, .page(.model))
        add("Effort", 54, page == .effort, .page(.effort))
        x += 10
        // "Default" only makes sense before a session starts.
        let options: [String?] = (sessionId == nil ? [nil] : []) + page.options.map { $0 }
        let width = (bounds.maxX - x - 30) / CGFloat(options.count)
        for o in options {
            let selected: Bool
            if sessionId == nil { selected = page.next == o }
            else if page == .model { selected = o.map { d?.model.contains($0) ?? false } ?? false }
            else { selected = d?.effort == o }
            add(o.map(Choice.title) ?? "Default", width, selected, .choose(o))
        }
        add("✕", 30, false, .close)
        return out
    }

    func draw(_ c: CGContext, bounds: CGRect, details: SessionDetails?) {
        let clay = CGColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
        for b in buttons(in: bounds, details: details) {
            var isTab = false
            if case .page = b.action { isTab = true }
            let r = b.rect.insetBy(dx: 1.5, dy: 1)
            // Tabs are outlined by a lighter fill; the current option is orange.
            c.setFillColor(b.selected ? (isTab ? CGColor(gray: 1, alpha: 0.35) : clay) : CGColor(gray: 1, alpha: isTab ? 0.08 : 0.17))
            c.addPath(CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil))
            c.fillPath()
            let a = NSAttributedString(string: b.title, attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: NSColor.white])
            let size = a.size()
            a.draw(at: NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2))
        }
    }
}

enum TerminalTyper {
    static let terminal = "com.apple.Terminal", iterm = "com.googlecode.iterm2", ghostty = "com.mitchellh.ghostty"

    /// Terminals whose tabs can be found by tty, brought forward and typed into.
    static func canFocus(_ bundle: String) -> Bool { [terminal, iterm, ghostty].contains(bundle) }

    /// AppleScript that finds the tab on `item 1 of argv`, does `action` there and returns "ok",
    /// or returns "missing". `action` sees the tab as `t` (and the session or terminal as `s`).
    private static func script(_ bundle: String, _ action: String, bringForward: Bool = true) -> String {
        if !bringForward {
            // Just the action, leaving the window you're in where it is.
            let focusing: Set<String> = ["select w", "tell t to select", "tell s to select", "select tab t", "focus s", "activate"]
            return script(bundle, action).components(separatedBy: "\n")
                .filter { !focusing.contains($0.trimmingCharacters(in: .whitespaces)) }
                .joined(separator: "\n")
        }
        switch bundle {
        case iterm:
            return """
            on run argv
                tell application "iTerm2"
                    repeat with w in windows
                        repeat with t in tabs of w
                            repeat with s in sessions of t
                                if tty of s is (item 1 of argv) then
                                    \(action)
                                    select w
                                    tell t to select
                                    tell s to select
                                    activate
                                    return "ok"
                                end if
                            end repeat
                        end repeat
                    end repeat
                end tell
                return "missing"
            end run
            """
        case ghostty:
            return """
            on run argv
                tell application "Ghostty"
                    repeat with w in windows
                        repeat with t in tabs of w
                            repeat with s in terminals of t
                                if tty of s is (item 1 of argv) then
                                    \(action)
                                    select tab t
                                    focus s
                                    activate
                                    return "ok"
                                end if
                            end repeat
                        end repeat
                    end repeat
                end tell
                return "missing"
            end run
            """
        default:
            return """
            on run argv
                tell application "Terminal"
                    repeat with w in windows
                        repeat with t in tabs of w
                            if tty of t is (item 1 of argv) then
                                \(action)
                                set selected of t to true
                                set index of w to 1
                                activate
                                return "ok"
                            end if
                        end repeat
                    end repeat
                end tell
                return "missing"
            end run
            """
        }
    }

    private static func run(_ script: String, _ args: [String], done: @escaping (_ ok: Bool, _ said: String, _ error: String) -> Void) {
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script] + args
        p.standardOutput = out
        p.standardError = err
        p.terminationHandler = { p in
            let said = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let failed = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            DispatchQueue.main.async { done(p.terminationStatus == 0 && said.hasPrefix("ok"), said, failed) }
        }
        do { try p.run() } catch { done(false, "", "\(error)") }
    }

    /// Types a line (and Return) into the tab on `tty`, and brings that tab forward so the result
    /// (or any confirmation Claude Code asks for) is visible. macOS asks for permission once.
    static func type(_ line: String, tty: String, in bundle: String, done: @escaping (_ error: String?) -> Void) {
        let action: String
        switch bundle {
        case iterm: action = "tell s to write text (item 2 of argv)"
        case ghostty: action = "input text (item 2 of argv) to s\n                    send key \"enter\" to s"
        default: action = "do script (item 2 of argv) in t"
        }
        run(script(bundle, action), [tty, line]) { ok, said, failed in
            if ok { return done(nil) }
            if !failed.isEmpty {
                NSLog("Touchbar Claude: osascript failed: %@", failed)
                return done(failed.contains("-1743") ? "Allow it in Privacy settings → Automation" : "Couldn't type into that tab")
            }
            done(said.hasPrefix("missing") ? "Couldn't find that tab" : "Couldn't type into that tab")
        }
    }

    /// Presses Esc in the tab on `tty`, as if you had: Claude Code stops what it's doing. Ghostty and
    /// iTerm2 take the key without the window coming forward; Terminal has no way to send a key, so
    /// its tab is brought forward and the key posted (that needs the Accessibility permission).
    static func pressEscape(tty: String, in bundle: String, done: @escaping (_ error: String?) -> Void) {
        func report(_ ok: Bool, _ said: String, _ failed: String) {
            if ok { return done(nil) }
            if !failed.isEmpty { NSLog("Touchbar Claude: osascript failed: %@", failed) }
            if failed.contains("-1743") { return done("Allow it in Privacy settings → Automation") }
            done(said.hasPrefix("missing") ? "Couldn't find that tab" : "Couldn't stop it from here")
        }
        switch bundle {
        case ghostty:
            run(script(bundle, "send key \"escape\" to s", bringForward: false), [tty], done: report)
        case iterm:
            run(script(bundle, "tell s to write text (character id 27) newline no", bringForward: false), [tty], done: report)
        default:
            guard KeyTyper.allowed else { KeyTyper.requestAccess(); return done("Allow Touchbar Claude in Privacy settings → Accessibility") }
            run(script(bundle, "-- bring it forward, then press Esc"), [tty]) { ok, said, failed in
                guard ok else { return report(ok, said, failed) }
                // Coming forward can take a while (another Space, a full-screen app). Press Esc only once
                // it's really in front, and into it alone: never into the app you were in.
                whenFrontmost(bundle, within: 2) { app in
                    guard let app else { return done("Couldn't bring the tab forward") }
                    KeyTyper.press(key: 53, pid: app.processIdentifier)
                    done(nil)
                }
            }
        }
    }

    /// Calls `then` with the app once it's the frontmost one, checking every 50 ms for up to `within`
    /// seconds, then waits a moment more for its window to take the keyboard. Nil if it never comes forward.
    private static func whenFrontmost(_ bundle: String, within: Double, then: @escaping (NSRunningApplication?) -> Void) {
        let deadline = Date().addingTimeInterval(within)
        func check() {
            if let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == bundle {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { then(app) }
            } else if Date() < deadline {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: check)
            } else {
                then(nil)
            }
        }
        DispatchQueue.main.async(execute: check)
    }

    /// Brings the tab on `tty` to the front. `done(false)` if it couldn't.
    static func focus(tty: String, in bundle: String, done: @escaping (Bool) -> Void) {
        run(script(bundle, "-- just bring it forward"), [tty]) { ok, _, _ in done(ok) }
    }

    /// The tty of the tab you're looking at (nil if it can't be asked).
    static func selectedTTY(in bundle: String, done: @escaping (String?) -> Void) {
        let script: String
        switch bundle {
        case terminal: script = "tell application \"Terminal\" to get tty of selected tab of front window"
        case ghostty: script = "tell application \"Ghostty\" to get tty of focused terminal of selected tab of front window"
        default: script = "tell application \"iTerm2\" to get tty of current session of current window"
        }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        p.standardOutput = out
        p.standardError = Pipe()
        p.terminationHandler = { p in
            let s = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            DispatchQueue.main.async { done(p.terminationStatus == 0 && s.hasPrefix("/dev/") ? s : nil) }
        }
        do { try p.run() } catch { done(nil) }
    }

    /// Opens a new window in Ghostty in the home folder and starts `command` there (the shell stays
    /// open after it exits). `done(false)` if Ghostty couldn't be asked.
    static func startInGhostty(_ command: String, done: @escaping (Bool) -> Void) {
        let script = """
        on run argv
            tell application "Ghostty"
                set cfg to new surface configuration
                set initial working directory of cfg to (item 1 of argv)
                set initial input of cfg to (item 2 of argv)
                new window with configuration cfg
                activate
            end tell
            return "ok"
        end run
        """
        // Not running yet: launching it opens its usual first window, so use that one rather than
        // opening a second next to it.
        let launching = """
        on run argv
            tell application "Ghostty"
                activate
                repeat 50 times
                    if (count of windows) > 0 then exit repeat
                    delay 0.1
                end repeat
                set s to focused terminal of selected tab of front window
                input text ("cd " & quoted form of (item 1 of argv) & " && " & (item 2 of argv)) to s
                send key "enter" to s
            end tell
            return "ok"
        end run
        """
        if NSRunningApplication.runningApplications(withBundleIdentifier: ghostty).isEmpty {
            run(launching, [NSHomeDirectory(), command]) { ok, _, failed in
                if !ok { NSLog("Touchbar Claude: couldn't start Claude in Ghostty: %@", failed) }
                done(ok)
            }
            return
        }
        run(script, [NSHomeDirectory(), command + "\n"]) { ok, _, failed in
            if !ok { NSLog("Touchbar Claude: couldn't start Claude in Ghostty: %@", failed) }
            done(ok)
        }
    }

    /// The terminal device a process is attached to, e.g. "/dev/ttys003".
    static func tty(of pid: pid_t) -> String? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_eproc.e_tdev != -1,
              let name = devname(info.kp_eproc.e_tdev, S_IFCHR) else { return nil }
        return "/dev/" + String(cString: name)
    }
}

/// VS Code and its relatives: finds the window for a session's project by its title (needs
/// Accessibility permission, asked for once) so a tap brings forward the right one.
enum EditorWindows {
    private static let schemes = ["com.microsoft.VSCode": "vscode", "com.microsoft.VSCodeInsiders": "vscode-insiders",
                                  "com.todesktop.230313mzl4w4u92": "cursor", "com.exafunction.windsurf": "windsurf",
                                  "com.vscodium": "vscodium"]
    private static var asked = false

    static func isEditor(_ bundle: String) -> Bool { schemes[bundle] != nil }

    /// Each editor's settings folder name under ~/Library/Application Support.
    private static let supportFolders = ["com.microsoft.VSCode": "Code", "com.microsoft.VSCodeInsiders": "Code - Insiders",
                                         "com.todesktop.230313mzl4w4u92": "Cursor", "com.exafunction.windsurf": "Windsurf",
                                         "com.vscodium": "VSCodium"]

    /// The open window holding `cwd`: the folder (or workspace file) of the window whose folder is
    /// `cwd` or the closest one above it, from the editor's own list of open windows. Asking the editor
    /// to open it switches to that window, even on another Space or in full screen, where the
    /// Accessibility API can't see it; it's only ever a folder already open, so no new window appears.
    static func openWindow(for cwd: String, bundle: String) -> URL? {
        guard let folder = supportFolders[bundle], !cwd.isEmpty else { return nil }
        let storage = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/\(folder)/User/globalStorage/storage.json")
        guard let data = try? Data(contentsOf: storage),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let state = o["windowsState"] as? [String: Any] else { return nil }
        let windows = (state["openedWindows"] as? [[String: Any]] ?? []) + [state["lastActiveWindow"] as? [String: Any] ?? [:]]
        var best: (url: URL, depth: Int)?
        for w in windows {
            // A folder window, or a multi-root workspace (matched by the folder its file is in).
            let folderURL = (w["folder"] as? String).flatMap(URL.init(string:))
            let workspace = ((w["workspace"] as? [String: Any])?["configPath"] as? String).flatMap(URL.init(string:))
            guard let open = folderURL ?? workspace, open.isFileURL else { continue }
            let root = (folderURL ?? open.deletingLastPathComponent()).standardizedFileURL.path
            guard cwd == root || cwd.hasPrefix(root + "/") else { continue }
            let depth = root.split(separator: "/").count
            if best == nil || depth > best!.depth { best = (open, depth) }
        }
        return best?.url
    }

    /// Folder names a window title might show, most specific first: the session's folder,
    /// its git project, then the folders above it (the window may have a parent folder open).
    static func names(project: String, cwd: String) -> [String] {
        var parts = (cwd as NSString).pathComponents.filter { $0 != "/" }
        let home = (NSHomeDirectory() as NSString).pathComponents.filter { $0 != "/" }
        if parts.starts(with: home) { parts.removeFirst(home.count) }
        var out: [String] = []
        for (i, name) in parts.reversed().enumerated() {
            out.append(name)
            if i == 0, !project.isEmpty { out.append(project) }
        }
        if out.isEmpty, !project.isEmpty { out.append(project) }
        return out
    }

    /// Titles look like "file.swift — project" or "project (Workspace) — profile": the whole parts.
    static func titleParts(_ title: String) -> [String] {
        title.components(separatedBy: " — ").flatMap { $0.components(separatedBy: " - ") }
            .map { $0.replacingOccurrences(of: " (Workspace)", with: "").trimmingCharacters(in: .whitespaces) }
    }

    /// The title of an app's focused window (needs Accessibility; nil without it).
    static func focusedTitle(_ pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        var w: CFTypeRef?, t: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute as CFString, &w) == .success,
              let win = w, CFGetTypeID(win) == AXUIElementGetTypeID() else { return nil }
        AXUIElementCopyAttributeValue(win as! AXUIElement, kAXTitleAttribute as CFString, &t)
        return t as? String
    }

    @discardableResult
    static func raise(_ app: NSRunningApplication, matching names: [String]) -> Bool {
        guard AXIsProcessTrusted() else {
            if !asked {
                asked = true
                let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
            }
            return false
        }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return false }
        // Titles look like "file.swift — project" or "project (Workspace) — profile": compare whole parts.
        let titled: [(AXUIElement, [String])] = windows.map { w in
            var t: CFTypeRef?
            AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &t)
            return (w, titleParts(t as? String ?? ""))
        }
        for name in names {
            guard let (w, _) = titled.first(where: { $0.1.contains(name) }) else { continue }
            AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(w, kAXRaiseAction as CFString)
            return true
        }
        return false
    }
}

/// The "Stretch timer?" buttons drawn on the right of the bar while the mascot asks.
enum StretchPrompt {
    static let options: [(title: String, minutes: Int)] = [("5m", 5), ("10m", 10), ("15m", 15), ("Skip", 0)]

    static func rects(in bounds: CGRect) -> [CGRect] {
        let w: CGFloat = 44, gap: CGFloat = 4
        var x = bounds.maxX - 6 - (CGFloat(options.count) * w + CGFloat(options.count - 1) * gap)
        var out: [CGRect] = []
        for _ in options {
            out.append(CGRect(x: x, y: bounds.minY + 3, width: w, height: bounds.height - 6))
            x += w + gap
        }
        return out
    }

    static func draw(_ c: CGContext, bounds: CGRect) {
        for (r, o) in zip(rects(in: bounds), options) {
            c.setFillColor(o.minutes == 0 ? CGColor(gray: 1, alpha: 0.12)
                           : CGColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1))
            c.addPath(CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil))
            c.fillPath()
            let a = NSAttributedString(string: o.title, attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: NSColor.white])
            let s = a.size()
            a.draw(at: NSPoint(x: r.midX - s.width / 2, y: r.midY - s.height / 2))
        }
    }

    /// The minutes of the button under x (0 = Skip), or nil if x is not on a button.
    static func minutes(at x: CGFloat, in bounds: CGRect) -> Int? {
        for (r, o) in zip(rects(in: bounds), options) where x >= r.minX && x < r.maxX { return o.minutes }
        return nil
    }
}

// MARK: - Buttons on the bar: Allow / Always / Deny for a permission question, Stop while working

enum BarButton: Equatable {
    case allow, always, deny, stop, confirmStop

    var title: String {
        switch self {
        case .allow: return "Allow"
        case .always: return "Always"
        case .deny: return "Deny"
        case .stop: return "Stop"
        case .confirmStop: return "Stop?"
        }
    }
    var width: CGFloat {
        switch self {
        case .allow: return 52
        case .always: return 58
        case .deny: return 48
        case .stop, .confirmStop: return 50
        }
    }
    var fill: CGColor {
        switch self {
        case .allow: return CGColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)           // Claude orange
        case .always: return CGColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 0.45)       // a softer orange
        case .deny, .stop: return CGColor(gray: 1, alpha: 0.14)
        case .confirmStop: return CGColor(srgbRed: 0.84, green: 0.26, blue: 0.24, alpha: 1)    // red: tap again to stop
        }
    }

    static let gap: CGFloat = 4

    /// Width of a row of buttons, with the gap before the text.
    static func width(_ buttons: [BarButton]) -> CGFloat {
        buttons.isEmpty ? 0 : buttons.reduce(0) { $0 + $1.width } + gap * CGFloat(buttons.count - 1) + 8
    }

    /// Where each button goes: right-aligned, `rightInset` in from the right edge (room for buddies).
    static func layout(_ buttons: [BarButton], in bounds: CGRect, rightInset: CGFloat) -> [(button: BarButton, rect: CGRect)] {
        var x = bounds.maxX - 6 - rightInset - (width(buttons) - 8)
        return buttons.map { b in
            defer { x += b.width + gap }
            return (b, CGRect(x: x, y: bounds.minY + 3, width: b.width, height: bounds.height - 6))
        }
    }

    static func draw(_ c: CGContext, _ laid: [(button: BarButton, rect: CGRect)]) {
        for (b, r) in laid {
            c.setFillColor(b.fill)
            c.addPath(CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil))
            c.fillPath()
            let a = NSAttributedString(string: b.title, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white])
            let s = a.size()
            a.draw(at: NSPoint(x: r.midX - s.width / 2, y: r.midY - s.height / 2))
        }
    }

    static func hit(_ x: CGFloat, in laid: [(button: BarButton, rect: CGRect)]) -> BarButton? {
        laid.first { x >= $0.rect.minX - 2 && x < $0.rect.maxX + 2 }?.button
    }
}
