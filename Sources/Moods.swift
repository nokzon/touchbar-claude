import Cocoa
import QuartzCore

// All the extra moods beyond the original four (idle, building, needs you, done), plus seasonal costumes.
// Same style as Mascot.swift: only rectangles (and a few circles) in the 1-unit grid where the body spans
// x 11...96 and the feet touch the ground at y = 86. Headroom above the head is about 21 units.

// MARK: - Costumes

enum Accessory: String {
    case none, santa, party, witch

    /// Santa hat for Christmas time, party hat around New Year, witch hat for Halloween week.
    static func today(_ d: Date = Date()) -> Accessory {
        let cal = Calendar.current
        let m = cal.component(.month, from: d), day = cal.component(.day, from: d)
        if m == 12 && day <= 26 { return .santa }
        if (m == 12 && day >= 27) || (m == 1 && day <= 2) { return .party }
        if m == 10 && day >= 24 { return .witch }
        return .none
    }
}

// MARK: - Tiny helpers

private func box(_ c: CGContext, _ col: CGColor, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
    c.setFillColor(col); c.fill(CGRect(x: x, y: y, width: w, height: h))
}
private func fade(_ col: CGColor, _ a: Double) -> CGColor { col.copy(alpha: CGFloat(clamp01(a))) ?? col }
private func pulse(_ t: Double, _ period: Double) -> Double { 0.5 - 0.5 * cos(t * 2 * .pi / period) }   // 0...1...0

/// 3x5 pixel font for the short words on the bar.
private let pixelFont: [Character: [String]] = [
    "H": ["#.#", "#.#", "###", "#.#", "#.#"], "I": ["###", ".#.", ".#.", ".#.", "###"],
    "!": [".#.", ".#.", ".#.", "...", ".#."], "B": ["##.", "#.#", "##.", "#.#", "##."],
    "Y": ["#.#", "#.#", ".#.", ".#.", ".#."], "E": ["###", "#..", "##.", "#..", "###"],
    "O": ["###", "#.#", "#.#", "#.#", "###"], "P": ["###", "#.#", "###", "#..", "#.."],
    "S": ["###", "#..", "###", "..#", "###"], "N": ["###", "#.#", "#.#", "#.#", "#.#"],
    "?": ["###", "..#", ".##", "...", ".#."], "A": [".#.", "#.#", "###", "#.#", "#.#"],
    "+": ["...", ".#.", "###", ".#.", "..."], "R": ["##.", "#.#", "##.", "#.#", "#.#"],
    "Z": ["###", "..#", ".#.", "#..", "###"],
]

private func glyphs(_ c: CGContext, _ text: String, x: CGFloat, y: CGFloat, px: CGFloat, color: CGColor) {
    var cx = x
    var rects: [CGRect] = []
    for ch in text {
        if let g = pixelFont[ch] {
            for (r, row) in g.enumerated() {
                for (col, v) in row.enumerated() where v == "#" {
                    rects.append(CGRect(x: cx + CGFloat(col) * px, y: y + CGFloat(r) * px, width: px, height: px))
                }
            }
        }
        cx += 4 * px
    }
    c.setFillColor(color)
    c.beginPath(); c.addRects(rects); c.fillPath()
}

/// Dark speech bubble with a pixel word in it (top of the stage, right of the head).
private func wordBubble(_ c: CGContext, _ text: String, color: CGColor = C.paper, bob: CGFloat = 0) {
    let px: CGFloat = 3
    let w = CGFloat(text.count) * 4 * px - px + 12
    box(c, C.flagDark, 108, -20 + bob, w, 20)
    box(c, C.flagDark, 101, -3 + bob, 5, 5)
    glyphs(c, text, x: 114, y: -13 + bob, px: px, color: color)
}

private func sparkle(_ c: CGContext, _ col: CGColor, _ x: CGFloat, _ y: CGFloat, _ s: CGFloat) {
    guard s > 0.4 else { return }
    box(c, col, x - s, y - s / 3, 2 * s, 2 * s / 3)
    box(c, col, x - s / 3, y - s, 2 * s / 3, 2 * s)
}

private let noteGlyph = ["..##", "..#.", "..#.", "##..", "##.."]
private let checkGlyph = ["....#", "...#.", "#.#..", ".#..."]

// MARK: - Renderer extension

extension Renderer {
    static var accessory: Accessory = .none

    static func drawAccessory(_ c: CGContext) {
        let red = rgb(0xD64541)
        switch accessory {
        case .none: return
        case .santa:
            box(c, red, 24, -7, 60, 7)
            box(c, red, 32, -13, 44, 6)
            box(c, red, 44, -18, 30, 5)
            box(c, red, 68, -18, 18, 8)                // the tip flops to the right
            box(c, C.paper, 82, -17, 10, 10)           // pompom
            box(c, C.paper, 20, -3, 68, 6)             // fur brim
        case .party:
            box(c, C.blue, 36, -6, 36, 6)
            box(c, C.gold, 42, -12, 24, 6)
            box(c, C.blue, 48, -18, 12, 6)
            box(c, C.gold, 50, -22, 8, 4)
        case .witch:
            let ink = rgb(0x7B5BB8)
            box(c, ink, 14, -3, 80, 5)
            box(c, ink, 34, -10, 40, 7)
            box(c, rgb(0xF2A33C), 34, -7, 40, 3)
            box(c, ink, 42, -16, 24, 6)
            box(c, ink, 54, -21, 18, 5)
        }
    }

