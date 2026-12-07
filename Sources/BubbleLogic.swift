import Foundation
import CoreGraphics

// When the menu bar bubble speaks up, and what it says (from @kespeee's fork, adapted to this one's
// hooks). Foundation only, so it can be tested without Cocoa.

/// Why a session wants the user's attention.
enum NeedKind: Equatable {
    case permission, question, plan, done
}

/// Finished turns shorter than this don't get a bubble (you were most likely watching).
let doneBubbleMinDuration: Double = 20

/// The parts of a session file the bubble cares about.
struct SessionSnapshot {
    let id: String
    let state: String
    let since: Double
    let workStart: Double
    let tool: String
    let running: Bool

    /// What this session is waiting on you for, if anything. A permission prompt is the hook's
    /// "waiting"; a question or a plan to approve is Claude Code's own dialog, which the hook sees as
    /// the AskUserQuestion or ExitPlanMode tool still running (Allow / Deny on the bar can't answer
    /// those, so the Touch Bar leaves them to Claude Code).
    var need: NeedKind? {
        switch state {
        case "waiting": return .permission
        case "done": return .done
        case "working" where running && tool == "AskUserQuestion": return .question
        case "working" where running && tool == "ExitPlanMode": return .plan
        default: return nil
        }
    }
}

/// One "this session needs you" moment.
struct NeedEvent: Equatable {
    let sessionId: String
    let kind: NeedKind
    var duration: Double = 0   // how long the turn took, for `.done`
}

/// Edge-triggers on sessions starting to need you: each wait or finished turn produces exactly one
/// event. A finished turn only produces one if it took `doneBubbleMinDuration` or more. The first
/// update only records what's already going on, so launching the app doesn't replay old requests.
final class NeedTracker {
    private var current: [String: (kind: NeedKind, since: Double)] = [:]   // by session id
    private var seeded = false

    func update(_ sessions: [SessionSnapshot]) -> (new: [NeedEvent], cleared: [String]) {
        var now: [String: (kind: NeedKind, since: Double)] = [:]
        var new: [NeedEvent] = []
        for s in sessions {
            guard let kind = s.need else { continue }
            now[s.id] = (kind, s.since)
            if let was = current[s.id], was.kind == kind, was.since == s.since { continue }
            guard seeded else { continue }
            let duration = s.since - s.workStart
            if kind == .done, s.workStart <= 0 || duration < doneBubbleMinDuration { continue }
            new.append(NeedEvent(sessionId: s.id, kind: kind, duration: kind == .done ? duration : 0))
        }
        let cleared = seeded ? current.keys.filter { now[$0] == nil }.sorted() : []
        current = now
        seeded = true
        return (new, cleared)
    }
}

/// The bubble's second line, cut at 1500 visible characters (an emoji family or a flag counts as
/// one), with "…" when cut. The bubble itself shows as many lines of it as the Length setting allows, and more after a click on Show more.
func bubbleDetail(kind: NeedKind, note: String) -> String {
    var note = note
    if note.isEmpty {
        switch kind {
        case .done: note = "Waiting for your next instruction"
        case .plan: note = "Review it in Claude Code"
        case .question: note = "Answer it in Claude Code"
        case .permission: note = "Check it in Claude Code"   // a prompt the hook couldn't describe
        }
    }
    return note.count > 1500 ? String(note.prefix(1500)) + "…" : note
}

/// "30s", "4m 12s", "1h 1m" (the Touch Bar's format).
func formatDuration(_ s: Double) -> String {
    let s = Int(max(0, s))
    if s < 60 { return "\(s)s" }
    if s < 3600 { return "\(s / 60)m \(s % 60)s" }
    return "\(s / 3600)h \(s % 3600 / 60)m"
}

/// Claude's reply as one line of plain text: markdown markers and code fences taken out.
func plainReply(_ text: String) -> String {
    var lines: [String] = []
    var inFence = false
    for raw in text.components(separatedBy: "\n") {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("```") { inFence.toggle(); continue }
        if inFence || line.isEmpty || line.allSatisfy({ "-|:=*_".contains($0) || $0 == " " }) { continue }
        var l = line
        while let f = l.first, "#>".contains(f) { l.removeFirst() }
        if l.hasPrefix("- ") || l.hasPrefix("* ") { l.removeFirst(2) }
        l = l.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        l = l.replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^)]+\\)", with: "$1", options: .regularExpression)
        lines.append(l.trimmingCharacters(in: .whitespaces))
    }
    return lines.filter { !$0.isEmpty }.joined(separator: " ")
}

