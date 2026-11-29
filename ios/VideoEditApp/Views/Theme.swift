import SwiftUI
import ImageIO
import UIKit
import CoreText

// 파일 이름을 함께 보존하여 프로젝트를 다시 열거나 내보낼 때도 가져온 글꼴을 복원합니다.
struct TextFontChoice: Identifiable, Equatable {
    let title: String
    let name: String?
    let file: String?

    var id: String { file.map { "file:" + $0 } ?? name.map { "font:" + $0 } ?? "system" }
    static let system = TextFontChoice(title: "시스템", name: nil, file: nil)

    func matches(_ item: CanvasOverlay) -> Bool {
        name == item.fontName && file == item.fontFile
    }
}

enum FontImportError: LocalizedError {
    case unsupportedFormat
    case invalidFont
    case nameConflict(String)
    case cannotActivate(String)
    case targetChanged

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat:
            return "TTF 또는 OTF 글꼴 파일을 선택해 주세요. ZIP 파일은 먼저 압축을 풀어야 합니다."
        case .invalidFont:
            return "읽을 수 없는 글꼴 파일입니다. 파일이 손상되었거나 실제 TTF/OTF 형식이 아닐 수 있습니다."
        case .nameConflict(let name):
            return "이미 다른 글꼴이 같은 내부 이름(\(name))으로 등록되어 있습니다. 다른 버전 또는 다른 이름의 글꼴 파일을 선택해 주세요."
        case .cannotActivate(let name):
            return "글꼴(\(name))을 등록하지 못했습니다. 다른 TTF/OTF 파일을 선택해 주세요."
        case .targetChanged:
            return "글꼴을 적용할 텍스트가 변경되었습니다. 텍스트를 다시 선택해 주세요."
        }
    }
}

enum ProjectFont {
    // 같은 파일을 다시 열면 CoreText에 반복 등록하지 않습니다.
    @MainActor private static var activatedNames: [URL: String] = [:]
    @MainActor private static var activatedSources: [String: URL] = [:]
    private static let supportedExtensions: Set<String> = ["ttf", "otf"]
    // 사용자 글꼴 등록 전에 시스템 목록을 한 번 읽습니다.
    @MainActor static let systemChoices: [TextFontChoice] = {
        var seen = Set<String>()
        return UIFont.familyNames.sorted { $0.localizedCompare($1) == .orderedAscending }.flatMap { family in
            UIFont.fontNames(forFamilyName: family).sorted().compactMap { name -> TextFontChoice? in
                guard seen.insert(name).inserted else { return nil }
                return TextFontChoice(title: name.replacingOccurrences(of: "-", with: " "), name: name, file: nil)
            }
        }
    }()

    @MainActor static let recommendedChoices: [TextFontChoice] = {
        let preferred: [(String, String)] = [
            ("한글 고딕", "AppleSDGothicNeo-Regular"), ("한글 굵게", "AppleSDGothicNeo-Bold"),
            ("고딕", "HelveticaNeue"), ("명조", "Georgia"), ("고정폭", "Menlo"),
            ("굵은체", "AvenirNext-Bold"), ("모던", "AvenirNext-DemiBold"),
            ("둥근체", "ArialRoundedMTBold"), ("클래식", "TimesNewRomanPSMT"),
            ("세리프", "Baskerville"), ("손글씨", "SnellRoundhand"),
            ("포스터", "Impact"), ("디지털", "CourierNewPSMT"),
            ("일본어 고딕", "HiraginoSans-W3"), ("일본어 명조", "HiraginoMinchoProN-W3")
        ]
        return [.system] + preferred.compactMap { title, name in
            guard UIFont(name: name, size: 20) != nil else { return nil }
            return TextFontChoice(title: title, name: name, file: nil)
        }
    }()

