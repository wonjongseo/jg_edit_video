import Foundation
import CoreMedia
import AVFoundation

// 기기 기본 이모지, 도형, 앱 내장 오리지널 벡터를 사용합니다. 별도 다운로드나 서버가 필요하지 않습니다.
struct StickerCatalogEntry: Identifiable, Equatable {
    enum Kind: Equatable { case emoji(String), shape(String), illustration(String), gif(String), sparkle }
    let title: String
    let category: String
    let keywords: String
    let kind: Kind

    var id: String {
        switch kind {
        case .emoji(let value): return "emoji:" + value
        case .shape(let value): return "shape:" + value
        case .illustration(let value): return "pack:" + value
        case .gif(let file): return "gif:" + file
        case .sparkle: return "sparkle"
        }
    }

    var animated: Bool {
        if isGIF { return true }
        if case .illustration(let id) = kind { return StickerPackLibrary.design(id)?.animated == true }
        return false
    }

    var isGIF: Bool { if case .gif = kind { return true }; return false }

    func matches(search: String) -> Bool {
        FrameLocalization.catalogMatches(search, fields: [id, title, category, keywords])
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
        case .gif(let file): item.gifFile = file
        case .sparkle: break
        }
    }
}

enum StickerCatalog {
    static let categories: [String] = {
        let tabs = ["인기", "신규", "전체", "최근", "즐겨찾기", "GIF", "움직이는", "도형"]
        let groups = StickerPackLibrary.categories + ["일상"]
        #if JG_LITE_RESOURCES
        let available = Set(entries.map(\.category))
        return tabs + groups.filter { available.contains($0) }
        #else
        return tabs + groups
        #endif
    }()
    static let popular = StickerGIFLibrary.featured + StickerPackLibrary.featured + ["emoji:❤️", "emoji:✨", "emoji:🔥", "emoji:😂", "emoji:🎉", "emoji:👍", "emoji:🌈", "shape:arrow", "shape:bubble", "sparkle"]

