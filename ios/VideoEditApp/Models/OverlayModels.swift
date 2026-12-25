import Foundation
import CoreMedia
import CoreGraphics
import AVFoundation

// 여백은 기준 글꼴/캔버스 비율로 저장하며 글자 크기 슬라이더와 독립적입니다.
// nil 디자인은 기존 JSON 필드로부터 기본 서식을 사용합니다.
struct StickerShadowSettings: Codable, Hashable, Sendable {
    var colorHex = "000000"
    var opacity = 0.65
    var distance = hypot(0.035, 0.045)
    var direction = atan2(0.045, 0.035) * 180 / Double.pi
    var blur = 0.055

    var safeOpacity: Double { TextDesign.bound(opacity, 0...1, fallback: 0.65) }
    var safeDistance: Double { TextDesign.bound(distance, 0...0.12, fallback: Self().distance) }
    var safeDirection: Double { TextDesign.bound(direction, -180...180, fallback: Self().direction) }
    var safeBlur: Double { TextDesign.bound(blur, 0...0.10, fallback: 0.055) }
    var extraInset: Double {
        max(0, safeDistance + safeBlur * 1.5 - (Self().distance + Self().blur * 1.5))
    }
    func offset(edge: CGFloat, yUp: Bool) -> CGSize {
        let radians = safeDirection * Double.pi / 180
        return CGSize(width: edge * CGFloat(safeDistance * cos(radians)),
                      height: edge * CGFloat(safeDistance * sin(radians)) * (yUp ? -1 : 1))
    }
    var cgColor: CGColor {
        let hex = colorHex.hasPrefix("#") ? String(colorHex.dropFirst()) : colorHex
        let value = hex.count == 6 ? (UInt32(hex, radix: 16) ?? 0) : 0
        return CGColor(red: CGFloat((value >> 16) & 255) / 255,
                       green: CGFloat((value >> 8) & 255) / 255,
                       blue: CGFloat(value & 255) / 255, alpha: CGFloat(safeOpacity))
    }
}

struct TextDesign: Codable, Hashable {
    var paddingTop: Double = 0.22
    var paddingBottom: Double = 0.22
    var paddingLeft: Double = 0.75
    var paddingRight: Double = 0.75
    var corner: Double = 0.35
    var backgroundRegion: String = "box" // box, tight, lines
    var borderColor: String = "FFFFFF"
    var borderWidth: Double = 0
    var borderOpacity: Double = 1
    var autoWidth: Bool = true
    var wrapping: String = "word" // word, character, none
    // Opt-in for translated captions. Older and ordinary text retain their wrapping policy.
    var fitExplicitLines: Bool? = nil
    var verticalAlignment: String = "center"
    var fontScale: Double = 1
    var weight: String = "original"
    var fillOpacity: Double = 1
    var strike: Bool = false
    var outlineColor: String = "000000"
    var outlineWidth: Double = 3 // attributed string stroke percent
    var outlineOpacity: Double = 1
    var secondOutline: Bool = false
    var secondOutlineColor: String = "FFFFFF"
    var secondOutlineWidth: Double = 4
    var shadowColor: String = "000000"
    var shadowOpacity: Double = 0.8
    var shadowDistance: Double = 0.1
    var shadowDirection: Double = 53
    var shadowBlur: Double = 0.12
    var textGradient: Bool = false
    var textGradientEnd: String = "FFB36B"
    var textGradientAngle: Double = 0
    var backgroundGradient: Bool = false
    var backgroundGradientEnd: String = "7C4DFF"
    var backgroundGradientAngle: Double = 0
    var curvature: Double = 0
    // Optional to allow reading earlier text-design drafts without migration.
    var curveMode: String? = nil // arch, circle
    var circleRadius: Double? = nil
    var glyphTilt: Double? = nil

