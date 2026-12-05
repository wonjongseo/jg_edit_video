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
        let tabs = [AppString.popular.rawValue, AppString.new_113ce1.rawValue, AppString.all.rawValue, AppString.recent.rawValue, AppString.favorites.rawValue, AppString.gif.rawValue, AppString.animated.rawValue, AppString.shapes.rawValue]
        let groups = StickerPackLibrary.categories + [AppString.everyday.rawValue]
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
            .init(title: AppString.circle_c19fd6.rawValue, category: AppString.shapes.rawValue, keywords: "circle 동그라미", kind: .shape("circle")), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            .init(title: AppString.rectangle.rawValue, category: AppString.shapes.rawValue, keywords: "square 네모", kind: .shape("square")), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            .init(title: AppString.arrow.rawValue, category: AppString.shapes.rawValue, keywords: "arrow 방향", kind: .shape("arrow")), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            .init(title: AppString.speechBubble.rawValue, category: AppString.shapes.rawValue, keywords: "bubble 대화", kind: .shape("bubble")), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            .init(title: AppString.triangle.rawValue, category: AppString.shapes.rawValue, keywords: "triangle 세모", kind: .shape("triangle")), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            .init(title: AppString.star.rawValue, category: AppString.shapes.rawValue, keywords: "star", kind: .shape("star")),
            .init(title: AppString.heart.rawValue, category: AppString.shapes.rawValue, keywords: "heart 사랑", kind: .shape("heart")), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            .init(title: AppString.diamondShape.rawValue, category: AppString.shapes.rawValue, keywords: "diamond", kind: .shape("diamond")),
            .init(title: AppString.frameSparkle.rawValue, category: AppString.accents.rawValue, keywords: "sparkle 빛 별", kind: .sparkle) // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
        ]
        result += emojis(AppString.emotions.rawValue, [
            ("❤️",AppString.heart.rawValue,"love heart"), ("😊",AppString.smile.rawValue,"smile happy"), ("😂",AppString.laughter.rawValue,"laugh"), ("🥹",AppString.moved.rawValue,"tear"), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            ("😍",AppString.love.rawValue,"love"), ("😎",AppString.cool_7f6bdd.rawValue,"cool"), ("🤩",AppString.amazed.rawValue,"wow"), ("🙌",AppString.hooray.rawValue,"celebrate"), ("🥰",AppString.happiness.rawValue,"love"), ("💜",AppString.purpleHeart.rawValue,"heart"),
            ("👍",AppString.like.rawValue,"like"), ("😭",AppString.crying.rawValue,"cry"), ("😴",AppString.sleepy.rawValue,"sleep"), ("😮",AppString.surprised.rawValue,"surprise")
        ])
        result += emojis(AppString.travel.rawValue, [
            ("✈️",AppString.airplane.rawValue,"airplane flight"), ("🌴",AppString.palmTree.rawValue,"palm beach"), ("🌊",AppString.oceanWave_280865.rawValue,"ocean sea"), ("🗼",AppString.tokyoTower.rawValue,"tokyo japan"), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            ("🌅",AppString.sunrise.rawValue,"sunrise sunset"), ("📸",AppString.camera.rawValue,"camera photo"), ("⛩️",AppString.shrine.rawValue,"japan shrine"), ("🍜",AppString.ramen.rawValue,"ramen"), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            ("🏕️",AppString.camping.rawValue,"camp"), ("🚗",AppString.car.rawValue,"car"), ("🗺️",AppString.map.rawValue,"map"), ("🚆",AppString.train.rawValue,"train"), ("⛰️",AppString.mountain.rawValue,"mountain"), ("🧳",AppString.suitcase.rawValue,"luggage")
        ])
        result += emojis(AppString.accents.rawValue, [
            ("✨",AppString.sparkle_579525.rawValue,"sparkle"), ("⭐️",AppString.star.rawValue,"star"), ("🔥",AppString.flame.rawValue,"fire hot"), ("🎉",AppString.celebration.rawValue,"party"), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            ("🎬",AppString.cinema_1f0a9d.rawValue,"movie"), ("💫",AppString.starlight.rawValue,"star"), ("⚡️",AppString.lightning.rawValue,"lightning"), ("💯",AppString.perfectScore.rawValue,"100"),
            ("🎵",AppString.musicNote.rawValue,"music"), ("🌸",AppString.cherryBlossom.rawValue,"flower"), ("🌈",AppString.rainbow.rawValue,"rainbow"), ("💬",AppString.conversation.rawValue,"speech"), ("✅",AppString.check.rawValue,"check"), ("❗️",AppString.emphasis.rawValue,"attention")
        ])
        result += emojis(AppString.food.rawValue, [
            ("🍕",AppString.pizza.rawValue,"pizza"), ("🍔",AppString.hamburger.rawValue,"burger"), ("🍰",AppString.cake.rawValue,"cake"), ("🍦",AppString.iceCream.rawValue,"ice cream"), // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
            ("🍣",AppString.sushi.rawValue,"sushi"), ("🍓",AppString.strawberry.rawValue,"strawberry"), ("☕️",AppString.coffee.rawValue,"coffee"), ("🍺",AppString.beer.rawValue,"beer"),
            ("🍩",AppString.doughnut.rawValue,"donut"), ("🍿",AppString.popcorn.rawValue,"popcorn"), ("🍱",AppString.lunchBox.rawValue,"bento"), ("🥐",AppString.croissant.rawValue,"croissant")
        ])
        result += emojis(AppString.animals.rawValue, [
            ("🐶",AppString.puppy.rawValue,"dog"), ("🐱",AppString.cat.rawValue,"cat"), ("🐻",AppString.bear.rawValue,"bear"), ("🐰",AppString.rabbit.rawValue,"rabbit"),
            ("🦊",AppString.fox.rawValue,"fox"), ("🐼",AppString.panda.rawValue,"panda"), ("🐸",AppString.frog.rawValue,"frog"), ("🐯",AppString.tiger.rawValue,"tiger"),
            ("🐧",AppString.penguin.rawValue,"penguin"), ("🦋",AppString.butterfly.rawValue,"butterfly"), ("🐥",AppString.chick.rawValue,"chick"), ("🐬",AppString.dolphin.rawValue,"dolphin")
        ])
        result += emojis(AppString.everyday.rawValue, [
            ("🎁",AppString.gift.rawValue,"gift"), ("🎂",AppString.birthday.rawValue,"birthday"), ("🎈",AppString.balloon.rawValue,"balloon"), ("💐",AppString.bouquet.rawValue,"flowers"),
            ("🏠",AppString.house.rawValue,"home"), ("📚",AppString.book.rawValue,"book"), ("💪",AppString.sports.rawValue,"fitness"), ("⏰",AppString.clock.rawValue,"clock"),
            ("☀️",AppString.sun_3cc1f3.rawValue,"sun"), ("🌙",AppString.moon.rawValue,"moon"), ("☁️",AppString.cloud.rawValue,"cloud"), ("🎧",AppString.headphones.rawValue,"headphones")
        ])
        // 기존 등록 ID와 즐겨찾기는 그대로 유지하며 신규 도안을 앞에 표시합니다.
        return StickerGIFLibrary.entries + StickerPackLibrary.entries + result
    }()
    private static let entriesByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })

    static func filtered(category: String, search: String, recent: [String], favorites: [String]) -> [StickerCatalogEntry] {
        let category = FrameLocalization.canonicalKey(for: category)
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let source: [StickerCatalogEntry]
        func ordered(_ ids: [String]) -> [StickerCatalogEntry] {
            ids.compactMap { entriesByID[$0] }
        }
        switch category {
        case AppString.popular.rawValue: source = query.isEmpty ? ordered(popular) : entries
        case AppString.all.rawValue: source = entries
        case AppString.new_113ce1.rawValue: source = entries.filter { $0.isGIF || $0.id.hasPrefix("pack:extra2-") }
        case AppString.recent.rawValue: source = ordered(recent)
        case AppString.favorites.rawValue: source = ordered(favorites)
        case AppString.animated.rawValue: source = entries.filter(\.animated)
        case AppString.gif.rawValue: source = entries.filter(\.isGIF)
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

    static func value(for item: CanvasOverlay, time: Double, duration: Double, includeStickerMotion: Bool = true) -> OverlayAnimationState {
        let interval = item.animationInterval(duration: duration)
        let incoming = min(1, max(0, (time - interval.lowerBound) / span(for: item, duration: duration, entering: true)))
        let outgoing = min(1, max(0, (interval.upperBound - time) / span(for: item, duration: duration, entering: false)))
        var result = includeStickerMotion ? StickerPackLibrary.motion(for: item, elapsed: time - interval.lowerBound) : OverlayAnimationState()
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

// 프리셋과 수동 키의 합성 결과를 편집 가능한 키로 변환합니다.
// 기존 수동 키의 시간, 다른 속성, 범위 밖 키는 보존하고 영향을 받는 채널만 변환합니다.
// 곡선은 허용 오차 이내의 적응형 선형 키로 변환하며, 과도한 키가 필요한 경우 원본을 그대로 둡니다.
extension CanvasOverlay {
    var hasEditableOverlayAnimation: Bool {
        [animationIn, animationOut, animationLoop].contains { $0 != nil && $0 != "none" }
    }

    var hasAppliedOverlayAnimation: Bool {
        hasEditableOverlayAnimation || (customAnimationKeyframes == true &&
            (VisualMotionChannel.transformChannels.contains { visualTracks[$0]?.isEmpty == false } || visualTracks.hasIndependentPosition))
    }

    func animationKeyframeSource(duration: Double) -> OverlayAnimationKeyframeSource {
        OverlayAnimationKeyframeSource(tracks: visualTracks, range: interval(duration: duration),
            reference: animationInterval(duration: duration),
            kinds: [animationIn, animationOut, animationLoop],
            values: [x, y, scale, rotation, opacity, animationInDuration, animationOutDuration, animationLoopSpeed],
            extendedScale: extendedMotionScale == true)
    }

    func convertedAnimationTracks(duration: Double) -> VisualMotionTracks? {
        guard hasEditableOverlayAnimation else { return nil }
        if let cache = animationKeyframeCache, cache.source == animationKeyframeSource(duration: duration) {
            return cache.tracks
        }
        return computeConvertedAnimationTracks(duration: duration)
    }

    mutating func refreshAnimationKeyframes(duration: Double) {
        guard hasEditableOverlayAnimation else { animationKeyframeCache = nil; return }
        let source = animationKeyframeSource(duration: duration)
        guard animationKeyframeCache?.source != source else { return }
        animationKeyframeCache = computeConvertedAnimationTracks(duration: duration).map {
            OverlayAnimationKeyframeCache(source: source, tracks: $0)
        }
    }

    func computeConvertedAnimationTracks(duration: Double) -> VisualMotionTracks? {
        guard hasEditableOverlayAnimation, duration.isFinite, duration > 0 else { return nil }
        let visible = interval(duration: duration)
        let reference = animationInterval(duration: duration)
        let lower = visible.lowerBound
        let upper = visible.upperBound
        guard lower.isFinite, upper.isFinite, upper > lower else { return nil }
        let original = visualTracks
        var result = original
        func affected(_ kind: String?) -> Set<VisualMotionChannel> {
            var channels: Set<VisualMotionChannel>
            switch kind {
            case "fade", "blink": channels = [.opacity]
            case "zoom", "pulse", "breathe", "heartbeat": channels = [.scale]
            case "zoomFade", "shrink", "pop": channels = [.scale, .opacity]
            case "left", "right", "up", "down", "float", "shake", "bounce", "drift": channels = [.position]
            case "diagonalUp", "diagonalDown", "bounceIn": channels = [.position, .opacity]
            case "spin": channels = [.rotation, .scale, .opacity]
            case "tilt": channels = [.rotation, .opacity]
            case "swing", "rotate": channels = [.rotation]
            case "wiggle": channels = [.position, .rotation]
            default: channels = []
            }
            if channels.contains(.position), original.hasIndependentPosition {
                channels.remove(.position); channels.formUnion([.positionX, .positionY])
            }
            return channels
        }
        let loopChannels = affected(animationLoop)
        let channels = affected(animationIn).union(affected(animationOut)).union(loopChannels)
        guard !channels.isEmpty else { return nil }

        var boundaries: Set<Double> = [lower, upper, visible.lowerBound, visible.upperBound,
            reference.lowerBound, reference.upperBound]
        if animationIn != nil && animationIn != "none" {
            boundaries.insert(reference.lowerBound + OverlayAnimationState.span(for: self, duration: duration, entering: true))
        }
        if animationOut != nil && animationOut != "none" {
            boundaries.insert(reference.upperBound - OverlayAnimationState.span(for: self, duration: duration, entering: false))
        }
        // 최대 주파수보다 촘촘한 기준점으로 반복파의 중간점이 우연히 모두 0이 되는 경우를 방지합니다.
        let maxKeys = 16000
        var loopBoundaries = Set<Double>()
        if let loop = animationLoop, loop != "none" {
            let speed = OverlayAnimationState.loopSpeed(for: self)
            let frequency: Double = loop == "shake" ? 4 : loop == "wiggle" ? 3 : 1
            let step = 1 / (frequency * speed * 4)
            let firstIndex = max(0, floor((lower - reference.lowerBound) / step))
            let count = max(0, ceil((upper - reference.lowerBound) / step) - firstIndex)
            guard firstIndex.isFinite, count.isFinite, count < Double(maxKeys) else { return nil }
            for index in 0...Int(count) {
                let time = reference.lowerBound + (firstIndex + Double(index)) * step
                if time > lower && time < upper { loopBoundaries.insert(time) }
            }
        }

        // 회전 반복은 360도 경계에서 역방향 보간되지 않도록 연속 각도로 표현합니다.
        func point(_ channel: VisualMotionChannel, at time: Double) -> CGPoint {
            let effect = OverlayAnimationState.value(for: self, time: time, duration: duration, includeStickerMotion: false)
            switch channel {
            case .position, .positionX, .positionY:
                let combined = MotionPoint.position(original.position, at: time, fallback: CGPoint(x: x, y: y))
                let px = MotionPoint.position(original.positionX, at: time, fallback: CGPoint(x: combined.x, y: 0)).x + effect.x
                let py = MotionPoint.position(original.positionY, at: time, fallback: CGPoint(x: combined.y, y: 0)).x + effect.y
                if channel == .positionX { return CGPoint(x: px, y: 0) }
                if channel == .positionY { return CGPoint(x: py, y: 0) }
                return CGPoint(x: px, y: py)
            case .scale: return CGPoint(x: scale(at: time) * effect.scale, y: 0)
            case .rotation:
                let speed = OverlayAnimationState.loopSpeed(for: self)
                let turns = animationLoop == "rotate" ?
                    floor(max(0, time - reference.lowerBound) * speed / 3) -
                    floor(max(0, lower - reference.lowerBound) * speed / 3) : 0
                return CGPoint(x: rotation(at: time) + effect.rotation + 360 * turns, y: 0)
            case .opacity: return CGPoint(x: opacity(at: time) * effect.opacity, y: 0)
            default: return .zero
            }
        }

        var totalGenerated = 0
        for channel in channels {
            let old = original[channel] ?? []
            let sourceKeys = [.positionX, .positionY].contains(channel) ? old + (original.position ?? []) : old
            let channelBoundaries = loopChannels.contains(channel) ? boundaries.union(loopBoundaries) : boundaries
            let knots = channelBoundaries.union(sourceKeys.filter { (lower...upper).contains($0.time) }.map(\.time))
                .filter { $0 >= lower && $0 <= upper }.sorted()
            guard knots.count <= maxKeys, let first = knots.first else { return nil }
            var points: [MotionPoint] = []
            let tolerance: Double = channel == .rotation ? 0.12 :
                ([.position, .positionX, .positionY].contains(channel) ? 0.0003 : 0.0015)
            func append(_ time: Double, _ value: CGPoint) {
                points.append(MotionPoint(time: time, x: value.x, y: value.y, easing: "linear"))
            }
            func segment(_ a: Double, _ av: CGPoint, _ b: Double, _ bv: CGPoint, depth: Int) -> Bool {
                guard points.count < maxKeys else { return false }
                let width = b - a
                if width > 0.00001, depth < 20 {
                    let inaccurate = [0.25, 0.5, 0.75].contains { fraction in
                        let value = point(channel, at: a + width * fraction)
                        let x = av.x + (bv.x - av.x) * fraction
                        let y = av.y + (bv.y - av.y) * fraction
                        return max(abs(value.x - x), abs(value.y - y)) > tolerance
                    }
                    if inaccurate {
                        let mid = a + width / 2
                        let value = point(channel, at: mid)
                        return segment(a, av, mid, value, depth: depth + 1) &&
                            segment(mid, value, b, bv, depth: depth + 1)
                    }
                }
                append(b, bv)
                return true
            }
            append(first, point(channel, at: first))
            for (a, b) in zip(knots, knots.dropFirst()) {
                guard segment(a, point(channel, at: a), b, point(channel, at: b), depth: 0) else { return nil }
            }
            // 지원 범위를 벗어난 크기는 조용히 잘라내지 않습니다.
            if channel == .scale && points.contains(where: { !(0.05...4).contains($0.x) }) { return nil }
            totalGenerated += points.count
            guard totalGenerated <= maxKeys * 2 else { return nil }
            result[channel] = old.filter { $0.time < lower || $0.time > upper } + points
        }
        return result
    }
}

// 저장한 효과와 원본 수동 키를 그대로 유지하면서 편집용 합성 키를 함께 저장합니다.
struct OverlayAnimationKeyframeSource: Codable, Equatable {
    let tracks: VisualMotionTracks
    let range: ClosedRange<Double>
    let reference: ClosedRange<Double>
    let kinds: [String?]
    let values: [Double?]
    let extendedScale: Bool
}
struct OverlayAnimationKeyframeCache: Codable, Equatable {
    let source: OverlayAnimationKeyframeSource
    let tracks: VisualMotionTracks
}
