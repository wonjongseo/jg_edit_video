import Foundation
import CoreMedia
import AVFoundation

enum CanvasAspectRatio {
    static func value(_ text: String?) -> Double? {
        guard let text else { return nil }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let width = Int(parts[0]), let height = Int(parts[1]),
              (1...1000).contains(width), (1...1000).contains(height) else { return nil }
        let ratio = Double(width) / Double(height)
        return (0.1...10).contains(ratio) ? ratio : nil
    }
}

struct SubtitleCue: Equatable {
    var start: Double
    var end: Double
    var text: String
}

enum SubtitleError: LocalizedError {
    case invalidFile
    case outsideProject
    var errorDescription: String? {
        switch self {
        case .invalidFile: "SRT 자막 형식을 읽을 수 없습니다. UTF-8 파일과 시간 형식을 확인해 주세요."
        case .outsideProject: "자막이 영상 길이를 벗어납니다. 영상 범위에 맞춘 뒤 다시 가져와 주세요."
        }
    }
}

enum SubtitleCodec {
    static func parse(_ data: Data) throws -> [SubtitleCue] {
        guard var value = String(data: data, encoding: .utf8) else { throw SubtitleError.invalidFile }
        if value.hasPrefix("\u{FEFF}") { value.removeFirst() }
        value = value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let blocks = value.components(separatedBy: try NSRegularExpression(pattern: "\\n[ \\t]*\\n+").matches(in: value, range: NSRange(value.startIndex..., in: value)).reversed().map { Range($0.range, in: value)! })
        var cues: [SubtitleCue] = []
        for block in blocks {
            let lines = block.components(separatedBy: "\n")
            if lines.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { continue }
            guard let timeIndex = lines.firstIndex(where: { $0.contains("-->") }), timeIndex <= 1 else { throw SubtitleError.invalidFile }
            let times = lines[timeIndex].components(separatedBy: "-->")
            guard times.count == 2, let start = timestamp(times[0]), let end = timestamp(times[1]), end > start else { throw SubtitleError.invalidFile }
            let text = lines.dropFirst(timeIndex + 1).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw SubtitleError.invalidFile }
            cues.append(SubtitleCue(start: start, end: end, text: text))
        }
        guard !cues.isEmpty else { throw SubtitleError.invalidFile }
        return cues
    }

    private static func timestamp(_ raw: String) -> Double? {
        let parts = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard parts.count == 3, let hour = Int(parts[0]), let minute = Int(parts[1]), let second = Double(parts[2]),
              (0...999).contains(hour), (0..<60).contains(minute), second.isFinite, second >= 0, second < 60 else { return nil }
        return Double(hour * 3600 + minute * 60) + second
    }

    static func encode(_ cues: [SubtitleCue]) -> String {
        cues.enumerated().map { index, cue in
            "\(index + 1)\n\(format(cue.start)) --> \(format(cue.end))\n\(cue.text)"
        }.joined(separator: "\n\n") + "\n"
    }

    private static func format(_ seconds: Double) -> String {
        let milliseconds = Int((max(0, seconds) * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", milliseconds / 3_600_000, (milliseconds / 60_000) % 60, (milliseconds / 1000) % 60, milliseconds % 1000)
    }
}

private extension String {
    func components(separatedBy ranges: [Range<String.Index>]) -> [String] {
        var current = endIndex
        var result: [String] = []
        for range in ranges {
            result.append(String(self[range.upperBound..<current]))
            current = range.lowerBound
        }
        result.append(String(self[startIndex..<current]))
        return result.reversed()
    }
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
        text ?? StickerPackLibrary.design(stickerPackID)?.motif.title ?? sticker ?? (gifFile != nil ? "이미지·GIF" : shape == nil ? "반짝이" : "도형")
    }
    var hasBuiltInStickerMotion: Bool { text == nil && gifFile == nil && StickerPackLibrary.design(stickerPackID)?.animated == true }
    var supportsStickerColor: Bool { text == nil && gifFile == nil && (shape != nil || StickerPackLibrary.design(stickerPackID) != nil) }
    var stickerCatalogID: String? {
        guard text == nil, gifFile == nil else { return nil }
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
    mutating func setScale(_ value: Double, at time: Double) {
        if scaleMotion != nil { scaleMotion = MotionPoint.setting(scaleMotion, time: time, position: CGPoint(x: value, y: 0)) } else { scale = value }
    }
    mutating func setRotation(_ value: Double, at time: Double) {
        if rotationMotion != nil { rotationMotion = MotionPoint.setting(rotationMotion, time: time, position: CGPoint(x: value, y: 0)) } else { rotation = value }
    }
    mutating func setOpacity(_ value: Double, at time: Double) {
        if opacityMotion != nil { opacityMotion = MotionPoint.setting(opacityMotion, time: time, position: CGPoint(x: value, y: 0)) } else { opacity = value }
    }

    func interval(duration: Double) -> ClosedRange<Double> {
        let lower = min(duration, max(0, visibleFrom ?? 0))
        return lower...max(lower, min(duration, visibleUntil ?? duration))
    }

    func size(in canvas: CGSize) -> CGSize {
        let edge = min(canvas.width, canvas.height)
        let w = text == nil ? edge * 0.27 : min(canvas.width * 0.86, edge * 0.84)
        let h = text == nil ? edge * 0.27 : edge * 0.16
        return CGSize(width: min(canvas.width, w * safeScale), height: min(canvas.height, h * safeScale))
    }
}

// 기기 기본 이모지, 도형, 앱 내장 오리지널 벡터를 사용합니다. 별도 다운로드나 서버가 필요하지 않습니다.
struct StickerCatalogEntry: Identifiable, Equatable {
    enum Kind: Equatable { case emoji(String), shape(String), illustration(String), sparkle }
    let title: String
    let category: String
    let keywords: String
    let kind: Kind

    var id: String {
        switch kind {
        case .emoji(let value): return "emoji:" + value
        case .shape(let value): return "shape:" + value
        case .illustration(let value): return "pack:" + value
        case .sparkle: return "sparkle"
        }
    }

    var animated: Bool {
        if case .illustration(let id) = kind { return StickerPackLibrary.design(id)?.animated == true }
        return false
    }

    func matches(search: String) -> Bool {
        let terms = search.split(whereSeparator: { $0.isWhitespace })
        let fields = [id, title, category, keywords]
        return terms.allSatisfy { term in fields.contains { $0.localizedCaseInsensitiveContains(String(term)) } }
    }

    func apply(to item: inout CanvasOverlay) {
        let previous = item.stickerCatalogID
        // 원본 디자인을 바꿀 때 이전 디자인의 색상이 새 도안을 덮지 않게 합니다.
        if previous != id && (item.stickerPackID != nil || id.hasPrefix("pack:")) {
            item.textColor = nil; item.stickerStrokeColor = nil; item.stickerStrokeWidth = nil
        }
        item.sticker = nil
        item.shape = nil
        item.stickerPackID = nil
        item.gifFile = nil
        switch kind {
        case .emoji(let value): item.sticker = value
        case .shape(let value): item.shape = value
        case .illustration(let value): item.stickerPackID = value
        case .sparkle: break
        }
    }
}

enum StickerCatalog {
    static let categories = ["인기", "전체", "최근", "즐겨찾기", "움직이는", "도형"] + StickerPackLibrary.categories + ["일상"]
    static let popular = StickerPackLibrary.featured + ["emoji:❤️", "emoji:✨", "emoji:🔥", "emoji:😂", "emoji:🎉", "emoji:👍", "emoji:🌈", "shape:arrow", "shape:bubble", "sparkle"]

    private static func emojis(_ category: String, _ values: [(String, String, String)]) -> [StickerCatalogEntry] {
        values.map { StickerCatalogEntry(title: $0.1, category: category, keywords: $0.2, kind: .emoji($0.0)) }
    }
    static let entries: [StickerCatalogEntry] = {
        var result: [StickerCatalogEntry] = [
            .init(title: "원", category: "도형", keywords: "circle 동그라미", kind: .shape("circle")),
            .init(title: "사각형", category: "도형", keywords: "square 네모", kind: .shape("square")),
            .init(title: "화살표", category: "도형", keywords: "arrow 방향", kind: .shape("arrow")),
            .init(title: "말풍선", category: "도형", keywords: "bubble 대화", kind: .shape("bubble")),
            .init(title: "삼각형", category: "도형", keywords: "triangle 세모", kind: .shape("triangle")),
            .init(title: "별", category: "도형", keywords: "star", kind: .shape("star")),
            .init(title: "하트", category: "도형", keywords: "heart 사랑", kind: .shape("heart")),
            .init(title: "마름모", category: "도형", keywords: "diamond", kind: .shape("diamond")),
            .init(title: "FRAME 반짝이", category: "포인트", keywords: "sparkle 빛 별", kind: .sparkle)
        ]
        result += emojis("감정", [
            ("❤️","하트","love heart"), ("😊","미소","smile happy"), ("😂","웃음","laugh"), ("🥹","감동","tear"),
            ("😍","사랑","love"), ("😎","멋짐","cool"), ("🤩","감탄","wow"), ("🙌","만세","celebrate"), ("🥰","행복","love"), ("💜","보라 하트","heart"),
            ("👍","좋아요","like"), ("😭","울음","cry"), ("😴","졸림","sleep"), ("😮","놀람","surprise")
        ])
        result += emojis("여행", [
            ("✈️","비행기","airplane flight"), ("🌴","야자수","palm beach"), ("🌊","파도","ocean sea"), ("🗼","도쿄타워","tokyo japan"),
            ("🌅","일출","sunrise sunset"), ("📸","카메라","camera photo"), ("⛩️","신사","japan shrine"), ("🍜","라멘","ramen"),
            ("🏕️","캠핑","camp"), ("🚗","자동차","car"), ("🗺️","지도","map"), ("🚆","기차","train"), ("⛰️","산","mountain"), ("🧳","캐리어","luggage")
        ])
        result += emojis("포인트", [
            ("✨","반짝이","sparkle"), ("⭐️","별","star"), ("🔥","불꽃","fire hot"), ("🎉","축하","party"),
            ("🎬","영화","movie"), ("💫","별빛","star"), ("⚡️","번개","lightning"), ("💯","백점","100"),
            ("🎵","음표","music"), ("🌸","벚꽃","flower"), ("🌈","무지개","rainbow"), ("💬","대화","speech"), ("✅","체크","check"), ("❗️","강조","attention")
        ])
        result += emojis("음식", [
            ("🍕","피자","pizza"), ("🍔","햄버거","burger"), ("🍰","케이크","cake"), ("🍦","아이스크림","ice cream"),
            ("🍣","초밥","sushi"), ("🍓","딸기","strawberry"), ("☕️","커피","coffee"), ("🍺","맥주","beer"),
            ("🍩","도넛","donut"), ("🍿","팝콘","popcorn"), ("🍱","도시락","bento"), ("🥐","크루아상","croissant")
        ])
        result += emojis("동물", [
            ("🐶","강아지","dog"), ("🐱","고양이","cat"), ("🐻","곰","bear"), ("🐰","토끼","rabbit"),
            ("🦊","여우","fox"), ("🐼","판다","panda"), ("🐸","개구리","frog"), ("🐯","호랑이","tiger"),
            ("🐧","펭귄","penguin"), ("🦋","나비","butterfly"), ("🐥","병아리","chick"), ("🐬","돌고래","dolphin")
        ])
        result += emojis("일상", [
            ("🎁","선물","gift"), ("🎂","생일","birthday"), ("🎈","풍선","balloon"), ("💐","꽃다발","flowers"),
            ("🏠","집","home"), ("📚","책","book"), ("💪","운동","fitness"), ("⏰","시계","clock"),
            ("☀️","태양","sun"), ("🌙","달","moon"), ("☁️","구름","cloud"), ("🎧","헤드폰","headphones")
        ])
        // 기존 등록 ID와 즐겨찾기는 그대로 유지하며 신규 도안을 앞에 표시합니다.
        return StickerPackLibrary.entries + result
    }()
    private static let entriesByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })

    static func filtered(category: String, search: String, recent: [String], favorites: [String]) -> [StickerCatalogEntry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let source: [StickerCatalogEntry]
        func ordered(_ ids: [String]) -> [StickerCatalogEntry] {
            ids.compactMap { entriesByID[$0] }
        }
        switch category {
        case "인기": source = query.isEmpty ? ordered(popular) : entries
        case "전체": source = entries
        case "최근": source = ordered(recent)
        case "즐겨찾기": source = ordered(favorites)
        case "움직이는": source = entries.filter(\.animated)
        default: source = entries.filter { $0.category == category }
        }
        return source.filter { $0.matches(search: query) }
    }

    static func remembering(_ id: String, in previous: [String], limit: Int = 32) -> [String] {
        Array(([id] + previous.filter { $0 != id }).prefix(limit))
    }
}