    static func bound(_ value: Double, _ range: ClosedRange<Double>, fallback: Double = 0) -> Double {
        min(range.upperBound, max(range.lowerBound, value.isFinite ? value : fallback))
    }

    var hasCurvature: Bool { abs(Self.bound(curvature, -1...1)) > 0.001 }
}

// 각 프리셋은 저장 가능한 실제 색상/서식 값입니다. 미리보기와 내보내기가 같은 텍스트 렌더러를 사용합니다.
struct BuiltInTextStyle: Identifiable, Equatable {
    let id: String
    let title: String
    var foreground: String? = nil
    var background: String? = nil
    var backgroundOpacity: Double? = nil
    var outline: Bool? = nil
    var shadow: Bool? = nil
    var design: TextDesign? = nil

    private static func styled(_ id: String, _ title: String, foreground: String, background: String = "transparent",
                               alpha: Double? = nil, outline: Bool = false, shadow: Bool = false,
                               configure: (inout TextDesign) -> Void = { _ in }) -> Self {
        var design = TextDesign()
        configure(&design)
        return Self(id: id, title: title, foreground: foreground, background: background,
                    backgroundOpacity: alpha, outline: outline ? true : nil, shadow: shadow ? true : nil, design: design)
    }

    static let all: [Self] = [
        // 이전 5개의 저장 ID 및 기본 렌더링을 그대로 유지합니다.
        .init(id: "default", title: AppString.basic.rawValue), .init(id: "clean", title: AppString.clean.rawValue),
        .init(id: "paper", title: AppString.paper.rawValue), .init(id: "violet", title: AppString.violet.rawValue),
        .init(id: "cinema", title: AppString.cinema_12fe44.rawValue),
        styled("caption", AppString.captions.rawValue, foreground: "FFFFFF", outline: true) { $0.outlineWidth = 5; $0.weight = "bold" },
        styled("emphasis", AppString.emphasis.rawValue, foreground: "FFDF46", outline: true) { $0.outlineWidth = 4; $0.weight = "heavy" },
        styled("highlight", AppString.highlights_1b7d4d.rawValue, foreground: "202020", background: "FFE166", alpha: 1) { $0.corner = 0.08; $0.paddingLeft = 0.45; $0.paddingRight = 0.45 },
        styled("softShadow", AppString.shadow.rawValue, foreground: "FFFFFF", shadow: true) { $0.shadowBlur = 0.28; $0.shadowDistance = 0.18 },
        styled("gradient", AppString.gradient.rawValue, foreground: "FF7598", outline: true) { $0.textGradient = true; $0.textGradientEnd = "FEE077"; $0.textGradientAngle = 0; $0.outlineColor = "37233A"; $0.outlineWidth = 2 },
        styled("pastel", AppString.pastel.rawValue, foreground: "503B6A", background: "E7D9F9", alpha: 0.95) { $0.corner = 0.8; $0.weight = "medium" },
        styled("retro", AppString.retro.rawValue, foreground: "FFF2D5", background: "A63C35", alpha: 1, outline: true) { $0.outlineColor = "672D26"; $0.outlineWidth = 2; $0.corner = 0.1 },
        styled("film", AppString.film.rawValue, foreground: "E9E5D8", background: "151515", alpha: 0.82) { $0.weight = "regular"; $0.corner = 0; $0.paddingLeft = 0.55; $0.paddingRight = 0.55 },
        styled("rose", AppString.rose_14b155.rawValue, foreground: "FFF9F5", background: "B65F75", alpha: 0.96) { $0.corner = 0.65; $0.weight = "medium" },
        styled("poster", AppString.poster.rawValue, foreground: "FFFFFF", background: "2352B2", alpha: 1) { $0.weight = "heavy"; $0.corner = 0.04; $0.borderColor = "D6E7FF"; $0.borderWidth = 0.05 },
        styled("modern", AppString.modern.rawValue, foreground: "DFF9FF", background: "103541", alpha: 0.94) { $0.corner = 0.18; $0.weight = "medium" },
        styled("classic", AppString.classic.rawValue, foreground: "322D24", background: "F5EAD3", alpha: 0.97) { $0.weight = "regular"; $0.borderColor = "B5A688"; $0.borderWidth = 0.05; $0.corner = 0.2 },
        styled("minimal", AppString.minimal.rawValue, foreground: "F3F3F3") { $0.weight = "regular"; $0.paddingLeft = 0.15; $0.paddingRight = 0.15 },
        styled("mint", AppString.mint.rawValue, foreground: "124537", background: "ADEBD0", alpha: 0.96) { $0.corner = 0.8; $0.weight = "bold" },
        styled("coral", AppString.coral.rawValue, foreground: "FFFFFF", background: "E96756", alpha: 0.98) { $0.corner = 0.45; $0.weight = "heavy" },
        styled("whiteCard", AppString.white.rawValue, foreground: "161616", background: "FFFFFF", alpha: 1) { $0.corner = 0.15 },
        styled("blackCard", AppString.black.rawValue, foreground: "FFFFFF", background: "000000", alpha: 0.92) { $0.corner = 0.15; $0.weight = "medium" },
        styled("neon", AppString.neon.rawValue, foreground: "8FFFEA", outline: true, shadow: true) { $0.outlineColor = "087B77"; $0.outlineWidth = 4; $0.shadowColor = "32E5DC"; $0.shadowBlur = 0.42; $0.shadowDistance = 0 },
        styled("news", AppString.news.rawValue, foreground: "FFFFFF", background: "B71E30", alpha: 1) { $0.corner = 0; $0.weight = "heavy"; $0.paddingLeft = 0.65; $0.paddingRight = 0.65 },
        styled("gold", AppString.gold.rawValue, foreground: "FCE7AA", background: "272018", alpha: 0.96) { $0.textGradient = true; $0.textGradientEnd = "C39536"; $0.textGradientAngle = 90; $0.borderColor = "DAB763"; $0.borderWidth = 0.06; $0.corner = 0.22 }
    ]

