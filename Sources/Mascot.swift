import Cocoa
import QuartzCore

// The mascot is built only from rectangles (same idea as the Codrops article), in a
// 1-unit grid where the body spans x 6...100 and the feet touch the ground at y = 84.
// Everything is drawn procedurally every frame from the current mood + elapsed time.

enum Mood: String { case idle, working, waiting, done }
/// How the mascot feels: tired when the context is nearly full, stressed near a usage limit.
enum Health { case fine, tired, stressed }

struct ArmPose { var dx: CGFloat = 0; var dy: CGFloat = 0; var rot: CGFloat = 0 }
enum EyeStyle { case normal, focused, happy, wince }

/// What Claude is doing while it works, from the tool it's using. Each has its own costume.
enum ToolKind {
    case build, read, search, terminal, think, subagent
    case web, write, plan, mcp, blocks, compact, coffee

    static func of(_ tool: String) -> ToolKind {
        switch tool {
        case "": return .think
        case "TodoWrite", "ExitPlanMode", "EnterPlanMode", "TaskCreate", "TaskUpdate", "TaskList", "TaskGet": return .plan
        case "Read", "NotebookRead": return .read
        case "Grep", "Glob", "LS", "ToolSearch": return .search
        case "WebFetch", "WebSearch": return .web
        case "Write": return .write
        case "Bash.build": return .blocks          // the hook marks build commands
        case "Compact": return .compact
        case "Bash", "BashOutput", "KillShell", "KillBash", "Monitor": return .terminal
        case "Task", "Agent": return .subagent
        default: return tool.hasPrefix("mcp__") ? .mcp : .build   // Edit and anything else: hammering away
        }
    }
}

/// A short reaction to something that just happened in a session.
enum ReactionKind: String {
    case commit, tests, oops, push, streak, denied, hello, bye, sixSeven
    var duration: Double {
        switch self {
        case .sixSeven: return 3.0
        case .oops, .denied: return 2.2
        case .streak: return 3.2
        case .hello, .bye: return 2.4
        default: return 2.6
        }
    }
}
struct Reaction { var kind: ReactionKind; var t: Double; var count = 1 }

/// Another running session, shown as a small mascot at the end of the bar.
struct Buddy { var id: String; var mood: Mood; var t: Double; var reaction: Reaction?; var color = 0; var remote = false }

/// One colour per running session, so you can tell them apart. The first keeps Claude's orange.
enum SessionColor {
    static let all: [(name: String, rgb: UInt32)] = [
        ("orange", 0xD97757), ("blue", 0x6A9BCC), ("green", 0x7FB069),
        ("purple", 0xA98BD9), ("pink", 0xE07BA8), ("yellow", 0xE3B341),
    ]
    static func cg(_ i: Int) -> CGColor { rgb(all[i % all.count].rgb) }
}

struct Pose {
    var gx: CGFloat = 0, gy: CGFloat = 0
    var bodyDX: CGFloat = 0, bodyDY: CGFloat = 0, bodyRot: CGFloat = 0, bodySY: CGFloat = 1
    var eyeDX: CGFloat = 0, eyeDY: CGFloat = 0, blink: CGFloat = 1, eyes: EyeStyle = .normal
    var lArm = ArmPose(), rArm = ArmPose()
    var legRot: [CGFloat] = [0, 0, 0, 0]
    var legSY: [CGFloat] = [1, 1, 1, 1]
    var legLift: [CGFloat] = [0, 0, 0, 0]
    var rArmHidden = false
    var mouth: CGFloat = 0        // yawning: 0 = closed, 1 = wide open
    var rArmReach: CGFloat = 0    // extra arm length out to the right (the arm stays rooted in the body)
    var legUpperDX: CGFloat = 0
    var legHipPivot = false       // walking: legs swing from the hip (and get clipped by the ground)   // two-part legs: feet stay planted, the upper part sways with the body
}

struct Scene {
    var mood: Mood
    var t: Double          // seconds since this mood started
    var title: String
    var subtitle: String
    var roaming = false    // no session: just the mascot, wandering the whole bar
    var slideFrom: CGFloat = 0   // where it was roaming when tapped; it dashes home from there
    var health: Health = .fine
    var pet: Double?       // seconds since petting began; nil when nobody is petting
    var nap: Double?       // seconds since it dozed off; nil when awake
    var stretch: Double?   // seconds into a stretch; nil otherwise
    var still = false      // stays put at home: a timer is running, so no strolling
    var yawn: Double?      // seconds into a morning yawn; nil otherwise
    var tool: ToolKind = .build      // while working: which costume
    var reaction: Reaction?          // while working: a commit, passing tests or a failed tool
    var buddies: [Buddy] = []        // the other running sessions
    var color = 0                    // the session's colour (SessionColor index)
    var pinned = false               // locked on the main stage: shows a pin badge
    var nightcap = false             // working past midnight
    var buttons: [BarButton] = []    // Allow / Deny, or Stop: drawn by the view, left of the buddies
    var typing: Double = 0           // 0...1: you're typing in Claude's window (the coder types along)
    var hot = false                  // building while the Mac runs warm: hammer, then fan
    var away: Double?                // seconds since it curled up because you're away; nil otherwise
    var welcome: Double?             // seconds since you came back and it woke up; nil otherwise
    var wave = false                 // welcome back: something finished while you were away
    var compaction: Double?          // seconds into the smack-the-stack animation; nil otherwise
    var remote = false               // Remote Control is on: a phone badge, and a phone in hand while idle
    var remoteLink: Double?          // seconds since Remote Control came on: holds the phone up and waves
    var turn: Double = 0             // done: how long the turn took in seconds (0 = unknown)
    var marathon = false             // working: this turn has been going for a long time

    /// How a finished turn is celebrated: a quick one gets a thumbs-up, a marathon a trophy.
    enum Finish { case flag, thumbs, trophy }
    static let quickTurn: Double = 15, longTurn: Double = 10 * 60
    var finish: Finish { turn <= 0 ? .flag : turn < Self.quickTurn ? .thumbs : turn >= Self.longTurn ? .trophy : .flag }
}

// MARK: - Geometry & palette

private enum G {
    // Same proportions as the reference (Codrops article): one ~11-unit "pixel" grid.
    // Outer legs line up with the body's edges; arms are leg-width blocks on each side.
    static let body = CGRect(x: 11, y: 0, width: 85, height: 60)
    // Hands are 22x22 squares centred on the body edge: at rest half is tucked inside the
    // body (11 wide showing); when an arm moves, the whole square swings out.
    static let lArm = CGRect(x: 0, y: 22, width: 22, height: 22)
    static let rArm = CGRect(x: 85, y: 22, width: 22, height: 22)
    static let lPivot = CGPoint(x: 11, y: 33)
    static let rPivot = CGPoint(x: 96, y: 33)
    static let eyeX: [CGFloat] = [20, 76]
    static let eyeY: CGFloat = 12, eyeSize: CGFloat = 11
    static let legX: [CGFloat] = [11, 32, 64, 85]
    static let legW: CGFloat = 11, hip: CGFloat = 60, ground: CGFloat = 86
    static let bodyPivot = CGPoint(x: 53.5, y: 60)
    // vertical units visible in the bar: -21 ... 89
    static let viewTop: CGFloat = -21, viewUnits: CGFloat = 110
}

func rgb(_ v: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255, alpha: 1)
}

private enum C {
    static var clay = rgb(0xD97757)       // the body: changed to the session's colour while drawing
    static let eye = rgb(0x2A1B16)
    static let wood = rgb(0x8A5A3B)
    static let steel = rgb(0xA7AFB8)
    static let steelDark = rgb(0x7D858F)
    static let brick = rgb(0xC9B8A6)
    static let brickNew = rgb(0xF0DCC4)
    static let pole = rgb(0xD9D4CB)
    static let gold = rgb(0xF2C14E)
    static let ink = rgb(0x1E1E1E)
    static let flagDark = rgb(0x4A4A4A)   // visible on the black Touch Bar
    static let paper = rgb(0xF4F1EA)
    static let sweat = rgb(0x6FB7E8)
    static let sweatShine = rgb(0xCFEAFA)
    static let cheek = CGColor(srgbRed: 0xE8 / 255.0, green: 0x6F / 255.0, blue: 0xA8 / 255.0, alpha: 0.6)
    static let check = rgb(0x8BD17C)
    static let paperEdge = rgb(0xB9B2A6)
    static let paperInk = rgb(0x9C958A)
    static let ribbon = rgb(0xF06A9B)
    static let ribbonKnot = rgb(0xC93D72)
    static let confetti: [CGColor] = [0xD97757, 0xF2C14E, 0x6FB7E8, 0x8BD17C, 0xE86FA8, 0xF4F1EA].map(rgb)
}

// MARK: - Easing / helpers (GSAP-style)

private func clamp01(_ x: Double) -> Double { min(1, max(0, x)) }
private func seg(_ t: Double, _ a: Double, _ b: Double) -> Double { clamp01((t - a) / (b - a)) }
private func power2Out(_ x: Double) -> Double { 1 - (1 - x) * (1 - x) }
private func power2InOut(_ x: Double) -> Double { x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2 }
private func power3In(_ x: Double) -> Double { x * x * x }
private func lerp(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
private func rad(_ deg: CGFloat) -> CGFloat { deg * .pi / 180 }
private func fmod(_ a: Double, _ b: Double) -> Double { let r = a.truncatingRemainder(dividingBy: b); return r < 0 ? r + b : r }

/// Tiny deterministic RNG so particles look random but stay stable frame to frame.
private struct LCG {
    var s: UInt64
    init(_ seed: Int) { s = UInt64(truncatingIfNeeded: seed &* 2654435761 &+ 1013904223) | 1 }
    mutating func next() -> Double {
        s = s &* 6364136223846793005 &+ 1442695040888963407
        return Double((s >> 33) & 0xFFFFFF) / Double(0xFFFFFF)
    }
}

// MARK: - Poses per mood

private func breathe(_ p: inout Pose, _ t: Double) {
    let b = sin(t * 2 * .pi / 2.8)
    p.bodySY = 1 + 0.02 * CGFloat(b)
    p.lArm.dy -= 0.7 * CGFloat(b)
    p.rArm.dy -= 0.7 * CGFloat(b)
}

private func blink(_ p: inout Pose, _ t: Double) {
    let bt = fmod(t, 3.7)
    if bt > 3.56 || (Int(t / 3.7) % 3 == 2 && bt > 3.30 && bt < 3.42) { p.blink = 0.15 }
}

/// Lean left (k < 0) or right (k > 0): eyes, body and legs move in one beat.
private func lean(_ p: inout Pose, _ k: Double) {
    let a = CGFloat(abs(k)), s: CGFloat = k < 0 ? -1 : 1
    p.eyeDX += 3 * s * a
    p.bodyRot += 3 * s * a
    p.bodyDX += 3 * s * a
    p.bodyDY -= 5 * a
    let rot: [CGFloat] = k < 0 ? [-7, -8, -8, -9] : [9, 8, 8, 7]
    let sy: [CGFloat] = k < 0 ? [0.35, 0.3, 0.2, 0.15] : [0.15, 0.2, 0.3, 0.35]
    for i in 0..<4 { p.legRot[i] += rot[i] * a; p.legSY[i] += sy[i] * a }
}

// Idle, based on the "Walking Claude" clip: look around (lean left, lean right), look down,
// a small hop, then a crouched scuttle to the right where the lowered body pushes the legs
// into the ground clip so only stubs show. Then the same on the other side, walking back.
private let walkDistance: CGFloat = 70
private let lookDuration = 3.4     // lean L, lean R, settle, look down, hop
private let walkDuration = 1.5
private let restDuration = 0.6      // short pause before looking around (walk starts at 4 s)
private let restAfterWalk = 1.8    // breathe and blink after arriving

private func power3InOut(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
private func sineOut(_ x: Double) -> Double { sin(x * .pi / 2) }
private func power1InOut(_ x: Double) -> Double { power2InOut(x) * 0.5 + x * 0.5 }

/// `stops` walks to the right, each followed by a look around, then the same number back.
private func idlePose(_ t: Double, distance: CGFloat = walkDistance, walkTime: Double = walkDuration,
                      stops: Int = 1) -> Pose {
    var p = Pose()
    let half = restDuration + lookDuration + walkTime + restAfterWalk
    let lt = fmod(t, half * Double(stops * 2))
    let step = min(Int(lt / half), stops * 2 - 1)
    let goingBack = step >= stops
    let u = lt - Double(step) * half              // time within this half
    let dir: CGFloat = goingBack ? -1 : 1         // walking direction for this half
    let startX = CGFloat(goingBack ? stops * 2 - step : step) * distance
    p.gx = startX

    if u < restDuration {
        // Quiet moment: breathe and blink.
        breathe(&p, u)
        blink(&p, t)
        return p
    }
    let v = u - restDuration
    if v < lookDuration {
        // Lean left, hold; lean right, hold; settle with eyes down; hop.
        var k = 0.0
        if v < 1.0 { k = -power2Out(seg(v, 0, 0.35)) }
        else if v < 2.0 { k = lerp(-1, 1, power2InOut(seg(v, 1.0, 1.35))) }
        else { k = 1 - power2Out(seg(v, 2.0, 2.3)) }
        lean(&p, k)
        if v < 2.3 { blink(&p, t) }
        if v >= 2.3 { p.eyeDY = CGFloat(4 * power2Out(seg(v, 2.3, 2.45))) }  // look down
        if v >= 2.55 && v < 2.65 {                                           // crouch, gathering
            let c = power3In(seg(v, 2.55, 2.65))
            p.bodyDY = CGFloat(8 * c); p.lArm.dy = CGFloat(4 * c); p.rArm.dy = CGFloat(4 * c)
        } else if v >= 2.65 && v < 3.15 {                                    // the hop
            let h = v < 2.9 ? sineOut(seg(v, 2.65, 2.9)) : 1 - power3In(seg(v, 2.9, 3.15))
            p.gy = CGFloat(-14 * h)
            p.gx += dir * CGFloat(6 * seg(v, 2.65, 3.15))
        } else if v >= 3.15 {                                                // land low into the walk
            let c = power2Out(seg(v, 3.15, 3.4))
            p.gx += dir * 6
            p.bodyDY = CGFloat(9 * c); p.lArm.dy = CGFloat(-2 * c); p.rArm.dy = CGFloat(-2 * c)
            p.legHipPivot = true
            p.eyeDY = CGFloat(4 * (1 - c))
            p.eyeDX = 4 * dir * CGFloat(c)
        }
        return p
    }
    // Crouched scuttle: the body stays low, legs swing from the hip in alternating pairs.
    let w = v - lookDuration
    if w < walkTime {
        let prog = power1InOut(seg(w, 0, walkTime - 0.2))
        p.gx += dir * (6 + (distance - 6) * CGFloat(prog))
        p.legHipPivot = true
        let phase = w / 0.26 * 2 * .pi
        let standUp = seg(w, walkTime - 0.2, walkTime)
        let low = 9 * (1 - power2Out(standUp))
        p.bodyDY = CGFloat(low + 1.5 * abs(sin(phase)) * (1 - standUp))
        p.eyeDX = 4 * dir
        for i in 0..<4 {
            let s = sin(phase + (i % 2 == 0 ? 0 : .pi)) * (1 - standUp)
            // Alternate pairs: one pair lifts clear of the ground while the other is planted.
            // (The legs reach below the ground while crouched, so lift from the crouch depth.)
            let up: CGFloat = s > 0.15 ? 7 : 0
            p.legLift[i] = CGFloat(low) + up
        }
        p.lArm.dy = CGFloat(-2 * (1 - standUp)); p.rArm.dy = p.lArm.dy
    } else {
        p.gx = startX + dir * distance
        breathe(&p, w - walkTime)
        blink(&p, t)
    }
    return p
}

/// Changes a pose to match how the mascot feels. Works on top of any mood.
private func applyHealth(_ p: inout Pose, _ health: Health, _ t: Double) {
    switch health {
    case .fine:
        break
    case .tired:
        // Heavy eyelids that now and then fall shut, a slumped body and hanging arms.
        p.blink = min(p.blink, fmod(t, 4.2) > 3.2 ? 0.15 : 0.45)
        p.eyeDY += 2
        p.bodySY *= 0.94
        p.bodyDY += 2
        p.lArm.dy += 5; p.rArm.dy += 3
    case .stressed:
        // Trembling, with eyes darting from side to side.
        p.bodyDX += CGFloat(1.5 * sin(t * 50))
        p.eyeDX += fmod(t, 1.0) < 0.5 ? -3 : 3
    }
}

let stretchDuration = 3.2
let yawnDuration = 2.6

/// Stretch break: arms up, body tall, a little sway, then back down.
private func stretchPose(_ t: Double) -> Pose {
    var p = Pose()
    let k = CGFloat(power2Out(seg(t, 0, 0.9)) * (1 - power2InOut(seg(t, 2.3, 3.0))))
    p.eyes = .happy
    p.bodySY = 1 + 0.06 * k
    p.bodyDY = -4 * k
    p.bodyRot = 3 * k * CGFloat(sin(t * 6))
    p.lArm.rot = 80 * k
    p.rArm.rot = -80 * k
    return p
}

/// Morning yawn: eyes nearly shut, the mouth opens wide, the arms reach up and back down.
private func yawnPose(_ t: Double) -> Pose {
    var p = Pose()
    let mouthOpen = CGFloat(sin(.pi * seg(t, 0.2, 2.0)))
    let reach = CGFloat(sin(.pi * seg(t, 0.1, 2.2)))
    p.blink = 0.12
    p.eyeDY = 2
    p.mouth = mouthOpen
    p.bodyDY = -2 * reach
    p.bodyRot = -3 * reach
    p.lArm.rot = 35 * reach
    p.rArm.rot = -35 * reach
    return p
}

/// Dozing after a quiet spell: eyes shut, slumped, breathing slowly.
private func napPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t * 0.6)
    p.blink = 0.25
    p.eyeDY = 3
    p.bodySY *= 0.94
    p.bodyDY = 2
    p.lArm.dy += 5; p.rArm.dy += 5
    return p
}

