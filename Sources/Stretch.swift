import Cocoa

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