    func apply(to item: inout CanvasOverlay) {
        let previousExpanded = Self.all.first { $0.id == item.style }?.design != nil
        item.style = id == "default" ? nil : id
        item.textColor = foreground; item.textBackground = background; item.textBackgroundOpacity = backgroundOpacity
        // 기존 5종끼리 전환할 때의 수동 외곽선/그림자 정책은 보존합니다.
        if design != nil || previousExpanded { item.outline = outline; item.textShadow = shadow }
        // 명시적으로 정한 상자 및 글꼴, 시간·위치·키프레임은 스타일 변경으로 수정하지 않습니다.
        var replacement = design
        if replacement != nil { replacement?.autoWidth = item.textBoxWidth == nil }
        item.textDesign = replacement
    }

    var sample: CanvasOverlay {
        var item = CanvasOverlay(text: "Aa", x: 0.5, y: 0.5)
        apply(to: &item)
        return item
    }
}

struct UserTextStylePreset: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var source: CanvasOverlay
    var projectID: UUID

    init(name: String, source: CanvasOverlay, projectID: UUID) {
        self.name = name
        self.projectID = projectID
        var sample = CanvasOverlay(text: "Aa", x: 0.5, y: 0.5)
        sample.applyTextStyle(from: source)
        sample.textBoxWidth = source.textBoxWidth
        sample.textBoxHeight = source.textBoxHeight
        self.source = sample
    }

    func style(for targetProject: UUID) -> CanvasOverlay {
        var result = source
        // Imported font files live in the source project. Do not reference missing files.
        if targetProject != projectID, result.fontFile != nil {
            result.fontName = nil; result.fontFile = nil
        }
        return result
    }
}