/// Being petted: ^ ^ eyes, arms in the air and little jumps for joy.
private func happyPose(_ t: Double) -> Pose {
    var p = Pose()
    p.eyes = .happy
    let u = fmod(t, 0.55)
    if u < 0.12 {                                     // crouch
        p.bodySY = 0.92
        p.lArm.rot = 20; p.rArm.rot = -20
    } else {                                          // jump
        let h = CGFloat(sin(.pi * seg(u, 0.12, 0.55)))
        p.gy = -9 * h
        p.bodySY = 1 + 0.03 * h
        p.lArm.rot = 20 + 55 * h; p.rArm.rot = -20 - 55 * h
    }
    return p
}

/// Oops: a wince, hands up, a jolt backwards, then it shakes it off.
private func oopsPose(_ t: Double) -> Pose {
    var p = Pose()
    let k = CGFloat(power2Out(seg(t, 0, 0.12)) * (1 - power2InOut(seg(t, 1.5, 2.1))))
    if k > 0.4 { p.eyes = .wince } else { blink(&p, t) }
    let shake = t < 0.5 ? CGFloat(1.8 * sin(t * 60) * (1 - t / 0.5)) : 0
    p.bodyDX = -4 * k + shake
    p.bodyRot = -4 * k
    p.bodySY = 1 - 0.05 * k
    p.lArm.rot = 40 * k; p.rArm.rot = -40 * k
    for i in 0..<4 { p.legRot[i] = p.bodyRot * 0.8 }
    return p
}

/// Reading: eyes run along each line and jump back to the start of the next one.
private func readPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    let u = fmod(t, 1.8)
    p.eyeDX = u < 1.5 ? CGFloat(-3 + 6 * u / 1.5) : CGFloat(3 - 6 * seg(u, 1.5, 1.8))
    p.eyeDY = 3
    if fmod(t, 5.4) > 5.25 { p.blink = 0.15 }
    p.lArm.dx = 11; p.rArm.dx = -11       // hands come round to the front to hold the book
    return p
}

/// Searching: the magnifying glass sweeps up and down, eyes following it.
private func searchPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    let sweep = sin(t * 1.9)
    p.rArm.rot = CGFloat(-30 + 22 * sweep)
    p.eyeDX = 4
    p.eyeDY = CGFloat(-1 + 2.5 * sweep)
    p.bodyRot = CGFloat(1.5 * sweep)
    p.bodyDX = 1.5
    blink(&p, t)
    return p
}

/// Running a command: typing away, eyes on the screen.
private func terminalPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    var rng = LCG(Int(t / 0.13))
    let left = rng.next() < 0.5               // which hand hits the next key
    p.lArm.dy += left ? -3 : 1
    p.rArm.dy += left ? 1 : -3
    p.eyeDX = 4; p.eyeDY = 2
    if fmod(t, 4.1) > 3.95 { p.blink = 0.15 }
    return p
}

/// Thinking: eyes up and to the side, a slow sway, one hand raised to the chin.
private func thinkPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    blink(&p, t)
    let sway = sin(t * 1.3)
    p.eyeDX = 3 + CGFloat(sway)
    p.eyeDY = -3
    p.bodyRot = CGFloat(1.5 * sway)
    p.rArm.rot = -25; p.rArm.dy -= 4
    return p
}

/// Running a subagent: watches its little helper, with a nod now and then.
private func supervisePose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    blink(&p, t)
    p.eyeDX = 4; p.eyeDY = 3
    let nod = fmod(t, 2.4)
    if nod < 0.4 { p.bodyDY = CGFloat(2 * sin(.pi * nod / 0.2)).magnitude }
    p.rArm.rot = -15
    return p
}

/// Browsing the web: holds up a spinning globe, watching it.
private func webPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    blink(&p, t)
    p.rArm.rot = CGFloat(-18 + 4 * sin(t * 2))
    p.eyeDX = 4; p.eyeDY = -2
    return p
}

/// Writing a new file: a pencil scribbling across a sheet of paper.
private func writePose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    if fmod(t, 4.6) > 4.45 { p.blink = 0.15 }
    p.rArmReach = 11
    p.rArm.rot = CGFloat(24 + 3 * sin(t * 19) + 6 * fmod(t, 1.2) / 1.2)
    p.bodyRot = 1.5
    p.eyeDX = 4; p.eyeDY = 3
    return p
}

/// Planning: a clipboard held in front, eyes on the item being ticked off.
private func planPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    blink(&p, t)
    p.lArm.dx = 11; p.rArm.dx = -11
    let row = min(2, Int(fmod(t, 3.6) / 0.9))
    p.eyeDY = CGFloat(2 + row)
    p.eyeDX = -1
    return p
}

let plugPeriod = 2.0

/// Using an MCP tool: pushes a plug into a socket, holds it while it works, pulls it out.
private func mcpPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    let u = fmod(t, plugPeriod)
    let reach = u < 0.6 ? power2InOut(seg(u, 0.1, 0.6)) : 1 - power2InOut(seg(u, 1.4, 1.9))
    p.rArm.dx = CGFloat(9 * reach)
    p.bodyDX = CGFloat(1.5 * reach)
    p.eyeDX = 4; p.eyeDY = 2
    if u > 0.6 && u < 0.75 { p.eyes = .happy }   // click!
    else { blink(&p, t) }
    return p
}

let blockPeriod = 1.0

/// Building the project: lifts a block and stacks it on a tower.
private func blocksPose(_ t: Double) -> Pose {
    var p = Pose()
    let u = fmod(t, blockPeriod)
    var rot = 0.0
    if u < 0.45 { rot = lerp(15, -45, power2Out(seg(u, 0, 0.45))) }          // lift it up
    else if u < 0.6 { rot = lerp(-45, 25, power2InOut(seg(u, 0.45, 0.6))) }  // set it down
    else { rot = lerp(25, 15, seg(u, 0.6, 1.0)) }
    p.rArm.rot = CGFloat(rot)
    p.rArmReach = 6
    p.bodyRot = CGFloat(rot / 30)
    p.eyeDX = 4; p.eyeDY = u < 0.45 ? -2 : 2
    breathe(&p, t)
    return p
}

let compactPeriod = 1.4

/// Compacting the context: arms up, then squashes itself flat like an accordion and springs back.
private func compactPose(_ t: Double) -> Pose {
    var p = Pose()
    let u = fmod(t, compactPeriod)
    var squash = 0.0, arms = 0.0
    if u < 0.4 { arms = power2Out(seg(u, 0, 0.4)) }
    else if u < 0.55 { arms = 1 - power3In(seg(u, 0.4, 0.55)); squash = power3In(seg(u, 0.4, 0.55)) }
    else if u < 0.9 { squash = 1 - power2Out(seg(u, 0.55, 0.9)) * 1.15 }      // overshoots a little
    else { squash = lerp(-0.15, 0, power2InOut(seg(u, 0.9, 1.1))) }
    p.bodySY = 1 - 0.22 * CGFloat(squash)
    p.lArm.rot = CGFloat(70 * arms); p.rArm.rot = CGFloat(-70 * arms)
    p.lArm.dy = CGFloat(10 * squash); p.rArm.dy = CGFloat(10 * squash)
    for i in 0..<4 { p.legSY[i] = 1 - 0.3 * CGFloat(max(0, squash)) }
    if squash > 0.5 { p.eyes = .wince } else { blink(&p, t) }
    return p
}

/// A long command: sipping a coffee, tapping a foot, eyes half shut.
private func coffeePose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t * 0.7)
    p.blink = 0.55
    p.eyeDX = 2
    p.legLift[3] = CGFloat(3 * abs(sin(t * 5)))                  // tap, tap, tap
    let u = fmod(t, 5.5)
    let sip = power2InOut(seg(u, 3.8, 4.2)) * (1 - power2InOut(seg(u, 4.9, 5.3)))
    p.rArm.rot = CGFloat(-38 * sip)
    p.rArm.dx = CGFloat(-8 * sip)
    p.rArm.dy -= CGFloat(4 * sip)
    if sip > 0.6 { p.blink = 0.15 }                              // mmm
    return p
}

/// Remote Control came on: holds the phone up high, waves with the other hand, then lowers it.
private func phoneUpPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    p.eyes = .happy
    let up = CGFloat(power2Out(seg(t, 0, 0.35)) * (1 - power2InOut(seg(t, 2.7, 3.2))))
    p.rArm.rot = -15 * up
    p.rArm.dy = -7 * up                                      // lifted up, screen facing out
    p.rArm.dx = 3 * up
    p.lArm.rot = (50 + CGFloat(22 * sin(t * 11))) * up      // waving
    p.bodyDY = -CGFloat(2 * abs(sin(t * 5.5))) * up
    p.eyeDX = 3 * up; p.eyeDY = -3 * up                      // looking up at it
    return p
}

/// Every few seconds it lifts the phone a little and has a look at it.
private func glanceAtPhone(_ p: inout Pose, _ t: Double) {
    let u = fmod(t, 7)
    let k = CGFloat(power2InOut(seg(u, 4.4, 4.8)) * (1 - power2InOut(seg(u, 6.1, 6.5))))
    p.rArm.rot -= 28 * k
    p.rArm.dy -= 3 * k
    p.eyeDX = p.eyeDX * (1 - k) + 4 * k
    p.eyeDY = p.eyeDY * (1 - k) + 2 * k
}

/// Pushed: jumps for joy, pointing up at the rocket.
private func cheerPose(_ t: Double) -> Pose {
    var p = happyPose(t)
    p.rArmHidden = true                      // drawn raised instead (drawRaisedArm)
    p.eyeDX = 3; p.eyeDY = -3
    return p
}

/// Told no: a quick shrug with flat eyes and a little shake of the head.
private func deniedPose(_ t: Double) -> Pose {
    var p = Pose()
    let lift = sin(.pi * seg(t, 0.05, 1.0))
    p.lArm.dx = -11; p.rArm.dx = 11
    p.lArm.dy = 9 - CGFloat(8 * lift); p.rArm.dy = 9 - CGFloat(8 * lift)
    p.bodyDY = -CGFloat(3 * lift)
    p.eyes = t < 1.6 ? .focused : .normal
    p.eyeDX = t < 1.2 ? CGFloat(3 * sin(t * 13)) : 0
    if t >= 1.6 { blink(&p, t) }
    return p
}

/// "6 7": both hands out, palms up, bobbing up and down in turn like a pair of scales, with a
/// little sway and a smug look.
private func sixSevenPose(_ t: Double) -> Pose {
    var p = Pose()
    let on = power2Out(seg(t, 0, 0.2)) * (1 - power2InOut(seg(t, 2.6, 3.0)))   // ease in and out
    let bob = sin(t * 2 * .pi / sixSevenPeriod)
    p.lArm.dx = -11 * CGFloat(on); p.rArm.dx = 11 * CGFloat(on)
    p.lArm.dy = CGFloat(on * (4 - 10 * bob)); p.rArm.dy = CGFloat(on * (4 + 10 * bob))
    p.bodyRot = CGFloat(on * 3 * bob)
    p.bodyDY = -CGFloat(on * 1.5 * abs(bob))
    p.eyes = .happy
    p.eyeDX = CGFloat(on * 2 * bob)
    return p
}
let sixSevenPeriod = 0.5

/// Hello (a new session) or bye (one ended): a wave.
private func wavePose(_ t: Double, bye: Bool) -> Pose {
    var p = Pose()
    p.eyes = .happy
    if !bye { p.gy = -CGFloat(7 * sin(.pi * seg(t, 0, 0.3))) }           // a hop to say hi
    let up = power2Out(seg(t, 0, 0.25)) * (1 - power2InOut(seg(t, 2.0, 2.4)))
    p.rArmHidden = up > 0.05                 // drawn raised instead (drawRaisedArm)
    p.bodyRot = CGFloat(-2 * up * sin(t * 11))
    if bye && t > 1.7 { p.eyes = .normal; p.blink = 0.2 }
    return p
}

private let hammerPeriod = 0.72
private let hammerImpact = 0.58

private func hammerAngle(_ u: Double) -> Double {
    if u < 0.34 { return lerp(95, -35, power2Out(u / 0.34)) }               // wind up
    if u < 0.48 { return -35 - 5 * sin(.pi * (u - 0.34) / 0.14) }           // anticipation
    if u < hammerImpact { return lerp(-35, 95, power3In((u - 0.48) / 0.10)) } // strike
    return 95 - 10 * sin(.pi * (u - hammerImpact) / (hammerPeriod - hammerImpact)) // rebound
}

private func workingPose(_ t: Double) -> Pose {
    var p = Pose()
    let u = fmod(t, hammerPeriod)
    let ang = hammerAngle(u)
    p.rArm.rot = CGFloat(ang)
    p.bodyRot = CGFloat((ang - 30) / 65 * 2.5)
    p.bodyDX = CGFloat((ang - 30) / 65 * 1.5)
    if u >= hammerImpact {
        let k = 1 - (u - hammerImpact) / (hammerPeriod - hammerImpact)
        p.bodySY = 1 - 0.05 * CGFloat(k)
        p.lArm.dy = 2 * CGFloat(k)
    }
    p.eyes = .normal                 // eyes fully open while working
    p.eyeDX = 3
    p.rArmReach = 11                 // hammer arm is longer: reaches a full square out of the body
    for i in 0..<4 { p.legRot[i] = p.bodyRot * 0.8 }
    return p
}

private func waitingPose(_ t: Double) -> Pose {
    var p = Pose()
    breathe(&p, t)
    blink(&p, t)
    p.eyeDY = -2
    // Shrug: both hands fully out (whole 22x22 squares, touching the body). They pop up with
    // the shoulders, hang there a beat, then drop with a little overshoot bounce and rest.
    let u = fmod(t, 1.6)
    var lift = 0.0                                   // + = up
    if u < 0.14 { lift = power2Out(u / 0.14) }                                    // quick pop up
    else if u < 0.55 { lift = 1 }                                                 // hold the shrug
    else if u < 0.68 { lift = lerp(1, -0.45, power3In(seg(u, 0.55, 0.68))) }      // drop
    else if u < 0.84 { lift = lerp(-0.45, 0.15, power2Out(seg(u, 0.68, 0.84))) }  // bounce back up
    else if u < 0.96 { lift = lerp(0.15, 0, power2InOut(seg(u, 0.84, 0.96))) }    // settle
    p.lArm.dx = -11
    p.rArm.dx = 11
    let handsLower: CGFloat = 9                      // whole shrug sits lower on the body
    p.lArm.dy += handsLower - CGFloat(8 * lift)
    p.rArm.dy += handsLower - CGFloat(8 * lift)
    p.bodyDY -= CGFloat(3 * max(0, lift))            // shoulders come up with the hands
    p.eyeDY -= CGFloat(1 * max(0, lift))
    return p
}

private let celebrateDuration = 3.0   // three full stomp cycles (24 frames x 125 ms)
private let stompFrame = 0.125

private func stompPose(_ f: Int) -> Pose {
    var p = Pose()
    p.eyes = .happy
    let m: CGFloat = f >= 4 ? -1 : 1     // frames 4...7 mirror 0...3
    switch f % 4 {
    case 0:
        p.bodyRot = -6 * m; p.bodyDX = -3 * m
        if m > 0 { p.lArm.rot = 70; p.rArm.rot = 10; p.legLift = [0, 0, 6, 6] }
        else { p.rArm.rot = -70; p.lArm.rot = -10; p.legLift = [6, 6, 0, 0] }
    case 1:
        p.gy = -11; p.bodySY = 1.04; p.lArm.rot = 78; p.rArm.rot = -78
    case 2:
        p.gy = -4; p.lArm.rot = 50; p.rArm.rot = -50
    default:
        p.bodySY = 0.92; p.lArm.rot = 20; p.rArm.rot = -20
    }
    return p
}

