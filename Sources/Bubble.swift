import Cocoa

// From @kespeee's fork. Pixel-art speech bubbles that pop out under the menu bar mascot when a session needs the user
// or finished a long turn. Cream in Light Mode, night in Dark Mode. They never take focus, fade out
// on their own, and stack (at most 3) when several sessions speak up.

// MARK: - Font

/// Pixelify Sans (SIL OFL 1.1), shipped in the app's Resources and registered at launch.
enum PixelFont {
    static func register() {
        guard let url = Bundle.main.url(forResource: "PixelifySans", withExtension: "ttf") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }

    /// Weight 700 of the variable font; the system's bold if the font isn't available.
    static func bold(_ size: CGFloat) -> NSFont {
        let wght = 0x77676874   // 'wght' axis
        let d = NSFontDescriptor(fontAttributes: [.family: "Pixelify Sans", .variation: [NSNumber(value: wght): 700]])
        if let f = NSFont(descriptor: d, size: size), f.familyName == "Pixelify Sans" { return f }
        return .systemFont(ofSize: size, weight: .bold)
    }

    /// Weight 450: the pixel font for running text, where bold gets blotchy.
    static func regular(_ size: CGFloat) -> NSFont {
        let d = NSFontDescriptor(fontAttributes: [.family: "Pixelify Sans", .variation: [NSNumber(value: 0x77676874): 450]])
        if let f = NSFont(descriptor: d, size: size), f.familyName == "Pixelify Sans" { return f }
        return .systemFont(ofSize: size)
    }
}

// MARK: - Text settings

/// How the bubble's words look, picked from the menu bar icon → Bubble text (stored in user defaults).
/// `bubbleFont` is rounded, system, pixel, mono, or the family name of any installed font
/// (`defaults write com.touchbarclaude.app bubbleFont "Avenir Next"`).
enum BubbleText {
    static let fonts = [("Rounded", "rounded"), ("System", "system"), ("Pixel", "pixel"), ("Monospaced", "mono")]
    static let sizes = [("Small", "small"), ("Medium", "medium"), ("Large", "large")]
    static let lengths = [("Short (2 lines)", "short"), ("Medium (4 lines)", "medium"), ("Long (8 lines)", "long")]

    static var font: String { UserDefaults.standard.string(forKey: "bubbleFont") ?? "rounded" }
    static var size: String { UserDefaults.standard.string(forKey: "bubbleTextSize") ?? "medium" }
    static var length: String { UserDefaults.standard.string(forKey: "bubbleLength") ?? "medium" }

    /// Point size of the reply text; the opener is 3 pt bigger.
    static var bodySize: CGFloat { ["small": 13, "large": 16][size] ?? 14.5 }
    /// Most lines of the reply shown (cut with "…" after that).
    static var lines: Int { ["short": 2, "long": 8][length] ?? 4 }
    /// Wider for longer text and bigger type, so lines don't get too short.
    static var width: CGFloat { (["short": 308, "long": 400][length] ?? 350) + (bodySize - 13) * 14 }

    static func body(_ pt: CGFloat) -> NSFont { make(pt, bold: false) }
    static func heading(_ pt: CGFloat) -> NSFont { make(pt, bold: true) }

    private static func make(_ pt: CGFloat, bold: Bool) -> NSFont {
        let weight: NSFont.Weight = bold ? .bold : .regular
        switch font {
        case "pixel": return bold ? PixelFont.bold(pt) : PixelFont.regular(pt)
        case "system": return .systemFont(ofSize: pt, weight: bold ? .semibold : .regular)
        case "mono": return .monospacedSystemFont(ofSize: pt - 1, weight: bold ? .semibold : .regular)
        case "rounded":
            let base = NSFont.systemFont(ofSize: pt, weight: bold ? .bold : .medium)
            return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: pt) } ?? base
        default:
            return NSFontManager.shared.font(withFamily: font, traits: bold ? .boldFontMask : [], weight: bold ? 9 : 5, size: pt)
                ?? .systemFont(ofSize: pt, weight: weight)
        }
    }
}

// MARK: - Look

private func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255, alpha: a)
}