enum TextStyleBatchPolicy {
    static func captions(in overlays: [CanvasOverlay], excluding id: UUID) -> [CanvasOverlay] {
        overlays.filter {
            $0.id != id && $0.text != nil && $0.locked != true && $0.hidden != true &&
            ($0.subtitleRole == "caption" || $0.subtitleRole == "translation")
        }
    }

    static func applying(source: CanvasOverlay, selected: Set<UUID>, to overlays: [CanvasOverlay],
                         captionsOnly: Bool = true) -> [CanvasOverlay] {
        overlays.map { item in
            guard item.id != source.id, selected.contains(item.id), item.text != nil,
                  item.locked != true, item.hidden != true,
                  !captionsOnly || item.subtitleRole == "caption" || item.subtitleRole == "translation" else { return item }
            var result = item
            result.applyTextStyle(from: source)
            // Copy the text-box configuration, not position, timing, identity or motion keys.
            result.textBoxWidth = source.textBoxWidth
            result.textBoxHeight = source.textBoxHeight
            return result
        }
    }
}

// 분할 직후 기존 프리셋의 시작/종료 및 반복 위상을 유지하는 원본 시간 문맥입니다.
struct OverlayAnimationReference: Codable, Equatable {
    var start: Double
    var end: Double
}

struct CanvasOverlay: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String?
    var x: Double
    var y: Double

    var motion: [MotionPoint]? = nil
    var scaleMotion: [MotionPoint]? = nil
    var rotationMotion: [MotionPoint]? = nil
    var opacityMotion: [MotionPoint]? = nil
    // 프리셋에서 변환한 크기는 35% 미만/200% 초과도 그대로 렌더링합니다.
    var extendedMotionScale: Bool? = nil
    var animationKeyframeCache: OverlayAnimationKeyframeCache? = nil
    var customAnimationKeyframes: Bool? = nil
    var subjectTracking: OverlaySubjectTracking? = nil
    var motionExtras: VisualMotionTracks? = nil
    // Optional for backward-compatible decoding. This is a timeline row, not a compositing layer.
    var textTrackID: UUID? = nil
    var visibleFrom: Double? = nil
    var visibleUntil: Double? = nil
    // 선택형 필드로 기존 프로젝트 JSON을 그대로 읽을 수 있습니다.
    var scale: Double? = nil
    // 일반 편집의 비율 잠금 해제는 새 키 없이 정적 독립 배율을 저장합니다.
    var axisScaleX: Double? = nil
    var axisScaleY: Double? = nil
    var rotation: Double? = nil
    var opacity: Double? = nil
    var style: String? = nil
    var sticker: String? = nil
    var shape: String? = nil
    // 오리지널 디자인 ID만 저장하여 기존 프로젝트와 호환됩니다.
    var stickerPackID: String? = nil
    var hidden: Bool? = nil
    var locked: Bool? = nil
    var gifFile: String? = nil
    var drawing: DrawingDocument? = nil
    // 스티커 전용 선택형 속성입니다. 기존 도형의 textColor는 채우기 색상으로 유지합니다.
    var stickerStrokeColor: String? = nil
    var stickerStrokeWidth: Double? = nil
    var stickerShadow: Bool? = nil
    var stickerShadowSettings: StickerShadowSettings? = nil
    var stickerFlipX: Bool? = nil
    var stickerFlipY: Bool? = nil
    var textColor: String? = nil
    // 캔버스 너비에 대한 텍스트 상자의 너비입니다. nil은 기존 기본 너비입니다.
    var textBoxWidth: Double? = nil
    // nil이면 내용에 맞춰 높이를 자동으로 계산합니다.
    var textBoxHeight: Double? = nil
    var fontName: String? = nil
    var fontFile: String? = nil
    var textAlignment: String? = nil
    var letterSpacing: Double? = nil
    var lineSpacing: Double? = nil
    var textShadow: Bool? = nil
    var textBackground: String? = nil
    // nil은 기존 스타일/배경의 기본 투명도를 유지합니다.
    var textBackgroundOpacity: Double? = nil
    // 렌더링용 선택형 채우기 값. 기존 텍스트 디자인의 레이아웃은 유지합니다.
    var animatedFillOpacity: Double? = nil
    var isItalic: Bool? = nil
    var isUnderlined: Bool? = nil
    var outline: Bool? = nil
    var textDesign: TextDesign? = nil
    var animationIn: String? = nil
    var animationOut: String? = nil
    var animationLoop: String? = nil
    var animationInDuration: Double? = nil
    var animationOutDuration: Double? = nil
    var animationLoopSpeed: Double? = nil
    var animationReference: OverlayAnimationReference? = nil
    // nil은 기존 일반 텍스트/분류되지 않은 자막입니다. 이전 JSON과 호환됩니다.
    var subtitleRole: String? = nil
    var subtitleLanguage: String? = nil
    var subtitleTranslationGroup: UUID? = nil
    // 번역에 실제 사용한 원문 ID. 레거시 그룹은 nil이며 시간/문구로 추정하지 않습니다.
    var subtitleTranslationSourceID: UUID? = nil

    mutating func applyTextStyle(from source: CanvasOverlay) {
        scale = source.scale; opacity = source.opacity; style = source.style
        textColor = source.textColor; fontName = source.fontName; fontFile = source.fontFile; textAlignment = source.textAlignment
        letterSpacing = source.letterSpacing; lineSpacing = source.lineSpacing
        textShadow = source.textShadow; textBackground = source.textBackground; textBackgroundOpacity = source.textBackgroundOpacity
        isItalic = source.isItalic; isUnderlined = source.isUnderlined; outline = source.outline
        textDesign = source.textDesign
    }

    var effectiveTextDesign: TextDesign {
        var design = textDesign ?? TextDesign()
        // 기존 사용자 지정 너비와 새 자동 상자 모두 같은 규칙으로 읽습니다.
        if textDesign == nil {
            // 이미 저장된 레거시 상자는 기존 서식을 유지합니다.
            design.autoWidth = textBoxWidth == nil
            design.paddingLeft = 0.5; design.paddingRight = 0.5
        }
        return design
    }

    var safeScale: Double { min(overlayScaleRange.upperBound, max(overlayScaleRange.lowerBound, scale ?? 1)) }

    // 텍스트/스티커의 원본 레이아웃에는 기본 배율이 이미 포함됩니다.
    // 그리기는 항상 캔버스 크기로 래스터화하므로 배율 1을 기준으로 합성합니다.
    var artworkBaseScale: Double { drawing == nil ? safeScale : 1 }

    func drawingProgress(at time: Double) -> Double {
        guard let duration = drawing?.revealDuration, duration.isFinite, duration > 0 else { return 1 }
        return min(1, max(0, (time - (animationReference?.start ?? visibleFrom ?? 0)) / duration))
    }

    var safeOpacity: Double { min(1, max(0, opacity ?? 1)) }
    var safeRotation: Double { rotation ?? 0 }
    var label: String {
        if let text { return text }
        if drawing != nil { return AppString.freehandDrawing.rawValue }
        if let design = StickerPackLibrary.design(stickerPackID) { return design.motif.title }
        if let gif = StickerGIFLibrary.asset(gifFile) { return gif.title }
        if let sticker { return sticker }
        return gifFile != nil ? AppString.imageGif.rawValue : shape == nil ? AppString.sparkle_579525.rawValue : AppString.shapes.rawValue
    }
    // 사용자 자막/스티커 문자열과 저장된 ID는 그대로 유지합니다.
    func displayLabel(language: String? = nil) -> String {
        if let text { return text }
        if let design = StickerPackLibrary.design(stickerPackID) { return FrameLocalization.catalogText(design.motif.title, language: language) }
        if let gif = StickerGIFLibrary.asset(gifFile) { return FrameLocalization.catalogText(gif.title, language: language) }
        if let sticker { return sticker }
        return FrameLocalization.text(label, language: language)
    }
    var hasBuiltInStickerMotion: Bool { text == nil && gifFile == nil && StickerPackLibrary.design(stickerPackID)?.animated == true }
    var supportsStickerColor: Bool { text == nil && gifFile == nil && (shape != nil || StickerPackLibrary.design(stickerPackID) != nil) }
    var stickerCatalogID: String? {
        guard text == nil, drawing == nil else { return nil }
        if let gifFile { return StickerGIFLibrary.asset(gifFile) == nil ? nil : "gif:" + gifFile }
        if let stickerPackID { return "pack:" + stickerPackID }
        if let shape { return "shape:" + shape }
        if let sticker { return "emoji:" + sticker }
        return "sparkle"
    }
    var safeStickerStrokeWidth: Double {
        guard let width = stickerStrokeWidth, width.isFinite else { return 0 }
        return min(0.12, max(0, width))
    }
    var overlayScaleRange: ClosedRange<Double> { extendedMotionScale == true ? 0.05...4 : 0.35...2 }
    func scale(at time: Double) -> Double {
        min(overlayScaleRange.upperBound, max(overlayScaleRange.lowerBound,
            MotionPoint.position(scaleMotion, at: time, fallback: CGPoint(x: safeScale, y: 0)).x))
    }
    mutating func resetOverlayTransform(includePosition: Bool) {
        scale = nil; rotation = nil; opacity = nil; axisScaleX = nil; axisScaleY = nil
        extendedMotionScale = nil
        var tracks = visualTracks
        for channel in [VisualMotionChannel.scale, .scaleX, .scaleY, .rotation, .opacity] { tracks[channel] = nil }
        if includePosition {
            x = 0.5; y = 0.5
            for channel in [VisualMotionChannel.position, .positionX, .positionY] { tracks[channel] = nil }
        }
        visualTracks = tracks
    }
    func rotation(at time: Double) -> Double { MotionPoint.position(rotationMotion, at: time, fallback: CGPoint(x: safeRotation, y: 0)).x }
    func opacity(at time: Double) -> Double { min(1, max(0, MotionPoint.position(opacityMotion, at: time, fallback: CGPoint(x: safeOpacity, y: 0)).x)) }
    // 일반 편집에서는 기존 움직임 전체를 조정하고 새로운 키는 생성하지 않습니다.
    mutating func setStaticPosition(_ value: CGPoint, at time: Double) {
        var tracks = visualTracks
        tracks.offsetPosition(at: time, to: value, fallback: CGPoint(x:x,y:y), range: EditorPositionCoordinates.storageRange)
        visualTracks = tracks
        x = value.x; y = value.y
    }
    mutating func setScale(_ value: Double, at time: Double) {
        scaleMotion = MotionPoint.offsetting(scaleMotion,at:time,to:CGPoint(x:value,y:0),fallback:CGPoint(x:safeScale,y:0),xRange:overlayScaleRange)
        scale = value
    }
    mutating func setRotation(_ value: Double, at time: Double) {
        rotationMotion = MotionPoint.offsetting(rotationMotion,at:time,to:CGPoint(x:value,y:0),fallback:CGPoint(x:safeRotation,y:0))
        rotation = value
    }
    mutating func setOpacity(_ value: Double, at time: Double) {
        opacityMotion = MotionPoint.offsetting(opacityMotion,at:time,to:CGPoint(x:value,y:0),fallback:CGPoint(x:safeOpacity,y:0),xRange:0...1)
        opacity = value
    }

    func interval(duration: Double) -> ClosedRange<Double> {
        let lower = min(duration, max(0, visibleFrom ?? 0))
        return lower...max(lower, min(duration, visibleUntil ?? duration))
    }

    // 실제 합성과 같은 반개구간을 사용합니다. 프로젝트 끝의 정지 화면만 유지합니다.
    func isVisible(at time: Double, duration: Double) -> Bool {
        let range = interval(duration: duration)
        return range.lowerBound < range.upperBound && time >= range.lowerBound &&
            (time < range.upperBound || (time == duration && range.upperBound == duration))
    }

    func animationInterval(duration: Double) -> ClosedRange<Double> {
        if let reference = animationReference, reference.start.isFinite, reference.end.isFinite,
           reference.end > reference.start { return reference.start...reference.end }
        return interval(duration: duration)
    }

    mutating func mapAnimationReference(_ transform: (Double) -> Double) {
        guard let reference = animationReference else { return }
        let start = transform(reference.start), end = transform(reference.end)
        animationReference = start.isFinite && end.isFinite && end > start ?
            OverlayAnimationReference(start: start, end: end) : nil
    }

    func canSplitText(at time: Double, duration: Double) -> Bool {
        guard text != nil else { return false }
        return canSplitOverlay(at: time, duration: duration)
    }

    func canSplitOverlay(at time: Double, duration: Double) -> Bool {
        guard locked != true, hidden != true, time.isFinite, duration.isFinite, duration > 0 else { return false }
        let range = interval(duration: duration)
        // 기존 텍스트 트림의 최소 길이와 동일합니다.
        return time - range.lowerBound >= 0.05 - 0.0000001 && range.upperBound - time >= 0.05 - 0.0000001
    }

    func splitText(at time: Double, duration: Double, row: UUID) -> (CanvasOverlay, CanvasOverlay)? {
        guard text != nil else { return nil }
        return splitOverlay(at: time, duration: duration, row: row)
    }

    func splitOverlay(at time: Double, duration: Double, row: UUID) -> (CanvasOverlay, CanvasOverlay)? {
        guard canSplitOverlay(at: time, duration: duration) else { return nil }
        var left = self, right = self
        left.visibleUntil = time
        right.visibleFrom = time
        right.id = UUID()
        left.textTrackID = row; right.textTrackID = row
        // 프로젝트 절대시간 키는 원본 그대로 복사합니다. 범위 밖 키는 표시되지 않지만
        // 비선형 곡선의 경계 보간 및 향후 트림 복원을 위해 보존합니다.
        if [animationIn, animationOut, animationLoop].contains(where: { $0 != nil && $0 != "none" }) {
            let range = animationInterval(duration: duration)
            let reference = OverlayAnimationReference(start: range.lowerBound, end: range.upperBound)
            left.animationReference = reference; right.animationReference = reference
        }
        return (left, right)
    }

    // 전체 클립만 이동합니다. 프로젝트 시간 기준의 키프레임도 같은 만큼 옮깁니다.
    mutating func move(to range: ClosedRange<Double>, from previousStart: Double) {
        let delta = range.lowerBound - previousStart
        visibleFrom = range.lowerBound
        visibleUntil = range.upperBound
        mapAnimationReference { $0 + delta }
        func shifted(_ points: [MotionPoint]?) -> [MotionPoint]? {
            points?.map { point in
                var value = point
                value.time += delta
                return value
            }
        }
        var tracks = visualTracks
        tracks.shiftTimes(by: delta)
        visualTracks = tracks
        subjectTracking?.original.shiftTimes(by: delta)
        subjectTracking?.generated.shiftTimes(by: delta)
    }

    // 드래그 미리보기와 최종 저장에 같은 시간 편집 규칙을 적용합니다.
    // 원본은 변경하지 않으며 전체 이동일 때만 키프레임을 이동합니다.
    func applyingTimelineRange(_ range: ClosedRange<Double>, movingFrom previousStart: Double?) -> CanvasOverlay {
        var item = self
        if let previousStart {
            item.move(to: range, from: previousStart)
        } else {
            if range.lowerBound != visibleFrom || range.upperBound != visibleUntil {
                item.animationReference = nil
            }
            item.visibleFrom = range.lowerBound
            item.visibleUntil = range.upperBound
        }
        return item
    }

    func size(in canvas: CGSize) -> CGSize {
        if drawing != nil { return canvas }
        let edge = min(canvas.width, canvas.height)
        let w = text == nil ? edge * 0.27 : min(canvas.width * 0.86, edge * 0.84)
        let h = text == nil ? edge * 0.27 : edge * 0.16
        return CGSize(width: min(canvas.width, w * safeScale), height: min(canvas.height, h * safeScale))
    }
}