    private static func fontFiles(in directory: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        return urls.filter {
            $0.lastPathComponent.hasPrefix("font_") &&
                supportedExtensions.contains($0.pathExtension.lowercased()) &&
                (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    @MainActor static func importedChoices(in directory: URL) -> [TextFontChoice] {
        fontFiles(in: directory).compactMap { try? importedChoice(at: $0) }
    }

    @MainActor private static func importedChoice(at url: URL) throws -> TextFontChoice {
        let name = try register(url)
        let font = CTFontCreateWithName(name as CFString, 12, nil)
        let title = CTFontCopyFullName(font) as String
        return TextFontChoice(title: title.isEmpty ? name : title, name: name, file: url.lastPathComponent)
    }

    @MainActor static func importFile(_ source: URL, into directory: URL) throws -> TextFontChoice {
        let ext = source.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else { throw FontImportError.unsupportedFormat }

        // 파일 앱의 복사 모드와 보안 범위 URL 모두 지원하며 원본은 변경하지 않습니다.
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }

        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)

        // 동일한 파일을 중복 복사하거나 같은 글꼴을 반복 등록하지 않습니다.
        if let existing = fontFiles(in: directory).first(where: { sameFile($0, source) }) {
            return try importedChoice(at: existing)
        }

        let destination = directory.appendingPathComponent("font_\(UUID().uuidString).\(ext)")
        do {
            try manager.copyItem(at: source, to: destination)
            return try importedChoice(at: destination)
        } catch {
            try? manager.removeItem(at: destination)
            throw error
        }
    }

    private static func sameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        let left = lhs.standardizedFileURL.resolvingSymlinksInPath()
        let right = rhs.standardizedFileURL.resolvingSymlinksInPath()
        return left == right || FileManager.default.contentsEqual(atPath: left.path, andPath: right.path)
    }

    @MainActor static func register(_ url: URL) throws -> String {
        let source = url.standardizedFileURL.resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: source.path) else { throw FontImportError.invalidFont }
        if let cached = activatedNames[source], UIFont(name: cached, size: 12) != nil { return cached }

        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(source as CFURL) as? [CTFontDescriptor],
              let descriptor = descriptors.first,
              let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String,
              !name.isEmpty else {
            throw FontImportError.invalidFont
        }