/// Cream dialog (light) or night dialog (dark), picked from the bubble's effective appearance.
private struct Palette {
    let fill, outline, ink, highlight, detail: NSColor
    static let cream = Palette(fill: hex(0xFFF7EC), outline: hex(0x2A1E18), ink: hex(0x2A1E18),
                               highlight: hex(0xC2552B), detail: hex(0x5C4A40))
    static let night = Palette(fill: hex(0x231A16), outline: hex(0xD97757), ink: hex(0xFFF1E2),
                               highlight: hex(0xFFB08A), detail: hex(0xD8C4B6))
    static func current(_ appearance: NSAppearance) -> Palette {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? night : cream
    }
}

/// The type's colours: tag background, tag text, and the "›" before the detail.
private func accent(_ kind: NeedKind) -> (tag: NSColor, tagInk: NSColor, mark: NSColor) {
    switch kind {
    case .question: return (hex(0x5B8CFF), hex(0x0E1B3D), hex(0x3D6FE6))
    case .plan: return (hex(0xA98BD9), hex(0x24163D), hex(0x7E5BC0))
    case .permission: return (hex(0xF4B43C), hex(0x3A2600), hex(0xC98A12))
    case .done: return (hex(0x5CC27A), hex(0x0F3018), hex(0x2F9A52))
    }
}

/// Rectangle with stepped ("pixel") corners.
private func pixelRect(_ r: NSRect, step s: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    let (x0, y0, x1, y1) = (r.minX, r.minY, r.maxX, r.maxY)
    let pts: [(CGFloat, CGFloat)] = [
        (x0, y0 + 2 * s), (x0 + s, y0 + 2 * s), (x0 + s, y0 + s), (x0 + 2 * s, y0 + s), (x0 + 2 * s, y0),
        (x1 - 2 * s, y0), (x1 - 2 * s, y0 + s), (x1 - s, y0 + s), (x1 - s, y0 + 2 * s), (x1, y0 + 2 * s),
        (x1, y1 - 2 * s), (x1 - s, y1 - 2 * s), (x1 - s, y1 - s), (x1 - 2 * s, y1 - s), (x1 - 2 * s, y1),
        (x0 + 2 * s, y1), (x0 + 2 * s, y1 - s), (x0 + s, y1 - s), (x0 + s, y1 - 2 * s), (x0, y1 - 2 * s),
    ]
    p.move(to: NSPoint(x: pts[0].0, y: pts[0].1))
    pts.dropFirst().forEach { p.line(to: NSPoint(x: $0.0, y: $0.1)) }
    p.close()
    return p
}

private func polygon(_ pts: [(CGFloat, CGFloat)], dx: CGFloat, dy: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: pts[0].0 + dx, y: pts[0].1 + dy))
    pts.dropFirst().forEach { p.line(to: NSPoint(x: $0.0 + dx, y: $0.1 + dy)) }
    p.close()
    return p
}

// MARK: - Panel and view

/// A panel that can never become key or main, so it never steals typing from the user.
private final class BubblePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The dialog box, drawn by hand in flipped coordinates (origin top-left).
private final class BubbleView: NSView {
    static let tailH: CGFloat = 12, shadow: CGFloat = 4, line: CGFloat = 3
    static let pad: CGFloat = 16, tailRight: CGFloat = 20, tailW: CGFloat = 18
    /// The box's width and the text settings, fixed when the bubble opens.
    let width = BubbleText.width
    private let bodySize = BubbleText.bodySize, maxLines = BubbleText.lines
    /// Where the tail's tip sits, from the view's left edge: the bubble is placed so this is under the mascot.
    var tipX: CGFloat { width - Self.tailRight - 1.5 }

    var onClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    /// Show more / Show less changed the bubble's height: the controller re-lays the stack.
    var onResize: (() -> Void)?
    /// The × in the corner: close this bubble and do nothing else.
    var onDismiss: (() -> Void)?
    /// Showing the whole message (up to `expandedLines`) after a click on "Show more".
    private(set) var expanded = false
    static let expandedLines = 22
    var showTail = true { didSet { needsDisplay = true } }
    /// Tucked behind the front bubble in a collapsed stack: just the box, sized to the frame, no text.
    var tucked = false { didSet { needsDisplay = true } }