// 미리보기와 출력에서 동일한 시간 기반 애니메이션을 사용합니다.
struct OverlayAnimationState {
    enum PreviewPart { case entrance, exit, loop }

    var opacity: Double = 1
    var scale: Double = 1
    var x: Double = 0
    var y: Double = 0
    var rotation: Double = 0

    // 이미 저장된 프로젝트의 기존 0.5초/1배속 애니메이션은 그대로 유지됩니다.
    static func span(for item: CanvasOverlay, duration: Double, entering: Bool) -> Double {
        let range = item.interval(duration: duration)
        let requested = entering ? item.animationInDuration : item.animationOutDuration
        let seconds = requested.flatMap { $0.isFinite ? $0 : nil } ?? 0.5
        return min(min(2, max(0.1, seconds)), max(0.001, range.upperBound - range.lowerBound) / 2)
    }

    static func loopSpeed(for item: CanvasOverlay) -> Double {
        let speed = item.animationLoopSpeed.flatMap { $0.isFinite ? $0 : nil } ?? 1
        return min(2, max(0.5, speed))
    }

    // 화면 위쪽에서 내려와 바닥에 닿고, 점차 작은 높이로 튀도록 합니다.
    // 각 구간의 접점은 연속이며 0...1 범위의 위치만 반환합니다.
    private static func bounceEaseOut(_ progress: Double) -> Double {
        let t = min(1, max(0, progress))
        let n = 7.5625
        let d = 2.75
        let value: Double
        if t < 1 / d {
            value = n * t * t
        } else if t < 2 / d {
            let p = t - 1.5 / d
            value = n * p * p + 0.75
        } else if t < 2.5 / d {
            let p = t - 2.25 / d
            value = n * p * p + 0.9375
        } else {
            let p = t - 2.625 / d
            value = n * p * p + 0.984375
        }
        return min(1, max(0, value))
    }

