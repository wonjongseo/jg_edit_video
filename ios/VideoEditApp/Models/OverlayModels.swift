import Foundation
import CoreMedia
import AVFoundation

struct CanvasOverlay: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String?
    var x: Double
    var y: Double

    var motion: [MotionPoint]? = nil
    var scaleMotion: [MotionPoint]? = nil
    var rotationMotion: [MotionPoint]? = nil
    var opacityMotion: [MotionPoint]? = nil
    var visibleFrom: Double? = nil
    var visibleUntil: Double? = nil
    // 선택형 필드로 기존 프로젝트 JSON을 그대로 읽을 수 있습니다.
    var scale: Double? = nil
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
    // 스티커 전용 선택형 속성입니다. 기존 도형의 textColor는 채우기 색상으로 유지합니다.
    var stickerStrokeColor: String? = nil
    var stickerStrokeWidth: Double? = nil
    var stickerShadow: Bool? = nil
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
    var isItalic: Bool? = nil
    var isUnderlined: Bool? = nil
    var outline: Bool? = nil
    var animationIn: String? = nil
    var animationOut: String? = nil
    var animationLoop: String? = nil
    var animationInDuration: Double? = nil
    var animationOutDuration: Double? = nil
    var animationLoopSpeed: Double? = nil
    // nil은 기존 일반 텍스트/분류되지 않은 자막입니다. 이전 JSON과 호환됩니다.
    var subtitleRole: String? = nil
    var subtitleLanguage: String? = nil
    var subtitleTranslationGroup: UUID? = nil

    mutating func applyTextStyle(from source: CanvasOverlay) {
        scale = source.scale; opacity = source.opacity; style = source.style
        textColor = source.textColor; fontName = source.fontName; fontFile = source.fontFile; textAlignment = source.textAlignment
        letterSpacing = source.letterSpacing; lineSpacing = source.lineSpacing
        textShadow = source.textShadow; textBackground = source.textBackground; textBackgroundOpacity = source.textBackgroundOpacity
        isItalic = source.isItalic; isUnderlined = source.isUnderlined; outline = source.outline
    }

    var safeScale: Double { min(2, max(0.35, scale ?? 1)) }
    var safeOpacity: Double { min(1, max(0, opacity ?? 1)) }
    var safeRotation: Double { rotation ?? 0 }
    var label: String {
        if let text { return text }
        if let design = StickerPackLibrary.design(stickerPackID) { return design.motif.title }
        if let gif = StickerGIFLibrary.asset(gifFile) { return gif.title }
        if let sticker { return sticker }
        return gifFile != nil ? "이미지·GIF" : shape == nil ? "반짝이" : "도형"
    }
    var hasBuiltInStickerMotion: Bool { text == nil && gifFile == nil && StickerPackLibrary.design(stickerPackID)?.animated == true }
    var supportsStickerColor: Bool { text == nil && gifFile == nil && (shape != nil || StickerPackLibrary.design(stickerPackID) != nil) }
    var stickerCatalogID: String? {
        guard text == nil else { return nil }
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
    func scale(at time: Double) -> Double { min(2, max(0.35, MotionPoint.position(scaleMotion, at: time, fallback: CGPoint(x: safeScale, y: 0)).x)) }
    func rotation(at time: Double) -> Double { MotionPoint.position(rotationMotion, at: time, fallback: CGPoint(x: safeRotation, y: 0)).x }
    func opacity(at time: Double) -> Double { min(1, max(0, MotionPoint.position(opacityMotion, at: time, fallback: CGPoint(x: safeOpacity, y: 0)).x)) }
    // 일반 편집에서는 기존 움직임 전체를 조정하고 새로운 키는 생성하지 않습니다.
    mutating func setStaticPosition(_ value: CGPoint, at time: Double) {
        motion = MotionPoint.offsetting(motion,at:time,to:value,fallback:CGPoint(x:x,y:y),xRange:0...1,yRange:0...1)
        x = value.x; y = value.y
    }
    mutating func setScale(_ value: Double, at time: Double) {
        scaleMotion = MotionPoint.offsetting(scaleMotion,at:time,to:CGPoint(x:value,y:0),fallback:CGPoint(x:safeScale,y:0),xRange:0.35...2)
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

    // 전체 클립만 이동합니다. 프로젝트 시간 기준의 키프레임도 같은 만큼 옮깁니다.
    mutating func move(to range: ClosedRange<Double>, from previousStart: Double) {
        let delta = range.lowerBound - previousStart
        visibleFrom = range.lowerBound
        visibleUntil = range.upperBound
        func shifted(_ points: [MotionPoint]?) -> [MotionPoint]? {
            points?.map { point in
                var value = point
                value.time += delta
                return value
            }
        }
        motion = shifted(motion)
        scaleMotion = shifted(scaleMotion)
        rotationMotion = shifted(rotationMotion)
        opacityMotion = shifted(opacityMotion)
    }

    // 드래그 미리보기와 최종 저장에 같은 시간 편집 규칙을 적용합니다.
    // 원본은 변경하지 않으며 전체 이동일 때만 키프레임을 이동합니다.
    func applyingTimelineRange(_ range: ClosedRange<Double>, movingFrom previousStart: Double?) -> CanvasOverlay {
        var item = self
        if let previousStart {
            item.move(to: range, from: previousStart)
        } else {
            item.visibleFrom = range.lowerBound
            item.visibleUntil = range.upperBound
        }
        return item
    }

    func size(in canvas: CGSize) -> CGSize {
        let edge = min(canvas.width, canvas.height)
        let w = text == nil ? edge * 0.27 : min(canvas.width * 0.86, edge * 0.84)
        let h = text == nil ? edge * 0.27 : edge * 0.16
        return CGSize(width: min(canvas.width, w * safeScale), height: min(canvas.height, h * safeScale))
    }
}