// Flag waver, matched to the reference clip: the pole always stays vertical and the flag is
// a sequence of drawn poses (edge-on, streaming right, streaming left, up-left), one per
// 80 ms. The hand pulls against the flag, the body sways opposite to it (feet planted), and
// the low left hand drops when the body shifts left. The first three poses (the flag rising)
// play once, then the loop repeats.
private let flagFrame = 0.08
private enum FlagShape { case limp, half, edge, right, left, leftHigh }
private struct FlagKey { let shape: FlagShape; let sway: CGFloat; let hand: CGFloat; let lhand: CGFloat }
private let flagRise: [FlagKey] = [
    FlagKey(shape: .limp, sway: 0, hand: 0, lhand: 0),
    FlagKey(shape: .half, sway: 0, hand: 0, lhand: 0),
    FlagKey(shape: .edge, sway: -2, hand: -1, lhand: 0),
]
private let flagLoop: [FlagKey] = [
    FlagKey(shape: .right, sway: -5, hand: -3, lhand: 4),
    FlagKey(shape: .right, sway: -5, hand: -4, lhand: 4),
    FlagKey(shape: .edge, sway: 0, hand: 0, lhand: 0),
    FlagKey(shape: .edge, sway: 0, hand: 0, lhand: 0),
    FlagKey(shape: .left, sway: 4, hand: 3, lhand: 0),
    FlagKey(shape: .left, sway: 4, hand: 4, lhand: 0),
    FlagKey(shape: .leftHigh, sway: 4, hand: 5, lhand: 0),
    FlagKey(shape: .leftHigh, sway: 0, hand: 5, lhand: 0),
    FlagKey(shape: .edge, sway: 0, hand: 0, lhand: 0),
]

private func flagKey(_ tf: Double) -> FlagKey {
    let step = Int(tf / flagFrame)
    return step < flagRise.count ? flagRise[step] : flagLoop[(step - flagRise.count) % flagLoop.count]
}

private func flagPose(_ tf: Double) -> Pose {
    var p = Pose()
    let k = flagKey(tf)
    p.eyes = .happy
    p.rArmHidden = true
    p.bodyDX = k.sway
    p.legUpperDX = k.sway
    p.lArm.dx = -11                            // left hand fully out: the whole 22x22 square
    p.lArm.dy = 10 + k.lhand
    return p
}

/// A quick turn: ^ ^ eyes, a little hop, then a nod now and then, thumb up.
private func thumbsPose(_ t: Double) -> Pose {
    var p = Pose()
    p.eyes = .happy
    p.rArmHidden = true
    breathe(&p, t)
    if t < 0.5 {
        p.gy = -8 * CGFloat(sin(.pi * t / 0.5))
    } else {
        let n = fmod(t, 2.2)
        if n < 0.3 { p.bodyDY = 2 * CGFloat(sin(.pi * n / 0.3)) }
    }
    return p
}

/// A long turn: after the stomp, the trophy held up, with a happy sway.
private func trophyPose(_ tf: Double) -> Pose {
    var p = Pose()
    p.eyes = .happy
    p.rArmHidden = true
    let sway = CGFloat(1.5 * sin(tf * 3))
    p.bodyDX = sway
    p.legUpperDX = sway
    p.lArm.dx = -11
    p.lArm.dy = 10 + CGFloat(3 * sin(tf * 3 + 1))
    return p
}

/// Flag cells for a pose as (column, row): column 0 is the pole, negative is left;
/// row 0 is level with the top of the pole and rows grow downwards. Outlines traced from
/// the reference clip (cells are ~0.4 of a leg wide, the flag ~11 cells across).
private func flagCells(_ shape: FlagShape) -> [(Int, Int)] {
    var cells: [(Int, Int)] = []
    func column(_ c: Int, _ top: Int, _ bottom: Int, ragged: Bool = false) {
        guard bottom >= top else { return }
        for r in top...bottom where !(ragged && (r - top) % 2 == 1) { cells.append((c, r)) }
    }
    switch shape {
    case .limp:                                    // hanging down the pole
        column(1, 0, 4)
        column(2, 1, 5, ragged: true)
    case .half:                                    // lifting out to the right, still drooping
        for c in 1...5 { column(c, c / 2, c / 2 + 3, ragged: c == 5) }
    case .edge:                                    // turning through: a stub left, bulk right
        column(-1, 0, 3)
        for c in 1...4 { column(c, c / 3, 5 - c / 2, ragged: c == 4) }
    case .right:                                   // streaming right, sloping down to the tip
        for c in 1...7 { let top = max(0, (c - 2) / 2); column(c, top, top + 3, ragged: c == 7) }
    case .left:                                    // streaming left, the far end curling down
        for c in 1...6 {
            let top = c <= 4 ? 0 : c - 4
            let bottom = c <= 3 ? 3 : c
            column(-c, top, bottom, ragged: c == 6)
        }
    case .leftHigh:                                // whipped up-left, far end flicked up a row
        for c in 1...7 {
            let top = c >= 4 ? -1 : 0
            let bottom = c <= 3 ? 4 : 3
            column(-c, top, bottom, ragged: c == 7)
        }
    }
    return cells
}

// MARK: Away: naps while you're gone, wakes up (and waves) when you're back (from @BlueCheeseburger's fork)

/// k = 0 standing ... 1 curled up on the ground (legs folded under, arms tucked in).
private func lieDown(_ p: inout Pose, _ k: CGFloat) {
    guard k > 0 else { return }
    p.legHipPivot = true
    p.bodyDY += 22 * k
    for i in 0..<4 { p.legLift[i] = 22 * k }
    p.bodySY *= 1 - 0.1 * k
    p.lArm.dx += 5 * k; p.rArm.dx -= 5 * k
    p.lArm.dy += 10 * k; p.rArm.dy += 10 * k
}

/// Drowsy for a second (eyes droop, one slow blink), curls up, then sleeps, breathing slowly.
private func sleepPose(_ t: Double) -> Pose {
    var p = Pose()
    let breath = CGFloat(sin(t * 2 * .pi / 3.0))
    if t < 1.0 {
        p.bodySY = 1 + 0.02 * breath
        p.blink = CGFloat(lerp(1, 0.45, power2InOut(seg(t, 0.15, 0.85))))
        if t > 0.5 && t < 0.66 { p.blink = 0.15 }
        p.eyeDY = CGFloat(2 * seg(t, 0.15, 0.85))
        return p
    }
    let k = CGFloat(power2InOut(seg(t, 1.0, 1.8)))
    lieDown(&p, k)
    p.blink = CGFloat(lerp(0.45, 0.15, Double(k)))
    p.eyeDY = 2 + 2 * k
    if t > 1.8 {
        p.bodySY *= 1 + 0.025 * breath
        p.lArm.dy -= 0.8 * breath; p.rArm.dy -= 0.8 * breath
    }
    return p
}

/// Waking up: a quick jolt; with news (a session finished while you were away) it also waves.
let welcomeShort = 0.7, welcomeLong = 4.6

private func welcomePose(_ t: Double, wave: Bool) -> Pose {
    var p = Pose()
    if t < 0.4 || !wave {
        lieDown(&p, CGFloat(1 - power2Out(seg(t, 0, 0.18))))
        p.gy = CGFloat(-10 * sin(.pi * seg(t, 0.1, 0.4)))
        p.eyeDY = CGFloat(-2 * (1 - seg(t, 0.4, 0.7)))
        return p
    }
    let settle = CGFloat(1 - power2InOut(seg(t, welcomeLong - 0.5, welcomeLong)))
    let s = CGFloat(sin((t - 0.4) * 2 * .pi * 2.2))
    p.eyes = .happy
    p.rArmReach = 6 * settle
    p.rArm.rot = (-58 + 24 * s) * settle
    p.bodyRot = 1.5 * s * settle
    return p
}

// MARK: Hot Mac: two hammer strikes, then the hammer goes down and out comes a fan

let hotLoop = 4.8
private struct HotPose { var pose: Pose; var holdingHammer: Bool; var fan: CGFloat; var hammerT: Double }

private func hotPose(_ t: Double) -> HotPose {
    let u = fmod(t, hotLoop)
    var p = Pose()
    p.eyes = .focused
    p.rArmReach = 11
    var fan: CGFloat = 0
    if u < 2 * hammerPeriod {
        let h = fmod(u, hammerPeriod), ang = hammerAngle(h)
        p.rArm.rot = CGFloat(ang)
        p.bodyRot = CGFloat((ang - 30) / 65 * 2.5); p.bodyDX = CGFloat((ang - 30) / 65 * 1.5)
        if h >= hammerImpact { p.bodySY = 1 - 0.05 * CGFloat(1 - (h - hammerImpact) / (hammerPeriod - hammerImpact)) }
        p.eyeDX = 3
    } else if u < 4.3 {
        let up = power2InOut(seg(u, 1.44, 1.7)), down = power2InOut(seg(u, 4.0, 4.3))
        let flap = sin((u - 1.7) * 2 * .pi * 3.2) * seg(u, 1.6, 1.75) * (1 - seg(u, 3.95, 4.05))
        p.rArm.rot = CGFloat(lerp(lerp(95, -22 + 16 * flap, up), 95, down))
        p.bodyRot = CGFloat(2.5 * (1 - up) + 2.5 * down - up * (1 - down))
        p.eyeDX = CGFloat(3 * up * (1 - down)); p.eyeDY = -1
        fan = CGFloat(power2Out(seg(u, 1.55, 1.72)) * (1 - power3In(seg(u, 4.0, 4.15))))
    } else {
        p.rArm.rot = 95; p.bodyRot = 2.5; p.eyeDX = 3
    }
    for i in 0..<4 { p.legRot[i] = p.bodyRot * 0.8 }
    // The wall only grows (and sparks only fly) while it's actually hammering.
    let hammerT = floor(t / hotLoop) * 2 * hammerPeriod + min(u, 2 * hammerPeriod)
    return HotPose(pose: p, holdingHammer: u < 2 * hammerPeriod || u >= 4.3, fan: fan, hammerT: hammerT)
}

// MARK: Compaction: smacks a messy stack of papers flat, three times

let compactLength = 4.8
private let sheetCount = 9
private let smackTimes = [1.0, 1.8, 2.6]
private let squashLevels: [Double] = [0, 0.42, 0.76, 1.0]
private func stackHeight(_ lv: Double) -> Double { Double(sheetCount) * (lerp(3.2, 1.7, lv) + lerp(2.2, 0, lv)) }
/// Arm angle at which the long arm's hand meets the top of the stack.
private func smackAngle(_ lv: Double) -> Double {
    let top = Double(G.ground) - stackHeight(lv)
    return asin(max(-1, min(1, (top - 11 - 33) / 41))) * 180 / .pi
}

/// How far up the view reaches: zooms out for the flag so the pole fits in the 30 pt bar.
private func viewTop(_ sc: Scene) -> CGFloat {
    guard sc.mood == .done, sc.finish != .thumbs else { return G.viewTop }
    let celebrateTop: CGFloat = -80     // room for the reaching hand and the confetti
    if sc.t <= celebrateDuration { return celebrateTop }
    return CGFloat(lerp(Double(celebrateTop), -38, power2InOut(seg(sc.t - celebrateDuration, 0, 0.35))))
}

// MARK: - Renderer

enum Renderer {
    /// How far from home the roaming mascot was last drawn (mascot units).
    private(set) static var roamX: CGFloat = 0
    /// Where the idle mascot was last drawn on the full bar, in points, to tell if a finger is on it.
    private(set) static var mascotCentre: CGFloat = 0
    private static var idleX: CGFloat = 0

    /// Draws the scene into `bounds` of a flipped view.
    /// Room kept clear on the right of the Status page: the coder's corner, and the tree in winter.
    static var rightReserve: CGFloat { (Me.enabled ? Me.room + 2 : 0) + (isWinter ? treeRoom : 0) }

    /// Where the status text starts, just right of the mascot's home.
    static func textX(_ bounds: CGRect) -> CGFloat {
        let s0 = bounds.height / G.viewUnits
        return bounds.minX + 8 + 22 * s0 + 206 * s0 + 10
    }

    static func draw(_ c: CGContext, bounds: CGRect, scene: Scene, compact: Bool, snow: Bool = true) {
        let s0 = bounds.height / G.viewUnits
        let top = viewTop(scene)
        let s = bounds.height / (G.ground + 3 - top)
        let keepCentre = G.body.midX * (s0 - s)     // zooming keeps the mascot centred where it was
        let x0: CGFloat = (compact ? bounds.minX + 2 + 10 * s0 : bounds.minX + 8 + 22 * s0) + keepCentre

        // Room to the right of home, leaving space for the mascot itself.
        let reserve = compact ? 0 : rightReserve
        let roamSpan = max(0, (bounds.maxX - reserve - x0) / s - 125)

        let buddyArea = compact ? 0 : buddiesWidth(scene.buddies.count) + reserve
        if !compact && !scene.roaming && !(scene.slideFrom > 0 && scene.t < slideTime) {
            drawText(scene, x: bounds.minX + 8 + 22 * s0 + 206 * s0 + 10, maxX: bounds.maxX - 6 - buddyArea - BarButton.width(scene.buttons), bounds: bounds)
        }
        nightcap = false                           // the buddies never wear the big mascot's nightcap
        if !compact { drawBuddies(c, bounds: bounds, scene.buddies, rightInset: reserve) }
        if !compact && scene.pinned { drawPinBadge(c, at: CGPoint(x: bounds.minX + 2, y: bounds.minY + 2)) }
        if !compact && scene.remote {
            drawPhoneBadge(c, at: CGPoint(x: bounds.minX + (scene.pinned ? 13 : 2), y: bounds.minY + 2), t: CACurrentMediaTime())
        }

        c.saveGState()
        c.clip(to: bounds)
        c.translateBy(x: x0, y: bounds.minY - top * s)
        c.scaleBy(x: s, y: s)
        C.clay = SessionColor.cg(scene.color)
        nightcap = scene.nightcap
        drawStage(c, scene, compact: compact, roamSpan: roamSpan)
        nightcap = false
        C.clay = SessionColor.cg(0)
        c.restoreGState()
        if !compact && scene.mood == .idle { mascotCentre = x0 + (idleX + G.body.midX) * s }

        // The coder on the right (Status page only, not the small mascots).
        if !compact && Me.enabled { Me.draw(c, bounds: bounds, scene: scene, t: Me.clock()) }
        // The small mascots (tray, page icons) get a light dusting, not the whole snowbank.
        if snow && isWinter { drawSnow(c, bounds: bounds, t: CACurrentMediaTime(), light: compact) }
    }

    // MARK: Snow (from @stsak19's fork)

    /// White pixel flakes drifting down across the whole bar, and a lumpy snowbank along the bottom
    /// that the mascot's feet sink into. Drawn in view points (the bar is 30 pt tall, 2 px per pt).
    /// Snow and the tree come out every year from 1 December to 19 January.
    /// `defaults write com.touchbarclaude.app winter -bool YES/NO` forces it on or off.
    static var isWinter: Bool {
        if let forced = UserDefaults.standard.object(forKey: "winter") as? Bool { return forced }
        let d = Calendar.current.dateComponents([.month, .day], from: Date())
        return d.month == 12 || (d.month == 1 && (d.day ?? 0) <= 19)
    }

    static let treeRoom: CGFloat = 36           // the tree's corner on the right, kept clear of text
    private static let treeGlyph = [
        "........*........",
        "......*****......",
        ".......***.......",
        "......**.**......",
        "........#........",
        ".......###.......",
        "......#o###......",
        ".......###.......",
        "......####o#.....",
        ".....#o######....",
        "....#####o####...",
        "......#####......",
        ".....o#######....",
        "....#####o####...",
        "...#o#########...",
        "..#######o##o###.",
        ".....#######.....",
        "....##o#######...",
        "...#######o####..",
        "..#o####o######o.",
        ".######o####o###.",
        "#o#########o####o",
        ".......TTT.......",
        ".......TTT.......",
    ]
    private static let treeLight = rgb(0x3E9B4F), treeDark = rgb(0x24703A), trunk = rgb(0x7A4B2E)
    private static let bulbs = [rgb(0xFF5A4E), rgb(0xF2C14E), rgb(0x6FB7E8), rgb(0xE86FA8)]