    // 빠른 두 번의 박동과 휴지기를 만듭니다. 각 박동의 시작·끝은 기본 크기입니다.
    private static func heartbeatPulse(_ clock: Double, start: Double, length: Double) -> Double {
        let progress = (clock - start) / length
        guard progress > 0, progress < 1 else { return 0 }
        let wave = sin(Double.pi * progress)
        return wave * wave
    }

    static func value(for item: CanvasOverlay, time: Double, duration: Double) -> OverlayAnimationState {
        let interval = item.interval(duration: duration)
        let incoming = min(1, max(0, (time - interval.lowerBound) / span(for: item, duration: duration, entering: true)))
        let outgoing = min(1, max(0, (interval.upperBound - time) / span(for: item, duration: duration, entering: false)))
        var result = StickerPackLibrary.motion(for: item, elapsed: time - interval.lowerBound)
        func apply(_ kind: String?, _ progress: Double) {
            let remaining = 1 - progress
            let smooth = progress * progress * (3 - 2 * progress)
            switch kind {
            case "fade": result.opacity *= progress
            case "zoom": result.scale *= 0.3 + 0.7 * progress
            case "left": result.x -= 0.18 * remaining
            case "right": result.x += 0.18 * remaining
            case "up": result.y -= 0.18 * remaining
            case "down": result.y += 0.18 * remaining
            case "zoomFade":
                result.scale *= 0.45 + 0.55 * smooth
                result.opacity *= smooth
            case "shrink":
                result.scale *= 1 + 0.55 * (1 - smooth)
                result.opacity *= smooth
            case "pop":
                let t = progress - 1
                let back = 1 + 2.70158 * t * t * t + 1.70158 * t * t
                result.scale *= max(0.15, 0.2 + 0.8 * back)
                result.opacity *= min(1, progress * 3)
            case "spin":
                result.rotation -= 180 * (1 - smooth)
                result.scale *= 0.6 + 0.4 * smooth
                result.opacity *= smooth
            case "tilt":
                result.rotation += 30 * remaining
                result.opacity *= progress
            case "bounceIn":
                result.y -= 0.18 * (1 - bounceEaseOut(progress))
                result.opacity *= min(1, progress * 4)
            case "diagonalUp":
                result.x -= 0.15 * (1 - smooth); result.y -= 0.15 * (1 - smooth)
                result.opacity *= progress
            case "diagonalDown":
                result.x += 0.15 * (1 - smooth); result.y += 0.15 * (1 - smooth)
                result.opacity *= progress
            default: break
            }
        }
        apply(item.animationIn, incoming)
        apply(item.animationOut, outgoing)
        let elapsed = max(0, time - interval.lowerBound) * loopSpeed(for: item)
        let phase = elapsed * 2 * Double.pi
        switch item.animationLoop {
        // 기본 상태에서 시작하여 크기/밝기가 자연스럽게 복귀합니다.
        case "pulse": result.scale *= 1 + 0.12 * (1 - cos(phase)) / 2
        case "float": result.y += 0.025 * sin(phase)
        case "blink": result.opacity *= 1 - 0.85 * (1 - cos(phase)) / 2
        case "shake": result.x += 0.016 * sin(phase * 4)
        case "swing": result.rotation += 12 * sin(phase)
        case "bounce":
            // 한 주기에 한 번 부드럽게 뛰고, 착지한 위치에서 잠시 머무릅니다.
            let cycle = elapsed.truncatingRemainder(dividingBy: 1)
            let hop = sin(Double.pi * min(1, cycle / 0.68))
            result.y -= 0.065 * hop * hop
        case "breathe": result.scale *= 1 + 0.08 * (1 - cos(phase / 2)) / 2
        case "drift": result.x += 0.045 * sin(phase / 2)
        case "rotate": result.rotation += 360 * (elapsed / 3).truncatingRemainder(dividingBy: 1)
        case "heartbeat":
            let cycle = elapsed.truncatingRemainder(dividingBy: 1)
            let first = heartbeatPulse(cycle, start: 0, length: 0.24)
            let second = heartbeatPulse(cycle, start: 0.28, length: 0.20)
            result.scale *= 1 + 0.16 * first + 0.10 * second
        case "wiggle":
            result.rotation += 5 * sin(phase * 3)
            result.x += 0.008 * sin(phase * 3)
        default: break
        }
        result.opacity = min(1, max(0, result.opacity))
        return result
    }

    // 선택한 등장/퇴장/반복 효과만 단독으로 재생합니다. 짧은 텍스트에서도 확인 가능합니다.
    static func preview(for item: CanvasOverlay, elapsed: Double, duration: Double, part: PreviewPart) -> OverlayAnimationState {
        var sample = item
        let range = item.interval(duration: duration)
        let clock = max(0, elapsed)
        let time: Double
        switch part {
        case .entrance:
            sample.animationOut = nil; sample.animationLoop = nil
            let span = span(for: item, duration: duration, entering: true)
            time = range.lowerBound + min(span, clock.truncatingRemainder(dividingBy: span + 0.7))
        case .exit:
            sample.animationIn = nil; sample.animationLoop = nil
            let span = span(for: item, duration: duration, entering: false)
            let phase = clock.truncatingRemainder(dividingBy: span + 0.7)
            time = range.upperBound - span + min(span, max(0, phase - 0.4))
        case .loop:
            sample.animationIn = nil; sample.animationOut = nil
            time = range.lowerBound + clock
        }
        return value(for: sample, time: time, duration: duration)
    }
}

struct VideoLayer: Codable, Identifiable, Equatable {
    var id: UUID { clip.id }
    var clip: EditClip
    var start: Double
    var motion: [MotionPoint]? = nil
    var scaleMotion: [MotionPoint]? = nil
    var rotationMotion: [MotionPoint]? = nil
    var opacityMotion: [MotionPoint]? = nil
    var greenScreen: Bool? = nil
    var chromaColor: String? = nil
    var chromaStrength: Double? = nil
    var circleMask: Bool? = nil
    var maskShape: String? = nil
    var maskFeather: Double? = nil
    var maskInverted: Bool? = nil
    var maskScale: Double? = nil
    var maskX: Double? = nil
    var maskY: Double? = nil
    var blendMode: String? = nil
    var rotation: Double? = nil
    var x: Double? = nil
    var y: Double? = nil
    var scale: Double? = nil
    var opacity: Double? = nil
    var layoutIndex: Int? = nil
    var hidden: Bool? = nil
    var locked: Bool? = nil

    var safeScale: Double { min(3, max(0.4, scale ?? 1)) }
    var safeOpacity: Double { min(1, max(0, opacity ?? 1)) }