        var error: Unmanaged<CFError>?
        let registered = CTFontManagerRegisterFontsForURL(source as CFURL, .process, &error)
        // 실패 시에도 CoreText가 반환한 에러 객체의 소유권을 정리합니다.
        _ = error?.takeRetainedValue()
        guard UIFont(name: name, size: 12) != nil else {
            if registered { CTFontManagerUnregisterFontsForURL(source as CFURL, .process, nil) }
            throw FontImportError.cannotActivate(name)
        }
        if !registered {
            // 같은 PostScript 이름의 시스템 글꼴을 잘못 사용하여 성공으로 표시하지 않습니다.
            // 이전 등록 파일 또는 실제 글꼴 URL과 내용이 동일할 때만 재사용합니다.
            let active = CTFontCreateWithName(name as CFString, 12, nil)
            let activeURL = CTFontCopyAttribute(active, kCTFontURLAttribute) as? URL
            let knownURL = activatedSources[name]
            let sameAsRegistered = [knownURL, activeURL].compactMap { $0 }.contains { sameFile($0, source) }
            guard sameAsRegistered else { throw FontImportError.nameConflict(name) }
        }
        activatedNames[source] = name
        activatedSources[name] = source
        OverlayArtwork.clearLayoutCache()
        return name
    }

    @MainActor static func hasMissingLetterGlyphs(in text: String, fontName: String) -> Bool {
        let font = CTFontCreateWithName(fontName as CFString, 12, nil)
        let characters = CTFontCopyCharacterSet(font) as CharacterSet
        // 공백, 이모지, 구두점에 대한 정상적인 대체 글꼴 사용은 경고하지 않습니다.
        return text.unicodeScalars.contains {
            CharacterSet.letters.contains($0) && !characters.contains($0)
        }
    }
}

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
    struct Layout {
        let size: CGSize
        let fontSize: CGFloat?
    }

    private struct LayoutKey: Hashable {
        let text: String
        let fontName: String?
        let style: String?
        let italic: Bool
        let letterSpacing: Double
        let lineSpacing: Double
        let scale: Double
        let boxWidth: Double?
        let boxHeight: Double?
        let canvasWidth: CGFloat
        let canvasHeight: CGFloat
    }
    @MainActor private static var layoutCache: [LayoutKey: Layout] = [:]
    // 현재 서식과 크기만 키에 포함합니다. 이동/재생 중에는 이미지가 재생성되지 않습니다.
    @MainActor private static let previewCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 64
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    @MainActor static func clearLayoutCache() {
        layoutCache.removeAll()
        previewCache.removeAllObjects()
    }

    @MainActor
    static func previewImage(for item: CanvasOverlay, size: CGSize, fontSize: CGFloat?) -> UIImage {
        // 배열의 디버그 표현은 개별 값의 경계를 보존합니다.
        let fields: [String?] = [
            item.text, item.style, item.sticker, item.shape, item.gifFile,
            item.textColor, item.fontName, item.fontFile, item.textAlignment,
            item.textBackground, item.textBackgroundOpacity.map { String($0) }, String(item.isItalic ?? false),
            String(item.isUnderlined ?? false), String(item.outline ?? false),
            String(item.textShadow ?? false), String(item.letterSpacing ?? 0),
            String(item.lineSpacing ?? 0), String(Double(size.width)),
            String(Double(size.height)), fontSize.map { String(Double($0)) }
        ]
        let key = String(reflecting: fields) as NSString
        if let cached = previewCache.object(forKey: key) { return cached }
        let rendered = image(for: item, size: size, fontSize: fontSize)
        let cost = rendered.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        previewCache.setObject(rendered, forKey: key, cost: cost)
        return rendered
    }

    @MainActor
    static func layout(for item: CanvasOverlay, in canvas: CGSize) -> Layout {
        guard let text = item.text else { return Layout(size: item.size(in: canvas), fontSize: nil) }
        let edge = min(canvas.width, canvas.height)
        guard edge > 0, canvas.width > 0, canvas.height > 0 else { return Layout(size: .zero, fontSize: nil) }
        let key = LayoutKey(text: text, fontName: item.fontName, style: item.style, italic: item.isItalic == true,
                            letterSpacing: item.letterSpacing ?? 0, lineSpacing: item.lineSpacing ?? 0,
                            scale: item.safeScale, boxWidth: item.textBoxWidth, boxHeight: item.textBoxHeight, canvasWidth: canvas.width, canvasHeight: canvas.height)
        if let cached = layoutCache[key] { return cached }
        let defaultWidth = min(canvas.width * 0.86, edge * 0.84)
        let baseWidth = item.textBoxWidth.map { min(1, max(0.15, $0)) * canvas.width } ?? defaultWidth
        let width = min(canvas.width * 0.96, max(1, baseWidth * item.safeScale))
        let maxHeight = max(1, canvas.height * 0.96)
        let manualHeight = item.textBoxHeight.map { min(maxHeight, max(canvas.height * 0.05, $0 * canvas.height * item.safeScale)) }
        let availableHeight = manualHeight ?? maxHeight
        let desiredFont = max(1, min(edge * 0.16 * 0.43 * item.safeScale, width * 0.14))
        func textHeight(_ fontSize: CGFloat) -> CGFloat {
            let weight: UIFont.Weight = item.style == "clean" ? .semibold : item.style == "cinema" ? .regular : .bold
            let base = item.fontName.flatMap { UIFont(name: $0, size: fontSize) } ?? UIFont.systemFont(ofSize: fontSize, weight: weight)
            let font: UIFont
            if item.isItalic == true, let descriptor = base.fontDescriptor.withSymbolicTraits(base.fontDescriptor.symbolicTraits.union(.traitItalic)) {
                font = UIFont(descriptor: descriptor, size: fontSize)
            } else { font = base }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            paragraph.lineSpacing = CGFloat(max(0, item.lineSpacing ?? 0)) * fontSize / 20
            let string = NSAttributedString(string: text.isEmpty ? " " : text, attributes: [.font: font, .paragraphStyle: paragraph, .kern: (item.letterSpacing ?? 0) * Double(fontSize) / 20])
            return ceil(string.boundingRect(with: CGSize(width: width * 0.91, height: 1_000_000), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
        }
        var fontSize = desiredFont
        if textHeight(fontSize) > availableHeight * 0.84 {
            var low: CGFloat = 0.1, high = fontSize
            for _ in 0..<14 {
                let middle = (low + high) / 2
                if textHeight(middle) <= availableHeight * 0.84 { low = middle } else { high = middle }
            }
            fontSize = low
        }
        let automaticHeight = min(maxHeight, max(min(edge * 0.16 * item.safeScale, maxHeight), ceil(textHeight(fontSize) / 0.88) + 2))
        let height = manualHeight ?? automaticHeight
        let layout = Layout(size: CGSize(width: width, height: height), fontSize: fontSize)
        if layoutCache.count >= 256 { layoutCache.removeAll(keepingCapacity: true) }
        layoutCache[key] = layout
        return layout
    }

    // 저장 형식은 기존과 동일한 RRGGBB 문자열입니다. 투명도는 독립적으로 저장합니다.
    static func normalizedHex(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let hex = value.hasPrefix("#") ? String(value.dropFirst()) : value
        guard hex.utf8.count == 6, hex.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }) else { return nil }
        return hex
    }

    static func color(hex: String, alpha: CGFloat = 1) -> UIColor? {
        guard let valid = normalizedHex(hex), let rgb = UInt(valid, radix: 16) else { return nil }
        return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                       green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }

    static func hexString(for color: UIColor) -> String? {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        func component(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        return String(format: "%02X%02X%02X", component(red), component(green), component(blue))
    }

    static func textForegroundColor(for item: CanvasOverlay) -> UIColor {
        if let hex = item.textColor, let value = color(hex: hex) { return value }
        return item.style == "paper" ? UIColor(white: 0.12, alpha: 1) : .white
    }

    static func textBackgroundBaseColor(for item: CanvasOverlay) -> UIColor {
        if item.textBackground == "transparent" { return .clear }
        if let hex = item.textBackground, let value = color(hex: hex, alpha: 0.85) { return value }
        switch item.style {
        case "clean", "cinema": return .clear
        case "paper": return UIColor(white: 0.98, alpha: 0.95)
        case "violet": return UIColor(red: 0.34, green: 0.19, blue: 0.73, alpha: 0.95)
        default: return UIColor.black.withAlphaComponent(0.65)
        }
    }

    static func textBackgroundColor(for item: CanvasOverlay) -> UIColor {
        let base = textBackgroundBaseColor(for: item)
        guard base.cgColor.alpha > 0, let opacity = item.textBackgroundOpacity, opacity.isFinite else { return base }
        return base.withAlphaComponent(CGFloat(min(1, max(0, opacity))))
    }

    @MainActor
    static func image(for item: CanvasOverlay, size: CGSize, fontSize suppliedFontSize: CGFloat? = nil) -> UIImage {
        let size = CGSize(width: max(1, size.width), height: max(1, size.height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let rect = CGRect(origin: .zero, size: size)
            if let value = item.text {
                let foreground = textForegroundColor(for: item)
                let background = textBackgroundColor(for: item)
                let weight: UIFont.Weight = item.style == "clean" ? .semibold : item.style == "cinema" ? .regular : .bold
                background.setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: size.height * 0.16).fill()
                let para = NSMutableParagraphStyle()
                para.alignment = item.textAlignment == "left" ? .left : item.textAlignment == "right" ? .right : .center
                para.lineBreakMode = .byWordWrapping
                let fontSize = suppliedFontSize ?? min(size.height * 0.43, size.width * 0.14)
                para.lineSpacing = CGFloat(max(0, item.lineSpacing ?? 0)) * fontSize / 20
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
                if item.textShadow == true {
                    let shadow = NSShadow()
                    shadow.shadowColor = UIColor.black.withAlphaComponent(0.8)
                    shadow.shadowBlurRadius = fontSize * 0.12
                    shadow.shadowOffset = CGSize(width: fontSize * 0.06, height: fontSize * 0.08)
                    attributes[.shadow] = shadow
                }
                let inset = rect.insetBy(dx: size.width * 0.045, dy: size.height * 0.06)
                let string = NSAttributedString(string: value, attributes: attributes)
                let measured = string.boundingRect(with: inset.size, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                let height = min(inset.height, ceil(measured.height))
                string.draw(with: CGRect(x: inset.minX, y: rect.midY - height / 2, width: inset.width, height: height),
                            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            } else if let shape = item.shape {
                let inset = rect.insetBy(dx: size.width * 0.12, dy: size.height * 0.12)
                let path: UIBezierPath
                switch shape {
                case "circle": path = UIBezierPath(ovalIn: inset)
                case "square": path = UIBezierPath(roundedRect: inset, cornerRadius: size.width * 0.08)
                case "bubble":
                    path = UIBezierPath(roundedRect: CGRect(x: inset.minX, y: inset.minY, width: inset.width, height: inset.height * 0.78), cornerRadius: size.width * 0.12)
                    path.move(to: CGPoint(x: size.width * 0.3, y: size.height * 0.69))
                    path.addLine(to: CGPoint(x: size.width * 0.25, y: size.height * 0.88))
                    path.addLine(to: CGPoint(x: size.width * 0.5, y: size.height * 0.69))
                    path.close()
                default:
                    path = UIBezierPath()
                    path.move(to: CGPoint(x: size.width * 0.12, y: size.height * 0.38))
                    path.addLine(to: CGPoint(x: size.width * 0.55, y: size.height * 0.38))
                    path.addLine(to: CGPoint(x: size.width * 0.55, y: size.height * 0.2))
                    path.addLine(to: CGPoint(x: size.width * 0.88, y: size.height * 0.5))
                    path.addLine(to: CGPoint(x: size.width * 0.55, y: size.height * 0.8))
                    path.addLine(to: CGPoint(x: size.width * 0.55, y: size.height * 0.62))
                    path.addLine(to: CGPoint(x: size.width * 0.12, y: size.height * 0.62))
                    path.close()
                }
                let rgb = item.textColor.flatMap { UInt($0, radix: 16) } ?? 0xFFFFFF
                UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1).setFill()
                path.fill()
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