    /// A little pixel Christmas tree in the right corner: twinkling baubles and a glowing star.
    private static func drawTree(_ c: CGContext, bounds: CGRect, t: Double) {
        let px: CGFloat = 1
        let cols = CGFloat(treeGlyph[0].count)
        let x0 = (bounds.maxX - treeRoom / 2 - cols * px / 2).rounded()
        let y0 = bounds.maxY - CGFloat(treeGlyph.count) * px - 0.5   // trunk sinks into the snow
        let mid = Int(cols) / 2
        var bulb = 0
        for (r, row) in treeGlyph.enumerated() {
            for (col, ch) in row.enumerated() where ch != "." {
                let rect = CGRect(x: x0 + CGFloat(col) * px, y: y0 + CGFloat(r) * px, width: px, height: px)
                switch ch {
                case "*":
                    let glow = 0.85 + 0.15 * sin(t * 3)
                    c.setFillColor(C.gold.copy(alpha: CGFloat(glow)) ?? C.gold)
                case "T": c.setFillColor(trunk)
                case "o":
                    let i = bulb; bulb += 1
                    let on = sin(t * 2.2 + Double(i) * 1.7) > -0.3      // each bauble blinks on its own beat
                    let colr = bulbs[i % bulbs.count]
                    c.setFillColor(on ? colr : (colr.copy(alpha: 0.35) ?? colr))
                default: c.setFillColor(col > mid ? treeDark : treeLight)  // shade the right side
                }
                c.fill(rect)
            }
        }
    }

    private static func drawSnow(_ c: CGContext, bounds: CGRect, t: Double, light: Bool = false) {
        let px: CGFloat = 1                                  // one snow "pixel": 2 screen pixels
        func snap(_ v: CGFloat) -> CGFloat { (v / px).rounded(.down) * px }
        c.saveGState()
        c.clip(to: bounds)

        // Flakes: each has its own column, speed, size and sway, all fixed by its index.
        let count = max(6, Int(bounds.width / 9))
        for i in 0..<count {
            var rng = SnowRNG(i &* 7919 &+ 17)
            let x0 = CGFloat(rng.next()) * bounds.width
            let speed = 4 + 6 * rng.next()                   // pt per second
            let size: CGFloat = rng.next() < 0.25 ? 2 : 1
            let sway = 1 + 2.5 * rng.next(), freq = 0.6 + 0.9 * rng.next(), ph = rng.next() * 6.3
            let span = Double(bounds.height + 4)
            let y = bounds.minY - 2 + CGFloat(fmod(t * speed + rng.next() * span, span))
            var x = x0 + CGFloat(sin(t * freq + ph)) * CGFloat(sway)
            x = fmod(x + bounds.width, bounds.width) + bounds.minX
            let alpha = size > 1 ? 0.95 : 0.55 + 0.35 * rng.next()
            c.setFillColor(CGColor(gray: 1, alpha: CGFloat(alpha)))
            c.fill(CGRect(x: snap(x), y: snap(y), width: size, height: size))
        }

        if !light { drawTree(c, bounds: bounds, t: t) }   // behind the bank, in front of nothing else

        // Snowbank: a few overlapping waves plus two big drifts, so it's uneven and lopsided.
        let w = bounds.width
        func height(_ x: CGFloat) -> CGFloat {
            let u = Double(x)
            var h = 3.0 + 1.2 * sin(u * 0.043 + 1.3) + 0.8 * sin(u * 0.117 + 0.4) + 0.5 * sin(u * 0.29 + 2.1)
            h += 4.0 * exp(-pow((u - Double(w) + Double(treeRoom) / 2 + 6) / 40, 2))   // a deep drift round the tree
            h += 2.5 * exp(-pow((u - 10) / 26, 2))                       // a smaller one at the left edge
            h += 1.2 * exp(-pow((u - Double(w) * 0.5) / 60, 2))
            return light ? 1 : max(1, CGFloat(h))
        }
        let col: CGFloat = 2
        var x: CGFloat = 0
        while x < w {
            let h = snap(height(x + col / 2))
            let top = bounds.maxY - h
            c.setFillColor(CGColor(srgbRed: 0.80, green: 0.86, blue: 0.95, alpha: 1))   // bluish shade inside
            c.fill(CGRect(x: bounds.minX + x, y: top + 1, width: col, height: h))
            c.setFillColor(CGColor(gray: 1, alpha: 1))                                 // bright crust on top
            c.fill(CGRect(x: bounds.minX + x, y: top, width: col, height: min(h, 1.5)))
            x += col
        }
        // A little sparkle now and then on the crust.
        let n = Int(w / 40)
        for i in 0..<n {
            var rng = SnowRNG(i &* 131 &+ 3)
            let sx = CGFloat(rng.next()) * w
            let tw = sin(t * (1.5 + rng.next() * 2) + rng.next() * 6.3)
            guard tw > 0.85 else { continue }
            c.setFillColor(CGColor(srgbRed: 0.85, green: 0.95, blue: 1, alpha: CGFloat((tw - 0.85) / 0.15)))
            c.fill(CGRect(x: bounds.minX + snap(sx), y: bounds.maxY - snap(height(sx)) - 1, width: 1, height: 1))
        }
        c.restoreGState()
    }

    private static let slideTime = 0.4

    private static func drawStage(_ c: CGContext, _ sc: Scene, compact: Bool, roamSpan: CGFloat) {
        let t = sc.t
        if let r = sc.reaction, r.kind == .sixSeven, sc.mood != .idle {   // whatever it was doing
            drawReaction(c, r, compact: compact)
            return
        }
        if let ct = sc.compaction, sc.mood != .waiting {   // a fresh compaction: smack the stack
            drawCompacting(c, fmod(ct, compactLength))
            return
        }
        if let lt = sc.remoteLink {
            var p = phoneUpPose(lt)
            p.gx = compact ? 0 : idleX
            drawMascot(c, p, prop: drawPhone(lt, loud: true))
            return
        }
        switch sc.mood {
        case .idle:
            var p: Pose
            if sc.still || sc.health == .tired {  // stays put: a timer is running, or too tired to stroll
                p = Pose()
                p.gx = sc.still ? idleX : 0       // where it was standing, not back at home
                breathe(&p, t * 0.6)
            } else if sc.roaming && !compact {
                let stops = 6
                let distance = roamSpan / CGFloat(stops)
                // Same walking speed as the short stroll next to the text.
                let walkTime = max(walkDuration, Double(distance / walkDistance) * walkDuration)
                p = idlePose(t, distance: distance, walkTime: walkTime, stops: stops)
                roamX = p.gx
            } else {
                p = idlePose(t)
                if sc.slideFrom > 0 { p.gx += sc.slideFrom * CGFloat(1 - power2Out(seg(t, 0, slideTime))) }
            }
            if compact { p.gx = 0 }
            idleX = p.gx
            if let at = sc.away {                   // you're away: curls up where it stood
                let x = p.gx
                p = sleepPose(at)
                p.gx = x
                drawMascot(c, p)
                drawAwayZzz(c, at, x: x)
                return
            }
            if let wt = sc.welcome {                // you're back: wakes with a jolt, waves if news
                let x = p.gx
                p = welcomePose(wt, wave: sc.wave)
                p.gx = x
                drawMascot(c, p)
                if sc.wave { drawCheck(c, wt, x: x) }
                return
            }
            if let nt = sc.nap {
                let x = p.gx
                p = napPose(nt)
                p.gx = x                   // dozes off where it was standing
                drawMascot(c, p)
                drawSnooze(c, nt, x: x)
                return
            }
            if let pt = sc.pet {
                let x = p.gx
                p = happyPose(pt)
                p.gx = x                   // jumps where it was standing
                drawMascot(c, p, bodyProp: drawRibbon)
                return
            }
            if let st = sc.stretch {
                let x = p.gx
                p = stretchPose(st)
                p.gx = x
                drawMascot(c, p)
                return
            }
            if let yt = sc.yawn {
                let x = p.gx
                p = yawnPose(yt)
                p.gx = x
                drawMascot(c, p)
                return
            }
            if let r = sc.reaction {                // hello or bye, where it's standing
                drawReaction(c, r, compact: compact, x: p.gx)
                return
            }
            applyHealth(&p, sc.health, t)
            if sc.remote {
                glanceAtPhone(&p, t)
                drawMascot(c, p, prop: drawPhone(t, loud: false))
            } else {
                drawMascot(c, p)
            }
            if sc.health == .tired { drawSnooze(c, t, x: p.gx) }
            if sc.health == .stressed { drawSweat(c, t, x: p.gx) }

        case .waiting:
            var p = waitingPose(t)
            applyHealth(&p, sc.health, t)
            drawMascot(c, p)
            drawBubble(c, t)
            if sc.health == .stressed { drawSweat(c, t, x: 0) }

        case .working:
            if let r = sc.reaction {
                drawReaction(c, r, compact: compact)
                return
            }
            let wt = sc.health == .tired ? t * 0.6 : t     // a tired mascot works slowly
            var p: Pose
            switch sc.tool {
            case .build where sc.hot:
                drawHotWorking(c, t, compact: compact)
            case .build:
                if !compact { drawWall(c, wt) }
                p = workingPose(wt)
                applyHealth(&p, sc.health, t)
                drawMascot(c, p, prop: drawHammer)
                drawSparks(c, wt)
            case .read:
                p = readPose(wt)
                applyHealth(&p, sc.health, t)
                drawMascot(c, p, bodyProp: { c in drawBook(c, wt); drawGlasses(c) })
            case .search:
                p = searchPose(wt)
                applyHealth(&p, sc.health, t)
                drawMascot(c, p, prop: { c in drawMagnifier(c, wt) })
            case .terminal:
                if !compact { drawScreen(c, wt) }
                p = terminalPose(wt)
                applyHealth(&p, sc.health, t)
                drawMascot(c, p)
            case .think:
                p = thinkPose(wt)
                applyHealth(&p, sc.health, t)
                drawMascot(c, p)
                drawThought(c, wt)
            case .subagent:
                p = supervisePose(wt)
                applyHealth(&p, sc.health, t)
                drawMascot(c, p)
                if !compact { drawHelper(c, wt) }
            case .web:
                p = webPose(wt)
                applyHealth(&p, sc.health, t)
                drawMascot(c, p, prop: { c in drawGlobe(c, wt) })
            case .write:
                if !compact { drawPaper(c, wt) }
                p = writePose(wt)
                applyHealth(&p, sc.health, t)
                drawMascot(c, p, prop: drawPencil)
            case .plan:
                p = planPose(wt)
                applyHealth(&p, sc.health, t)
                drawMascot(c, p, bodyProp: { c in drawClipboard(c, wt) })
            case .mcp:
                if !compact { drawSocket(c, wt) }
                p = mcpPose(wt)
                applyHealth(&p, sc.health, t)
                drawMascot(c, p, prop: drawPlug)
            case .blocks:
                if !compact { drawTower(c, wt) }
                p = blocksPose(wt)
                applyHealth(&p, sc.health, t)
                drawMascot(c, p, prop: drawCarriedBlock(wt))
            case .compact:
                if !compact { drawPapersIn(c, wt) }
                p = compactPose(wt)
                drawMascot(c, p)
            case .coffee:
                p = coffeePose(t)
                applyHealth(&p, sc.health, t)
                drawMascot(c, p, prop: drawMug(t))
            }
            if sc.health == .stressed || sc.marathon { drawSweat(c, t, x: 0) }   // a marathon turn: a bead of sweat

        case .done:
            if sc.finish != .thumbs { drawConfetti(c, t) }     // behind the mascot
            if sc.finish == .thumbs {
                drawMascot(c, thumbsPose(t), bodyProp: { c in drawThumb(c, t) })
            } else if t < celebrateDuration {
                drawStompSprite(c, Int(t / stompFrame) % 8)
            } else {
                let tf = t - celebrateDuration
                if sc.finish == .trophy {
                    drawMascot(c, trophyPose(tf), bodyProp: { c in drawTrophy(c, tf) })
                } else {
                    drawMascot(c, flagPose(tf), bodyProp: { c in drawFlag(c, tf) })
                }
            }
        }
    }

    // MARK: Mascot

    private static func applyArm(_ c: CGContext, _ a: ArmPose, pivot: CGPoint) {
        c.translateBy(x: a.dx, y: a.dy)
        c.translateBy(x: pivot.x, y: pivot.y)
        c.rotate(by: rad(a.rot))
        c.translateBy(x: -pivot.x, y: -pivot.y)
    }

    private static func applyBody(_ c: CGContext, _ p: Pose) {
        c.translateBy(x: p.bodyDX, y: p.bodyDY)
        c.translateBy(x: G.bodyPivot.x, y: G.bodyPivot.y)
        c.rotate(by: rad(p.bodyRot))
        c.scaleBy(x: 1, y: p.bodySY)
        c.translateBy(x: -G.bodyPivot.x, y: -G.bodyPivot.y)
    }

    static func drawMascot(_ c: CGContext, _ p: Pose, prop: ((CGContext) -> Void)? = nil,
                           bodyProp: ((CGContext) -> Void)? = nil) {
        c.saveGState()
        c.translateBy(x: p.gx, y: p.gy)

        // Legs pivot at the feet and are clipped at the ground so stretching never pokes through.
        c.saveGState()
        c.clip(to: CGRect(x: -60, y: -80, width: 300, height: 80 + G.ground))
        c.setFillColor(C.clay)
        for i in 0..<4 {
            c.saveGState()
            if p.legHipPivot {
                c.translateBy(x: G.legX[i] + G.legW / 2, y: G.hip + p.bodyDY)
                c.rotate(by: rad(p.legRot[i]))
                let len = G.ground - G.hip - p.legLift[i]
                c.fill(CGRect(x: -G.legW / 2, y: -6, width: G.legW, height: len + 6))
                c.restoreGState()
                continue
            }
            c.translateBy(x: G.legX[i] + G.legW / 2, y: G.ground)
            c.rotate(by: rad(p.legRot[i]))
            c.scaleBy(x: 1, y: p.legSY[i])
            let full = G.ground - G.hip + 6
            if p.legUpperDX != 0 {
                let foot: CGFloat = 9
                c.fill(CGRect(x: -G.legW / 2, y: -foot, width: G.legW, height: foot))
                c.fill(CGRect(x: -G.legW / 2 + p.legUpperDX, y: -full, width: G.legW, height: full - foot + 0.5))
            } else {
                c.fill(CGRect(x: -G.legW / 2, y: -full, width: G.legW, height: full - p.legLift[i]))
            }
            c.restoreGState()
        }
        c.restoreGState()

        c.saveGState()
        applyBody(c, p)
        c.setFillColor(C.clay)
        var arms = [(p.lArm, G.lArm, G.lPivot)]
        if !p.rArmHidden {
            var r = G.rArm; r.size.width += p.rArmReach
            arms.append((p.rArm, r, G.rPivot))
        }
        for (arm, rect, pivot) in arms {
            c.saveGState(); applyArm(c, arm, pivot: pivot); c.fill(rect); c.restoreGState()
        }
        c.fill(G.body)
        drawEyes(c, p)
        bodyProp?(c)
        if nightcap { drawNightcap(c) }
        if let prop {
            c.saveGState(); applyArm(c, p.rArm, pivot: G.rPivot); prop(c); c.restoreGState()
        }
        c.restoreGState()
        c.restoreGState()
    }

    private static func drawEyes(_ c: CGContext, _ p: Pose) {
        c.setFillColor(C.eye)
        c.setStrokeColor(C.eye)
        for ex in G.eyeX {
            let x = ex + p.eyeDX, y = G.eyeY + p.eyeDY
            switch p.eyes {
            case .normal:
                let h = G.eyeSize * p.blink
                c.fill(CGRect(x: x, y: y + (G.eyeSize - h) / 2, width: G.eyeSize, height: h))
            case .wince:
                break                     // drawn below
            case .focused:
                c.fill(CGRect(x: x, y: y + 3, width: G.eyeSize, height: 6))
            case .happy:
                // Pixel ^ made of 6-unit blocks: a bar with a block under each end.
                // Nudged slightly towards the middle of the face.
                // Centred 22 units either side of the middle of the face.
                let cx = (ex < G.body.midX ? G.body.midX - 24 : G.body.midX + 24) + p.eyeDX
                let topGap: CGFloat = 8.5
                let hy = G.body.minY + topGap + p.eyeDY
                c.fill(CGRect(x: cx - 6, y: hy, width: 12, height: 6))
                c.fill(CGRect(x: cx - 12, y: hy + 6, width: 6, height: 6))
                c.fill(CGRect(x: cx + 6, y: hy + 6, width: 6, height: 6))
            }
        }
        if p.eyes == .wince {
            // > <  squeezed shut.
            let px: CGFloat = 2.6
            for (i, ex) in G.eyeX.enumerated() {
                let cx = ex + G.eyeSize / 2 + p.eyeDX, cy = G.eyeY + G.eyeSize / 2 + p.eyeDY
                for r in 0..<5 {
                    let col = CGFloat(2 - abs(2 - r))          // 0 1 2 1 0: the point of the >
                    let x = i == 0 ? cx - 1.5 * px + col * px : cx + 0.5 * px - col * px
                    c.fill(CGRect(x: x, y: cy - 2.5 * px + CGFloat(r) * px, width: px + 0.2, height: px + 0.2))
                }
            }
        }
        if p.mouth > 0 {
            // Yawning: a dark mouth under the eyes that opens wide and shuts again.
            let w: CGFloat = 6 + 4 * p.mouth, h = 1 + 9 * p.mouth
            c.fill(CGRect(x: G.body.midX - w / 2, y: 27, width: w, height: h))
        }
    }