    /// Draws the stage of an extra mood. Returns false for the original moods and the first extras (Mascot.swift).
    static func drawExtraMood(_ c: CGContext, _ sc: Scene, compact: Bool) -> Bool {
        let t = sc.t
        switch sc.mood {
        case .reading: reading(c, t)
        case .surfing: surfing(c, t)
        case .typing: typing(c, t)
        case .testing: testing(c, t)
        case .installing: installing(c, t)
        case .shipping: shipping(c, t)
        case .planning: planning(c, t)
        case .studying: studying(c, t)
        case .plugging: plugging(c, t)
        case .juggling: juggling(c, t, count: max(2, min(sc.agents, 5)))
        case .marathon: marathon(c, t)
        case .stuffed: stuffed(c, t, level: sc.level)
        case .nudge: nudge(c, t)
        case .hello: hello(c, t)
        case .bye: bye(c, t)
        case .oops: oops(c, t)
        case .denied: denied(c, t)
        case .broken: broken(c, t)
        case .victory: victory(c, t)
        case .thumbsup: thumbsUp(c, t)
        case .dancing: dancing(c, t)
        case .fishing: fishing(c, t)
        case .coffee: coffee(c, t)
        case .stargazing: stargazing(c, t)
        default: return false
        }
        return true
    }

    // MARK: Tools

    /// Holding an open book, eyes sweeping the page, a page turning now and then.
    private static func reading(_ c: CGContext, _ t: Double) {
        var p = Pose(); breathe(&p, t)
        p.eyeDY = 5; p.eyeDX = CGFloat(2.5 * sin(t * 2 * .pi / 1.6))
        if fmod(t, 4.6) > 4.45 { p.blink = 0.15 }
        drawMascot(c, p, bodyProp: { c in
            box(c, C.wood, 22, 29, 63, 32)                                  // cover
            box(c, C.paper, 25, 31, 27, 27)
            box(c, C.paper, 56, 31, 27, 27)
            box(c, C.wood, 52, 29, 4, 32)                                   // spine
            for i in 0..<4 {
                box(c, C.grey, 28, 35 + CGFloat(i) * 5, i % 2 == 0 ? 20 : 15, 2)
                box(c, C.grey, 59, 35 + CGFloat(i) * 5, i % 2 == 1 ? 20 : 16, 2)
            }
            let u = fmod(t, 2.4)
            if u < 0.6 {                                                    // a page turns over the spine
                let k = u / 0.6
                let w = 27 * abs(cos(k * .pi))
                box(c, rgb(0xE6E1D6), k < 0.5 ? 54 : 54 - w, 31, w, 27)
            }
            box(c, C.clay, 18, 46, 9, 9)                                    // hands holding the book
            box(c, C.clay, 80, 46, 9, 9)
        })
    }

