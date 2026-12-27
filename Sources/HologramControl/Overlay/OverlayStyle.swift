import AppKit

@MainActor
enum Palette {
    static let cyan = CGColor(srgbRed: 0.36, green: 0.90, blue: 1.0, alpha: 1)
    static let amber = CGColor(srgbRed: 1.0, green: 0.72, blue: 0.28, alpha: 1)
    static let white = CGColor(srgbRed: 0.93, green: 0.99, blue: 1.0, alpha: 1)
    /// Drawn behind every bright line so the overlay stays visible on white pages.
    static let backing = CGColor(srgbRed: 0.0, green: 0.07, blue: 0.12, alpha: 0.6)
    static let panel = CGColor(srgbRed: 0.01, green: 0.07, blue: 0.11, alpha: 0.82)
}

/// A glowing line: a dark backing, a soft halo, and a bright core. Stacking strokes is much cheaper than
/// a blurred shadow on something that redraws every frame.
@MainActor
final class GlowLine {
    let layer = CALayer()
    private let strokes: [CAShapeLayer]

    init(width: CGFloat, color: CGColor = Palette.cyan) {
        let looks: [(CGFloat, CGColor, Float)] = [
            (width + 5, Palette.backing, 1), (width + 7, color, 0.18), (width + 3, color, 0.30), (width, color, 1),
        ]
        strokes = looks.map { width, color, opacity in
            let stroke = CAShapeLayer()
            stroke.fillColor = nil
            stroke.strokeColor = color
            stroke.lineWidth = width
            stroke.opacity = opacity
            stroke.lineCap = .round
            stroke.lineJoin = .round
            return stroke
        }
        strokes.forEach(layer.addSublayer)
    }

    var path: CGPath? {
        get { strokes[0].path }
        set { strokes.forEach { $0.path = newValue } }
    }

    var color: CGColor? {
        get { strokes[3].strokeColor }
        set { strokes.dropFirst().forEach { $0.strokeColor = newValue } }
    }

    var end: CGFloat {
        get { strokes[0].strokeEnd }
        set { strokes.forEach { $0.strokeEnd = newValue } }
    }
}

/// Text on a dark capsule.
@MainActor
final class HUDLabel {
    let layer = CALayer()
    private let textLayer = CATextLayer()
    private let font: NSFont
    private let padding: CGSize
    private var color = Palette.white

    init(size: CGFloat, padding: CGSize, scale: CGFloat) {
        font = .monospacedSystemFont(ofSize: size, weight: .medium)
        self.padding = padding
        layer.backgroundColor = Palette.panel
        layer.borderColor = Palette.cyan.copy(alpha: 0.5)
        layer.borderWidth = 1
        textLayer.contentsScale = scale
        textLayer.alignmentMode = .center
        // Text is redrawn after the transaction ends, so turning off animations there isn't enough to
        // stop the old text from fading into the new.
        textLayer.actions = ["contents": NSNull()]
        layer.addSublayer(textLayer)
    }

    /// Sizes the capsule to fit. The caller sets the position, which is its center.
    func set(_ text: String) {
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor(cgColor: color)!])
        let size = string.size()
        textLayer.string = string
        layer.bounds = CGRect(x: 0, y: 0, width: ceil(size.width) + padding.width * 2, height: ceil(size.height) + padding.height * 2)
        layer.cornerRadius = layer.bounds.height / 2
        textLayer.frame = CGRect(x: 0, y: padding.height, width: layer.bounds.width, height: ceil(size.height))
    }
}

extension CGPath {
    @MainActor
    static func arc(radius: CGFloat, from start: CGFloat = 0, sweep: CGFloat = 2 * .pi) -> CGPath {
        let path = CGMutablePath()
        path.addArc(center: .zero, radius: radius, startAngle: start, endAngle: start + sweep, clockwise: false)
        return path
    }

    /// L-shaped marks at the four corners of a rectangle.
    static func corners(of rect: CGRect, length: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for (x, dx) in [(rect.minX, length), (rect.maxX, -length)] {
            for (y, dy) in [(rect.minY, length), (rect.maxY, -length)] {
                path.move(to: CGPoint(x: x + dx, y: y))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x, y: y + dy))
            }
        }
        return path
    }
}