    // MARK: Props (drawn in right-arm space; hand is around x 98...116, y 26...42)

    private static func drawHammer(_ c: CGContext) {
        // Drawn for the long (reaching) arm: the hand end is at x 107...118.
        c.setFillColor(C.wood)
        c.fill(CGRect(x: 110, y: 4, width: 5, height: 30))
        c.setFillColor(C.steel)
        c.fill(CGRect(x: 101, y: -4, width: 23, height: 11))
        c.setFillColor(C.steelDark)
        c.fill(CGRect(x: 119, y: -4, width: 5, height: 11))
        // The whole arm is drawn again on top, from inside the body to the hand, so it stays
        // joined to the body however far it swings (no gap at the shoulder).
        c.setFillColor(C.clay)
        c.fill(CGRect(x: G.rArm.minX, y: G.rArm.minY, width: G.rArm.width + 11, height: G.rArm.height))
    }

    /// Drawn in body space: raised hand on the body's top-right corner, a vertical pole, and
    /// the flag as 5-unit checker cells (white and grey, since the Touch Bar is black).
    private static func drawFlag(_ c: CGContext, _ tf: Double) {
        let k = flagKey(tf)
        let g: CGFloat = 6.5                     // big flag cells, fewer of them
        // Hand sticks out of the body's right side at arm height, gripping the pole.
        let handTop: CGFloat = G.rArm.minY
        let hx = G.rArm.minX + k.hand
        c.setFillColor(C.clay)
        c.fill(CGRect(x: hx, y: handTop, width: G.rArm.width, height: G.rArm.height))

        // When the flag whips up-left, the top of the pole kicks one cell out to the right of
        // the part in the hand, leaving a step in the pole (as in the reference).
        let poleX = hx + 15
        let topShift: CGFloat = k.shape == .leftHigh ? g : 0
        let poleTopY: CGFloat = handTop - 7 * g
        for (col, row) in flagCells(k.shape) {
            c.setFillColor((row + col) % 2 == 0 ? C.paper : C.flagDark)
            c.fill(CGRect(x: poleX + topShift + CGFloat(col) * g, y: poleTopY + CGFloat(row) * g,
                          width: g, height: g))
        }
        c.setFillColor(rgb(0xFFFFFF))   // white pole
        var y = poleTopY
        while y < handTop {
            let lower = y >= handTop - 3 * g
            c.fill(CGRect(x: lower ? poleX : poleX + topShift, y: y, width: g, height: g + 0.3))
            y += g
        }
    }

    /// Drawn in body space: a fist on the body's right with the thumb up, and a twinkle or two.
    private static func drawThumb(_ c: CGContext, _ t: Double) {
        let rise = CGFloat(14 * (1 - power2Out(seg(t, 0, 0.35))))   // the hand comes up from below
        c.setFillColor(C.clay)
        c.fill(CGRect(x: 90, y: 26 + rise, width: 24, height: 22))     // fist
        c.fill(CGRect(x: 98, y: 8 + rise, width: 10, height: 20))      // thumb
        drawSparkle(c, x: 120, y: 6, size: 6, t: t, phase: 0)
        drawSparkle(c, x: 112, y: -8, size: 4, t: t, phase: 1.7)
    }

    /// Drawn in body space: a raised hand holding up a little gold trophy.
    private static func drawTrophy(_ c: CGContext, _ tf: Double) {
        let gold = rgb(0xF2C14E), dark = rgb(0xC99A2E), shine = rgb(0xFFF3C4)
        let cx: CGFloat = 101
        let rise = CGFloat(18 * (1 - power2Out(seg(tf, 0, 0.35))))
        c.saveGState()
        c.translateBy(x: 0, y: rise + CGFloat(1.5 * sin(tf * 5)))
        c.setFillColor(C.clay)
        c.fill(CGRect(x: cx - 11, y: 14, width: 22, height: 18))        // hand
        c.setFillColor(dark)
        c.fill(CGRect(x: cx - 10, y: 10, width: 20, height: 4))         // base
        c.fill(CGRect(x: cx - 3, y: 4, width: 6, height: 6))            // stem
        c.fill(CGRect(x: cx - 19, y: -14, width: 5, height: 9))         // handles
        c.fill(CGRect(x: cx + 14, y: -14, width: 5, height: 9))
        c.setFillColor(gold)
        for (i, w) in [CGFloat(28), 24, 20, 14].enumerated() {          // the cup, narrowing to the stem
            c.fill(CGRect(x: cx - w / 2, y: -16 + CGFloat(i) * 5, width: w, height: 5.3))
        }
        c.setFillColor(shine)
        c.fill(CGRect(x: cx - 10, y: -13, width: 3, height: 9))
        c.restoreGState()
        drawSparkle(c, x: cx + 22, y: -10, size: 6, t: tf, phase: 0)
        drawSparkle(c, x: cx - 24, y: -22, size: 5, t: tf, phase: 1.3)
    }

    /// A four-point twinkle in white.
    private static func drawSparkle(_ c: CGContext, x: CGFloat, y: CGFloat, size: CGFloat, t: Double, phase: Double) {
        let k = CGFloat(abs(sin(t * 4 + phase))) * size
        guard k > 1 else { return }
        c.setFillColor(rgb(0xFFFFFF))
        c.fill(CGRect(x: x - 1, y: y - k, width: 2, height: 2 * k))
        c.fill(CGRect(x: x - k, y: y - 1, width: 2 * k, height: 2))
    }

    // MARK: World effects

    private static func drawWall(_ c: CGContext, _ t: Double) {
        // A brick lands every second hammer strike; the wall resets after 16 bricks.
        let strikes = t < hammerImpact ? 0 : Int((t - hammerImpact) / hammerPeriod) + 1
        let n = (strikes / 2) % 17
        for i in 0..<n {
            let row = i / 4, col = i % 4
            var y = G.ground - CGFloat(row + 1) * 8 + 1
            let x = 135 + CGFloat(col) * 13 + (row % 2 == 1 ? 6 : 0)
            var color = C.brick
            if i == n - 1 {
                let landed = hammerImpact + Double(2 * n - 1) * hammerPeriod
                let k = clamp01((t - landed) / 0.16)
                y -= CGFloat(14 * (1 - k) * (1 - k))
                if t - landed < 0.5 { color = C.brickNew }
            }
            c.setFillColor(color)
            c.fill(CGRect(x: x, y: y, width: 12, height: 7))
        }
    }

    private static func drawSparks(_ c: CGContext, _ t: Double) {
        guard t >= hammerImpact else { return }
        let k = Int((t - hammerImpact) / hammerPeriod)
        let age = t - (hammerImpact + Double(k) * hammerPeriod)
        guard age < 0.26 else { return }
        var rng = LCG(k)
        for i in 0..<6 {
            let ang = -Double.pi * (0.15 + 0.7 * rng.next())
            let v = 90 + 80 * rng.next()
            let x = 133 + cos(ang) * v * age
            let y = 52 + sin(ang) * v * age + 260 * age * age
            c.setFillColor(i % 2 == 0 ? C.gold : C.paper)
            let sz: CGFloat = age < 0.15 ? 4 : 3
            c.fill(CGRect(x: (x / 2).rounded() * 2, y: (y / 2).rounded() * 2, width: sz, height: sz))
        }
    }

    // MARK: Celebration (sprite frames measured from the reference clip)

    /// One stomp frame. Drawn on the reference's pixel grid: P = one leg width, x in pixels
    /// from the body's left edge, y in pixels up from the ground. Frames: 0 squat, 1-3 reach
    /// up-right (the tilt is drawn as half-pixel steps, not a rotation), 4 squat, 5-7 mirrored.
    private static func drawStompSprite(_ c: CGContext, _ frame: Int) {
        let P: CGFloat = G.legW
        let mirrored = frame >= 5
        let f = frame >= 4 ? frame - 4 : frame
        func px(_ x: CGFloat) -> CGFloat { mirrored ? 8 - x : x }
        // Pieces are collected and filled as one shape, so touching columns have no seams.
        var rects: [CGRect] = []
        func cell(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) {
            let a = px(x0), b = px(x1)
            rects.append(CGRect(x: G.body.minX + min(a, b) * P, y: G.ground - y1 * P,
                                width: abs(b - a) * P, height: (y1 - y0) * P))
        }
        var eyes: [(CGFloat, CGFloat)] = []
        if f == 0 {
            // Squat: low body, both hands straight out as full squares, stubby legs.
            for lx in [0, 2, 5, 7] as [CGFloat] { cell(lx, 0, lx + 1, 1.5) }
            cell(0, 1, 8, 6.75)
            cell(-2, 1.75, 0, 3.75)
            cell(8, 1.75, 10, 3.75)
            eyes = [(0.9, 3.75), (5.9, 3.75)]
        } else {
            let reachHigh = f == 2
            let lift: CGFloat = f == 3 ? 0.3 : (f == 2 ? 0.3 : 0)   // stomp: far legs leave the ground
            let drop: CGFloat = reachHigh ? -0.25 : 0
            // Legs: near pair planted, far pair (under the raised hand) a little shorter.
            cell(0, 0, 1, 2.6); cell(2, 0, 3, 2.6)
            cell(5, lift, 6, 3.1); cell(7, lift, 8, 3.1)
            // Body columns step up towards the raised hand.
            cell(0, 2.33 + drop, 2, 8.5 + drop)
            cell(2, 2.33 + drop, 4, 9.0 + drop)
            cell(4, 2.8 + drop, 8, 9.5 + drop)
            // Raised hand: a tall block on the top corner; angled further out when reaching high.
            if reachHigh {
                cell(7.5, 8.2, 8, 9.6)
                cell(7.9, 8.25, 9.5, 10.45)
                cell(8, 7.9, 9.0, 8.3)
                cell(8, 7.6, 8.5, 7.95)
            } else {
                cell(7.75, 7.5, 9.75, 10.4)
            }
            // Other hand sticks straight out (lower on the high reach).
            if reachHigh { cell(-2, 2.9, 0, 4.9) } else { cell(-2, 4.25, 0, 6.3) }
            eyes = [(0.9, 6.45 + drop), (6.0, 7.5 + drop)]
        }
        c.setFillColor(C.clay)
        c.beginPath(); c.addRects(rects); c.fillPath()
        rects.removeAll()
        for (ex, ey) in eyes { cell(ex, ey, ex + 1, ey + 1) }
        c.setFillColor(C.eye)
        c.beginPath(); c.addRects(rects); c.fillPath()
    }

    /// Confetti burst sprite, transcribed from the reference's 8 frames. Each frame is a fixed
    /// scatter of 12 px squares (pairs make the bars and diagonals) in a 235 px cell: a tight
    /// cluster that spreads, drifts down and thins out to one dot. The whole cell moves through
    /// the air with the article's particleYOffsets. 0 = orange, 1 = pink, 2 = blue.
    private static let burstY: [CGFloat] = [-65, -72, -76, -70, -58, -42, -22, 0]
    private static let burstFrames: [[(CGFloat, CGFloat, Int)]] = [
        [(43, 39, 0), (55, 39, 0), (103, 44, 1), (91, 56, 1), (18, 72, 2), (18, 84, 2),
         (56, 72, 1), (56, 84, 1), (103, 86, 0), (91, 98, 0), (30, 109, 2), (42, 121, 2),
         (113, 119, 2), (101, 131, 2)],
        [(67, 20, 0), (79, 20, 0), (135, 20, 1), (147, 20, 1), (67, 46, 1), (79, 58, 1),
         (19, 51, 2), (31, 63, 2), (114, 85, 0), (126, 85, 0), (54, 109, 2), (66, 109, 2),
         (149, 121, 2), (161, 133, 2)],
        [(81, 21, 0), (69, 33, 0), (149, 32, 1), (161, 44, 1), (69, 65, 1), (81, 65, 1),
         (12, 78, 2), (24, 78, 2), (116, 86, 0), (128, 98, 0), (55, 109, 2), (43, 121, 2),
         (163, 127, 2), (163, 139, 2)],
        [(73, 26, 0), (73, 38, 0), (204, 34, 1), (204, 46, 1), (67, 66, 1), (55, 78, 1),
         (17, 92, 2), (140, 92, 0), (152, 92, 0), (37, 119, 2), (37, 131, 2),
         (198, 136, 2), (186, 148, 2)],
        [(70, 56, 0), (82, 68, 0), (204, 88, 1), (70, 109, 1), (17, 120, 2), (157, 127, 0),
         (32, 154, 2), (198, 172, 2), (186, 184, 2)],
        [(59, 99, 0), (189, 127, 1), (17, 193, 2), (177, 222, 2)],
        [(17, 149, 0), (147, 176, 1)],
        [(17, 203, 1)],
    ]
    private static let confettiColors: [CGColor] = [rgb(0xD97757), rgb(0xC46686), rgb(0x6A9BCC)]

    private static func drawConfetti(_ c: CGContext, _ t: Double) {
        // Burst 1 fires one frame in, when the right hand is up; burst 2 (mirrored, from the
        // left) fires six frames in, at the opposite stomp. Each repeats every 8 frames.
        let cycle = 8 * stompFrame
        let k: CGFloat = 0.42                      // reference px -> mascot units (square ~ half a leg)
        let cellW = 235 * k
        let sq = 12 * k
        for (delay, mirrored) in [(stompFrame, false), (6 * stompFrame, true)] {
            guard t >= delay else { continue }
            let n = floor((t - delay) / cycle)
            let start = delay + n * cycle
            guard start < celebrateDuration else { continue }
            let frame = Int((t - start) / stompFrame)
            guard frame < 8 else { continue }
            let cellX = mirrored ? G.body.midX + 15 - cellW : G.body.midX - 15
            let cellY: CGFloat = -40 + burstY[frame] * 0.6
            for (x, y, col) in burstFrames[frame] {
                let lx = mirrored ? cellW - x * k - sq : x * k      // scale(-1, 1) for burst 2
                c.setFillColor(confettiColors[col])
                c.fill(CGRect(x: cellX + lx, y: cellY + y * k, width: sq, height: sq))
            }
        }
    }

    /// Pixel "?" in the mascot's orange, synced to the shrug: it pops up and tips over as the
    /// hands go up, wobbles while the shrug is held, and lands with a little bounce.
    private static let questionGlyph = [
        ".###.",
        "#...#",
        "....#",
        "..##.",
        "..#..",
        ".....",
        "..#..",
    ]
    private static func drawBubble(_ c: CGContext, _ t: Double) {
        let u = fmod(t, 1.6)
        var hop = 0.0, tilt = 0.0
        if u < 0.16 { hop = sin(u / 0.16 * .pi / 2) }                                  // pop up
        else if u < 0.55 { hop = 1; tilt = 12 * sin((u - 0.16) / 0.39 * 2 * .pi) }    // wobble
        else if u < 0.7 { hop = 1 - power3In(seg(u, 0.55, 0.7)) * 1.25 }               // drop
        else if u < 0.86 { hop = lerp(-0.25, 0, power2Out(seg(u, 0.7, 0.86))) }       // bounce
        let px: CGFloat = 4
        let w = px * 5, h = px * 7
        let origin = CGPoint(x: 114, y: -12 - CGFloat(hop) * 5)
        c.saveGState()
        c.translateBy(x: origin.x + w / 2, y: origin.y + h)          // tip from the bottom dot
        c.rotate(by: rad(CGFloat(tilt)))
        c.translateBy(x: -w / 2, y: -h)
        c.setFillColor(C.clay)
        var rects: [CGRect] = []
        for (r, row) in questionGlyph.enumerated() {
            for (col, ch) in row.enumerated() where ch == "#" {
                rects.append(CGRect(x: CGFloat(col) * px, y: CGFloat(r) * px, width: px, height: px))
            }
        }
        c.beginPath(); c.addRects(rects); c.fillPath()
        c.restoreGState()
    }

    // MARK: Petting