// 생성 위치 키와 덮였던 수동 키를 별도로 기억하여 추적만 해제할 수 있습니다.
struct OverlaySubjectTracking: Codable, Equatable {
    var original: VisualMotionTracks
    var generated: VisualMotionTracks

    func isApplied(to tracks: VisualMotionTracks) -> Bool {
        [VisualMotionChannel.position, .positionX, .positionY].contains { channel in
            let actual = Dictionary(grouping: tracks[channel] ?? [], by: \.time)
            return (generated[channel] ?? []).contains { actual[$0.time]?.contains($0) == true }
        }
    }

    func removing(from input: VisualMotionTracks) -> VisualMotionTracks {
        var tracks = input
        for channel in [VisualMotionChannel.position, .positionX, .positionY] {
            guard let keys = generated[channel], !keys.isEmpty else { continue }
            let generatedByTime = Dictionary(grouping: keys, by: \.time)
            var remaining = (tracks[channel] ?? []).filter { point in
                !(generatedByTime[point.time]?.contains(point) ?? false)
            }
            let occupied = Set(remaining.map(\.time))
            remaining += (original[channel] ?? []).filter { !occupied.contains($0.time) }
            tracks[channel] = remaining.isEmpty ? nil : remaining.sorted { $0.time < $1.time }
        }
        return tracks
    }
}