    /// Sunglasses and a spinning globe: surfing the web.
    private static func surfing(_ c: CGContext, _ t: Double) {
        let cx: CGFloat = 134, cy: CGFloat = 36, r: CGFloat = 15
        for k in 0..<2 {                                                    // signal rings
            let ph = fmod(t / 1.4 + Double(k) / 2, 1)
            c.setStrokeColor(fade(C.blue, 0.8 * (1 - ph)))
            c.setLineWidth(2)
            let rr = r + 3 + CGFloat(ph) * 12
            c.strokeEllipse(in: CGRect(x: cx - rr, y: cy - rr, width: rr * 2, height: rr * 2))
        }
        c.saveGState()
        c.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)); c.clip()
        box(c, rgb(0x2F6FB0), cx - r, cy - r, r * 2, r * 2)
        let off = CGFloat(fmod(t * 12, 44))
        for (dx, dy, w, h) in [(0, -8, 14, 8), (16, 0, 12, 10), (28, -10, 10, 6), (8, 8, 10, 6)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            for rep in [CGFloat(-44), 0, 44] {
                box(c, C.green, cx - r - 6 + dx + rep - off + 44, cy + dy, w, h)
            }
        }
        c.restoreGState()
        c.setStrokeColor(C.paper); c.setLineWidth(1.5)
        c.strokeEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))

        var p = Pose(); breathe(&p, t)
        let s = sin(t * 2 * .pi / 1.6)
        p.bodyRot = CGFloat(3 * s); p.bodyDX = CGFloat(2 * s)
        p.rArm.rot = CGFloat(-18 + 12 * s); p.lArm.rot = CGFloat(18 - 12 * s)
        drawMascot(c, p, bodyProp: { c in
            let black = rgb(0x111111)
            box(c, black, 13, 9, 36, 16); box(c, black, 58, 9, 36, 16); box(c, black, 49, 12, 9, 4)
            box(c, C.paper, 18, 12, 5, 3); box(c, C.paper, 63, 12, 5, 3)
        })
    }

    /// A laptop on a desk with scrolling code and a blinking cursor; fast tapping hand.
    private static func typing(_ c: CGContext, _ t: Double) {
        box(c, C.wood, 98, 58, 76, 5); box(c, C.wood, 104, 63, 5, 23); box(c, C.wood, 163, 63, 5, 23)
        box(c, C.steel, 110, 22, 46, 31)                                     // screen frame
        box(c, rgb(0x14181C), 113, 25, 40, 25)
        c.saveGState(); c.clip(to: CGRect(x: 113, y: 25, width: 40, height: 25))
        let widths: [CGFloat] = [22, 30, 14, 26, 18, 32, 24, 12]
        let scroll = t * 9, base = Int(scroll / 6)
        for i in 0..<6 {
            let y = 26 + CGFloat(i) * 6 - CGFloat(fmod(scroll, 6))
            box(c, i % 3 == 0 ? C.blue : C.green, 116, y, widths[(base + i) % widths.count], 3)
        }
        c.restoreGState()
        if Int(t * 2) % 2 == 0 { box(c, C.paper, 116 + widths[(base + 5) % widths.count] + 3, 44, 4, 4) }
        box(c, C.steel, 106, 53, 54, 5); box(c, C.steelDark, 110, 58, 46, 2)

        var p = Pose(); breathe(&p, t)
        p.rArmReach = 11
        p.rArm.rot = CGFloat(50 + 7 * sin(t * 2 * .pi / 0.26))
        p.eyeDX = 4; p.eyeDY = 1
        if fmod(t, 3.1) > 2.98 { p.blink = 0.15 }
        drawMascot(c, p)
    }

    /// Holding a bubbling flask; green ticks float up out of it.
    private static func testing(_ c: CGContext, _ t: Double) {
        for k in 0..<2 {
            let ph = fmod(t / 1.3 + Double(k) * 0.5, 1)
            let x: CGFloat = 138 + CGFloat(k) * 16
            var rects: [CGRect] = []
            for (r, row) in checkGlyph.enumerated() {
                for (col, v) in row.enumerated() where v == "#" {
                    rects.append(CGRect(x: x + CGFloat(col) * 3.4, y: 22 - CGFloat(ph) * 40 + CGFloat(r) * 3.4, width: 3.4, height: 3.4))
                }
            }
            c.setFillColor(fade(C.green, sin(ph * .pi)))
            c.beginPath(); c.addRects(rects); c.fillPath()
        }
        var p = Pose(); breathe(&p, t)
        p.rArmReach = 11
        p.rArm.rot = CGFloat(-22 + 4 * sin(t * 2 * .pi / 0.5))
        p.eyeDX = 3; p.eyeDY = -1
        blink(&p, t)
        drawMascot(c, p, prop: { c in
            let glass = rgb(0xC9DCE8)
            box(c, glass, 114, -8, 9, 14)
            box(c, glass, 110, 6, 17, 6)
            box(c, glass, 105, 12, 27, 8)
            box(c, glass, 101, 20, 35, 14)
            box(c, C.green, 106, 16, 25, 5)
            box(c, C.green, 102, 21, 33, 12)
            for i in 0..<4 {
                let y = 30 - CGFloat(fmod(t * 16 + Double(i) * 6, 20))
                box(c, C.paper, 106 + CGFloat(i) * 8, y, 3, 3)
            }
            c.setFillColor(C.clay)
            c.fill(CGRect(x: G.rArm.minX, y: G.rArm.minY + 12, width: G.rArm.width + 11, height: G.rArm.height - 12))
        })
    }

    /// Packages drop into a crate one after another.
    private static func installing(_ c: CGContext, _ t: Double) {
        var p = Pose(); breathe(&p, t)
        p.rArm.rot = CGFloat(-40 + 22 * sin(t * 2 * .pi / 0.9))
        p.eyeDX = 3; p.eyeDY = 2
        drawMascot(c, p)
        var hit = 0.0
        for i in 0..<3 {
            let ph = fmod(t / 0.9 + Double(i) / 3, 1)
            let y = CGFloat(-26 + 84 * pow(ph, 1.7))
            if ph > 0.93 { hit = 1 }
            box(c, C.brickNew, 126 + CGFloat(i % 2) * 12, y, 16, 14)
            box(c, C.steelDark, 133 + CGFloat(i % 2) * 12, y, 3, 14)
        }
        let dy = CGFloat(hit * 2)
        box(c, C.wood, 120, 62 + dy, 44, 24 - dy)
        box(c, rgb(0x6E4529), 120, 70 + dy, 44, 2); box(c, rgb(0x6E4529), 120, 78 + dy, 44, 2)
        box(c, rgb(0xA9754C), 118, 60 + dy, 48, 4)
    }

    /// A rocket on the pad, counting down, then lifting off with flame and smoke.
    private static func shipping(_ c: CGContext, _ t: Double) {
        let cycle = 2.8, u = fmod(t, cycle)
        let launch = 1.1
        var y0: CGFloat = 56, dx: CGFloat = 0
        if u < launch { dx = CGFloat(u > 0.6 ? sin(u * 90) * 1.2 : 0) }
        else { let k = (u - launch) / (cycle - launch); y0 = 56 - CGFloat(190 * k * k) }
        if u > 0.6 && u < 2.0 {                                              // smoke at the pad
            for j in 0..<4 {
                let ph = clamp01((u - 0.6 - Double(j) * 0.1) / 1.0)
                let s = CGFloat(5 + 12 * ph)
                box(c, fade(C.paper, 0.55 * (1 - ph)), 126 + CGFloat(j) * 8 - CGFloat(ph) * CGFloat(j - 2) * 6, 80 - s / 2, s, s)
            }
        }
        let x0: CGFloat = 133 + dx
        if u > 0.6 {
            let f = Int(t * 24) % 2 == 0
            box(c, C.gold, x0 + 2, y0 + 30, 10, f ? 9 : 6)
            box(c, rgb(0xE8873A), x0 + 4, y0 + 30, 6, f ? 14 : 10)
        }
        box(c, C.red, x0 + 4, y0 - 4, 6, 4); box(c, C.red, x0 + 1, y0, 12, 6)
        box(c, C.paper, x0, y0 + 6, 14, 24)
        box(c, C.blue, x0 + 4, y0 + 12, 6, 7)
        box(c, C.red, x0 - 4, y0 + 20, 4, 12); box(c, C.red, x0 + 14, y0 + 20, 4, 12)
        var p = Pose(); breathe(&p, t)
        p.eyes = .happy
        p.rArm.rot = CGFloat(-62 + 16 * sin(t * 2 * .pi / 0.6))
        p.gy = u > launch ? CGFloat(-2 * abs(sin(t * 14))) : 0
        drawMascot(c, p)
    }

    /// A clipboard whose checklist ticks itself off while a pencil scribbles.
    private static func planning(_ c: CGContext, _ t: Double) {
        box(c, C.wood, 122, 6, 40, 76)
        box(c, C.paper, 125, 12, 34, 67)
        box(c, C.steel, 134, 3, 16, 7)
        let done = Int(t / 0.75) % 6
        for i in 0..<4 {
            let y = 19 + CGFloat(i) * 15
            box(c, C.grey, 128, y, 9, 9)
            box(c, C.paper, 129.5, y + 1.5, 6, 6)
            if i < done {
                box(c, C.green, 129.5, y + 1.5, 6, 6)
            }
            box(c, i < done ? C.grey : rgb(0x9A9A9A), 140, y + 3, 15 - CGFloat(i % 2) * 4, 3)
        }
        var p = Pose(); breathe(&p, t)
        p.rArmReach = 11
        p.rArm.rot = CGFloat(3 + 4 * sin(t * 2 * .pi / 0.3))
        p.eyeDX = 4; p.eyeDY = 3
        drawMascot(c, p, prop: { c in
            box(c, C.gold, 108, 31, 16, 4); box(c, rgb(0xEACB9A), 124, 31, 4, 4); box(c, C.ink, 128, 32, 2, 2)
            box(c, C.clay, G.rArm.minX + 14, G.rArm.minY + 4, 14, 14)
        })
    }

    /// Graduation cap, nodding along, "A+" popping up and twinkling stars: learning a skill.
    private static func studying(_ c: CGContext, _ t: Double) {
        var p = Pose(); breathe(&p, t)
        p.bodyDY += CGFloat(-2.2 * abs(sin(t * 2 * .pi / 1.4)))
        p.eyeDY = 3; p.eyeDX = 2
        drawMascot(c, p, bodyProp: { c in
            box(c, rgb(0x8C8C8C), 12, -10, 83, 5)
            box(c, rgb(0x5C5C5C), 30, -5, 47, 7)
            box(c, C.gold, 51, -12, 5, 4)
            let sw = CGFloat(2.5 * sin(t * 2 * .pi / 1.4))
            box(c, C.gold, 56, -11, 36 + sw, 2)
            box(c, C.gold, 90 + sw, -11, 3, 16)
        })
        let k = pulse(t, 2.4)
        glyphs(c, "A+", x: 112, y: CGFloat(-2 - 5 * k), px: 3, color: fade(C.green, 0.4 + 0.6 * k))
        sparkle(c, C.paper, 142, -6, CGFloat(5 * abs(sin(t * 3))))
        sparkle(c, C.gold, 128, 20, CGFloat(4 * abs(sin(t * 3 + 1.5))))
        sparkle(c, C.paper, 152, 14, CGFloat(4 * abs(sin(t * 3 + 3))))
    }

    /// A plug on an extending arm, pushed into a wall socket (MCP tools): sparks when it connects.
    private static func plugging(_ c: CGContext, _ t: Double) {
        let e = max(0, min(1, 1.4 * pulse(t, 2.4) - 0.2))
        box(c, C.paper, 150, 20, 11, 36)
        box(c, C.ink, 150, 29, 5, 3); box(c, C.ink, 150, 36, 5, 3)
        if e > 0.96 {
            let f = Int(t * 18) % 3
            for (dx, dy) in [(-5, -6), (-8, 4), (-3, 10), (-9, -1)] as [(CGFloat, CGFloat)] {
                box(c, C.gold, 150 + dx - CGFloat(f), 33 + dy, 3, 3)
            }
        }
        var p = Pose(); breathe(&p, t)
        let reach = CGFloat(11 + 20 * e)
        p.rArmReach = reach
        p.eyeDX = 4
        blink(&p, t)
        drawMascot(c, p, prop: { c in
            let end = G.rArm.maxX + reach          // end of the arm
            box(c, C.steelDark, end - 2, 26, 11, 14)
            box(c, C.steel, end + 9, 29, 8, 3); box(c, C.steel, end + 9, 36, 8, 3)
            box(c, C.clay, G.rArm.minX, G.rArm.minY, G.rArm.width + reach, G.rArm.height)
            box(c, C.steelDark, end - 2, 26, 11, 14)
        })
    }

    // MARK: The turn

    /// Several sessions at once: juggling one ball per session.
    private static func juggling(_ c: CGContext, _ t: Double, count n: Int) {
        let w = t * 2 * .pi / 1.5
        var p = Pose(); breathe(&p, t)
        p.lArm.rot = CGFloat(38 + 14 * sin(w)); p.rArm.rot = CGFloat(-38 - 14 * sin(w + .pi))
        p.eyeDY = -3; p.eyeDX = CGFloat(3 * cos(w))
        drawMascot(c, p)
        for i in 0..<n {
            let a = w + Double(i) * 2 * .pi / Double(n)
            let x = 53.5 + 50 * cos(a), y = -9 + 11 * sin(a)
            box(c, C.confetti[i % C.confetti.count], CGFloat(x) - 6, CGFloat(y) - 6, 12, 12)
        }
    }

    /// A very long turn: headband, running on the spot, sweat flying, speed lines.
    private static func marathon(_ c: CGContext, _ t: Double) {
        for j in 0..<3 {
            let x = -2 - CGFloat(fmod(t * 120 + Double(j) * 33, 90))
            box(c, fade(C.paper, 0.5), x, 16 + CGFloat(j) * 22, 18, 2)
        }
        var p = Pose()
        let ph = t / 0.24 * 2 * .pi
        p.legHipPivot = true
        for i in 0..<4 {
            let s = sin(ph + (i % 2 == 0 ? 0 : .pi))
            p.legLift[i] = 3 + (s > 0.1 ? 8 : 0)
        }
        p.bodyDY = CGFloat(3 + 2 * abs(sin(ph)))
        p.bodySY = 1 + 0.025 * CGFloat(sin(ph * 2))
        p.lArm.rot = CGFloat(34 * sin(ph)); p.rArm.rot = CGFloat(-34 * sin(ph))
        p.eyes = .focused; p.eyeDX = 3
        drawMascot(c, p, bodyProp: { c in
            box(c, C.paper, 11, 3, 85, 6); box(c, C.paper, 92, 2, 7, 9); box(c, C.paper, 97, 8, 6, 10)
        })
        for j in 0..<4 {
            let q = fmod(t / 0.7 + Double(j) / 4, 1)
            box(c, fade(C.blue, 1 - q), 8 - CGFloat(q) * 26, 2 + CGFloat(q * 18 - q * q * 10), 5, 5)
        }
    }

    // MARK: Feelings

    /// Bloated with context: wider, a belly gauge showing how full the window is.
    private static func stuffed(_ c: CGContext, _ t: Double, level: Double) {
        var p = Pose()
        let b = sin(t * 2 * .pi / 2.0)
        p.eyes = .focused; p.eyeDY = 1
        p.bodyRot = CGFloat(1.2 * b)
        c.saveGState()
        c.translateBy(x: G.bodyPivot.x, y: G.ground)
        c.scaleBy(x: CGFloat(1.1 + 0.025 * b), y: 1.03)
        c.translateBy(x: -G.bodyPivot.x, y: -G.ground)
        drawMascot(c, p, bodyProp: { c in
            let f = CGFloat(clamp01(level / 100))
            box(c, C.eye, 22, 34, 63, 20)
            box(c, rgb(0x3A2A24), 25, 37, 57, 14)
            box(c, f > 0.92 ? C.red : C.gold, 25, 37, max(3, 57 * f), 14)
            for i in 1..<5 { box(c, C.eye, 25 + CGFloat(i) * 11.4, 37, 1.5, 14) }
        })
        c.restoreGState()
        let q = fmod(t / 1.4, 1)
        box(c, fade(C.blue, 1 - 0.6 * q), 106, 4 + CGFloat(22 * q * q), 6, 6)
        if Int(t * 2.2) % 2 == 0 { glyphs(c, "!", x: 118, y: -19, px: 4, color: C.red) }
    }

    /// Foot tapping, glancing at a clock: Claude is waiting for you.
    private static func nudge(_ c: CGContext, _ t: Double) {
        let cx: CGFloat = 126, cy: CGFloat = -10, r: CGFloat = 11
        c.setFillColor(C.paper); c.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
        c.setStrokeColor(C.clay); c.setLineWidth(2.5)
        c.strokeEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
        c.setStrokeColor(C.ink); c.setLineWidth(1.8)
        for (len, per) in [(8.0, 3.0), (5.0, 36.0)] {
            let a = t * 2 * .pi / per - .pi / 2
            c.move(to: CGPoint(x: cx, y: cy)); c.addLine(to: CGPoint(x: cx + CGFloat(cos(a) * len), y: cy + CGFloat(sin(a) * len)))
            c.strokePath()
        }
        var p = Pose(); breathe(&p, t)
        p.eyeDX = CGFloat(2 + 3 * (fmod(t, 3.2) < 1.6 ? 1 : 0.0))
        p.eyeDY = fmod(t, 3.2) < 1.6 ? -2 : 0
        p.legLift[3] = CGFloat(6 * max(0, sin(t * 2 * .pi / 0.7)))
        p.legLift[2] = CGFloat(6 * max(0, sin(t * 2 * .pi / 0.7 - 1.2)))
        if fmod(t, 3.9) > 3.75 { p.blink = 0.15 }
        drawMascot(c, p)
    }

    private static func hello(_ c: CGContext, _ t: Double) {
        var p = Pose(); breathe(&p, t)
        p.eyes = .happy
        p.rArm.rot = CGFloat(-72 + 20 * sin(t * 2 * .pi / 0.5))
        p.gy = CGFloat(-5 * abs(sin(t * .pi / 0.9))) * CGFloat(max(0, 1 - t / 2.4))
        drawMascot(c, p)
        wordBubble(c, "HI!", color: C.gold, bob: CGFloat(sin(t * 6)))
    }

    private static func bye(_ c: CGContext, _ t: Double) {
        var p = Pose(); breathe(&p, t)
        p.eyes = .happy
        p.rArm.rot = CGFloat(-70 + 22 * sin(t * 2 * .pi / 0.8))
        p.lArm.rot = CGFloat(35 + 10 * sin(t * 2 * .pi / 0.8 + 1))
        p.bodyRot = CGFloat(2 * sin(t * 2 * .pi / 0.8))
        drawMascot(c, p)
        wordBubble(c, "BYE", color: C.blue)
    }

    /// A tool failed: startled jump, wide eyes, smoke, a red "!?".
    private static func oops(_ c: CGContext, _ t: Double) {
        for j in 0..<3 {
            let q = fmod(t / 1.5 + Double(j) / 3, 1)
            let s = CGFloat(6 + 8 * q)
            box(c, fade(rgb(0xB0B0B0), 0.9 * (1 - q)), 30 + CGFloat(j) * 22, -2 - CGFloat(q * 20), s, s)
        }
        var p = Pose()
        p.eyes = .wide
        let jump = t < 0.28 ? sin(t / 0.28 * .pi) : 0
        p.gy = CGFloat(-11 * jump)
        if t > 0.1 { p.lArm.rot = 62; p.rArm.rot = -62 }
        p.bodyDX = CGFloat(1.6 * sin(t * 38)) * CGFloat(max(0, 1 - t / 1.4))
        drawMascot(c, p)
        glyphs(c, "!?", x: 112, y: -20, px: 4, color: C.red)
    }

    /// Permission denied: head shaking "no", hand up, a red no-entry sign.
    private static func denied(_ c: CGContext, _ t: Double) {
        let cx: CGFloat = 130, cy: CGFloat = -9, r: CGFloat = 10
        c.setStrokeColor(C.red); c.setLineWidth(4)
        c.strokeEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
        c.move(to: CGPoint(x: cx - 7, y: cy - 7)); c.addLine(to: CGPoint(x: cx + 7, y: cy + 7)); c.strokePath()
        var p = Pose(); breathe(&p, t)
        p.bodyDX = CGFloat(4 * sin(t * 2 * .pi / 0.5) * max(0, 1 - t / 2.6))
        p.eyeDX = CGFloat(3 * sin(t * 2 * .pi / 0.5 + 0.6))
        p.eyes = .focused
        p.rArm.rot = -86
        drawMascot(c, p)
    }

    /// An API error ended the turn: X eyes, a bandage, dizzy stars.
    private static func broken(_ c: CGContext, _ t: Double) {
        var p = Pose()
        p.eyes = .cross
        p.bodyRot = CGFloat(3 * sin(t * 2 * .pi / 1.6)); p.bodyDY = 3
        p.lArm.dy = 5; p.rArm.dy = 5
        drawMascot(c, p, bodyProp: { c in
            box(c, C.paper, 62, 3, 20, 20)
            box(c, C.red, 69, 6, 6, 14); box(c, C.red, 65, 10, 14, 6)
        })
        for i in 0..<3 {
            let a = t * 2 * .pi / 1.8 + Double(i) * 2 * .pi / 3
            sparkle(c, C.gold, CGFloat(53 + 34 * cos(a)), CGFloat(-9 + 8 * sin(a)), 5)
        }
    }

    /// A very long turn finished: trophy over the head and fireworks.
    private static func victory(_ c: CGContext, _ t: Double) {
        for (k, (cx, cy, off)) in [(130.0, 12.0, 0.0), (156.0, -4.0, 0.8)].enumerated() {
            let a = fmod(t + off, 1.6) / 1.2
            guard a < 1 else { continue }
            for i in 0..<8 {
                let ang = Double(i) * .pi / 4 + Double(k) * 0.4
                let rr = 4 + 28 * power2Out(a)
                let s = CGFloat(5 * (1 - a) + 1)
                box(c, C.confetti[(i + k) % C.confetti.count], CGFloat(cx + cos(ang) * rr) - s / 2, CGFloat(cy + sin(ang) * rr) - s / 2, s, s)
            }
        }
        var p = Pose(); breathe(&p, t)
        p.eyes = .happy
        p.lArm.rot = 62; p.rArm.rot = -62
        p.gy = CGFloat(-3 * abs(sin(t * 2 * .pi / 0.7)))
        drawMascot(c, p)
        c.saveGState()
        c.translateBy(x: 0, y: p.gy)
        box(c, C.gold, 44, -18, 20, 10); box(c, C.gold, 38, -16, 6, 6); box(c, C.gold, 64, -16, 6, 6)
        box(c, C.gold, 51, -8, 6, 5); box(c, rgb(0xC99A2E), 45, -3, 18, 4)
        box(c, rgb(0xFFF1B8), 47, -16, 3, 6)
        c.restoreGState()
    }

    /// A short turn finished: thumbs up and a green tick.
    private static func thumbsUp(_ c: CGContext, _ t: Double) {
        var p = Pose(); breathe(&p, t)
        p.eyes = .happy
        p.rArm.rot = -6; p.rArmReach = 11
        p.gy = CGFloat(-3 * abs(sin(t * 2 * .pi / 0.8)))
        drawMascot(c, p, prop: { c in
            box(c, C.clay, 112, 10, 9, 14)
        })
        let k = CGFloat(power2Out(clamp01(t / 0.3)))
        var rects: [CGRect] = []
        for (r, row) in checkGlyph.enumerated() {
            for (col, v) in row.enumerated() where v == "#" {
                rects.append(CGRect(x: 134 + CGFloat(col) * 5 * k, y: -18 + CGFloat(r) * 5 * k, width: 5 * k, height: 5 * k))
            }
        }
        c.setFillColor(C.green); c.beginPath(); c.addRects(rects); c.fillPath()
        sparkle(c, C.gold, 164, 8, CGFloat(5 * abs(sin(t * 4))))
    }

    // MARK: Hobbies

    private static func dancing(_ c: CGContext, _ t: Double) {
        let w = t * 2 * .pi / 0.8
        var p = Pose()
        p.eyes = .happy
        p.bodyRot = CGFloat(8 * sin(w)); p.bodyDX = CGFloat(4 * sin(w))
        p.bodyDY = CGFloat(-3 * abs(sin(w)))
        p.lArm.rot = CGFloat(45 + 40 * sin(w)); p.rArm.rot = CGFloat(-45 - 40 * sin(w + .pi))
        p.legLift = [CGFloat(6 * max(0, sin(w))), CGFloat(6 * max(0, sin(w))), CGFloat(6 * max(0, -sin(w))), CGFloat(6 * max(0, -sin(w)))]
        drawMascot(c, p)
        for j in 0..<3 {
            let ph = fmod(t / 2.0 + Double(j) / 3, 1)
            var rects: [CGRect] = []
            let x = 108 + CGFloat(j) * 18 + CGFloat(5 * sin(ph * 9)), y = 6 - CGFloat(ph) * 32
            for (r, row) in noteGlyph.enumerated() {
                for (col, v) in row.enumerated() where v == "#" {
                    rects.append(CGRect(x: x + CGFloat(col) * 3.2, y: y + CGFloat(r) * 3.2, width: 3.2, height: 3.2))
                }
            }
            c.setFillColor(fade(C.confetti[(j + 1) % C.confetti.count], sin(ph * .pi)))
            c.beginPath(); c.addRects(rects); c.fillPath()
        }
    }

    /// Fishing from the bank: rod, line, bobber and an occasional jumping fish.
    private static func fishing(_ c: CGContext, _ t: Double) {
        box(c, rgb(0x2C5E8A), 112, 64, 120, 22)
        for i in 0..<8 {
            let x = 112 + CGFloat(fmod(Double(i) * 17 + t * 8, 120))
            box(c, rgb(0x4D86B5), x, 66 + CGFloat(i % 3) * 6, 9, 2)
        }
        var p = Pose(); breathe(&p, t)
        p.rArmReach = 11
        p.rArm.rot = -12
        p.eyeDX = 3
        if fmod(t, 3.7) > 3.58 { p.blink = 0.15 }
        let bob = CGFloat(1.6 * sin(t * 2 * .pi / 1.8))
        drawMascot(c, p)
        c.setStrokeColor(C.wood); c.setLineWidth(2.6)                      // the rod
        c.move(to: CGPoint(x: 106, y: 30)); c.addLine(to: CGPoint(x: 150, y: -17)); c.strokePath()
        c.setStrokeColor(fade(C.paper, 0.8)); c.setLineWidth(1)            // the line
        c.move(to: CGPoint(x: 150, y: -17)); c.addLine(to: CGPoint(x: 156, y: 63 + bob)); c.strokePath()
        box(c, C.red, 153, 60 + bob, 6, 4); box(c, C.paper, 153, 64 + bob, 6, 3)
        let u = fmod(t, 7)
        if u > 5.4 && u < 6.4 {                                              // a fish leaps
            let k = u - 5.4
            let fx = 176 - CGFloat(k) * 22, fy = 62 - CGFloat(sin(k * .pi)) * 30
            box(c, C.blue, fx, fy, 12, 6); box(c, C.blue, fx + 12, fy - 2, 4, 10); box(c, C.eye, fx + 2, fy + 1, 2, 2)
        }
    }

    private static func coffee(_ c: CGContext, _ t: Double) {
        let u = fmod(t, 6)
        var lift = 0.0
        if u > 2.8 && u < 5.2 {
            let k = u < 3.6 ? power2InOut((u - 2.8) / 0.8) : u < 4.6 ? 1 : 1 - power2InOut((u - 4.6) / 0.6)
            lift = k
        }
        var p = Pose(); breathe(&p, t)
        p.rArmReach = 11
        p.rArm.rot = CGFloat(-4 - 56 * lift)
        if lift > 0.6 { p.blink = 0.12 } else { blink(&p, t) }
        p.bodyRot = CGFloat(-1.5 * lift)
        drawMascot(c, p, prop: { c in
            for j in 0..<3 {                                                 // steam
                let q = fmod(t / 1.6 + Double(j) / 3, 1)
                box(c, fade(C.paper, 0.6 * (1 - q)), 112 + CGFloat(j) * 6 + CGFloat(2 * sin(q * 8 + Double(j))), 16 - CGFloat(q * 14), 3, 4)
            }
            box(c, C.paper, 108, 22, 17, 17)
            box(c, rgb(0x3B2417), 109, 23, 15, 4)
            box(c, C.paper, 125, 26, 5, 3); box(c, C.paper, 128, 26, 3, 9); box(c, C.paper, 125, 33, 5, 3)
            box(c, C.clay, G.rArm.minX + 12, G.rArm.minY + 4, 14, 14)
        })
    }

    /// A telescope, twinkling stars and a shooting star.
    private static func stargazing(_ c: CGContext, _ t: Double) {
        let stars: [(CGFloat, CGFloat)] = [(112, -14), (150, -12), (172, 6), (160, 36), (122, -2), (184, -16), (140, 8)]
        for (i, s) in stars.enumerated() {
            sparkle(c, i % 2 == 0 ? C.paper : C.gold, s.0, s.1, CGFloat(4 * abs(sin(t * 1.6 + Double(i) * 1.3))))
        }
        let u = fmod(t, 6)
        if u < 0.9 {
            let k = CGFloat(u / 0.9)
            let x = 196 - 60 * k, y = -20 + 38 * k
            box(c, C.paper, x, y, 5, 5)
            for j in 1..<5 { box(c, fade(C.paper, 0.6 - 0.14 * Double(j)), x + CGFloat(j) * 7, y - CGFloat(j) * 4.6, 4, 4) }
        }
        c.setStrokeColor(C.steelDark); c.setLineWidth(3)                      // tripod
        for fx in [120.0, 138.0, 156.0] {
            c.move(to: CGPoint(x: 138, y: 50)); c.addLine(to: CGPoint(x: fx, y: 86)); c.strokePath()
        }
        c.saveGState()
        c.translateBy(x: 138, y: 48); c.rotate(by: rad(-38))
        box(c, C.steel, -8, -7, 42, 12)
        box(c, C.steelDark, -8, -7, 9, 12)
        box(c, rgb(0x6A9BCC), 34, -9, 5, 16)
        c.restoreGState()
        var p = Pose(); breathe(&p, t)
        p.eyeDX = 3; p.eyeDY = -3; p.bodyRot = -2
        drawMascot(c, p)
    }
}