    /// A pixel bow on the top right corner of the head, drawn in body space so it jumps along.
    private static func drawRibbon(_ c: CGContext) {
        let glyph = ["##...##", "###.###", "#######", "###.###", "##...##"]
        let px: CGFloat = 4
        for (r, row) in glyph.enumerated() {
            for (col, ch) in row.enumerated() where ch == "#" {
                let knot = (2...4).contains(col) && (1...3).contains(r)
                c.setFillColor(knot ? C.ribbonKnot : C.ribbon)
                c.fill(CGRect(x: 84 + CGFloat(col) * px, y: -9 + CGFloat(r) * px, width: px + 0.2, height: px + 0.2))
            }
        }
    }

    // MARK: Away (from @BlueCheeseburger's fork)

    private static let zGlyph = ["####", "..#.", ".#..", "####"]
    private static let checkGlyph = ["......#", ".....##", "#...##.", "##.##..", ".###...", "..#...."]

    private static func fillGlyph(_ c: CGContext, _ rows: [String], x: CGFloat, y: CGFloat, px: CGFloat) {
        var rects: [CGRect] = []
        for (r, row) in rows.enumerated() {
            for (i, ch) in row.enumerated() where ch == "#" {
                rects.append(CGRect(x: x + CGFloat(i) * px, y: y + CGFloat(r) * px, width: px, height: px))
            }
        }
        c.beginPath(); c.addRects(rects); c.fillPath()
    }

    /// A "Z" every 1.1 s once asleep, drifting up and to the right, growing and fading.
    private static func drawAwayZzz(_ c: CGContext, _ t: Double, x: CGFloat) {
        guard t >= 2.0 else { return }
        let first = max(0, Int(ceil((t - 2.0 - 2.4) / 1.1))), last = Int((t - 2.0) / 1.1)
        guard first <= last else { return }
        for n in first...last {
            let u = (t - 2.0 - Double(n) * 1.1) / 2.4
            guard u >= 0 && u <= 1 else { continue }
            c.setFillColor(C.paper.copy(alpha: CGFloat(min(1, u * 6) * (1 - u * u)))!)
            fillGlyph(c, zGlyph, x: x + CGFloat(98 + 26 * u + 3 * sin(u * 7)), y: CGFloat(12 - 46 * u), px: CGFloat(2.2 + 1.8 * u))
        }
    }

    /// Green check that pops up beside the waving hand: a session finished while you were away.
    private static func drawCheck(_ c: CGContext, _ t: Double, x: CGFloat) {
        let sc = CGFloat(power2Out(seg(t, 0.42, 0.58))) * CGFloat(1 - power2InOut(seg(t, welcomeLong - 0.6, welcomeLong - 0.2)))
        guard sc > 0.01 else { return }
        let bob = CGFloat(sin((t - 0.42) * 2 * .pi * 1.4)) * 2
        let px: CGFloat = 3.4, w = 7 * px, h = 6 * px
        c.saveGState()
        c.translateBy(x: x + 114 + w / 2, y: -18 + bob + h / 2); c.scaleBy(x: sc, y: sc); c.translateBy(x: -w / 2, y: -h / 2)
        c.setFillColor(C.check)
        fillGlyph(c, checkGlyph, x: 0, y: 0, px: px)
        c.restoreGState()
    }

    // MARK: Hot

    private static func drawHotWorking(_ c: CGContext, _ t: Double, compact: Bool) {
        let h = hotPose(t), u = fmod(t, hotLoop)
        if !compact { drawWall(c, h.hammerT) }
        if !h.holdingHammer { drawHammerOnGround(c) }
        let eyeShift = h.pose.eyeDX
        drawMascot(c, h.pose, prop: { c in
            if h.holdingHammer { drawHammer(c) } else if h.fan > 0 { drawFan(c, scale: h.fan) }
        }, bodyProp: { c in                       // flushed cheeks
            c.setFillColor(C.cheek)
            c.fill(CGRect(x: 18 + eyeShift, y: 25, width: 13, height: 4))
            c.fill(CGRect(x: 74 + eyeShift, y: 25, width: 13, height: 4))
        })
        if u < 2 * hammerPeriod { drawSparks(c, u) }
        drawHotSweat(c, u)
    }

    private static func drawHammerOnGround(_ c: CGContext) {
        c.setFillColor(C.wood); c.fill(CGRect(x: 127, y: 81, width: 30, height: 5))
        c.setFillColor(C.steel); c.fill(CGRect(x: 117, y: 63, width: 11, height: 23))
        c.setFillColor(C.steelDark); c.fill(CGRect(x: 117, y: 63, width: 11, height: 5))
    }

    /// Round paper fan with pleats, held up from the hand (right-arm space); `scale` pops it in and out.
    private static func drawFan(_ c: CGContext, scale: CGFloat) {
        c.setFillColor(C.wood); c.fill(CGRect(x: 110, y: 8, width: 4, height: 18))
        c.saveGState()
        let cx: CGFloat = 112, cy: CGFloat = -2, r: CGFloat = 12, cell: CGFloat = 2
        c.translateBy(x: cx, y: cy + 10); c.scaleBy(x: scale, y: scale); c.translateBy(x: -cx, y: -cy - 10)
        var y = -r
        while y < r {
            let mid = y + cell / 2
            let half = (sqrt(max(0, r * r - mid * mid)) / cell).rounded() * cell
            var x = -half, i = 0
            while x < half {
                c.setFillColor(i % 2 == 0 ? C.paper : C.pole)
                c.fill(CGRect(x: cx + x, y: cy + y, width: cell, height: cell))
                x += cell; i += 1
            }
            y += cell
        }
        c.restoreGState()
        c.setFillColor(C.clay)                    // the hand goes back over the handle
        c.fill(CGRect(x: G.rArm.minX, y: G.rArm.minY, width: G.rArm.width + 11, height: G.rArm.height))
    }

    /// Drops fly off both sides of the head every 0.28 s, plus a few on each hammer strike.
    private static func drawHotSweat(_ c: CGContext, _ u: Double) {
        var drops: [(start: Double, left: Bool, seed: Int)] = []
        var s = -1.0, k = 0
        while s < hotLoop { drops.append((s, k % 2 == 0, k)); s += 0.28; k += 1 }
        for impact in [hammerImpact, hammerImpact + hammerPeriod] {
            for j in 0..<3 { drops.append((impact, j % 2 == 0, 100 + j + Int(impact * 10))) }
        }
        for d in drops {
            let a = fmod(u - d.start, hotLoop)
            guard a < 0.6 else { continue }
            var r = LCG(d.seed)
            let vx = (18 + 14 * r.next()) * (d.left ? -1 : 1), vy = -(24 + 14 * r.next())
            let x = CGFloat((d.left ? 10.0 : 95.0) + vx * a), y = CGFloat(6 + vy * a + 150 * a * a)
            c.setFillColor(C.sweat)
            c.fill(CGRect(x: x + 1, y: y, width: 2, height: 2))
            c.fill(CGRect(x: x, y: y + 2, width: 4, height: 4))
            c.setFillColor(C.sweatShine)
            c.fill(CGRect(x: x + 1, y: y + 2, width: 1, height: 2))
        }
    }

    // MARK: Compaction (smack the stack)

    private static func drawCompacting(_ c: CGContext, _ t: Double) {
        var level = 0.0, lastSmack: Double?
        for (i, ti) in smackTimes.enumerated() where t >= ti {
            level = lerp(squashLevels[i], squashLevels[i + 1], power2Out(seg(t, ti, ti + 0.08))); lastSmack = ti
        }
        var squish = 1.0                          // a little extra give right after each smack
        if let ls = lastSmack, t - ls < 0.25 { let a = (t - ls) / 0.25; squish = 1 - 0.12 * sin(a * .pi) * (1 - a) }
        let fade = CGFloat(1 - seg(t, 4.35, 4.7))

        // Messy sheets drop in, then get flatter and tidier with each smack.
        let th = lerp(3.2, 1.7, level) * squish, gap = lerp(2.2, 0, level) * squish
        var rng = LCG(7)
        for i in 0..<sheetCount {
            let jx = (rng.next() * 2 - 1) * 5 * (1 - level), jr = (rng.next() * 2 - 1) * 7 * (1 - level)
            let d = 0.07 * Double(i), fall = 1 - power2Out(seg(t, d, d + 0.3))
            let yb = Double(G.ground) - Double(i) * (th + gap) - 110 * fall
            let r = CGRect(x: 115 + jx, y: yb - th, width: 38, height: th)
            c.saveGState()
            c.translateBy(x: r.midX, y: r.midY); c.rotate(by: rad(CGFloat(jr))); c.translateBy(x: -r.midX, y: -r.midY)
            c.setFillColor(C.paper.copy(alpha: fade)!); c.fill(r)
            c.setFillColor(C.paperEdge.copy(alpha: fade)!); c.fill(CGRect(x: r.minX, y: r.maxY - 0.7, width: r.width, height: 0.7))
            if th > 2.2 {
                c.setFillColor(C.paperInk.copy(alpha: fade)!); c.fill(CGRect(x: r.minX + 5, y: r.midY - 0.5, width: 22, height: 0.9))
            }
            c.restoreGState()
        }

        // A long right arm winds up and smacks the top of the stack.
        var p = Pose()
        let rest = -28.0, wind = -72.0
        var rot = t < 0.4 ? 0 : t < 0.6 ? lerp(0, rest, power2InOut(seg(t, 0.4, 0.6))) : rest
        for (i, ti) in smackTimes.enumerated() {
            let a = t - (ti - 0.4)
            guard a >= 0 && a < 0.8 else { continue }
            let hit = smackAngle(squashLevels[i]), after = smackAngle(squashLevels[i + 1])
            if a < 0.3 { rot = lerp(rest, wind, power2Out(a / 0.3)) }
            else if a < 0.4 { rot = lerp(wind, hit, power3In((a - 0.3) / 0.1)) }
            else if a < 0.48 { rot = lerp(hit, after, power2Out((a - 0.4) / 0.08)) }
            else if a < 0.58 { rot = after }
            else { rot = lerp(after, rest, power2InOut((a - 0.58) / 0.22)) }
        }
        if t >= 3.0 { rot = lerp(rest, 0, power2InOut(seg(t, 3.0, 3.3))) }
        p.rArm.rot = CGFloat(rot)
        p.rArmReach = CGFloat(30 * seg(t, 0.4, 0.6) * (1 - seg(t, 3.0, 3.3)))
        p.bodyRot = CGFloat(max(-3, min(3, rot / 14)))
        for i in 0..<4 { p.legRot[i] = p.bodyRot * 0.8 }
        p.eyeDX = 3
        if t >= 0.6 && t < 3.0 { p.eyes = .focused }
        if t >= 3.0 && t < 4.4 { p.eyes = .happy }
        let reach = p.rArmReach
        drawMascot(c, p, prop: { c in             // keep the long arm joined to the body however far it swings
            c.setFillColor(C.clay)
            c.fill(CGRect(x: G.rArm.minX, y: G.rArm.minY, width: G.rArm.width + reach, height: G.rArm.height))
        })

        // Paper dust puffs out on each smack.
        let top = Double(G.ground) - stackHeight(level) * squish
        for (i, ti) in smackTimes.enumerated() {
            let a = t - ti
            guard a >= 0 && a < 0.4 else { continue }
            var r = LCG(40 + i)
            c.setFillColor(C.paper.copy(alpha: CGFloat(1 - a / 0.4))!)
            for j in 0..<6 {
                let left = j % 2 == 0
                let vx = (22 + 30 * r.next()) * (left ? -1 : 1), vy = -(25 + 35 * r.next())
                c.fill(CGRect(x: (left ? 115.0 : 153.0) + vx * a, y: top + vy * a + 220 * a * a, width: 2.5, height: 2.5))
            }
        }
        // Neat at last: a band wraps the stack, and it sparkles.
        if t >= 2.75 {
            let w = 44 * CGFloat(power2Out(seg(t, 2.75, 2.9))), h = CGFloat(stackHeight(level) * squish)
            c.setFillColor(C.gold.copy(alpha: fade)!)
            c.fill(CGRect(x: 134 - w / 2, y: G.ground - h / 2 - 2.5, width: w, height: 5))
        }
        if t >= 2.85 && t < 3.9 {
            c.setFillColor(C.gold)
            for (i, (sx, sy)) in [(110.0, 58.0), (160.0, 62.0), (136.0, 50.0)].enumerated() {
                let s = sin(seg(t, 2.85 + 0.15 * Double(i), 3.45 + 0.15 * Double(i)) * .pi) * 2.2
                guard s > 0.2 else { continue }
                c.fill(CGRect(x: sx - s / 2, y: sy - s * 2, width: s, height: s * 4))
                c.fill(CGRect(x: sx - s * 2, y: sy - s / 2, width: s * 4, height: s))
            }
        }
    }

    // MARK: Tired and stressed

    /// Pixel "z"s drifting up from the head, growing and fading.
    /// `size` scales the letters: the small buddies need them bigger to be seen at all.
    private static func drawSnooze(_ c: CGContext, _ t: Double, x: CGFloat, size: CGFloat = 1) {
        let glyph = ["####", "..#.", ".#..", "####"]
        for i in 0..<3 {
            let k = fmod(t / 2.4 + Double(i) / 3, 1)
            let px = CGFloat(2 + 1.5 * k) * size
            let origin = CGPoint(x: x + 102 + CGFloat(18 * k), y: 6 - CGFloat(24 * k))
            c.setFillColor(CGColor(gray: 1, alpha: CGFloat(min(1, 2.5 * (1 - k)) * min(1, 5 * k))))
            for (r, row) in glyph.enumerated() {
                for (col, ch) in row.enumerated() where ch == "#" {
                    c.fill(CGRect(x: origin.x + CGFloat(col) * px, y: origin.y + CGFloat(r) * px, width: px, height: px))
                }
            }
        }
    }

    /// Drops of sweat flying off both sides of the head.
    private static func drawSweat(_ c: CGContext, _ t: Double, x: CGFloat) {
        for (side, delay) in [(CGFloat(-1), 0.0), (CGFloat(1), 0.45)] {
            let k = fmod(t + delay, 0.9) / 0.9
            let dx = x + (side < 0 ? 1 : 106) + side * CGFloat(12 * k)
            let dy = CGFloat(-6 + 30 * k * k)
            c.setFillColor(C.sweat)
            c.fill(CGRect(x: dx - 2, y: dy, width: 4, height: 4))     // tip
            c.fill(CGRect(x: dx - 4, y: dy + 4, width: 8, height: 7))
        }
    }

    // MARK: Costumes

    /// Reading glasses: two square frames and a bridge, fixed on the face (the eyes move behind them).
    private static func drawGlasses(_ c: CGContext) {
        c.setFillColor(C.paper)
        let t: CGFloat = 2.5
        for f in [CGRect(x: 15, y: 9, width: 21, height: 20), CGRect(x: 71, y: 9, width: 21, height: 20)] {
            c.fill(CGRect(x: f.minX, y: f.minY, width: f.width, height: t))
            c.fill(CGRect(x: f.minX, y: f.maxY - t, width: f.width, height: t))
            c.fill(CGRect(x: f.minX, y: f.minY, width: t, height: f.height))
            c.fill(CGRect(x: f.maxX - t, y: f.minY, width: t, height: f.height))
        }
        c.fill(CGRect(x: 36, y: 14, width: 35, height: t))
    }

    /// An open book held in front of the body. A page turns every few seconds.
    private static func drawBook(_ c: CGContext, _ t: Double) {
        let top: CGFloat = 34, h: CGFloat = 20, spine: CGFloat = 54
        c.setFillColor(C.wood)
        c.fill(CGRect(x: 26, y: top + 2, width: 56, height: h + 1))
        c.setFillColor(C.paper)
        c.fill(CGRect(x: 28, y: top, width: spine - 1 - 28, height: h))
        c.fill(CGRect(x: spine + 1, y: top, width: 80 - spine - 1, height: h))
        c.setFillColor(C.steelDark)
        let lengths: [CGFloat] = [18, 14, 20, 11, 17, 19, 12, 16]
        for i in 0..<4 {
            c.fill(CGRect(x: 31, y: top + 4 + CGFloat(i) * 4, width: lengths[i], height: 1.6))
            c.fill(CGRect(x: spine + 4, y: top + 4 + CGFloat(i) * 4, width: lengths[i + 4], height: 1.6))
        }
        let flip = seg(fmod(t, 4.0), 3.5, 3.9)                     // the turning page
        if flip > 0 && flip < 1 {
            let w = CGFloat(cos(.pi * flip)) * (80 - spine - 1)    // right page, edge-on, then left
            c.setFillColor(C.brickNew)
            c.fill(CGRect(x: w > 0 ? spine + 1 : spine - 1 + w, y: top - 1, width: abs(w), height: h))
        }
        c.setFillColor(C.clay)                                     // hands on the covers
        c.fill(CGRect(x: 21, y: top + 6, width: 10, height: 10))
        c.fill(CGRect(x: 77, y: top + 6, width: 10, height: 10))
    }