    func chromaCube() -> Data {
        let strength = min(1, max(0, chromaStrength ?? 0.5))
        let threshold = Float(0.18 - strength * 0.26)
        var values: [Float] = []
        values.reserveCapacity(32 * 32 * 32 * 4)
        for blue in 0..<32 { for green in 0..<32 { for red in 0..<32 {
            let r = Float(red) / 31, g = Float(green) / 31, b = Float(blue) / 31
            let difference: Float
            switch chromaColor {
            case "blue": difference = b - max(r, g)
            case "red": difference = r - max(g, b)
            default: difference = g - max(r, b)
            }
            let alpha = 1 - min(1, max(0, (difference - threshold) / 0.23))
            values.append(contentsOf: [r * alpha, g * alpha, b * alpha, alpha])
        } } }
        return values.withUnsafeBytes { Data($0) }
    }

    func scale(at time: Double) -> Double { min(3, max(0.4, MotionPoint.position(scaleMotion, at: time - start, fallback: CGPoint(x: safeScale, y: 0)).x)) }
    func rotation(at time: Double) -> Double { MotionPoint.position(rotationMotion, at: time - start, fallback: CGPoint(x: rotation ?? 0, y: 0)).x }
    func opacity(at time: Double) -> Double { min(1, max(0, MotionPoint.position(opacityMotion, at: time - start, fallback: CGPoint(x: safeOpacity, y: 0)).x)) }
    mutating func setScale(_ value: Double, at time: Double) {
        if scaleMotion != nil { scaleMotion = MotionPoint.setting(scaleMotion, time: time - start, position: CGPoint(x: value, y: 0)) } else { scale = value }
    }
    mutating func setRotation(_ value: Double, at time: Double) {
        if rotationMotion != nil { rotationMotion = MotionPoint.setting(rotationMotion, time: time - start, position: CGPoint(x: value, y: 0)) } else { rotation = value }
    }
    mutating func setOpacity(_ value: Double, at time: Double) {
        if opacityMotion != nil { opacityMotion = MotionPoint.setting(opacityMotion, time: time - start, position: CGPoint(x: value, y: 0)) } else { opacity = value }
    }
    mutating func sliceMotion(from: Double, to: Double) {
        motion = MotionPoint.slice(motion, from: from, to: to)
        scaleMotion = MotionPoint.slice(scaleMotion, from: from, to: to)
        rotationMotion = MotionPoint.slice(rotationMotion, from: from, to: to)
        opacityMotion = MotionPoint.slice(opacityMotion, from: from, to: to)
    }

    func fittedSize(in canvas: CGSize, source: CGSize) -> CGSize {
        guard source.width > 0, source.height > 0 else { return .zero }
        let factor = min(canvas.width * 0.29 / source.width, canvas.height * 0.26 / source.height) * safeScale
        return CGSize(width: source.width * factor, height: source.height * factor)
    }
    func defaultPosition(index: Int, in canvas: CGSize, size: CGSize) -> CGPoint {
        let slot = max(0, layoutIndex ?? index)
        return CGPoint(x: x ?? (0.04 + Double(slot % 3) * 0.315 + size.width / max(1, canvas.width) / 2),
                       y: y ?? (0.04 + Double((slot / 3) % 3) * 0.29 + size.height / max(1, canvas.height) / 2))
    }
    func position(index: Int, in canvas: CGSize, size: CGSize, at time: Double) -> CGPoint {
        MotionPoint.position(motion, at: time - start, fallback: defaultPosition(index: index, in: canvas, size: size))
    }
}

enum CubeLUTError: LocalizedError {
    case invalidFormat
    var errorDescription: String? { "유효한 3D .cube LUT 파일을 선택하세요. 기본 입력 범위 0~1을 지원합니다." }
}

struct HSLBand: Codable, Equatable {
    var hue: Double = 0
    var saturation: Double = 0
    var lightness: Double = 0
}

struct HSLAdjustments: Codable, Equatable {
    var bands = Array(repeating: HSLBand(), count: 6)

    func cube(dimension: Int = 32) -> Data {
        var result: [Float] = []
        result.reserveCapacity(dimension * dimension * dimension * 4)
        for b in 0..<dimension { for g in 0..<dimension { for r in 0..<dimension {
            let red = Double(r) / Double(dimension - 1), green = Double(g) / Double(dimension - 1), blue = Double(b) / Double(dimension - 1)
            let high = max(red, green, blue), low = min(red, green, blue), delta = high - low
            var hue = 0.0
            let light = (high + low) / 2
            var saturation = delta == 0 ? 0 : delta / (1 - abs(2 * light - 1))
            if delta > 0 {
                if high == red { hue = ((green - blue) / delta).truncatingRemainder(dividingBy: 6) }
                else if high == green { hue = (blue - red) / delta + 2 }
                else { hue = (red - green) / delta + 4 }
                hue = (hue / 6 + 1).truncatingRemainder(dividingBy: 1)
            }
            var dh = 0.0, ds = 0.0, dl = 0.0
            if bands.count == 6 {
                for i in 0..<6 {
                    let distance = abs(hue * 6 - Double(i))
                    let weight = max(0, 1 - min(distance, 6 - distance))
                    let band = bands[i]
                    dh += (band.hue.isFinite ? band.hue : 0) * weight
                    ds += (band.saturation.isFinite ? band.saturation : 0) * weight
                    dl += (band.lightness.isFinite ? band.lightness : 0) * weight
                }
            }
            hue = (hue + dh / 12 + 1).truncatingRemainder(dividingBy: 1)
            saturation = min(1, max(0, saturation * (1 + ds)))
            let l = min(1, max(0, light + dl * 0.5))
            let chroma = (1 - abs(2 * l - 1)) * saturation
            let x = chroma * (1 - abs((hue * 6).truncatingRemainder(dividingBy: 2) - 1))
            let tuple: (Double, Double, Double)
            switch Int(hue * 6) {
            case 0: tuple = (chroma, x, 0)
            case 1: tuple = (x, chroma, 0)
            case 2: tuple = (0, chroma, x)
            case 3: tuple = (0, x, chroma)
            case 4: tuple = (x, 0, chroma)
            default: tuple = (chroma, 0, x)
            }
            let offset = l - chroma / 2
            result.append(contentsOf: [Float(tuple.0 + offset), Float(tuple.1 + offset), Float(tuple.2 + offset), 1])
        } } }
        return result.withUnsafeBytes { Data($0) }
    }
}

struct RGBCurves: Codable, Equatable {
    var red = [0.0, 0.25, 0.5, 0.75, 1.0]
    var green = [0.0, 0.25, 0.5, 0.75, 1.0]
    var blue = [0.0, 0.25, 0.5, 0.75, 1.0]

    private static func value(_ x: Double, points: [Double]) -> Float {
        guard points.count == 5, points.allSatisfy(\.isFinite) else { return Float(x) }
        let position = min(1, max(0, x)) * 4
        let index = min(3, Int(position))
        let fraction = position - Double(index)
        return Float(min(1, max(0, points[index] * (1 - fraction) + points[index + 1] * fraction)))
    }