    private static func emojis(_ category: String, _ values: [(String, String, String)]) -> [StickerCatalogEntry] {
        values.map { StickerCatalogEntry(title: $0.1, category: category, keywords: $0.2, kind: .emoji($0.0)) }
    }
    static let entries: [StickerCatalogEntry] = {
        var result: [StickerCatalogEntry] = [
            .init(title: "원", category: "도형", keywords: "circle 동그라미", kind: .shape("circle")), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            .init(title: "사각형", category: "도형", keywords: "square 네모", kind: .shape("square")), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            .init(title: "화살표", category: "도형", keywords: "arrow 방향", kind: .shape("arrow")), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            .init(title: "말풍선", category: "도형", keywords: "bubble 대화", kind: .shape("bubble")), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            .init(title: "삼각형", category: "도형", keywords: "triangle 세모", kind: .shape("triangle")), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            .init(title: "별", category: "도형", keywords: "star", kind: .shape("star")),
            .init(title: "하트", category: "도형", keywords: "heart 사랑", kind: .shape("heart")), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            .init(title: "마름모", category: "도형", keywords: "diamond", kind: .shape("diamond")),
            .init(title: "FRAME 반짝이", category: "포인트", keywords: "sparkle 빛 별", kind: .sparkle) // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
        ]
        result += emojis("감정", [
            ("❤️","하트","love heart"), ("😊","미소","smile happy"), ("😂","웃음","laugh"), ("🥹","감동","tear"), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            ("😍","사랑","love"), ("😎","멋짐","cool"), ("🤩","감탄","wow"), ("🙌","만세","celebrate"), ("🥰","행복","love"), ("💜","보라 하트","heart"),
            ("👍","좋아요","like"), ("😭","울음","cry"), ("😴","졸림","sleep"), ("😮","놀람","surprise")
        ])
        result += emojis("여행", [
            ("✈️","비행기","airplane flight"), ("🌴","야자수","palm beach"), ("🌊","파도","ocean sea"), ("🗼","도쿄타워","tokyo japan"), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            ("🌅","일출","sunrise sunset"), ("📸","카메라","camera photo"), ("⛩️","신사","japan shrine"), ("🍜","라멘","ramen"), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            ("🏕️","캠핑","camp"), ("🚗","자동차","car"), ("🗺️","지도","map"), ("🚆","기차","train"), ("⛰️","산","mountain"), ("🧳","캐리어","luggage")
        ])
        result += emojis("포인트", [
            ("✨","반짝이","sparkle"), ("⭐️","별","star"), ("🔥","불꽃","fire hot"), ("🎉","축하","party"), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            ("🎬","영화","movie"), ("💫","별빛","star"), ("⚡️","번개","lightning"), ("💯","백점","100"),
            ("🎵","음표","music"), ("🌸","벚꽃","flower"), ("🌈","무지개","rainbow"), ("💬","대화","speech"), ("✅","체크","check"), ("❗️","강조","attention")
        ])
        result += emojis("음식", [
            ("🍕","피자","pizza"), ("🍔","햄버거","burger"), ("🍰","케이크","cake"), ("🍦","아이스크림","ice cream"), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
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
        return StickerGIFLibrary.entries + StickerPackLibrary.entries + result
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
        case "신규": source = entries.filter { $0.isGIF || $0.id.hasPrefix("pack:extra2-") }
        case "최근": source = ordered(recent)
        case "즐겨찾기": source = ordered(favorites)
        case "움직이는": source = entries.filter(\.animated)
        case "GIF": source = entries.filter(\.isGIF)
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
    static func span(for item: CanvasOverlay, duration: Double, entering: Bool, useReference: Bool = true) -> Double {
        let range = useReference ? item.animationInterval(duration: duration) : item.interval(duration: duration)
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
        let interval = item.animationInterval(duration: duration)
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

    // 선택 효과의 한 번짜리 샘플 길이. 실제 프로젝트의 반복 효과는 value에서 그대로 실행합니다.
    static func previewDuration(for item: CanvasOverlay, duration: Double, part: PreviewPart) -> Double {
        let range = item.interval(duration: duration)
        let length = max(0, range.upperBound - range.lowerBound)
        switch part {
        case .entrance: return item.animationIn == nil || item.animationIn == "none" ? 0 : span(for: item, duration: duration, entering: true, useReference: false)
        case .exit: return item.animationOut == nil || item.animationOut == "none" ? 0 : span(for: item, duration: duration, entering: false, useReference: false) + 0.25
        case .loop:
            guard let kind = item.animationLoop, kind != "none" else { return 0 }
            let cycle: Double = kind == "rotate" ? 3 : (["breathe", "drift"].contains(kind) ? 2 : 1)
            return min(length, cycle / loopSpeed(for: item))
        }
    }

    // 자동 샘플은 한 번만 재생하고 원래 자세로 복귀합니다. 실제 재생은 value를 사용합니다.
    static func preview(for item: CanvasOverlay, elapsed: Double, duration: Double, part: PreviewPart) -> OverlayAnimationState {
        var sample = item
        sample.animationReference = nil
        let range = item.interval(duration: duration)
        let clock = max(0, elapsed)
        guard clock < previewDuration(for: item, duration: duration, part: part) else { return OverlayAnimationState() }
        let time: Double
        switch part {
        case .entrance:
            sample.animationOut = nil; sample.animationLoop = nil
            let span = span(for: sample, duration: duration, entering: true)
            time = range.lowerBound + min(span, clock)
        case .exit:
            sample.animationIn = nil; sample.animationLoop = nil
            let span = span(for: sample, duration: duration, entering: false)
            time = range.upperBound - span + min(span, clock)
        case .loop:
            sample.animationIn = nil; sample.animationOut = nil
            time = range.lowerBound + clock
        }
        return value(for: sample, time: time, duration: duration)
    }
}