    /// Magnifying glass, drawn in right-arm space: a handle out of the hand and a square lens.
    private static func drawMagnifier(_ c: CGContext, _ t: Double) {
        c.setFillColor(C.wood)
        c.fill(CGRect(x: 104, y: 29, width: 16, height: 8))
        let lens = CGRect(x: 118, y: 18, width: 30, height: 30), r: CGFloat = 5
        c.setFillColor(C.sweat.copy(alpha: 0.35)!)
        c.fill(lens.insetBy(dx: r, dy: r))
        c.setFillColor(C.steel)
        c.fill(CGRect(x: lens.minX + r, y: lens.minY, width: lens.width - 2 * r, height: r))
        c.fill(CGRect(x: lens.minX + r, y: lens.maxY - r, width: lens.width - 2 * r, height: r))
        c.fill(CGRect(x: lens.minX, y: lens.minY + r, width: r, height: lens.height - 2 * r))
        c.fill(CGRect(x: lens.maxX - r, y: lens.minY + r, width: r, height: lens.height - 2 * r))
        if fmod(t, 2.2) < 0.3 {                                    // a glint now and then
            c.setFillColor(C.paper)
            c.fill(CGRect(x: lens.minX + r + 3, y: lens.minY + r + 3, width: 5, height: 5))
        }
        c.setFillColor(C.clay)                                     // the hand, on top of the handle
        c.fill(G.rArm)
    }

    /// A little monitor on the ground to the right, with commands being typed and output scrolling.
    private static func drawScreen(_ c: CGContext, _ t: Double) {
        let frame = CGRect(x: 122, y: 44, width: 46, height: 36)
        c.setFillColor(C.steelDark)
        c.fill(frame)
        c.fill(CGRect(x: frame.midX - 4, y: frame.maxY, width: 8, height: G.ground - frame.maxY))
        c.fill(CGRect(x: frame.midX - 10, y: G.ground - 2, width: 20, height: 2))
        let screen = frame.insetBy(dx: 3, dy: 3)
        c.setFillColor(C.ink)
        c.fill(screen)
        // Lines appear one by one: a prompt and a command, then a line or two of output.
        let green = rgb(0x8BD17C)
        let lines: [(prompt: Bool, width: CGFloat)] = [(true, 22), (false, 30), (false, 18), (true, 26), (false, 33), (true, 14)]
        let step = 0.45
        let shown = Int(t / step)
        let rows = 4
        let first = max(0, shown - rows + 1)
        for (row, i) in (first...shown).enumerated() {
            let l = lines[i % lines.count]
            let y = screen.minY + 3 + CGFloat(row) * 7
            var x = screen.minX + 3
            let typed = i == shown ? CGFloat(seg(t - Double(i) * step, 0, step * 0.8)) : 1
            if l.prompt {
                c.setFillColor(C.clay)
                c.fill(CGRect(x: x, y: y, width: 3, height: 4))
                x += 5
            }
            let w = min(l.width, screen.maxX - 3 - x) * (l.prompt ? typed : 1)
            c.setFillColor(l.prompt ? C.paper : green.copy(alpha: 0.8)!)
            c.fill(CGRect(x: x, y: y, width: w, height: 4))
            if i == shown && fmod(t, 0.5) < 0.3 {                    // blinking cursor
                c.setFillColor(C.paper)
                c.fill(CGRect(x: x + w + 1, y: y, width: 3, height: 4))
            }
        }
    }

    /// Thought bubbles rising to a cloud with "..." filling in.
    private static func drawThought(_ c: CGContext, _ t: Double) {
        c.setFillColor(C.paper)
        c.fill(CGRect(x: 103, y: 6, width: 3, height: 3))
        c.fill(CGRect(x: 108, y: -1, width: 4, height: 4))
        let cloud = CGRect(x: 114, y: -20, width: 30, height: 15)
        c.fill(cloud.insetBy(dx: 0, dy: 3))
        c.fill(cloud.insetBy(dx: 3, dy: 0))
        let lit = Int(t / 0.4) % 4
        for i in 0..<3 {
            c.setFillColor(i < lit ? C.eye : C.steel)
            c.fill(CGRect(x: cloud.minX + 6 + CGFloat(i) * 7, y: cloud.midY - 2, width: 4, height: 4))
        }
    }

    /// A little helper mascot hammering away beside the big one.
    private static func drawHelper(_ c: CGContext, _ t: Double) {
        let k: CGFloat = 0.45
        c.saveGState()
        c.translateBy(x: 126, y: G.ground * (1 - k))
        c.scaleBy(x: k, y: k)
        drawMascot(c, workingPose(t * 1.2), prop: drawHammer)
        c.restoreGState()
    }

    /// Two bursts of coloured sparkles fanning up from the head and falling, for a win.
    private static func drawSparkles(_ c: CGContext, _ t: Double) {
        for burst in 0..<2 {
            let bt = t - Double(burst) * 0.9
            guard bt >= 0, bt < 1.4 else { continue }
            var rng = LCG(burst + 7)
            let fade = CGFloat(1 - seg(bt, 0.9, 1.4))
            for i in 0..<12 {
                let ang = -Double.pi * (0.08 + 0.84 * rng.next())   // a fan upwards
                let v = 70 + 70 * rng.next()
                let x = G.body.midX + cos(ang) * v * bt
                let y = 8 + sin(ang) * v * bt + 130 * bt * bt
                c.setFillColor(C.confetti[i % C.confetti.count].copy(alpha: fade)!)
                c.fill(CGRect(x: x - 2.5, y: y - 2.5, width: 5, height: 5))
            }
        }
    }

    // MARK: More costumes