    func cube(dimension: Int = 32) -> Data {
        var values: [Float] = []
        values.reserveCapacity(dimension * dimension * dimension * 4)
        for b in 0..<dimension { for g in 0..<dimension { for r in 0..<dimension {
            values.append(Self.value(Double(r) / Double(dimension - 1), points: red))
            values.append(Self.value(Double(g) / Double(dimension - 1), points: green))
            values.append(Self.value(Double(b) / Double(dimension - 1), points: blue))
            values.append(1)
        } } }
        return values.withUnsafeBytes { Data($0) }
    }
}

struct CubeLUT {
    let dimension: Int
    let data: Data

    static func parse(_ data: Data) throws -> CubeLUT {
        guard let content = String(data: data, encoding: .utf8) else { throw CubeLUTError.invalidFormat }
        var dimension: Int?
        var values: [Float] = []
        for line in content.components(separatedBy: .newlines) {
            let clean = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
            let parts = clean.split(whereSeparator: { $0.isWhitespace })
            guard let first = parts.first else { continue }
            if first == "TITLE" { continue }
            if first == "LUT_3D_SIZE" {
                guard parts.count == 2, let size = Int(parts[1]), (2...64).contains(size), dimension == nil else { throw CubeLUTError.invalidFormat }
                dimension = size
                continue
            }
            if first == "DOMAIN_MIN" || first == "DOMAIN_MAX" {
                let expected: Float = first == "DOMAIN_MIN" ? 0 : 1
                guard parts.count == 4, parts.dropFirst().allSatisfy({ Float($0) == expected }) else { throw CubeLUTError.invalidFormat }
                continue
            }
            guard let size = dimension, parts.count == 3,
                  let r = Float(parts[0]), let g = Float(parts[1]), let b = Float(parts[2]),
                  r.isFinite, g.isFinite, b.isFinite, values.count < size * size * size * 4 else { throw CubeLUTError.invalidFormat }
            values.append(contentsOf: [r, g, b, 1])
        }
        guard let size = dimension, values.count == size * size * size * 4 else { throw CubeLUTError.invalidFormat }
        return CubeLUT(dimension: size, data: values.withUnsafeBytes { Data($0) })
    }
}

struct ClipEffect: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: String
    var start: Double = 0
    var end: Double
    var intensity: Double = 1

    func slice(_ segment: Range<Double>) -> ClipEffect? {
        let lower = max(start, segment.lowerBound), upper = min(end, segment.upperBound)
        guard upper > lower else { return nil }
        var result = self
        result.start = lower - segment.lowerBound
        result.end = upper - segment.lowerBound
        return result
    }
}

struct EditClip: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var fileName: String
    var start: Double = 0
    var end: Double
    var speed: Double = 1
    var volume: Float? = nil
    var fadeIn: Bool? = nil
    var visualEffect: String? = nil
    var additionalEffects: [ClipEffect]? = nil
    var effectStart: Double? = nil
    var effectEnd: Double? = nil
    var effectIntensity: Double? = nil
    var backdrop: String? = nil
    var alignment: Double? = nil
    var canvasScale: Double? = nil
    var canvasFill: Bool? = nil
    var canvasX: Double? = nil
    var canvasY: Double? = nil
    var backgroundFile: String? = nil
    var tintFilter: String? = nil
    var rgbCurves: RGBCurves? = nil
    var hslAdjustments: HSLAdjustments? = nil
    var lutFile: String? = nil
    var lutIntensity: Double? = nil
    var filterIntensity: Double? = nil
    var brightness: Double? = nil
    var contrast: Double? = nil
    var saturation: Double? = nil
    var exposure: Double? = nil
    var warmth: Double? = nil
    var hue: Double? = nil
    var sharpness: Double? = nil
    var vignetteAmount: Double? = nil
    var highlights: Double? = nil
    var shadows: Double? = nil
    var rotationDegrees: Double? = nil
    var mirrored: Bool? = nil
    var transitionOut: String? = nil
    var transitionTarget: UUID? = nil
    var transitionDuration: Double? = nil
    // 클립 경계 앞과 뒤에 적용할 전환 시간입니다.
    var transitionBefore: Double? = nil
    var transitionAfter: Double? = nil

    var duration: Double { max(0, end - start) / min(2, max(speed, 0.25)) }
    var sourceDuration: Double
    var sourceStart: Double? = nil

    init(id: UUID = UUID(), fileName: String, sourceDuration: Double, start: Double = 0, end: Double, speed: Double = 1) {
        self.id = id; self.fileName = fileName; self.sourceDuration = sourceDuration
        self.start = start; self.end = end; self.speed = speed; self.sourceStart = start > 0 ? start : nil
    }

    var allEffects: [ClipEffect] {
        var effects: [ClipEffect] = []
        if let kind = visualEffect {
            effects.append(ClipEffect(kind: kind, start: effectStart ?? 0, end: effectEnd ?? duration, intensity: effectIntensity ?? 1))
        }
        effects.append(contentsOf: additionalEffects ?? [])
        return effects
    }

    func effectRange(in segment: Range<Double>) -> ClosedRange<Double>? {
        guard visualEffect != nil, segment.upperBound > segment.lowerBound else { return nil }
        let start = min(duration, max(0, effectStart ?? 0))
        let end = min(duration, max(start, effectEnd ?? duration))
        let lower = max(start, segment.lowerBound)
        let upper = min(end, segment.upperBound)
        guard upper > lower else { return nil }
        return (lower - segment.lowerBound)...(upper - segment.lowerBound)
    }
}

struct AudioCue: Identifiable, Codable, Equatable {
    var id = UUID()
    var file: String
    var label: String
    var start: Double
    var sourceStart: Double = 0
    var length: Double? = nil
    var speed: Double = 1
    var volume: Float = 1
    var fadeInDuration: Double? = nil
    var duckUnderVoice: Bool? = nil
    var pitchOriginalFile: String? = nil
    var pitchSemitones: Double? = nil
    var noiseReduction: Double? = nil
    var fadeOutDuration: Double? = nil
    var kind: String? = nil
    var volumePoints: [AudioVolumePoint]? = nil
    var muted: Bool? = nil
    var locked: Bool? = nil

    func volumeMultiplier(at sourceTime: Double) -> Double {
        let points = (volumePoints ?? []).filter { $0.sourceTime.isFinite && $0.value.isFinite }.sorted { $0.sourceTime < $1.sourceTime }
        guard let first = points.first, let last = points.last else { return 1 }
        if sourceTime <= first.sourceTime { return min(1, max(0, first.value)) }
        for (a, b) in zip(points, points.dropFirst()) where sourceTime <= b.sourceTime {
            let fraction = (sourceTime - a.sourceTime) / max(0.000001, b.sourceTime - a.sourceTime)
            return min(1, max(0, a.value + (b.value - a.value) * fraction))
        }
        return min(1, max(0, last.value))
    }

    mutating func setVolumePoint(at sourceTime: Double, value: Double) {
        guard sourceTime.isFinite, value.isFinite else { return }
        var points = (volumePoints ?? []).filter { abs($0.sourceTime - sourceTime) > 1.0 / 60 }
        points.append(AudioVolumePoint(sourceTime: sourceTime, value: min(1, max(0, value))))
        volumePoints = points.sorted { $0.sourceTime < $1.sourceTime }
    }

