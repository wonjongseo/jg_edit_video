import UIKit
import CoreText

// SVG와 유사한 제한된 경로 명령을 Core Graphics로 변환해 확대 시 해상도에 맞게 다시 그립니다.
@MainActor
enum StickerPackArtwork {
    private static var paths: [String: CGPath] = [:]
    private static let fixed: [String: String] = [
        "ink": "344054", "white": "FFFFFF", "cream": "FFF8EC", "blush": "E97895", "pink": "F0A1C5",
        "yellow": "F9CD64", "green": "78C3A0", "blue": "7CA9EB", "brown": "B88868"
    ]

    private static func color(_ hex: String) -> UIColor {
        OverlayArtwork.color(hex: hex) ?? .white
    }

    private static func mixed(_ base: UIColor, with other: UIColor, amount: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        var rr: CGFloat = 0, gg: CGFloat = 0, bb: CGFloat = 0, aa: CGFloat = 0
        guard base.getRed(&r, green: &g, blue: &b, alpha: &a),
              other.getRed(&rr, green: &gg, blue: &bb, alpha: &aa) else { return base }
        let t = min(1, max(0, amount))
        return UIColor(red: r + (rr-r)*t, green: g + (gg-g)*t, blue: b + (bb-b)*t, alpha: a)
    }

    static func primaryColor(_ design: StickerPackDesign) -> UIColor {
        let base = color(design.motif.palette.first ?? "A78BFA")
        switch design.style {
        case .pastel, .paper: return mixed(base, with: .white, amount: 0.23)
        case .line: return base
        case .retro: return mixed(base, with: color("E98D58"), amount: 0.16)
        case .glossy, .motion: return base
        }
    }

    static func outlineColor(_ design: StickerPackDesign) -> UIColor { color(design.style.defaultOutline) }

    private static func roleColor(_ layer: StickerVectorLayer, design: StickerPackDesign, item: CanvasOverlay) -> UIColor {
        roleColor(layer.role, design: design, item: item)
    }

    private static func roleColor(_ role: String, design: StickerPackDesign, item: CanvasOverlay) -> UIColor {
        let palette = design.motif.palette
        if role == "primary" {
            if item.textColor == "transparent" { return .clear }
            if let hex = item.textColor { return color(hex) }
            return primaryColor(design)
        }
        let hex: String
        switch role {
        case "secondary": hex = palette.count > 1 ? palette[1] : "FFF0DC"
        case "accent": hex = palette.count > 2 ? palette[2] : "9263C7"
        default: hex = fixed[role] ?? "344054"
        }
        let raw = color(hex)
        if ["ink", "white", "cream"].contains(role) { return raw }
        switch design.style {
        case .pastel, .paper: return mixed(raw, with: .white, amount: 0.15)
        case .retro: return mixed(raw, with: color("DE7A42"), amount: 0.10)
        default: return raw
        }
    }

    private static func vectorPath(_ source: String) -> CGPath? {
        if let path = paths[source] { return path }
        let tokens = source.split(whereSeparator: { $0.isWhitespace })
        let path = CGMutablePath()
        var index = 0
        func number() -> CGFloat? {
            guard index < tokens.count, let value = Double(tokens[index]), value.isFinite else { return nil }
            index += 1
            return CGFloat(value)
        }
        func point() -> CGPoint? {
            guard let x = number(), let y = number() else { return nil }
            return CGPoint(x: x, y: y)
        }
        while index < tokens.count {
            let command = tokens[index]
            index += 1
            switch command {
            case "M":
                guard let p = point() else { return nil }; path.move(to: p)
            case "L":
                guard let p = point() else { return nil }; path.addLine(to: p)
            case "Q":
                guard let c = point(), let p = point() else { return nil }; path.addQuadCurve(to: p, control: c)
            case "C":
                guard let a = point(), let b = point(), let p = point() else { return nil }; path.addCurve(to: p, control1: a, control2: b)
            case "Z": path.closeSubpath()
            default: return nil
            }
        }
        paths[source] = path
        return path
    }

    private static func stroke(_ path: CGPath, color: UIColor, width: CGFloat, in context: CGContext) {
        guard color.cgColor.alpha > 0, width > 0 else { return }
        context.addPath(path); context.setStrokeColor(color.cgColor)
        context.setLineWidth(width); context.setLineCap(.round); context.setLineJoin(.round)
        context.strokePath()
    }