/// Before showing one more bubble: index of the bubble to remove so at most `max` are live,
/// or nil if there's room. Bubbles already fading out (`closing`) don't count and aren't picked.
func oldestToEvict(closing: [Bool], max: Int) -> Int? {
    let live = closing.indices.filter { !closing[$0] }
    return live.count >= max ? live.first : nil
}

/// The pixel bubble's words: a tag in the corner, then "<opener> <project> <rest>".
struct BubbleCopy: Equatable {
    let tag: String
    let opener: String
    let project: String
    let rest: String
}

func bubbleCopy(kind: NeedKind, project: String, duration: Double = 0) -> BubbleCopy {
    let who = project.isEmpty ? "Claude" : project
    switch kind {
    case .question: return BubbleCopy(tag: "QUESTION", opener: "Psst!", project: who, rest: "has a question for you")
    case .plan: return BubbleCopy(tag: "PLAN", opener: "Psst!", project: who, rest: "has a plan for you to check")
    case .permission: return BubbleCopy(tag: "NEEDS YOUR OK", opener: "Hey!", project: who, rest: "wants to run something")
    case .done: return BubbleCopy(tag: "DONE · \(formatDuration(duration))", opener: "Ta-da!", project: who, rest: "is finished")
    }
}

/// How many characters of the detail line the typewriter shows `elapsed` seconds after the bubble appeared.
func typedCount(length: Int, elapsed: Double, delay: Double = 0.3, perChar: Double = 0.022) -> Int {
    guard elapsed > delay else { return 0 }
    return min(length, Int((elapsed - delay) / perChar))
}

/// A bubble's full size (tail area and shadow included) and the height of its box alone.
struct BubbleSize: Equatable {
    let width: CGFloat
    let height: CGFloat
    let box: CGFloat
}

/// Where one bubble of the stack goes (screen coordinates, y up).
struct StackSlot: Equatable {
    let frame: CGRect
    let tucked: Bool   // drawn as a blank box peeking out behind the front bubble
    let tail: Bool
}

/// Lays out the stack under the mascot, newest first. Collapsed: the newest is in front and older
/// ones tuck behind it, each `peek` lower and `2 × peek` narrower. Expanded (hovered): all shown in a
/// column, newest on top; bubbles after the first drop their (empty) tail area to keep the column tight.
func stackLayout(_ sizes: [BubbleSize], minX: CGFloat, top: CGFloat, expanded: Bool,
                 tailH: CGFloat, shadow: CGFloat, gap: CGFloat, peek: CGFloat = 8, hasTail: Bool) -> [StackSlot] {
    guard let front = sizes.first else { return [] }
    let frontFrame = CGRect(x: minX, y: top - front.height, width: front.width, height: front.height)
    var out = [StackSlot(frame: frontFrame, tucked: false, tail: hasTail)]
    if expanded {
        var nextTop = frontFrame.minY + shadow - gap
        for s in sizes.dropFirst() {
            let f = CGRect(x: minX, y: nextTop - s.height + tailH, width: s.width, height: s.height)
            out.append(StackSlot(frame: f, tucked: false, tail: false))
            nextTop = f.minY + shadow - gap
        }
    } else {
        for i in 1..<sizes.count {
            let d = peek * CGFloat(i)
            let f = CGRect(x: minX + d, y: frontFrame.minY - d, width: front.width - 2 * d, height: front.box + shadow)
            out.append(StackSlot(frame: f, tucked: true, tail: false))
        }
    }
    return out
}

/// The point a bubble pops out of and shrinks back into: the mascot's spot on the menu bar, given in
/// the bubble view's own coordinates. Bubbles lower in the stack get a pivot above their top edge, so
/// they too shrink toward the mascot. `window` in screen coordinates (y up); `flipped` = the layer's y
/// runs down; `fallbackX` (no icon to point at) is the bubble's own tail tip.
func scalePivot(window: CGRect, iconX: CGFloat?, barBottom: CGFloat, fallbackX: CGFloat, flipped: Bool) -> CGPoint {
    let x = iconX.map { $0 - window.minX } ?? fallbackX
    let above = max(0, barBottom - window.maxY)
    return CGPoint(x: x, y: flipped ? -above : window.height + above)
}