    func fadeDurations(for duration: Double) -> (Double, Double) {
        let half = max(0, duration) / 2
        let incoming = fadeInDuration ?? 0
        let outgoing = fadeOutDuration ?? 0
        return (incoming.isFinite ? min(half, max(0, incoming)) : 0,
                outgoing.isFinite ? min(half, max(0, outgoing)) : 0)
    }

    // 원본을 보존하면서 타임라인 손잡이의 위치를 오디오 원본 구간으로 변환합니다.
    func trimmed(to range: ClosedRange<Double>, leading: Bool, sourceEnd: Double) -> AudioCue {
        var result = self
        let rate = max(0.25, speed)
        let available = max(0, sourceEnd - sourceStart)
        let originalLength = min(max(0, length ?? available), available)
        if leading {
            let end = sourceStart + originalLength
            let newStart = min(end, max(0, sourceStart + (range.lowerBound - start) * rate))
            result.start = start + (newStart - sourceStart) / rate
            result.sourceStart = newStart
            result.length = end - newStart
        } else {
            result.length = min(available, max(0, (range.upperBound - start) * rate))
        }
        return result
    }

    func split(at time: Double, sourceEnd: Double) -> (AudioCue, AudioCue)? {
        let rate = max(0.25, speed)
        let available = max(0, sourceEnd - sourceStart)
        let originalLength = min(max(0, length ?? available), available)
        let offset = (time - start) * rate
        guard offset > 0.05 * rate, originalLength - offset > 0.05 * rate else { return nil }
        var left = self
        left.length = offset
        left.fadeOutDuration = nil
        var right = self
        right.id = UUID()
        right.start = time
        right.sourceStart += offset
        right.length = originalLength - offset
        right.fadeInDuration = nil
        return (left, right)
    }
}

struct AudioVolumePoint: Codable, Equatable {
    var sourceTime: Double
    var value: Double
}

struct EditProject: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var schemaVersion: Int = 1
    var name: String
    var createdAt: Date = .now
    var modifiedAt: Date = .now
    // 프로젝트와 실행 취소 기록이 같은 저장 시점인지 확인합니다.
    var historyRevision: UUID? = nil
    var clips: [EditClip]
    var canvas: String? = nil
    var titleOverlay: String? = nil
    var sparkleOverlay: Bool? = nil
    var cues: [AudioCue]? = nil
    var musicStart: Double? = nil
    var musicFile: String? = nil
    var overlays: [CanvasOverlay]? = nil
    var videoLayers: [VideoLayer]? = nil
    // 타임라인 표시 순서만 저장합니다. 실제 합성 레이어의 앞뒤 순서는 유지합니다.
    var timelineTrackOrder: [String]? = nil

    var canvasOverlays: [CanvasOverlay] {
        if let overlays { return overlays }
        var legacy: [CanvasOverlay] = []
        if let titleOverlay, !titleOverlay.isEmpty { legacy.append(CanvasOverlay(text: titleOverlay, x: 0.5, y: 0.87)) }
        if sparkleOverlay == true { legacy.append(CanvasOverlay(text: nil, x: 0.82, y: 0.17)) }
        return legacy
    }

    // 삭제 구간 이후에 시작하는 레이어는 메인 영상과 같은 시간만큼 당깁니다.
    mutating func shiftLayers(afterRemoving range: Range<Double>, audioSourceEnds: [String: Double] = [:], audioSourceStarts: [String: Double] = [:]) {
        let length = max(0, range.upperBound - range.lowerBound)
        guard length > 0 else { return }
        if let file = musicFile, let sourceEnd = audioSourceEnds[file] {
            let sourceStart = audioSourceStarts[file] ?? 0
            let start = musicStart ?? 0
            let duration = sourceEnd - sourceStart
            if duration.isFinite, duration > 0, start < range.upperBound, start + duration > range.lowerBound {
                let cue = AudioCue(file: file, label: "배경 음악", start: start, sourceStart: sourceStart, length: duration, volume: 0.25, kind: "music")
                cues = (cues ?? []) + [cue]
                musicFile = nil
                musicStart = nil
            }
        }
        if let cues {
            self.cues = cues.flatMap { cue -> [AudioCue] in
                guard cue.locked != true else { return [cue] }
                guard cue.speed.isFinite, cue.speed > 0 else { return [cue] }
                let sourceEnd = audioSourceEnds[cue.file] ?? cue.length.map { cue.sourceStart + $0 }
                guard let sourceEnd, sourceEnd.isFinite else { return [cue] }
                let sourceLength = min(cue.length ?? max(0, sourceEnd - cue.sourceStart), max(0, sourceEnd - cue.sourceStart))
                let end = cue.start + sourceLength / cue.speed
                guard cue.start < range.upperBound, end > range.lowerBound else { return [cue] }
                let leftEnd = min(end, range.lowerBound)
                let rightStart = max(cue.start, range.upperBound)
                var parts: [AudioCue] = []
                if leftEnd > cue.start + 0.001 {
                    var left = cue
                    left.length = (leftEnd - cue.start) * cue.speed
                    left.fadeOutDuration = nil
                    parts.append(left)
                }
                if rightStart < end - 0.001 {
                    var right = cue
                    if !parts.isEmpty { right.id = UUID() }
                    right.start = rightStart - length
                    right.sourceStart += (rightStart - cue.start) * cue.speed
                    right.length = (end - rightStart) * cue.speed
                    right.fadeInDuration = nil
                    parts.append(right)
                }
                // 잘린 구간에 완전히 포함된 레이어는 복구할 수 있도록 보존합니다.
                return parts.isEmpty ? [cue] : parts
            }
        }
        if var videoLayers {
            let needsSplit = videoLayers.contains { layer in
                layer.locked != true && layer.start < range.lowerBound - 0.02 && layer.start + layer.clip.duration > range.upperBound + 0.02
            }
            if needsSplit {
                for index in videoLayers.indices where videoLayers[index].layoutIndex == nil {
                    videoLayers[index].layoutIndex = index
                }
            }
            var splitLayers: [VideoLayer] = []
            for index in videoLayers.indices {
                var layer = videoLayers[index]
                if layer.locked == true { splitLayers.append(layer); continue }
                let end = layer.start + layer.clip.duration
                let rate = min(2, max(0.25, layer.clip.speed))
                if layer.start < range.lowerBound - 0.02, end > range.upperBound + 0.02 {
                    let original = layer
                    let leftDuration = range.lowerBound - layer.start
                    let rightOffset = range.upperBound - layer.start
                    layer.clip.end = min(layer.clip.end, layer.clip.start + leftDuration * rate)
                    layer.sliceMotion(from: 0, to: leftDuration)
                    splitLayers.append(layer)
                    var right = original
                    right.clip.id = UUID()
                    right.clip.start += rightOffset * rate
                    right.start = range.lowerBound
                    right.sliceMotion(from: rightOffset, to: original.clip.duration)
                    splitLayers.append(right)
                    continue
                } else if layer.start < range.lowerBound, end > range.lowerBound, end <= range.upperBound {
                    let retained = range.lowerBound - layer.start
                    if retained > 0.02 {
                        layer.clip.end = min(layer.clip.end, layer.clip.start + retained * rate)
                        layer.sliceMotion(from: 0, to: retained)
                    }
                } else if layer.start >= range.lowerBound, layer.start < range.upperBound, end > range.upperBound {
                    let removed = range.upperBound - layer.start
                    let retained = end - range.upperBound
                    if retained > 0.02 {
                        layer.clip.start = min(layer.clip.end, layer.clip.start + removed * rate)
                        layer.start = range.lowerBound
                        layer.sliceMotion(from: removed, to: removed + retained)
                    }
                }
                splitLayers.append(layer)
            }
            self.videoLayers = splitLayers
        }
        if var overlays {
            for index in overlays.indices {
                guard overlays[index].locked != true else { continue }
                let start = overlays[index].visibleFrom ?? 0
                let end = overlays[index].visibleUntil ?? duration
                guard start < range.upperBound, end > range.lowerBound else { continue }
                func mapped(_ time: Double) -> Double {
                    if time <= range.lowerBound { return time }
                    if time < range.upperBound { return range.lowerBound }
                    return time - length
                }
                if overlays[index].visibleFrom != nil { overlays[index].visibleFrom = mapped(start) }
                if overlays[index].visibleUntil != nil { overlays[index].visibleUntil = mapped(end) }
                func mapScalar(_ points: [MotionPoint]?) -> [MotionPoint]? {
                    guard let points, !points.isEmpty else { return points }
                    var result = points.filter { $0.time < range.lowerBound || $0.time > range.upperBound }
                        .map { MotionPoint(time: mapped($0.time), x: $0.x, y: $0.y, easing: $0.easing) }
                    let sample = end > range.upperBound ? range.upperBound : range.lowerBound
                    let value = MotionPoint.position(points, at: sample, fallback: .zero)
                    result = MotionPoint.setting(result, time: range.lowerBound, position: value)
                    return result
                }
                overlays[index].scaleMotion = mapScalar(overlays[index].scaleMotion)
                overlays[index].rotationMotion = mapScalar(overlays[index].rotationMotion)
                overlays[index].opacityMotion = mapScalar(overlays[index].opacityMotion)
                if let points = overlays[index].motion, !points.isEmpty {
                    var mappedPoints = points.filter { $0.time < range.lowerBound || $0.time > range.upperBound }
                        .map { MotionPoint(time: mapped($0.time), x: $0.x, y: $0.y, easing: $0.easing) }
                    if end > range.upperBound {
                        let position = MotionPoint.position(points, at: range.upperBound, fallback: .zero)
                        mappedPoints = MotionPoint.setting(mappedPoints, time: range.lowerBound, position: position)
                    } else if start < range.lowerBound {
                        let position = MotionPoint.position(points, at: range.lowerBound, fallback: .zero)
                        mappedPoints = MotionPoint.setting(mappedPoints, time: range.lowerBound, position: position)
                    }
                    if mappedPoints.isEmpty, let last = points.last {
                        mappedPoints = [MotionPoint(time: range.lowerBound, x: last.x, y: last.y)]
                    }
                    overlays[index].motion = mappedPoints.sorted { $0.time < $1.time }
                }
            }
            self.overlays = overlays
        }
        shiftLayers(startingAt: range.upperBound, by: -length)
    }

    // 편집 경계 뒤에 시작하는 레이어의 영상과의 상대 위치를 유지합니다.
    mutating func shiftLayers(startingAt boundary: Double, by delta: Double) {
        guard boundary.isFinite, delta.isFinite, abs(delta) > 0.000001 else { return }
        if let start = musicStart, start >= boundary { musicStart = max(0, start + delta) }
        if var cues {
            for index in cues.indices where cues[index].locked != true && cues[index].start >= boundary {
                cues[index].start = max(0, cues[index].start + delta)
            }
            self.cues = cues
        }
        if var videoLayers {
            for index in videoLayers.indices where videoLayers[index].locked != true && videoLayers[index].start >= boundary {
                videoLayers[index].start = max(0, videoLayers[index].start + delta)
            }
            self.videoLayers = videoLayers
        }
        if var overlays {
            for index in overlays.indices {
                guard overlays[index].locked != true else { continue }
                guard let start = overlays[index].visibleFrom, start >= boundary else { continue }
                overlays[index].visibleFrom = max(0, start + delta)
                if let end = overlays[index].visibleUntil { overlays[index].visibleUntil = max(0, end + delta) }
                if let points = overlays[index].motion {
                    overlays[index].motion = points.map { MotionPoint(time: max(0, $0.time + delta), x: $0.x, y: $0.y, easing: $0.easing) }
                }
                func shift(_ points: [MotionPoint]?) -> [MotionPoint]? {
                    points?.map { MotionPoint(time: max(0, $0.time + delta), x: $0.x, y: $0.y, easing: $0.easing) }
                }
                overlays[index].scaleMotion = shift(overlays[index].scaleMotion)
                overlays[index].rotationMotion = shift(overlays[index].rotationMotion)
                overlays[index].opacityMotion = shift(overlays[index].opacityMotion)
            }
            self.overlays = overlays
        }
    }

    var duration: Double { clips.reduce(0) { $0 + $1.duration } }
    static func == (lhs: EditProject, rhs: EditProject) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// 프로젝트 목록과 화면 이동에는 UUID 기반 동일성이 필요하지만,
