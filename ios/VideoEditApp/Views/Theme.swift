import SwiftUI
import ImageIO
import UIKit

enum AppTheme {
    static let background = adaptive(dark: UIColor(red: 0.055, green: 0.051, blue: 0.085, alpha: 1), light: UIColor(red: 0.96, green: 0.97, blue: 0.98, alpha: 1))
    static let surface = adaptive(dark: UIColor(red: 0.10, green: 0.095, blue: 0.15, alpha: 1), light: .white)
    static let elevated = adaptive(dark: UIColor(red: 0.16, green: 0.15, blue: 0.23, alpha: 1), light: UIColor(red: 0.90, green: 0.92, blue: 0.95, alpha: 1))
    static let accent = adaptive(dark: UIColor(red: 0.73, green: 0.66, blue: 1, alpha: 1), light: UIColor(red: 0.38, green: 0.24, blue: 0.77, alpha: 1))
    static let accentForeground = adaptive(dark: UIColor(red: 0.09, green: 0.05, blue: 0.18, alpha: 1), light: .white)
    static let primaryText = adaptive(dark: .white, light: UIColor(red: 0.10, green: 0.11, blue: 0.13, alpha: 1))
    static let secondaryText = adaptive(dark: UIColor(red: 0.60, green: 0.62, blue: 0.67, alpha: 1), light: UIColor(red: 0.36, green: 0.39, blue: 0.44, alpha: 1))

    static let video = Color(red: 0.35, green: 0.65, blue: 1)
    static let text = Color(red: 0.84, green: 0.61, blue: 1)
    static let sticker = Color(red: 1, green: 0.70, blue: 0.42)
    static let audio = Color(red: 0.32, green: 0.85, blue: 0.68)
    static let line = secondaryText.opacity(0.18)

    private static func adaptive(dark: UIColor, light: UIColor) -> Color {
        Color(uiColor: UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light })
    }
}

extension Double {
    var timeLabel: String {
        let total = max(0, Int(self))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

// 렌더링에 사용하는 동일한 스티커/텍스트 원본을 미리보기와 내보내기가 공유합니다.
enum OverlayArtwork {
    @MainActor
    static func image(for item: CanvasOverlay, size: CGSize) -> UIImage {
        let size = CGSize(width: max(1, size.width), height: max(1, size.height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let rect = CGRect(origin: .zero, size: size)
            if let value = item.text {
                var foreground = UIColor.white
                var background = UIColor.clear
                var weight = UIFont.Weight.bold
                switch item.style {
                case "clean": weight = .semibold
                case "paper": foreground = UIColor(white: 0.12, alpha: 1); background = UIColor(white: 0.98, alpha: 0.95)
                case "violet": background = UIColor(red: 0.34, green: 0.19, blue: 0.73, alpha: 0.95)
                case "cinema": weight = .regular
                default: background = UIColor.black.withAlphaComponent(0.65)
                }
                if let hex = item.textColor, let rgb = UInt(hex, radix: 16) {
                    foreground = UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
                }
                background.setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: size.height * 0.16).fill()
                let para = NSMutableParagraphStyle()
                para.alignment = item.textAlignment == "left" ? .left : item.textAlignment == "right" ? .right : .center
                para.lineBreakMode = .byWordWrapping
                let fontSize = min(size.height * 0.43, size.width * 0.14)
                let baseFont = item.fontName.flatMap { UIFont(name: $0, size: fontSize) } ?? UIFont.systemFont(ofSize: fontSize, weight: weight)
                let font: UIFont
                if item.isItalic == true, let descriptor = baseFont.fontDescriptor.withSymbolicTraits(baseFont.fontDescriptor.symbolicTraits.union(.traitItalic)) {
                    font = UIFont(descriptor: descriptor, size: fontSize)
                } else { font = baseFont }
                var attributes: [NSAttributedString.Key: Any] = [
                    .font: font, .foregroundColor: foreground, .paragraphStyle: para,
                    .kern: (item.letterSpacing ?? 0) * Double(fontSize) / 20
                ]
                if item.isUnderlined == true { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                if item.outline == true { attributes[.strokeColor] = UIColor.black; attributes[.strokeWidth] = -3.0 }
                let inset = rect.insetBy(dx: size.width * 0.045, dy: size.height * 0.06)
                let string = NSAttributedString(string: value, attributes: attributes)
                let measured = string.boundingRect(with: inset.size, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                let height = min(inset.height, ceil(measured.height))
                string.draw(with: CGRect(x: inset.minX, y: rect.midY - height / 2, width: inset.width, height: height),
                            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            } else if let sticker = item.sticker {
                let font = UIFont.systemFont(ofSize: min(size.width, size.height) * 0.72)
                let attributes: [NSAttributedString.Key: Any] = [.font: font]
                let measured = (sticker as NSString).size(withAttributes: attributes)
                (sticker as NSString).draw(at: CGPoint(x: rect.midX - measured.width / 2, y: rect.midY - measured.height / 2), withAttributes: attributes)
            } else if let image = UIImage(named: "FrameSparkle") {
                let factor = min(size.width / image.size.width, size.height / image.size.height)
                let w = image.size.width * factor, h = image.size.height * factor
                image.draw(in: CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
            }
        }
    }
}

// GIF 프레임과 표시 시간을 프로젝트 시간에 맞춰 반복합니다.
enum GIFFrames {
    static func load(_ url: URL) -> [(CGImage, Double)] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return [] }
        return (0..<CGImageSourceGetCount(source)).compactMap { index in
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { return nil }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            return (image, max(0.02, delay))
        }
    }
    static func frame(_ frames: [(CGImage, Double)], at time: Double) -> CGImage? {
        let duration = frames.reduce(0) { $0 + $1.1 }
        guard duration > 0 else { return nil }
        var elapsed = max(0, time).truncatingRemainder(dividingBy: duration)
        for (image, delay) in frames { if elapsed < delay { return image }; elapsed -= delay }
        return frames.last?.0
    }
}