extension CanvasOverlay {
    var subjectTrackingApplied: Bool { subjectTracking?.isApplied(to: visualTracks) == true }

    // 선택 영역을 실제로 볼 수 있는 커서 위치에서만 새 추적을 시작합니다.
    func subjectTrackingRange(at time: Double, duration: Double) -> ClosedRange<Double>? {
        guard time.isFinite, duration.isFinite, duration > 0, locked != true, hidden != true else { return nil }
        let visible = interval(duration: duration)
        guard time >= visible.lowerBound, visible.upperBound > time + 0.05 else { return nil }
        return time...visible.upperBound
    }

    mutating func clearSubjectTracking(duration: Double) {
        guard let subjectTracking else { return }
        visualTracks = subjectTracking.removing(from: visualTracks)
        self.subjectTracking = nil
        refreshAnimationKeyframes(duration: duration)
    }

    mutating func applySubjectTracking(_ positions: [MotionPoint], range: ClosedRange<Double>, duration: Double) {
        guard !positions.isEmpty else { return }
        var tracks = subjectTracking?.removing(from: visualTracks) ?? visualTracks
        subjectTracking = nil
        var previous = VisualMotionTracks()
        var generated = VisualMotionTracks()
        let channels: [VisualMotionChannel] = tracks.hasIndependentPosition ? [.positionX, .positionY] : [.position]
        for channel in channels {
            previous[channel] = (tracks[channel] ?? []).filter { range.contains($0.time) }
            let new = channel == .position ? positions : positions.map {
                MotionPoint(time: $0.time, x: channel == .positionX ? $0.x : $0.y, y: 0, easing: $0.easing)
            }
            generated[channel] = new
            tracks[channel] = ((tracks[channel] ?? []).filter { !range.contains($0.time) } + new).sorted { $0.time < $1.time }
        }
        visualTracks = tracks
        subjectTracking = OverlaySubjectTracking(original: previous, generated: generated)
        refreshAnimationKeyframes(duration: duration)
    }
}