// 편집 화면은 같은 프로젝트의 내용 변경도 새로운 상태로 인식해야 합니다.
struct EditorProjectState: Equatable {
    let project: EditProject
    private let revision = UUID()

    init(project: EditProject) {
        self.project = project
    }

    static func == (lhs: EditorProjectState, rhs: EditorProjectState) -> Bool {
        lhs.revision == rhs.revision
    }
}

struct EditorSnapshot: Codable, Equatable {
    var clips: [EditClip]
    var canvas: String? = nil
    var titleOverlay: String? = nil
    var sparkleOverlay: Bool? = nil
    var cues: [AudioCue]? = nil
    var musicStart: Double? = nil
    var musicFile: String? = nil
    var overlays: [CanvasOverlay]? = nil
    var videoLayers: [VideoLayer]? = nil
    var timelineTrackOrder: [String]? = nil
    var name: String
}

struct EditorHistory: Codable, Equatable {
    var undo: [EditorSnapshot] = []
    var redo: [EditorSnapshot] = []
    var revision: UUID? = nil
}

enum ExportQuality: String, CaseIterable, Identifiable {
    case p480, p720, p1080, p2K, p4K
    var id: String { rawValue }
    var title: String {
        switch self { case .p480: "480p"; case .p720: "720p"; case .p1080: "1080p"; case .p2K: "2K"; case .p4K: "4K" }
    }
    var presetName: String {
        switch self {
        case .p480, .p720: AVAssetExportPreset1280x720
        case .p1080: AVAssetExportPreset1920x1080
        case .p2K, .p4K: AVAssetExportPreset3840x2160
        }
    }

    var longEdge: Int {
        switch self {
        case .p480: 854
        case .p720: 1280
        case .p1080: 1920
        case .p2K: 2048
        case .p4K: 3840
        }
    }
}

struct MotionPoint: Codable, Equatable {
    var time: Double
    var x: Double
    var y: Double
    // 이 지점에서 다음 키프레임으로 이동할 때 적용합니다.
    var easing: String? = nil