    /// A pixel globe held up in the right hand, its continents rolling past.
    private static func drawGlobe(_ c: CGContext, _ t: Double) {
        let cx: CGFloat = 130, cy: CGFloat = 20, r: CGFloat = 13
        c.setFillColor(C.steel)                                    // the stand, out of the hand
        c.fill(CGRect(x: 104, y: 33, width: 26, height: 4))
        c.fill(CGRect(x: cx - 2, y: cy + r - 2, width: 4, height: 4))
        var rows: [CGRect] = []                                    // the disc, in 2-unit rows
        var y = -r
        while y < r {
            let half = (sqrt(max(0, r * r - (y + 1) * (y + 1))) / 2).rounded() * 2
            rows.append(CGRect(x: cx - half, y: cy + y, width: 2 * half, height: 2.2))
            y += 2
        }
        c.saveGState()
        c.setFillColor(C.sweat)
        c.beginPath(); c.addRects(rows); c.fillPath()
        c.clip(to: rows)
        let land: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(0, -8, 8, 6), (4, -2, 12, 6), (8, 4, 6, 6),
                                                           (24, -6, 10, 4), (26, -2, 6, 10), (38, 2, 8, 6)]
        let span: CGFloat = 52, shift = CGFloat(fmod(t * 12, Double(span)))
        c.setFillColor(rgb(0x8BD17C))
        for (lx, ly, w, h) in land {
            for k in [0, -span] {
                c.fill(CGRect(x: cx - r + fmod2(lx + shift, span) + k, y: cy + ly, width: w, height: h))
            }
        }
        c.restoreGState()
        c.setFillColor(C.paper)                                    // a shine
        c.fill(CGRect(x: cx - 7, y: cy - 8, width: 3, height: 3))
        c.setFillColor(C.clay)                                     // the hand, on the stand
        c.fill(G.rArm)
    }

    private static func fmod2(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        let r = a.truncatingRemainder(dividingBy: b); return r < 0 ? r + b : r
    }

    /// A pencil in the (reaching) right hand, drawn in arm space.
    private static func drawPencil(_ c: CGContext) {
        c.setFillColor(C.gold)
        c.fill(CGRect(x: 114, y: 30, width: 22, height: 5))
        c.setFillColor(C.ribbon)                                   // eraser
        c.fill(CGRect(x: 110, y: 30, width: 4, height: 5))
        c.setFillColor(C.paper)                                    // sharpened wood
        c.fill(CGRect(x: 136, y: 30.5, width: 4, height: 4))
        c.setFillColor(C.ink)                                      // lead
        c.fill(CGRect(x: 140, y: 31.5, width: 2.5, height: 2))
        c.setFillColor(C.clay)                                     // the arm, from the body's edge out
        c.fill(CGRect(x: G.body.maxX - 3, y: G.rArm.minY, width: G.rArm.maxX + 11 - (G.body.maxX - 3), height: G.rArm.height))
    }

    /// The sheet being written: lines appear one at a time, then a fresh page.
    private static func drawPaper(_ c: CGContext, _ t: Double) {
        let sheet = CGRect(x: 136, y: 46, width: 40, height: G.ground - 46)
        c.setFillColor(C.paper)
        c.fill(sheet)
        c.setFillColor(C.brick)                                    // folded corner
        c.fill(CGRect(x: sheet.maxX - 7, y: sheet.minY, width: 7, height: 7))
        let lengths: [CGFloat] = [26, 30, 18, 28, 22]
        let per = 1.2, written = fmod(t, per * Double(lengths.count + 1))
        c.setFillColor(C.steelDark)
        for (i, len) in lengths.enumerated() {
            let k = CGFloat(seg(written, Double(i) * per, Double(i + 1) * per))
            guard k > 0 else { break }
            c.fill(CGRect(x: sheet.minX + 5, y: sheet.minY + 9 + CGFloat(i) * 6, width: len * k, height: 2))
        }
    }

    /// A clipboard held in front, items ticked off one by one (body space, like the book).
    private static func drawClipboard(_ c: CGContext, _ t: Double) {
        c.setFillColor(C.wood)
        c.fill(CGRect(x: 30, y: 30, width: 48, height: 29))
        c.setFillColor(C.paper)
        c.fill(CGRect(x: 33, y: 34, width: 42, height: 22))
        c.setFillColor(C.steel)                                    // the clip
        c.fill(CGRect(x: 46, y: 27, width: 16, height: 6))
        let done = Int(fmod(t, 3.6) / 0.9)                         // 0...3 ticked, then a new list
        let lengths: [CGFloat] = [24, 18, 22]
        for i in 0..<3 {
            let y = 37 + CGFloat(i) * 6.5
            c.setFillColor(i < done ? rgb(0x8BD17C) : C.steelDark)
            c.fill(CGRect(x: 36, y: y, width: 5, height: 5))
            c.setFillColor(i < done ? C.steel : C.steelDark)
            c.fill(CGRect(x: 44, y: y + 1.7, width: lengths[i], height: 1.6))
        }
        c.setFillColor(C.clay)                                     // hands on the sides
        c.fill(CGRect(x: 24, y: 40, width: 10, height: 10))
        c.fill(CGRect(x: 74, y: 40, width: 10, height: 10))
    }

    /// A plug in the right hand (arm space) with its cable trailing down.
    private static func drawPlug(_ c: CGContext) {
        c.setFillColor(C.flagDark)                                 // cable
        c.fill(CGRect(x: 101, y: 38, width: 3, height: 14))
        c.setFillColor(C.steel)
        c.fill(CGRect(x: 105, y: 27, width: 11, height: 12))
        c.setFillColor(C.steelDark)                                // prongs
        c.fill(CGRect(x: 116, y: 29, width: 6, height: 2.5))
        c.fill(CGRect(x: 116, y: 34.5, width: 6, height: 2.5))
        c.setFillColor(C.clay)
        c.fill(G.rArm)
    }

    /// The socket the plug goes into: its light turns green, with a spark, while plugged in.
    private static func drawSocket(_ c: CGContext, _ t: Double) {
        let u = fmod(t, plugPeriod)
        let plugged = u > 0.6 && u < 1.45
        let plate = CGRect(x: 128, y: 22, width: 16, height: 22)
        c.setFillColor(C.paper)
        c.fill(plate)
        c.setFillColor(C.ink)
        c.fill(CGRect(x: 130, y: 28.5, width: 5, height: 3.5))
        c.fill(CGRect(x: 130, y: 34, width: 5, height: 3.5))
        c.setFillColor(plugged ? rgb(0x8BD17C) : C.steelDark)     // status light
        c.fill(CGRect(x: 138, y: 25, width: 4, height: 4))
        c.setFillColor(C.steelDark)                                // its cable down to the ground
        c.fill(CGRect(x: 134.5, y: plate.maxY, width: 3, height: G.ground - plate.maxY))
        if u > 0.6 && u < 0.85 {                                   // the spark as it clicks in
            var rng = LCG(Int(t / plugPeriod))
            for _ in 0..<5 {
                let a = rng.next() * 2 * .pi, d = 8 + 10 * seg(u, 0.6, 0.85)
                c.setFillColor(C.gold)
                c.fill(CGRect(x: 129 + cos(a) * d, y: 33 + sin(a) * d, width: 3, height: 3))
            }
        }
    }

    private static let blockColors: [CGColor] = [0x6A9BCC, 0x8BD17C, 0xF2C14E, 0xA98BD9, 0xE07BA8, 0xF4F1EA].map(rgb)

    /// The block being carried, in the hand (arm space), while the arm is up.
    private static func drawCarriedBlock(_ t: Double) -> (CGContext) -> Void {
        { c in
            let u = fmod(t, blockPeriod)
            if u < 0.55 {
                c.setFillColor(blockColors[Int(t / blockPeriod) % blockColors.count])
                c.fill(CGRect(x: 108, y: 9, width: 18, height: 14))
            }
            c.setFillColor(C.clay)
            c.fill(CGRect(x: G.body.maxX - 3, y: G.rArm.minY, width: G.rArm.maxX + 6 - (G.body.maxX - 3), height: G.rArm.height))
        }
    }

    /// The tower, one block per lift; it starts again after seven.
    private static func drawTower(_ c: CGContext, _ t: Double) {
        let placed = t < 0.55 ? 0 : Int((t - 0.55) / blockPeriod) + 1
        let n = placed % 8
        for i in 0..<n {
            var y = G.ground - CGFloat(i + 1) * 11
            if i == n - 1 {                                        // the newest one drops into place
                let at = 0.55 + Double(placed - 1) * blockPeriod
                let k = clamp01((t - at) / 0.15)
                y -= CGFloat(10 * (1 - k) * (1 - k))
            }
            c.setFillColor(blockColors[(placed - n + i) % blockColors.count])
            c.fill(CGRect(x: 134 + (i % 2 == 0 ? 0 : 2), y: y, width: 16, height: 10))
        }
    }

    /// Compacting: sheets of paper fly in from the right and shrink into the mascot.
    private static func drawPapersIn(_ c: CGContext, _ t: Double) {
        for i in 0..<3 {
            let k = fmod(t / 1.4 + Double(i) / 3, 1)
            let x = 190 - 120 * CGFloat(power2InOut(k)), y = 30 - CGFloat(18 * sin(.pi * k))
            let sz = CGFloat(1 - 0.7 * k)
            c.setFillColor(C.paper.copy(alpha: CGFloat(min(1, 4 * (1 - k))))!)
            c.fill(CGRect(x: x, y: y, width: 10 * sz, height: 13 * sz))
            c.setFillColor(C.steelDark.copy(alpha: CGFloat(min(1, 4 * (1 - k))))!)
            c.fill(CGRect(x: x + 2 * sz, y: y + 4 * sz, width: 6 * sz, height: 1.3))
            c.fill(CGRect(x: x + 2 * sz, y: y + 7 * sz, width: 5 * sz, height: 1.3))
        }
    }

    /// A mug of coffee in the right hand (arm space), steam curling up.
    private static func drawMug(_ t: Double) -> (CGContext) -> Void {
        { c in
            c.setFillColor(C.paper)
            c.fill(CGRect(x: 105, y: 22, width: 14, height: 16))
            c.setFillColor(C.wood)                                 // the coffee
            c.fill(CGRect(x: 106.5, y: 23, width: 11, height: 3))
            c.setFillColor(C.clay)                                 // a stripe in the mascot's colour
            c.fill(CGRect(x: 105, y: 30, width: 14, height: 3))
            for i in 0..<3 {
                let k = fmod(t / 1.8 + Double(i) / 3, 1)
                let x = 110 + CGFloat(3 * sin(k * 6 + Double(i))), y = 20 - CGFloat(18 * k)
                c.setFillColor(CGColor(gray: 1, alpha: CGFloat(0.55 * (1 - k))))
                c.fill(CGRect(x: x, y: y, width: 3, height: 3))
            }
            c.setFillColor(C.clay)
            c.fill(CGRect(x: G.rArm.minX, y: G.rArm.minY + 4, width: G.rArm.width - 4, height: G.rArm.height - 6))
        }
    }

    /// A phone in the right hand (arm space): a lit screen, and signal arcs pulsing above it.
    /// `loud`: bigger, brighter arcs, for the moment Remote Control comes on.
    private static func drawPhone(_ t: Double, loud: Bool) -> (CGContext) -> Void {
        { c in
            let x: CGFloat = 100, y: CGFloat = 2, w: CGFloat = 17, h: CGFloat = 28
            c.setFillColor(C.steel)                                    // the case
            c.fill(CGRect(x: x, y: y, width: w, height: h))
            c.setFillColor(C.ink)                                      // the screen
            c.fill(CGRect(x: x + 3, y: y + 3, width: w - 6, height: h - 8))
            c.setFillColor(C.clay)                                     // Claude, on the screen, saying something
            c.fill(CGRect(x: x + 5, y: y + 6, width: 7, height: 7))
            if fmod(t, 1.2) < 0.8 { c.fill(CGRect(x: x + 5, y: y + 15, width: 4, height: 3)) }
            // Signal: three arcs over the phone, lighting up from the inside out.
            let cx = x + w / 2, u: CGFloat = 3.5
            for i in 0..<3 {
                let phase = sin(t * (loud ? 7 : 3.5) - Double(i) * 0.9)
                let a = CGFloat((loud ? 0.6 : 0.35) + (loud ? 0.4 : 0.65) * max(0, phase))
                c.setFillColor(CGColor(gray: 1, alpha: a))
                let half = CGFloat(i + 1) * 1.5 * u, top = y - 5 - CGFloat(i) * 1.7 * u
                c.fill(CGRect(x: cx - half + u, y: top, width: 2 * half - 2 * u, height: u))
                c.fill(CGRect(x: cx - half, y: top + u, width: u, height: u))
                c.fill(CGRect(x: cx + half - u, y: top + u, width: u, height: u))
            }
            c.setFillColor(C.clay)                                     // the hand, over the bottom of the case (clear of the eye)
            c.fill(CGRect(x: G.rArm.minX + 11, y: G.rArm.minY + 4, width: 8, height: G.rArm.height - 6))
        }
    }

    /// A tiny phone with a blinking signal dot (in points, top-left at `p`): Remote Control is on.
    private static func drawPhoneBadge(_ c: CGContext, at p: CGPoint, t: Double) {
        let u: CGFloat = 1.5
        c.setFillColor(C.steel)
        c.fill(CGRect(x: p.x, y: p.y + 2 * u, width: 4 * u, height: 6 * u))
        c.setFillColor(C.ink)
        c.fill(CGRect(x: p.x + u, y: p.y + 3 * u, width: 2 * u, height: 3 * u))
        let a = CGFloat(0.35 + 0.65 * max(0, sin(t * 4)))
        c.setFillColor(CGColor(gray: 1, alpha: a))
        c.fill(CGRect(x: p.x + 5 * u, y: p.y + u, width: u, height: u))
        c.fill(CGRect(x: p.x + 6 * u, y: p.y, width: u, height: u))
    }

    // MARK: More reactions

    /// Pushed: a little rocket lifts off from the ground on the right and flies off the top.
    private static func drawRocket(_ c: CGContext, _ t: Double) {
        let rise = power3In(seg(t, 0.35, 2.0))
        let x: CGFloat = 150, bottom = G.ground - 2 - CGFloat(260 * rise)
        let shake = t < 0.35 ? CGFloat(sin(t * 80)) : 0
        // Smoke puffs left behind on the way up.
        for i in 0..<6 {
            let at = 0.35 + Double(i) * 0.12
            guard t > at else { continue }
            let age = t - at, y = G.ground - 2 - CGFloat(260 * power3In(seg(at, 0.35, 2.0)))
            let sz = CGFloat(4 + 10 * min(1, age))
            c.setFillColor(CGColor(gray: 1, alpha: CGFloat(max(0, 0.4 - 0.3 * age))))
            c.fill(CGRect(x: x + 5 - sz / 2, y: y - sz / 2 + 4, width: sz, height: sz))
        }
        c.saveGState()
        c.translateBy(x: x + shake, y: bottom)
        // Flame (below the rocket), flickering.
        let flame = CGFloat(5 + 4 * abs(sin(t * 40)))
        c.setFillColor(C.gold)
        c.fill(CGRect(x: 2, y: 0, width: 6, height: flame + 2))
        c.setFillColor(C.clay)
        c.fill(CGRect(x: 3.5, y: 0, width: 3, height: flame))
        // Body, nose, window and fins.
        c.setFillColor(C.paper)
        c.fill(CGRect(x: 0, y: -24, width: 10, height: 24))
        c.fill(CGRect(x: 2, y: -28, width: 6, height: 4))
        c.setFillColor(C.clay)
        c.fill(CGRect(x: 3.5, y: -31, width: 3, height: 3))
        c.fill(CGRect(x: -4, y: -8, width: 4, height: 8))
        c.fill(CGRect(x: 10, y: -8, width: 4, height: 8))
        c.setFillColor(C.sweat)
        c.fill(CGRect(x: 2.5, y: -19, width: 5, height: 5))
        c.restoreGState()
    }

    /// A commit streak: fireworks bursting across the sky.
    private static func drawFireworks(_ c: CGContext, _ t: Double) {
        let bursts: [(x: CGFloat, y: CGFloat, at: Double, color: Int)] = [(132, 2, 0, 0), (178, 12, 0.5, 2), (156, -8, 1.0, 4), (196, -4, 1.6, 1)]
        for (bi, b) in bursts.enumerated() {
            let bt = t - b.at
            guard bt > 0 else { continue }
            if bt < 0.3 {                                          // the shell rising
                let y = G.ground - (G.ground - b.y) * CGFloat(power2Out(bt / 0.3))
                c.setFillColor(C.paper)
                c.fill(CGRect(x: b.x - 1.5, y: y, width: 3, height: 5))
                continue
            }
            let k = bt - 0.3
            guard k < 1.1 else { continue }
            let fade = CGFloat(1 - seg(k, 0.5, 1.1))
            let color = C.confetti[b.color % C.confetti.count]
            for i in 0..<12 {
                let a = Double(i) / 12 * 2 * .pi + Double(bi)
                let d = 26 * power2Out(min(1, k / 0.7))
                let x = b.x + CGFloat(cos(a) * d), y = b.y + CGFloat(sin(a) * d + 14 * k * k)
                c.setFillColor(color.copy(alpha: fade)!)
                c.fill(CGRect(x: x - 1.75, y: y - 1.75, width: 3.5, height: 3.5))
            }
        }
    }

    /// A droopy nightcap with a pompom, drawn in body space on top of the head.
    private static func drawNightcap(_ c: CGContext) {
        let cap = rgb(0x5B6FD1)
        c.setFillColor(cap)
        c.fill(CGRect(x: 20, y: -8, width: 66, height: 6))
        c.fill(CGRect(x: 32, y: -12, width: 54, height: 5))
        c.fill(CGRect(x: 46, y: -16, width: 46, height: 5))
        c.fill(CGRect(x: 86, y: -16, width: 12, height: 6))            // the tip flops over...
        c.fill(CGRect(x: 96, y: -12, width: 7, height: 8))             // ...and down the side
        c.setFillColor(C.paper)
        c.fill(CGRect(x: 12, y: -3, width: 84, height: 5))             // the cuff
        c.fill(CGRect(x: 97, y: -5, width: 10, height: 9))             // pompom
    }

    /// A right arm raised from the shoulder above the head (body space): `angle` tilts it from
    /// straight up (positive leans right), `lift` 0...1 raises it.
    private static func drawRaisedArm(angle: Double, lift: Double) -> (CGContext) -> Void {
        { c in
            guard lift > 0.05 else { return }        // lowered: the normal arm is back
            c.saveGState()
            c.translateBy(x: G.body.maxX - 4, y: 30)
            c.rotate(by: rad(CGFloat(angle * lift + 90 * (1 - lift))))   // from out to the side, up
            c.setFillColor(C.clay)
            c.fill(CGRect(x: -6, y: -32, width: 12, height: 32))
            c.fill(CGRect(x: -8, y: -38, width: 16, height: 12))              // the hand
            c.restoreGState()
        }
    }

    /// Draws the mascot reacting to something (the reaction decides the pose and effects).
    private static func drawReaction(_ c: CGContext, _ r: Reaction, compact: Bool, x: CGFloat = 0) {
        var p: Pose
        switch r.kind {
        case .oops:
            p = oopsPose(r.t); p.gx = x
            drawMascot(c, p)
            if r.t < 1.4 { drawSweat(c, r.t, x: x) }
        case .denied:
            p = deniedPose(r.t); p.gx = x
            drawMascot(c, p)
        case .push:
            if !compact { drawRocket(c, r.t) }
            p = cheerPose(r.t); p.gx = x
            drawMascot(c, p, bodyProp: drawRaisedArm(angle: 30, lift: power2Out(seg(r.t, 0, 0.2))))
        case .streak:
            if !compact { drawFireworks(c, r.t) }
            drawSparkles(c, r.t)
            p = happyPose(r.t); p.gx = x
            drawMascot(c, p)
        case .hello, .bye:
            p = wavePose(r.t, bye: r.kind == .bye); p.gx = x
            let up = power2Out(seg(r.t, 0, 0.25)) * (1 - power2InOut(seg(r.t, 2.0, 2.4)))
            drawMascot(c, p, bodyProp: drawRaisedArm(angle: 12 + 22 * sin(r.t * 11), lift: up))
        case .commit, .tests:
            drawSparkles(c, r.t)
            p = happyPose(r.t); p.gx = x
            drawMascot(c, p)
        case .sixSeven:
            p = sixSevenPose(r.t); p.gx = x
            drawMascot(c, p)
            if !compact { drawSixSevenDigits(c, p, r.t) }
        }
    }

    /// A pixel "6" over the left hand and "7" over the right, riding up and down with them.
    private static func drawSixSevenDigits(_ c: CGContext, _ p: Pose, _ t: Double) {
        let glyphs = [["###", "#..", "###", "#.#", "###"], ["###", "..#", ".#.", ".#.", ".#."]]
        let pop = power2Out(seg(t, 0.1, 0.35)) * (1 - power2InOut(seg(t, 2.6, 2.9)))
        guard pop > 0.05 else { return }
        let u: CGFloat = 4.5 * CGFloat(pop)                     // pops in from nothing
        c.saveGState()
        c.setFillColor(CGColor(gray: 1, alpha: CGFloat(pop)))
        for (i, g) in glyphs.enumerated() {
            let arm = i == 0 ? p.lArm : p.rArm
            let hand = i == 0 ? G.lArm : G.rArm
            let cx = p.gx + hand.midX + arm.dx + (i == 0 ? -3 : 3)
            let top = p.gy + hand.minY + arm.dy - 5 * u - 3
            for (r, row) in g.enumerated() {
                for (col, ch) in row.enumerated() where ch == "#" {
                    c.fill(CGRect(x: cx - 1.5 * u + CGFloat(col) * u, y: top + CGFloat(r) * u, width: u + 0.4, height: u + 0.4))
                }
            }
        }
        c.restoreGState()
    }

    /// Set for each frame from the scene: drawMascot adds the nightcap when it's late.
    static var nightcap = false

    /// The left end of the bar, where the big mascot stands: holding here unpins it.
    static let mascotZone: CGFloat = 70

    /// A little pixel pushpin: red head, silver needle (in points, top-left at `p`).
    private static func drawPinBadge(_ c: CGContext, at p: CGPoint) {
        let u: CGFloat = 1.5
        let head = [".###.", "#####", "#####", ".###.", "#####"]
        c.setFillColor(rgb(0xE8665C))
        for (r, row) in head.enumerated() {
            for (col, ch) in row.enumerated() where ch == "#" {
                c.fill(CGRect(x: p.x + CGFloat(col) * u, y: p.y + CGFloat(r) * u, width: u + 0.1, height: u + 0.1))
            }
        }
        c.setFillColor(C.steel)
        c.fill(CGRect(x: p.x + 2 * u, y: p.y + 5 * u, width: u, height: 4 * u))
    }

    // MARK: Buddies (other running sessions)

    private static let buddySlot: CGFloat = 32
    private static let buddyScale: CGFloat = 0.2
    /// A buddy waiting for your next prompt stays awake this long, then naps until you get back to it.
    private static let buddyNapAfter: Double = 45
    /// Where each buddy was last drawn, so a tap can find it.
    private(set) static var buddyHits: [(id: String, minX: CGFloat, maxX: CGFloat)] = []

    static func buddiesWidth(_ n: Int) -> CGFloat { n == 0 ? 0 : CGFloat(n) * buddySlot + 10 }

    static func buddy(at x: CGFloat) -> String? {
        buddyHits.first { x >= $0.minX && x < $0.maxX }?.id
    }

    private static func drawBuddies(_ c: CGContext, bounds: CGRect, _ buddies: [Buddy], rightInset: CGFloat) {
        buddyHits = []
        guard !buddies.isEmpty else { return }
        let start = bounds.maxX - rightInset - 4 - CGFloat(buddies.count) * buddySlot
        c.setFillColor(CGColor(gray: 1, alpha: 0.15))
        c.fill(CGRect(x: start - 5, y: bounds.minY + 5, width: 1, height: bounds.height - 10))
        let s = buddyScale
        for (i, b) in buddies.enumerated() {
            let x = start + CGFloat(i) * buddySlot
            buddyHits.append((b.id, x, x + buddySlot))
            c.saveGState()
            c.clip(to: CGRect(x: x, y: bounds.minY, width: buddySlot, height: bounds.height))
            c.translateBy(x: x + 2, y: bounds.maxY - 3 - G.ground * s)
            c.scaleBy(x: s, y: s)
            C.clay = SessionColor.cg(b.color)
            defer { C.clay = SessionColor.cg(0) }
            let t = b.t
            if let r = b.reaction {
                drawReaction(c, r, compact: true)
            } else {
                switch b.mood {
                case .working:
                    drawMascot(c, workingPose(t), prop: drawHammer)
                case .waiting:
                    drawMascot(c, waitingPose(t))
                    drawBubble(c, t)
                case .done:
                    var p = t < 3 ? happyPose(t) : Pose()
                    if t >= 3 { p.eyes = .happy; breathe(&p, t) }
                    drawMascot(c, p)
                case .idle:
                    if b.remote {                  // Remote Control on: stays up, phone in hand
                        var p = Pose()
                        breathe(&p, t); blink(&p, t)
                        glanceAtPhone(&p, t)
                        drawMascot(c, p, prop: drawPhone(t, loud: false))
                    } else if t < buddyNapAfter {  // just finished with you: still awake
                        var p = Pose()
                        breathe(&p, t); blink(&p, t)
                        drawMascot(c, p)
                    } else {                       // left waiting a while: dozes off
                        let nt = t - buddyNapAfter
                        drawMascot(c, napPose(nt))
                        drawSnooze(c, nt, x: -6, size: 1.8)
                    }
                }
            }
            c.restoreGState()
            // The badge, unless it's already holding the phone.
            if b.remote && (b.mood != .idle || b.reaction != nil) { drawPhoneBadge(c, at: CGPoint(x: x + buddySlot - 9, y: bounds.minY + 2), t: CACurrentMediaTime()) }
        }
    }

    // MARK: Text

    static var workingTitleWidth: CGFloat = 82

    private static func drawText(_ sc: Scene, x: CGFloat, maxX: CGFloat, bounds: CGRect) {
        let title = NSAttributedString(string: sc.title, attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: NSColor.white,
        ])
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        let sub = NSAttributedString(string: sc.subtitle, attributes: [
            .paragraphStyle: para,
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor(white: 1, alpha: 0.6),
        ])
        let th = title.size().height
        let y = bounds.midY - th / 2
        title.draw(at: NSPoint(x: x, y: y))
        // While working, the subtitle sits after a fixed column (wide enough for the longest
        // spinner verb plus "..."), so it doesn't jump as the words and dots change.
        let titleCol = sc.mood == .working && !(sc.hot && sc.tool == .build) && sc.compaction == nil ? workingTitleWidth : title.size().width
        let subX = x + titleCol + 10
        sub.draw(with: NSRect(x: subX, y: y + (th - sub.size().height) / 2 + 0.5, width: max(0, maxX - subX), height: sub.size().height),
                 options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// A small fixed-seed random sequence, so each snowflake keeps its own path from frame to frame.
private struct SnowRNG {
    var s: UInt64
    init(_ seed: Int) { s = UInt64(truncatingIfNeeded: seed &* 2654435761 &+ 1013904223) | 1 }
    mutating func next() -> Double {
        s = s &* 6364136223846793005 &+ 1442695040888963407
        return Double((s >> 33) & 0xFFFFFF) / Double(0xFFFFFF)
    }
}
