import Cocoa

/// A pixel coder on the right end of the Status page, from @stsak19's fork (who drew themself):
/// black messy hair, black hoodie, white sneakers and a brown backpack. He sits on a chair, pulls a laptop out of the backpack,
/// opens it and codes. He types along when you type (the same key timing the emoji eyes use),
/// and now and then on his own so he never looks frozen.
/// Drawn in view points like the tree and the snow: one pixel = 1 pt = 2 screen pixels.
enum Me {
    /// Off by default (he takes room on the bar); turned on from the menu bar icon ("Pixel coder").
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "coder") as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: "coder") }
    }
    /// Room kept on the right of the Status page for him and his chair.
    static let room: CGFloat = 40
    /// Mid-reaction or still unpacking the laptop: the bar should draw smoothly for a moment.
    static var busy: Bool {
        let t = clock()
        if let r = reaction, t - r.start < r.kind.duration { return true }
        return start.map { t - $0 < 2 } ?? false
    }
    /// The right edge he keeps clear of: the bar's end, or in winter the Christmas tree in the corner.
    static func right(_ bounds: CGRect) -> CGFloat { bounds.maxX - (Renderer.isWinter ? Renderer.treeRoom : 0) }
    /// Where his time comes from (swappable to render screenshots frame by frame).
    static var clock: () -> Double = { CACurrentMediaTime() }

    private static func rgb(_ v: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255, alpha: a)
    }

    // Lifted a little from true black so he shows up on the black Touch Bar.
    private static let palette: [Character: CGColor] = [
        "H": rgb(0x2E2523), "h": rgb(0x5C4943),            // hair, highlight
        "S": rgb(0xF0B07C), "s": rgb(0xD08C5C),            // skin, shadow
        "E": rgb(0x0E0E0E), "y": rgb(0x17110F),            // eyes, brows
        "m": rgb(0x8A4A3A),                                // mouth
        "R": rgb(0xE39A68),                                // ear
        "B": rgb(0x3B3B42), "b": rgb(0x2A2A30),            // hoodie, shadow
        "w": rgb(0xEDEDED),                                // hoodie strings
        "P": rgb(0x2C2C33), "p": rgb(0x222228),            // trousers
        "W": rgb(0xF4F4F4), "g": rgb(0xB9B9B9),            // sneakers, soles
        "K": rgb(0x9A6438), "k": rgb(0x6A4122),            // backpack
        "C": rgb(0x7A7F89), "c": rgb(0x50545C),            // chair
    ]
    private static let laptop = rgb(0xC9CDD3), laptopDark = rgb(0x8C9098)
    private static let glow = rgb(0x9FD3FF)
    private static let sleeve = rgb(0x44444C), sleeveFar = rgb(0x2F2F36)
    private static let hand = rgb(0xF0B07C), handFar = rgb(0xD08C5C)
    private static let bits = [rgb(0x7BD88F), rgb(0xF2C14E), rgb(0x6FB7E8), rgb(0xD97757), rgb(0xC792EA)]

    // 28 x 30, facing left. Arms and the laptop are drawn on top, since they move.
    private static let chair = [
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        "............................",
        ".....................CC.....",
        ".....................CC.....",
        ".....................CCKKk..",
        ".....................CKKKKk.",
        ".....................KKkKKk.",
        ".....................KKKKKk.",
        ".....................KKkkKk.",
        ".....................KKKKKk.",
        ".....................KKKKKk.",
        ".....................CKKKk..",
        ".....................CC.....",
        ".........CCCCCCCCCCCCCC.....",
        ".........cccccccccccccc.....",
        "..........c..........c......",
        "..........c..........c......",
        "..........c..........c......",
        "..........c..........c......",
        "..........c..........c......",
        "..........c..........c......",
        ".........cc.........cc......",
        "............................",
    ]
    private static let body = [
        "..........H.HH.H.H..........",
        ".........HHHHHHHHHHH........",
        "........HHHHhHHHHhHHH.......",
        "........HHhHHHHHHHHHH.......",
        "........HHHSHHSHHHHHH.......",
        "........HSSSSSSSSHHHH.......",
        "........HyySSyySSHRHH.......",
        "........SEESSEESSSRSH.......",
        "........SEESSEESSSRSH.......",
        "........SSSSSSSSSSSH........",
        ".........SSSmSSSSSS.........",
        "..........sssssssbbBB.......",
        "...........BwBwBBBBBBB......",
        "...........BwBwBBBBBBb......",
        "...........BBBBBBBBBBb......",
        "...........BBBBBBBBBBb......",
        "...........BBBBBBBBBBb......",
        "....PPPPPPPPPPPPPPPPPb......",
        "....PPPPPPPPPPPPPPPPPp......",
        "....pPPpppppppppppppp.......",
        "....PPPP....................",
        "....PPPP....................",
        "....PPPP....................",
        "....PPPP....................",
        "....PPPP....................",
        "....PPPp....................",
        "..WWWWWW....................",
        ".WWWWWWW....................",
        ".ggggggg....................",
        "............................",
    ]

    // MARK: Taps

    enum Reaction: CaseIterable {
        case wave       // waves at you, smiling
        case stretch    // arms up, a big yawn
        case coffee     // a sip from a steaming mug
        case win        // fists up, a little burst of joy
        case bug        // found a bug: eyes squeezed shut, red sparks, a bug crawling up the screen
        case rage       // three or more quick taps: furious typing, code everywhere, steam
        case standUp    // shake him (slide a finger over him): he gets up, has a big stretch, sits back down

        static let single: [Reaction] = [.wave, .stretch, .coffee, .win, .bug]
        var duration: Double {
            switch self {
            case .wave: return 1.5
            case .stretch: return 1.7
            case .coffee: return 2.2
            case .win: return 1.5
            case .bug: return 1.7
            case .rage: return 2.6
            case .standUp: return 2.9
            }
        }
    }

    private static var reaction: (kind: Reaction, start: Double)?
    private static var lastKind: Reaction?
    private static var taps: [Double] = []

    /// Is this point (in the Status page's coordinates) on him or his chair?
    static func hit(_ p: CGPoint, bounds: CGRect) -> Bool {
        let r = right(bounds)
        return p.x >= r - room - 2 && p.x <= r
    }

    /// Shaken (a finger sliding over him): up he gets for a stretch.
    static func shake(at t: Double = CACurrentMediaTime()) {
        guard let s = start, t - s >= 1.9 else { return }
        if let r = reaction, r.kind == .standUp, t - r.start < r.kind.duration { return }
        reaction = (.standUp, t)
    }

    /// A tap on him: a random reaction (never the same twice running); three quick taps: rage typing.
    static func tap(at t: Double = CACurrentMediaTime()) {
        guard let s = start, t - s >= 1.9 else { return }     // busy getting the laptop out
        if let r = reaction, r.kind == .standUp, t - r.start < r.kind.duration { return }
        taps = taps.filter { t - $0 < 0.9 } + [t]
        if taps.count >= 3 {
            reaction = (.rage, t); lastKind = .rage; taps = []
            return
        }
        if let r = reaction, r.kind == .rage, t - r.start < r.kind.duration { return }
        let kind = Reaction.single.filter { $0 != lastKind }.randomElement() ?? .wave
        reaction = (kind, t); lastKind = kind
    }

    /// For screenshots: start a given reaction at a given time.
    static func react(_ kind: Reaction, at t: Double) { reaction = (kind, t); lastKind = kind }

    /// When he showed up: the laptop comes out of the backpack, then stays out. After the bar has
    /// been away (nothing drawn for a few seconds) he packs up, and takes it out again next time.
    private static var start: Double?
    private static var lastDraw = -100.0

    static func draw(_ c: CGContext, bounds: CGRect, scene: Scene, t: Double) {
        if start == nil || t - lastDraw > 3 { start = t; reaction = nil }
        lastDraw = t
        let u = t - (start ?? t)
        let ox = (right(bounds) - room + 4).rounded(), oy = bounds.maxY - 30
        func px(_ x: CGFloat, _ y: CGFloat, _ col: CGColor, w: CGFloat = 1, h: CGFloat = 1) {
            c.setFillColor(col)
            c.fill(CGRect(x: ox + x, y: oy + y, width: w, height: h))
        }
        func glyph(_ rows: [String], dy: CGFloat = 0, headRows: Int = 0) {
            for (r, row) in rows.enumerated() {
                let shift: CGFloat = r < headRows ? dy : 0
                for (col, ch) in row.enumerated() where ch != "." {
                    guard let colr = palette[ch] else { continue }
                    px(CGFloat(col), CGFloat(r) + shift, colr)
                }
            }
        }
        func limb(from a: CGPoint, to b: CGPoint, _ col: CGColor, _ handCol: CGColor) {
            let n = max(1, Int(max(abs(b.x - a.x), abs(b.y - a.y))))
            for i in 0...n {
                let k = CGFloat(i) / CGFloat(n)
                px((a.x + (b.x - a.x) * k).rounded(), (a.y + (b.y - a.y) * k).rounded(), col, w: 2, h: 2)
            }
            px(b.x.rounded() - 1, b.y.rounded(), handCol, w: 2, h: 2)
        }
        func ease(_ v: Double) -> CGFloat { let x = max(0, min(1, v)); return CGFloat(x * x * (3 - 2 * x)) }
        func mix(_ a: CGPoint, _ b: CGPoint, _ k: CGFloat) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
        }

        // A soft warm light behind him, so he stands apart from the rest of the bar.
        c.saveGState()
        c.clip(to: bounds)
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [rgb(0xFFC98A, 0.20), rgb(0xFFC98A, 0.07), rgb(0xFFC98A, 0)] as CFArray,
                              locations: [0, 0.55, 1]) {
            let mid = CGPoint(x: ox + 13, y: oy + 14)
            c.drawRadialGradient(g, startCenter: mid, startRadius: 0, endCenter: mid, endRadius: 21, options: [])
        }
        c.restoreGState()

        // The current reaction to a tap, and how far into it he is (r: seconds, inOut: 0...1...0).
        if let r = reaction, t - r.start >= r.kind.duration { reaction = nil }
        let react = reaction?.kind
        let r = reaction.map { t - $0.start } ?? 0
        let inOut: CGFloat = react.map { ease(r / 0.25) * (1 - ease((r - $0.duration + 0.3) / 0.3)) } ?? 0

        // Typing: when you type, or in little bursts of his own (a few seconds apart). Raging: flat out.
        let burst = fmod(u, 6.5)
        let raging = react == .rage
        let typing = raging || (react == nil && (scene.typing > 0.05 || (burst > 3.8 && burst < 5.6)))
        let fast = raging || scene.typing > 0.05
        let rate = raging ? 22.0 : fast ? 11.0 : 6.0
        let beat = Int(u * rate)

        // The laptop coming out: reach back (0-0.7s), carry it to the lap (0.7-1.4s), open (1.4-1.9s).
        let reach = ease(u / 0.7)
        let carry = ease((u - 0.7) / 0.7)
        let open = ease((u - 1.4) / 0.5)
        let settled = u >= 1.9

        // Head bobs while he types (hard while raging), and bounces for joy.
        var bob: CGFloat = settled && typing && (beat / (raging ? 1 : 3)) % 2 == 0 ? 1 : 0
        if react == .win { bob = Int(r / 0.18) % 2 == 0 ? 0 : 1 }

        // Shaken: standing up for a stretch (drawn on its own, then back to the chair).
        if react == .standUp, r > 0.25, r < 2.6 {
            drawStanding(px: { px($0, $1, $2, w: $3, h: $4) }, glyph: { glyph($0, dy: $1, headRows: $2) },
                         limb: { limb(from: $0, to: $1, $2, $3) }, r: r)
            return
        }

        let shoulder = CGPoint(x: 15, y: 12), farShoulder = CGPoint(x: 13, y: 13)
        let nearKeys = CGPoint(x: 10, y: 14), farKeys = CGPoint(x: 6, y: 14)
        let up: CGFloat = settled && typing && beat % 2 == 0 ? -1 : 0

        // Where the hands go for each reaction (blended in and out from the keyboard).
        var nearTo = CGPoint(x: nearKeys.x, y: nearKeys.y + up)
        var farTo = CGPoint(x: farKeys.x, y: farKeys.y - up)
        var armsBehindHead = false
        switch react {
        case .wave?:
            let sway: CGFloat = Int(r / 0.14) % 2 == 0 ? -1 : 1
            nearTo = mix(nearTo, CGPoint(x: 24 + sway, y: 4), inOut); armsBehindHead = true
        case .stretch?:
            nearTo = mix(nearTo, CGPoint(x: 25, y: 3), inOut)
            farTo = mix(farTo, CGPoint(x: 3, y: 4), inOut); armsBehindHead = true
        case .win?:
            let pump: CGFloat = Int(r / 0.18) % 2 == 0 ? 0 : 2
            nearTo = mix(nearTo, CGPoint(x: 24, y: 3 + pump), inOut)
            farTo = mix(farTo, CGPoint(x: 3, y: 4 + pump), inOut); armsBehindHead = true
        case .coffee?:
            let sip = ease((r - 0.35) / 0.35) * (1 - ease((r - 1.6) / 0.35))
            nearTo = mix(nearTo, mix(CGPoint(x: 11, y: 14), CGPoint(x: 10, y: 11), sip), inOut)
        default: break
        }

        glyph(chair)
        // Far arm, behind him: on the keyboard once the laptop is out.
        if u >= 1.4 { limb(from: farShoulder, to: farTo, sleeveFar, handFar) }
        // Arms thrown up go behind his big head.
        if armsBehindHead { limb(from: shoulder, to: nearTo, sleeve, hand) }
        glyph(body, dy: bob, headRows: 11)

        // Face.
        let skin = palette["S"]!, dark = palette["E"]!
        func clearEyes() { px(9, 7 + bob, skin, w: 2, h: 2); px(13, 7 + bob, skin, w: 2, h: 2) }
        switch react {
        case .wave?, .win?:                                    // happy ^ ^ and a smile
            clearEyes()
            for ex in [CGFloat(9), 13] { px(ex, 8 + bob, dark); px(ex + 1, 7 + bob, dark); px(ex + 2, 8 + bob, dark) }
            px(11, 10 + bob, skin); px(10, 10 + bob, dark, w: 4)
        case .stretch?:                                        // eyes shut, mouth wide open
            clearEyes()
            px(9, 8 + bob, dark, w: 2); px(13, 8 + bob, dark, w: 2)
            if inOut > 0.5 { px(11, 9 + bob, dark, w: 2, h: 2) }
        case .coffee?:                                         // eyes shut, content
            clearEyes()
            px(9, 8 + bob, dark, w: 2); px(13, 8 + bob, dark, w: 2)
        case .bug?:                                            // > <  and red sparks
            clearEyes()
            for (ex, d) in [(CGFloat(9), CGFloat(1)), (13, -1)] {
                px(ex + (d > 0 ? 0 : 1), 7 + bob, dark); px(ex + (d > 0 ? 1 : 0), 8 + bob, dark)
                px(ex + (d > 0 ? 0 : 1), 9 + bob, dark)
            }
            let red = rgb(0xFF4D4D)
            if Int(r / 0.12) % 3 != 0 {
                px(5, 2, red, h: 2); px(3, 4, red, w: 2); px(6, 0, red)
            }
        case .rage?:                                           // brows slammed down
            px(9, 7 + bob, palette["y"]!, w: 2); px(13, 7 + bob, palette["y"]!, w: 2)
            px(10, 10 + bob, dark, w: 3)
        default:
            if fmod(u, 3.7) < 0.13 {                           // blink every few seconds
                clearEyes()
                px(9, 8 + bob, dark, w: 2); px(13, 8 + bob, dark, w: 2)
            } else if settled {
                px(9, 7 + bob, rgb(0xFFFFFF, 0.85))           // a little glint from the screen
                px(13, 7 + bob, rgb(0xFFFFFF, 0.85))
            }
        }

        // The laptop.
        let lapY: CGFloat = 16
        if u < 0.7 {
            // still in the backpack: a corner pokes out of the top
            px(23, 10, laptop, w: 3); px(23, 11, laptopDark, w: 3)
        } else if u < 1.4 {
            // carried from the backpack (closed) to his lap
            let from = CGPoint(x: 20, y: 9), to = CGPoint(x: 2, y: lapY - 1)
            let x = from.x + (to.x - from.x) * carry, y = from.y + (to.y - from.y) * carry - 1.5 * sin(.pi * carry)
            px(x.rounded(), y.rounded(), laptop, w: 10); px(x.rounded(), y.rounded() + 1, laptopDark, w: 10)
        }
        if u >= 1.4 {
            px(2, lapY, laptopDark, w: 10)                 // base
            px(3, lapY - 1, laptop, w: 8)                  // keys
            // Lid: hinge at the far end, swinging up from lying flat to standing open.
            let ang = Double(open) * 1.75                  // radians from flat
            let len = 10.0
            let tip = CGPoint(x: 2 + CGFloat(len * cos(ang)), y: lapY - 1 - CGFloat(len * sin(ang)))
            let n = Int(len)
            let flicker: CGFloat = raging && beat % 3 == 0 ? 0.55 : 1
            for i in 0...n {
                let k = CGFloat(i) / CGFloat(n)
                let x = (2 + (tip.x - 2) * k).rounded(), y = (lapY - 1 + (tip.y - lapY + 1) * k).rounded()
                px(x, y, laptop)
                if open > 0.6 { px(x + 1, y, glow.copy(alpha: flicker * 0.9 * (open - 0.6) / 0.4) ?? glow) }   // the lit screen
            }
            // Found a bug: a little red one crawls up the screen.
            if react == .bug {
                let k = CGFloat(min(1, r / 1.4))
                let p = mix(CGPoint(x: 2, y: lapY - 2), tip, 0.15 + 0.75 * k)
                let leg: CGFloat = Int(r / 0.1) % 2 == 0 ? 0 : 1
                px(p.x.rounded() + 2, p.y.rounded(), rgb(0xE5484D), w: 2, h: 2)
                px(p.x.rounded() + 4, p.y.rounded() + leg, rgb(0x2A1B16))
            }
            // Screen light on his face.
            if open > 0.6 {
                let a = (fast ? 0.20 : 0.14) * (open - 0.6) / 0.4 * flicker
                c.setFillColor(glow.copy(alpha: a) ?? glow)
                c.fill(CGRect(x: ox + 8, y: oy + 5 + bob, width: 6, height: 6))
            }
        }

        // Near arm: reaching back, carrying, typing, or whatever the tap asked for.
        if u < 0.7 {
            let hnd = CGPoint(x: 15 + 8 * reach, y: 13 - 2 * reach)
            limb(from: shoulder, to: hnd, sleeve, hand)
        } else if u < 1.4 {
            let x = 20 + (11 - 20) * carry, y = 10 + (lapY - 1 - 10) * carry - 1.5 * sin(.pi * carry)
            limb(from: shoulder, to: CGPoint(x: x, y: y), sleeve, hand)
        } else if !armsBehindHead {
            limb(from: shoulder, to: nearTo, sleeve, hand)
        }

        // Coffee: a white mug in his hand, steam curling up from it.
        if react == .coffee, inOut > 0.3 {
            let m = CGPoint(x: nearTo.x - 4, y: nearTo.y - 2)
            px(m.x, m.y, rgb(0xF4F1EA), w: 3, h: 3)
            px(m.x, m.y, rgb(0x6B3E22), w: 3)              // coffee
            px(m.x + 3, m.y + 1, rgb(0xF4F1EA))            // handle
            for i in 0..<3 {
                let k = fmod(r * 1.3 + Double(i) / 3, 1)
                let sx = m.x + 1 + CGFloat(sin(k * 9 + Double(i))).rounded()
                px(sx, m.y - 1 - CGFloat(k * 6).rounded(), rgb(0xFFFFFF, CGFloat(0.6 * (1 - k))))
            }
        }

        // Joy: little yellow bursts by his head.
        if react == .win, Int(r / 0.15) % 2 == 0 {
            let gold = rgb(0xF2C14E)
            px(1, 1, gold, w: 2); px(3, 0, gold, h: 2); px(26, 1, gold, h: 2); px(24, 0, gold)
        }

        // Rage: steam puffing out of his ears.
        if raging {
            for i in 0..<3 {
                let k = fmod(r * 2 + Double(i) / 3, 1)
                px(21 + CGFloat(k * 5).rounded(), 6 - CGFloat(k * 5).rounded(), rgb(0xDDDDDD, CGFloat(0.8 * (1 - k))),
                   w: 2, h: 2)
            }
        }

        // Code flying off the screen while he types: little coloured lines drifting up and fading.
        if settled {
            let count = raging ? 14 : 6
            for i in 0..<count {
                let life = raging ? 0.8 : 1.4
                let gap = life / Double(count)
                let born = floor((u - Double(i) * gap) / life) * life + Double(i) * gap
                let k = (u - born) / life
                var seed = UInt64(Int(born * 100) &* 2654435761 &+ i) & 0xFFFF
                seed = (seed &* 1103515245 &+ 12345) & 0x7FFF
                guard typing || k < 0.999, born > 1.9 else { continue }
                let x = CGFloat(seed % (raging ? 10 : 7)) - (raging ? 3 : 1)
                let y = 7 - CGFloat(k) * 7
                let w = CGFloat(1 + seed % 3)
                let a = CGFloat(sin(.pi * min(1, k))) * (typing ? 1 : 0.4)
                guard a > 0.05 else { continue }
                let col = bits[Int(seed) % bits.count]
                px(x, y.rounded(), col.copy(alpha: a) ?? col, w: w)
            }
        }
    }

    // MARK: Standing up

    private static let standing: [String] = {
        let head = body[0..<11].map { String($0.dropFirst(8).prefix(13)) }
        let pad = { (r: String) in String((".." + "." + r + String(repeating: ".", count: 28)).prefix(28)) }
        return head.map(pad) + [
            "......BsssssB...............",
            ".....BBwBwBBBB..............",
            ".....BBwBwBBBBb.............",
            ".....BBBBBBBBBb.............",
            ".....BBBBBBBBBb.............",
            ".....BBBBBBBBBb.............",
            ".....bBBBBBBBBb.............",
            "......PPPPPPPPp.............",
            "......PPPPPPPPp.............",
            "......PPPp.PPPp.............",
            "......PPPp.PPPp.............",
            "......PPPp.PPPp.............",
            "......PPPp.PPPp.............",
            "......PPPp.PPPp.............",
            ".....WWWWW.WWWW.............",
            "....WWWWWW.WWWWW............",
            "....gggggg.ggggg............",
            "............................",
        ]
    }()

    /// Up out of the chair (the laptop left closed on the seat), a long stretch with a yawn and a
    /// little sway, arms back down, and then he sits again.
    private static func drawStanding(px seatPx: (CGFloat, CGFloat, CGColor, CGFloat, CGFloat) -> Void,
                                     glyph: ([String], CGFloat, Int) -> Void,
                                     limb seatLimb: (CGPoint, CGPoint, CGColor, CGColor) -> Void, r: Double) {
        func ease(_ v: Double) -> CGFloat { let x = max(0, min(1, v)); return CGFloat(x * x * (3 - 2 * x)) }
        let arms = ease((r - 0.45) / 0.35) * (1 - ease((r - 2.0) / 0.3))   // 0 down ... 1 straight up
        let hop: CGFloat = r < 0.4 || r > 2.45 ? -1 : 0                       // a little pop getting up and down
        let sway: CGFloat = arms > 0.9 ? (Int(r / 0.35) % 2 == 0 ? -1 : 0) : 0

        glyph(chair, 0, 0)
        seatPx(12, 18, laptop, 9, 1); seatPx(12, 19, laptopDark, 9, 1)       // closed, on the seat

        // He stands just in front of the chair, clear of its front leg.
        func px(_ x: CGFloat, _ y: CGFloat, _ col: CGColor, _ w: CGFloat, _ h: CGFloat) { seatPx(x - 3, y, col, w, h) }
        func limb(_ a: CGPoint, _ b: CGPoint, _ col: CGColor, _ hc: CGColor) {
            seatLimb(CGPoint(x: a.x - 3, y: a.y), CGPoint(x: b.x - 3, y: b.y), col, hc)
        }

        // Arms: down at his sides, swinging up over his head for the stretch (behind the big head).
        let farTo = CGPoint(x: 5 - 3 * arms + sway, y: 18 - 17 * arms + hop)
        let nearTo = CGPoint(x: 14 + 4 * arms + sway, y: 18 - 17 * arms + hop)
        limb(CGPoint(x: 6 + sway, y: 13 + hop), farTo, sleeveFar, handFar)
        limb(CGPoint(x: 12 + sway, y: 13 + hop), nearTo, sleeve, hand)

        // The body, shifted by the sway (head and torso) and the hop.
        for (row, line) in standing.enumerated() {
            let dx: CGFloat = row < 18 ? sway : 0
            for (col, ch) in line.enumerated() where ch != "." {
                guard let colr = palette[ch] else { continue }
                px(CGFloat(col) + dx, CGFloat(row) + (row < 18 ? hop : 0), colr, 1, 1)
            }
        }

        // Face: eyes squeezed shut and a big yawn at the top of the stretch.
        let skin = palette["S"]!, dark = palette["E"]!
        let fx: CGFloat = 4 + sway, fy = hop               // the head sits 4 columns left of where it does sitting
        if arms > 0.5 {
            px(fx, 7 + fy, skin, 2, 2); px(fx + 4, 7 + fy, skin, 2, 2)
            px(fx, 8 + fy, dark, 2, 1); px(fx + 4, 8 + fy, dark, 2, 1)
            px(fx + 2, 9 + fy, dark, 2, 2)
        }
    }
}