    private let kind: NeedKind
    private let copy: BubbleCopy
    private let detail: String
    var detailLength: Int { detail.count }
    private let typewriter: Bool
    private var shown: Int
    private var typeTimer: Timer?
    private var openerH: CGFloat = 0, detailH: CGFloat = 0, tagH: CGFloat = 0, fullH: CGFloat = 0
    /// Where "Show more" / "Show less" was last drawn (empty when the message fits).
    private var moreRect = NSRect.zero
    /// The × (11 pt: five overlapping 3 pt pixels per stroke, 2 pt apart), and whether the pointer is on it.
    private var closeRect = NSRect.zero
    private var overClose = false { didSet { if overClose != oldValue { needsDisplay = true } } }
    static let inset: CGFloat = 14   // top and bottom padding inside the outline

    override var isFlipped: Bool { true }

    init(kind: NeedKind, copy: BubbleCopy, detail: String, typewriter: Bool) {
        self.kind = kind; self.copy = copy; self.detail = detail; self.typewriter = typewriter
        shown = typewriter ? 0 : detail.count
        super.init(frame: .zero)
        wantsLayer = true
        measure()
        setFrameSize(preferredSize)
        autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { fatalError() }

    deinit { typeTimer?.invalidate() }

    private var textW: CGFloat { width - 2 * Self.line - 2 * Self.pad }
    /// How long the typewriter takes per character: at most 1.5 s for the whole reply.
    var perChar: Double { min(0.022, 1.5 / Double(max(detail.count, 1))) }
    /// More text than the collapsed bubble's lines hold: offer "Show more".
    private var overflows: Bool { fullH > detailLineH * CGFloat(maxLines) + 1 }
    private var moreH: CGFloat { overflows ? ceil(bodySize * 1.3) + 6 : 0 }
    /// Outline, inset, tag, 8, opener, 6, detail, (Show more), inset, outline.
    var boxH: CGFloat { Self.line + Self.inset + tagH + 8 + openerH + 6 + detailH + moreH + Self.inset + Self.line }
    var preferredSize: NSSize { NSSize(width: width + Self.shadow, height: Self.tailH + boxH + Self.shadow) }

    private func openerText(_ pal: Palette) -> NSAttributedString {
        let font = BubbleText.heading(bodySize + 3)
        let para = NSMutableParagraphStyle(); para.lineHeightMultiple = 1.05
        let s = NSMutableAttributedString(string: "\(copy.opener) ", attributes: [.font: font, .foregroundColor: pal.ink, .paragraphStyle: para])
        s.append(NSAttributedString(string: copy.project, attributes: [.font: font, .foregroundColor: pal.highlight, .paragraphStyle: para]))
        s.append(NSAttributedString(string: " \(copy.rest)", attributes: [.font: font, .foregroundColor: pal.ink, .paragraphStyle: para]))
        return s
    }

    private func detailText(_ pal: Palette, upTo n: Int, caret: Bool) -> NSAttributedString {
        let para = NSMutableParagraphStyle(); para.lineBreakMode = .byWordWrapping
        para.minimumLineHeight = detailLineH; para.maximumLineHeight = detailLineH
        let s = NSMutableAttributedString(string: "› ", attributes: [.font: BubbleText.heading(bodySize), .foregroundColor: markColor, .paragraphStyle: para])
        s.append(NSAttributedString(string: String(detail.prefix(n)), attributes: [.font: BubbleText.body(bodySize), .foregroundColor: pal.detail, .paragraphStyle: para]))
        if caret { s.append(NSAttributedString(string: "▍", attributes: [.font: BubbleText.body(bodySize - 1), .foregroundColor: pal.detail, .paragraphStyle: para])) }
        return s
    }

    /// Roomy line spacing for the reply, so several lines stay easy to read.
    private var detailLineH: CGFloat { ceil(bodySize * 1.4) }

    /// The tag pill, in the Font setting's bold at a size that stays legible (12 pt or more).
    private func tagText() -> NSAttributedString {
        NSAttributedString(string: copy.tag, attributes: [.font: BubbleText.heading(max(12, bodySize - 2)),
                                                          .foregroundColor: accent(kind).tagInk, .kern: 0.5])
    }

    /// The "›" and "Show more": the type's darker shade on cream, its lighter pill colour at night.
    private var markColor: NSColor {
        effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? accent(kind).tag : accent(kind).mark
    }

    private func moreText() -> NSAttributedString {
        NSAttributedString(string: expanded ? "Show less ▴" : "Show more ▾",
                           attributes: [.font: BubbleText.heading(bodySize - 1), .foregroundColor: markColor])
    }

    /// Box height is fixed by the full text, so typing never resizes the bubble.

    private func measure() {
        let pal = Palette.cream
        tagH = ceil(tagText().size().height) + 6
        openerH = ceil(openerText(pal).boundingRect(with: NSSize(width: textW, height: 400), options: [.usesLineFragmentOrigin]).height)
        let full = detailText(pal, upTo: detail.count, caret: false)
        fullH = ceil(full.boundingRect(with: NSSize(width: textW, height: 4000), options: [.usesLineFragmentOrigin]).height)
        let lines = expanded ? Self.expandedLines : maxLines
        detailH = min(max(fullH, detailLineH), detailLineH * CGFloat(lines))   // up to `lines` lines
    }

    /// Show more / Show less: finishes the typing, regrows the box, and asks for a new layout.
    private func toggleExpanded() {
        expanded.toggle()
        typeTimer?.invalidate()
        shown = detail.count
        measure()
        needsDisplay = true
        onResize?()
    }

    func startTyping() {
        guard typewriter, shown < detail.count else { return }
        let start = CACurrentMediaTime()
        let t = Timer(timeInterval: 0.022, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.shown = typedCount(length: self.detail.count, elapsed: CACurrentMediaTime() - start, perChar: self.perChar)
            self.needsDisplay = true
            if self.shown >= self.detail.count { timer.invalidate() }
        }
        RunLoop.main.add(t, forMode: .common)
        typeTimer = t
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let pal = Palette.current(effectiveAppearance)
        let shade = hex(0x140C08, 0.32)
        if tucked {
            let box = NSRect(x: 0, y: 0, width: bounds.width - Self.shadow, height: bounds.height - Self.shadow)
            shade.setFill(); pixelRect(box.offsetBy(dx: Self.shadow, dy: Self.shadow), step: 4).fill()
            pal.outline.setFill(); pixelRect(box, step: 4).fill()
            pal.fill.setFill(); pixelRect(box.insetBy(dx: Self.line, dy: Self.line), step: 4).fill()
            return
        }
        let box = NSRect(x: 0, y: Self.tailH, width: width, height: boxH)
        let tx = width - Self.tailRight - Self.tailW
        let tailOuter: [(CGFloat, CGFloat)] = [(0, 15), (0, 12), (4, 12), (4, 9), (8, 9), (8, 6), (12, 6), (12, 3), (15, 3), (15, 0), (18, 0), (18, 15)]
        let tailInner: [(CGFloat, CGFloat)] = [(4, 15), (4, 12), (8, 12), (8, 9), (12, 9), (12, 6), (15, 6), (15, 15)]

        // Hard pixel shadow, then outline, fill, and the tail's inside over the outline it crosses.
        shade.setFill()
        pixelRect(box.offsetBy(dx: Self.shadow, dy: Self.shadow), step: 4).fill()
        if showTail { polygon(tailOuter, dx: tx + Self.shadow, dy: Self.shadow).fill() }
        pal.outline.setFill()
        if showTail { polygon(tailOuter, dx: tx, dy: 0).fill() }
        pixelRect(box, step: 4).fill()
        pal.fill.setFill()
        pixelRect(box.insetBy(dx: Self.line, dy: Self.line), step: 4).fill()
        if showTail { polygon(tailInner, dx: tx, dy: 0).fill() }

        // Tag, inset like the text below it.
        let a = accent(kind)
        let tag = tagText()
        let tagRect = NSRect(x: Self.line + Self.pad, y: box.minY + Self.line + Self.inset, width: ceil(tag.size().width) + 16, height: tagH)
        a.tag.setFill()
        pixelRect(tagRect, step: 2).fill()
        tag.draw(at: NSPoint(x: tagRect.minX + 8, y: tagRect.minY + floor((tagH - tag.size().height) / 2)))

        // × in the top-right corner, level with the tag: a pixel cross, stronger under the pointer.
        closeRect = NSRect(x: box.maxX - Self.line - 11 - 12, y: floor(tagRect.midY - 5.5), width: 11, height: 11)
        (overClose ? pal.highlight : pal.detail).setFill()
        for i in 0..<5 {
            let d = CGFloat(i) * 2
            NSRect(x: closeRect.minX + d, y: closeRect.minY + d, width: 3, height: 3).fill()
            NSRect(x: closeRect.maxX - 3 - d, y: closeRect.minY + d, width: 3, height: 3).fill()
        }

        // Opener, then the detail (typed so far).
        let x = Self.line + Self.pad
        var y = tagRect.maxY + 8
        openerText(pal).draw(with: NSRect(x: x, y: y, width: textW, height: openerH), options: [.usesLineFragmentOrigin])
        y += openerH + 6
        let typing = typewriter && shown < detail.count
        detailText(pal, upTo: shown, caret: typing)
            .draw(with: NSRect(x: x, y: y, width: textW, height: detailH), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if overflows {
            let more = moreText()
            let sz = more.size()
            moreRect = NSRect(x: x - 4, y: y + detailH + 4, width: ceil(sz.width) + 8, height: ceil(sz.height) + 2)
            more.draw(at: NSPoint(x: x, y: moreRect.minY + 1))
        } else {
            moreRect = .zero
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways], owner: self))
    }
    /// The ×'s clickable area: well past its 11 pt drawing, so it's easy to hit.
    private var closeHit: NSRect { tucked || closeRect.isEmpty ? .zero : closeRect.insetBy(dx: -8, dy: -8) }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { overClose = false; onHover?(false) }
    override func mouseMoved(with event: NSEvent) { overClose = closeHit.contains(convert(event.locationInWindow, from: nil)) }
    /// × closes the bubble; "Show more" / "Show less" grows or shrinks it; anywhere else jumps to the session.
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if closeHit.contains(p) { onDismiss?() }
        else if moreRect.insetBy(dx: -4, dy: -3).contains(p) { toggleExpanded() }
        else { onClick?() }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Controller

final class BubbleController {
    static let popIn: TimeInterval = 0.35, popOut: TimeInterval = 0.2
    static let maxVisible = 3, gap: CGFloat = 6