    static func position(_ points: [MotionPoint]?, at time: Double, fallback: CGPoint) -> CGPoint {
        guard let points, let first = points.first, let last = points.last else { return fallback }
        if time <= first.time { return CGPoint(x: first.x, y: first.y) }
        for (a, b) in zip(points, points.dropFirst()) where time <= b.time {
            let raw = min(1, max(0, (time - a.time) / max(0.00001, b.time - a.time)))
            let t: Double
            switch a.easing {
            case "easeIn": t = raw * raw
            case "easeOut": t = 1 - (1 - raw) * (1 - raw)
            case "easeInOut": t = raw * raw * (3 - 2 * raw)
            case "hold": t = 0
            default: t = raw
            }
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        return CGPoint(x: last.x, y: last.y)
    }

    static func setting(_ points: [MotionPoint]?, time: Double, position: CGPoint) -> [MotionPoint] {
        let existing = (points ?? []).first { abs($0.time - time) <= 1.0 / 60 }
        var result = (points ?? []).filter { abs($0.time - time) > 1.0 / 60 }
        result.append(MotionPoint(time: time, x: position.x, y: position.y, easing: existing?.easing))
        return result.sorted { $0.time < $1.time }
    }

    // PIP의 키프레임은 레이어 시작을 기준으로 하므로 자른 뒤 0부터 다시 배치합니다.
    static func slice(_ points: [MotionPoint]?, from start: Double, to end: Double) -> [MotionPoint]? {
        guard let points, !points.isEmpty, end > start else { return points }
        let first = position(points, at: start, fallback: .zero)
        let last = position(points, at: end, fallback: first)
        var result = [MotionPoint(time: 0, x: first.x, y: first.y)]
        result += points.filter { $0.time > start && $0.time < end }
            .map { MotionPoint(time: $0.time - start, x: $0.x, y: $0.y, easing: $0.easing) }
        result.append(MotionPoint(time: end - start, x: last.x, y: last.y))
        return result
    }
}

// 타임라인 이동 시 길이는 유지하고 프로젝트 범위를 벗어나지 않습니다.
// 합성 결과가 달라질 수 있는 경계는 미리보기에서도 보존합니다.
enum PreviewClipOptimizer {
    static func coalesced(_ clips: [EditClip]) -> [EditClip] {
        clips.reduce(into: []) { result, clip in
            if let previous = result.last,
               !(result.count > 1 && result[result.count - 2].transitionOut != nil && result[result.count - 2].transitionTarget == previous.id),
               previous.fileName == clip.fileName,
               previous.end == clip.start,
               previous.speed == clip.speed,
               previous.transitionOut == nil, clip.transitionOut == nil,
               previous.visualEffect == nil, clip.visualEffect == nil,
               previous.additionalEffects?.isEmpty != false, clip.additionalEffects?.isEmpty != false,
               previous.backdrop == clip.backdrop, previous.alignment == clip.alignment,
               previous.rotationDegrees == clip.rotationDegrees, previous.mirrored == clip.mirrored,
               previous.canvasScale == clip.canvasScale, previous.canvasFill == clip.canvasFill, previous.canvasX == clip.canvasX,
               previous.canvasY == clip.canvasY, previous.backgroundFile == clip.backgroundFile,
               previous.volume == clip.volume, previous.tintFilter == clip.tintFilter, previous.filterIntensity == clip.filterIntensity,
               previous.lutFile == clip.lutFile, previous.lutIntensity == clip.lutIntensity, previous.rgbCurves == clip.rgbCurves, previous.hslAdjustments == clip.hslAdjustments,
               previous.brightness == clip.brightness, previous.contrast == clip.contrast, previous.saturation == clip.saturation,
               previous.exposure == clip.exposure, previous.warmth == clip.warmth, previous.hue == clip.hue,
               previous.sharpness == clip.sharpness, previous.vignetteAmount == clip.vignetteAmount,
               previous.highlights == clip.highlights, previous.shadows == clip.shadows,
               previous.fadeIn != true, clip.fadeIn != true {
                result[result.count - 1].end = clip.end
            } else {
                result.append(clip)
            }
        }
    }
}

enum TimelineMath {
    static func moved(start: Double, length: Double, delta: Double, duration: Double) -> Double {
        min(max(0, duration - max(0, length)), max(0, start + delta))
    }
    static func trimmed(start: Double, end: Double, delta: Double, leading: Bool, duration: Double) -> ClosedRange<Double> {
        let low = min(max(0, start), max(0, duration))
        let high = min(max(low, end), max(0, duration))
        let gap = min(0.1, high - low)
        if leading { return min(high - gap, max(0, low + delta))...high }
        return low...max(low + gap, min(duration, high + delta))
    }
}

// 정규화 좌표(0...1)의 중앙을 미리보기 화면 포인트 기준으로 스냅합니다.
// 진입/이탈 문턱을 다르게 두어 중앙 근처에서 가이드가 깜빡이지 않게 합니다.
enum CanvasCenterSnap {
    struct Axes: Equatable {
        var x = false
        var y = false
    }
    struct Result: Equatable {
        var point: CGPoint
        var axes: Axes
    }

    static func resolve(raw: CGPoint, canvas: CGSize, inset: CGPoint = .zero,
                        previous: Axes = Axes(), enter: CGFloat = 8, release: CGFloat = 15) -> Result {
        func axis(_ value: CGFloat, dimension: CGFloat, margin: CGFloat, latched: Bool) -> (CGFloat, Bool) {
            guard value.isFinite, dimension.isFinite, dimension > 0 else { return (0.5, false) }
            let safeInset = min(0.5, max(0, margin.isFinite ? margin : 0))
            let threshold = latched ? release : enter
            if abs(value - 0.5) * dimension <= threshold { return (0.5, true) }
            return (min(1 - safeInset, max(safeInset, value)), false)
        }
        let x = axis(raw.x, dimension: canvas.width, margin: inset.x, latched: previous.x)
        let y = axis(raw.y, dimension: canvas.height, margin: inset.y, latched: previous.y)
        return Result(point: CGPoint(x: x.0, y: y.0), axes: Axes(x: x.1, y: y.1))
    }
}

// 메인 영상(V1)은 이 목록에 포함하지 않습니다. 삭제된 ID는 무시하고 새 트랙은 끝에 추가합니다.
enum TimelineTrackOrder {
    static func resolved(stored: [String]?, available: [String]) -> [String] {
        let valid = Set(available)
        var seen = Set<String>()
        return ((stored ?? []) + available).filter { valid.contains($0) && seen.insert($0).inserted }
    }

    static func moving(_ id: String, to destination: Int, in order: [String]) -> [String] {
        guard let source = order.firstIndex(of: id) else { return order }
        let target = min(order.count - 1, max(0, destination))
        guard source != target else { return order }
        var result = order
        result.remove(at: source)
        result.insert(id, at: target)
        return result
    }

    static func targetIndex(start: Int, translation: CGFloat, rowPitch: CGFloat, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let safeStart = min(count - 1, max(0, start))
        guard translation.isFinite, rowPitch.isFinite, rowPitch > 0 else { return safeStart }
        let proposed = CGFloat(safeStart) + (translation / rowPitch).rounded()
        return Int(min(CGFloat(count - 1), max(0, proposed)))
    }
}