    private static func fill(_ path: CGPath, color: UIColor, glossy: Bool, in context: CGContext) {
        guard color.cgColor.alpha > 0 else { return }
        if glossy, let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                             colors: [mixed(color, with: .white, amount: 0.52).cgColor,
                                                      color.cgColor,
                                                      mixed(color, with: .black, amount: 0.26).cgColor] as CFArray,
                                             locations: [0, 0.46, 1]) {
            let box = path.boundingBoxOfPath
            if box.height > 0 {
                context.saveGState()
                context.addPath(path); context.clip(using: .evenOdd)
                context.drawLinearGradient(gradient, start: CGPoint(x: box.midX, y: box.minY),
                                           end: CGPoint(x: box.midX, y: box.maxY),
                                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                context.restoreGState()
                return
            }
        }
        context.addPath(path); context.setFillColor(color.cgColor); context.drawPath(using: .eoFill)
    }

    private static func luminance(_ color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return 0 }
        func linear(_ x: CGFloat) -> CGFloat {
            x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    static func textContrast(_ a: UIColor, _ b: UIColor) -> CGFloat {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    // Contrast is based on the actual style and user-selected fill. A small opposite
    // halo protects floating marks and gradients whose full range cannot reach 4.5:1.
    static func textColors(_ layer: StickerVectorLayer, design: StickerPackDesign,
                           item: CanvasOverlay) -> (fill: UIColor, outline: UIColor?) {
        let preferred = roleColor(layer, design: design, item: item)
        let darkened = mixed(preferred, with: .black, amount: 0.48)
        let candidates = [preferred, darkened, UIColor.black, UIColor.white]
        let halo: (UIColor) -> UIColor = { textContrast($0, .black) >= textContrast($0, .white) ? .black : .white }
        guard let role = layer.textBackgroundRole else {
            return (preferred, halo(preferred))
        }
        var background = roleColor(role, design: design, item: item)
        guard background.cgColor.alpha > 0 else { return (preferred, halo(preferred)) }
        if design.style == .line && role == "primary" && item.textColor == nil {
            background = mixed(background, with: .white, amount: 0.80)
        }
        let glossy = (design.style == .glossy || design.style == .motion) && role != "ink"
        let samples = glossy ? [mixed(background, with: .white, amount: 0.52),
                               background, mixed(background, with: .black, amount: 0.26)] : [background]
        func score(_ candidate: UIColor) -> CGFloat {
            samples.map { textContrast(candidate, $0) }.min() ?? 1
        }
        if let readable = candidates.first(where: { score($0) >= 4.5 }) {
            return (readable, glossy ? halo(readable) : nil)
        }
        let best = candidates.max(by: { score($0) < score($1) }) ?? preferred
        return (best, halo(best))
    }

    // Measure visible glyphs rather than the nominal font line height. Drawing the
    // same Core Text lines through an explicit y-up transform also keeps the preview
    // and output independent of UIKit's implicit text drawing context.
    private static func drawText(_ value: String, in box: CGRect, color: UIColor,
                                 outline: UIColor?, style: StickerPackStyle, context: CGContext) {
        let lines = value.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard !lines.isEmpty, box.width > 0, box.height > 0 else { return }
        let reference: CGFloat = 32
        let weight: UIFont.Weight = style == .line ? .heavy : .black
        let normal = UIFont.systemFont(ofSize: reference, weight: weight)
        let preferred: UIFontDescriptor.SystemDesign = style == .retro && lines.allSatisfy { $0.count <= 5 }
            ? .monospaced : .rounded
        let font = normal.fontDescriptor.withDesign(preferred).map { UIFont(descriptor: $0, size: reference) } ?? normal
        let ctFont = CTFontCreateWithName(font.fontName as CFString, reference, nil)
        var attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): ctFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor
        ]
        if let outline {
            attributes[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = outline.cgColor
            attributes[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = -9.0
        }
        let measured = lines.map { value -> (CTLine, CGRect) in
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: attributes) as CFAttributedString)
            let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            return (line, bounds.isNull || bounds.isEmpty ? CGRect(x: 0, y: 0, width: 1, height: font.capHeight) : bounds)
        }
        let spacing = reference * 0.13
        let padding: CGFloat = outline == nil ? 1 : 2.5
        let width = (measured.map { $0.1.width }.max() ?? 1) + padding * 2
        let height = measured.reduce(CGFloat(0)) { $0 + $1.1.height }
            + spacing * CGFloat(max(0, measured.count - 1)) + padding * 2
        let scale = min(box.width / width, box.height / height)
        guard scale.isFinite, scale > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: box.midX, y: box.midY)
        context.scaleBy(x: scale, y: -scale)
        context.textMatrix = .identity
        var top = height / 2 - padding
        for (line, bounds) in measured {
            context.textPosition = CGPoint(x: -bounds.midX, y: top - bounds.maxY)
            CTLineDraw(line, context)
            top -= bounds.height + spacing
        }
    }

    static func draw(_ design: StickerPackDesign, item: CanvasOverlay, in rect: CGRect, context: CGContext) {
        let edge = min(rect.width, rect.height)
        guard edge > 0 else { return }
        let inset: CGFloat = item.stickerShadow == true ? 0.88 : 1
        let side = edge * inset
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.midX - side/2, y: rect.midY - side/2)
        context.scaleBy(x: side/100, y: side/100)
        let style = design.style
        let glossy = style == .glossy || style == .motion
        let border = item.stickerStrokeColor == "transparent" ? UIColor.clear
            : item.stickerStrokeColor.map { color($0) } ?? outlineColor(design)
        let strokeWidth = CGFloat(item.stickerStrokeWidth == nil ? design.style.defaultStroke : item.safeStickerStrokeWidth) * 100
        let layers = design.motif.layers
        // 다이컷/레트로 스타일의 외곽 장식은 뒤에서 한 번만 그려 내부 레이어를 가리지 않습니다.
        if (style == .paper || style == .retro) && item.textColor != "transparent" && border.cgColor.alpha > 0 && strokeWidth > 0 {
            context.saveGState()
            if style == .retro { context.translateBy(x: 2.8, y: 3.2) }
            let back = style == .paper ? UIColor.white : color("392B42")
            for layer in layers {
                guard let raw = layer.path, let path = vectorPath(raw) else { continue }
                if layer.line != true && layer.outline != false {
                    fill(path, color: back, glossy: false, in: context)
                    stroke(path, color: back, width: style == .paper ? 6 : 3.5, in: context)
                } else if layer.line == true && layer.role == "primary" {
                    stroke(path, color: back, width: CGFloat(layer.width ?? 3) + 4, in: context)
                }
            }
            context.restoreGState()
        }
        for layer in layers {
            var tone = roleColor(layer, design: design, item: item)
            if let value = layer.text, let b = layer.box, b.count == 4 {
                let box = CGRect(x: b[0], y: b[1], width: b[2], height: b[3])
                let colors = textColors(layer, design: design, item: item)
                drawText(value, in: box, color: colors.fill, outline: colors.outline, style: style, context: context)
                continue
            }
            guard let raw = layer.path, let path = vectorPath(raw) else { continue }
            if layer.line == true {
                let originalWidth = CGFloat(layer.width ?? 3)
                let width = style == .line ? originalWidth * 0.72 : originalWidth
                if layer.role == "primary" && (item.stickerStrokeColor != nil || item.stickerStrokeWidth != nil) && strokeWidth > 0 {
                    stroke(path, color: border, width: width + strokeWidth, in: context)
                }
                if glossy && layer.role == "primary" && tone.cgColor.alpha > 0 {
                    stroke(path, color: mixed(tone, with: .black, amount: 0.25), width: width, in: context)
                    stroke(path, color: mixed(tone, with: .white, amount: 0.42), width: width * 0.50, in: context)
                } else {
                    stroke(path, color: tone, width: width, in: context)
                }
                continue
            }
            if style == .line && item.textColor == nil && layer.outline != false && layer.role == "primary" && tone.cgColor.alpha > 0 {
                tone = mixed(tone, with: .white, amount: 0.80)
            }
            fill(path, color: tone, glossy: glossy && layer.outline != false && layer.role != "ink", in: context)
            if layer.outline != false {
                stroke(path, color: border, width: strokeWidth, in: context)
            }
        }
    }
}