    private final class Bubble {
        let sessionId: String
        let panel: BubblePanel
        let view: BubbleView
        var timer: Timer?
        var closing = false
        /// Long enough to read it: 6 s, plus more for a long reply (up to 20 s). Hovering pauses it.
        var hold: TimeInterval { min(20, max(6, 2.5 + Double(view.detailLength) / 18)) }
        init(sessionId: String, panel: BubblePanel, view: BubbleView) {
            self.sessionId = sessionId; self.panel = panel; self.view = view
        }
    }

    private let statusItem: NSStatusItem
    private var bubbles: [Bubble] = []   // oldest first; the newest sits in front, under the icon
    /// Bubbles the pointer is over. Any → the stack is fanned out and every hold timer is paused.
    private var hovered = Set<ObjectIdentifier>()
    private var expanded = false
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(statusItem: NSStatusItem) { self.statusItem = statusItem }

    func show(sessionId: String, kind: NeedKind, copy: BubbleCopy, detail: String, onClick: @escaping () -> Void) {
        dismiss(sessionId: sessionId)   // a session has at most one bubble
        let view = BubbleView(kind: kind, copy: copy, detail: detail, typewriter: !reduceMotion)
        let host = NSView(frame: Self.padded(NSRect(origin: .zero, size: view.preferredSize)))
        host.wantsLayer = true
        view.setFrameOrigin(NSPoint(x: Self.margin.left, y: Self.margin.bottom))
        host.addSubview(view)   // the view keeps its margins as the window resizes (autoresizing)
        let panel = BubblePanel(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false   // the bubble draws its own hard pixel shadow
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = host

        let b = Bubble(sessionId: sessionId, panel: panel, view: view)
        view.onClick = { [weak self, weak b] in
            onClick()
            if let self, let b { self.close(b) }
        }
        view.onResize = { [weak self] in self?.layoutAll(animated: true) }
        view.onDismiss = { [weak self, weak b] in
            if let self, let b { self.close(b) }
        }
        view.onHover = { [weak self, weak b] inside in
            guard let self, let b else { return }
            self.hover(b, inside: inside)
        }
        if let i = oldestToEvict(closing: bubbles.map(\.closing), max: Self.maxVisible) { remove(bubbles[i], animated: false) }
        bubbles.append(b)
        layoutAll(animated: bubbles.count > 1, placeNow: b)   // the new one appears in place; others slide
        if reduceMotion {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.2; panel.animator().alphaValue = 1 }
        } else {
            panel.orderFrontRegardless()
            pop(view, in: true)
            view.startTyping()
        }
        if !expanded { startHold(b) }   // while the stack is hovered, timers wait until the pointer leaves
    }

    private func hover(_ b: Bubble, inside: Bool) {
        if inside {
            hovered.insert(ObjectIdentifier(b))
            bubbles.forEach { $0.timer?.invalidate(); $0.timer = nil }
            if !expanded { expanded = true; layoutAll(animated: true) }
        } else {
            hovered.remove(ObjectIdentifier(b))
            // A short grace period, so moving between bubbles (or as frames slide) doesn't collapse it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.collapseIfLeft() }
        }
    }

    private func collapseIfLeft() {
        guard expanded, hovered.isEmpty else { return }
        expanded = false
        layoutAll(animated: true)
        bubbles.filter { !$0.closing }.forEach { startHold($0) }
    }

    /// Fades out this session's bubble now (e.g. the user already answered).
    func dismiss(sessionId: String) {
        bubbles.filter { $0.sessionId == sessionId }.forEach { close($0) }
    }

    /// Stepped, game-like scale + fade around the tail's tip.
    /// Clear room around each bubble inside its window, so the pop's overshoot (up to 106%) isn't cut
    /// off at the window's edge. Mostly left and below: bubbles grow from the mascot, top right.
    static let margin = NSEdgeInsets(top: 4, left: 24, bottom: 24, right: 8)
    static func padded(_ r: NSRect) -> NSRect {
        NSRect(x: r.minX - margin.left, y: r.minY - margin.bottom,
               width: r.width + margin.left + margin.right, height: r.height + margin.top + margin.bottom)
    }

    private func pop(_ view: BubbleView, in entering: Bool) {
        guard let layer = view.layer, let window = view.window else { return }
        // Scale around the mascot's spot on the menu bar, wherever this bubble sits in the stack.
        let (top, iconX, _) = anchor()
        let bubbleOnScreen = window.convertToScreen(view.convert(view.bounds, to: nil))
        let tip = scalePivot(window: bubbleOnScreen, iconX: iconX, barBottom: top, fallbackX: view.tipX,
                             flipped: layer.superlayer?.isGeometryFlipped ?? false)
        // The transform runs in the superlayer's space (the window's host view: y up, origin bottom-left).
        // The bubble view's own layer is flipped, but that only affects what it draws, not this transform.
        func scaled(_ s: CGFloat) -> NSValue {
            var t = CATransform3DMakeTranslation(tip.x, tip.y, 0)
            t = CATransform3DScale(t, s, s, 1)
            t = CATransform3DTranslate(t, -tip.x, -tip.y, 0)
            return NSValue(caTransform3D: t)
        }
        // Smooth, at the display's refresh rate. In: a spring from 40% with a light bounce (~3%), and a
        // quick fade. Out: shrink to 50% toward the mascot while fading, speeding up as it leaves.
        if entering {
            let grow = CASpringAnimation(perceptualDuration: Self.popIn, bounce: 0.25)
            grow.keyPath = "transform"
            grow.fromValue = scaled(0.4)
            grow.toValue = scaled(1)
            grow.duration = grow.settlingDuration
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0; fade.toValue = 1
            fade.duration = 0.12
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(grow, forKey: "pop")
            layer.add(fade, forKey: "popFade")
        } else {
            let shrink = CABasicAnimation(keyPath: "transform")
            shrink.fromValue = scaled(1); shrink.toValue = scaled(0.5)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1; fade.toValue = 0
            let group = CAAnimationGroup()
            group.animations = [shrink, fade]
            group.duration = Self.popOut
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.55, 0, 1, 0.45)   // ease-in: accelerates away
            group.fillMode = .forwards
            group.isRemovedOnCompletion = false
            layer.removeAnimation(forKey: "popFade")
            layer.add(group, forKey: "pop")
            layer.opacity = 0
        }
    }

    private func startHold(_ b: Bubble) {
        b.timer?.invalidate()
        let t = Timer(timeInterval: b.hold, repeats: false) { [weak self, weak b] _ in
            guard let self, let b else { return }
            self.close(b)
        }
        RunLoop.main.add(t, forMode: .common)   // keeps counting while a menu is open
        b.timer = t
    }

    private func close(_ b: Bubble) {
        guard !b.closing else { return }
        b.closing = true
        b.timer?.invalidate()
        if reduceMotion {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                b.panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in self?.remove(b, animated: true) })
        } else {
            pop(b.view, in: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.popOut) { [weak self] in self?.remove(b, animated: true) }
        }
    }

    private func remove(_ b: Bubble, animated: Bool) {
        b.timer?.invalidate()
        b.panel.orderOut(nil)
        bubbles.removeAll { $0 === b }
        hovered.remove(ObjectIdentifier(b))
        if hovered.isEmpty && expanded { collapseIfLeft() } else { layoutAll(animated: animated) }
    }

    /// Where the stack hangs from: the mascot's bottom-centre, or (icon hidden behind the notch or a
    /// fullscreen app) the top-right of the screen with the mouse. `tipX` nil = no icon to point at.
    private func anchor() -> (top: CGFloat, tipX: CGFloat?, rightEdge: CGFloat) {
        if let button = statusItem.button, let win = button.window,
           win.occlusionState.contains(.visible), let screen = win.screen {
            let r = win.convertToScreen(button.convert(button.bounds, to: nil))
            if screen.frame.intersects(r) {
                // Hang from the menu bar's bottom edge right under the mascot (the tail starts at the bar,
                // not behind it). With an auto-hiding menu bar there's no edge to use: the icon's bottom.
                let barBottom = screen.visibleFrame.maxY < screen.frame.maxY ? screen.visibleFrame.maxY : r.minY
                return (barBottom, r.midX, screen.visibleFrame.maxX - 4)
            }
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        return (screen.visibleFrame.maxY - 8, nil, screen.visibleFrame.maxX - 12)
    }

    /// `placeNow`: a bubble that has just been created. It is put straight into its slot (it pops in
    /// there), never animated from where its window happened to start.
    private func layoutAll(animated: Bool = false, placeNow: Bubble? = nil) {
        let (top, tipX, rightEdge) = anchor()
        let live = Array(bubbles.filter { !$0.closing }.reversed())   // newest first
        guard let front = live.first?.view else { return }
        let width = front.width + BubbleView.shadow
        // Right-align the stack so the front bubble's tail tip sits under the mascot (kept on screen).
        let minX = min((tipX.map { $0 - front.tipX }) ?? (rightEdge - width), rightEdge - width)
        let sizes = live.map { BubbleSize(width: $0.view.preferredSize.width, height: $0.view.preferredSize.height, box: $0.view.boxH) }
        let slots = stackLayout(sizes, minX: minX, top: top, expanded: expanded, tailH: BubbleView.tailH,
                                shadow: BubbleView.shadow, gap: Self.gap, hasTail: tipX != nil)
        for (b, slot) in zip(live, slots) {
            b.view.tucked = slot.tucked
            b.view.showTail = slot.tail
            if animated && b !== placeNow {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.25
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
                    b.panel.animator().setFrame(Self.padded(slot.frame), display: true)
                }
            } else {
                b.panel.setFrame(Self.padded(slot.frame), display: true)
            }
        }
        // Newest on top: bring them forward oldest to newest.
        live.reversed().forEach { $0.panel.orderFrontRegardless() }
    }
}

