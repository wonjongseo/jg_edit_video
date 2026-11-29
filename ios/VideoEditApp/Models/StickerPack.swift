import Foundation
import CoreGraphics

// 오리지널 벡터 데이터의 색상 역할 및 도형 정보를 저장합니다.
struct StickerVectorLayer: Decodable {
    let path: String?
    let text: String?
    let box: [Double]?
    let role: String
    let line: Bool?
    let outline: Bool?
    let width: Double?
}

struct StickerPackMotif: Decodable {
    let id: String
    let title: String
    let category: String
    let keywords: String
    let palette: [String]
    let layers: [StickerVectorLayer]
    let motion: String?
}

enum StickerPackStyle: String, CaseIterable {
    case pastel, line, glossy, retro, paper, motion

    var title: String {
        switch self {
        case .pastel: return "파스텔"
        case .line: return "라인"
        case .glossy: return "입체"
        case .retro: return "레트로"
        case .paper: return "다이컷"
        case .motion: return "움직임"
        }
    }
    var keywords: String {
        switch self {
        case .pastel: return "pastel cute soft パステル かわいい"
        case .line: return "line minimal outline ミニマル 線画"
        case .glossy: return "3D glossy dimensional 立体 光沢"
        case .retro: return "retro comic pop art レトロ ポップ"
        case .paper: return "paper diecut scrapbook シール 紙"
        case .motion: return "animated motion moving animation 애니메이션 움직이는 GIF 動く アニメ"
        }
    }
    var defaultStroke: Double {
        switch self {
        case .line: return 0.032
        case .retro: return 0.035
        case .glossy, .motion: return 0.017
        case .pastel, .paper: return 0.023
        }
    }
    var defaultOutline: String { self == .retro ? "2D2133" : "344054" }
}

struct StickerPackDesign {
    let motif: StickerPackMotif
    let style: StickerPackStyle
    var id: String { motif.id + "." + style.rawValue }
    var title: String { motif.title + " · " + style.title }
    var animated: Bool { style == .motion && motif.motion != nil }
    var entry: StickerCatalogEntry {
        StickerCatalogEntry(title: title, category: motif.category,
                            keywords: motif.keywords + " " + style.title + " " + style.keywords,
                            kind: .illustration(id))
    }
}

// Swift 코드/프로젝트 JSON에는 안정적인 디자인 ID만 저장합니다. 그림은 앱에 포함합니다.
enum StickerPackLibrary {
    static let categories = ["감정", "브이로그", "말풍선", "포인트", "여행", "음식", "감성", "동물", "기념일", "크리에이터",
                             "날씨", "자연", "운동", "음악", "공부", "비즈니스", "뷰티", "게임·테크", "가족·육아", "생활 소품"]
    static let motifs: [StickerPackMotif] = {
        guard let url = Bundle.main.url(forResource: "StickerPack", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let result = try? JSONDecoder().decode([StickerPackMotif].self, from: data) else {
            assertionFailure("스티커 팩 리소스를 불러오지 못했습니다.")
            return []
        }
        return result
    }()
    // 기본 디자인을 먼저 보여주고 동일 모티프의 다른 스타일이 연속으로 나열되지 않게 합니다.
    static let designs: [StickerPackDesign] = StickerPackStyle.allCases.flatMap { style in
        motifs.compactMap { motif -> StickerPackDesign? in
            if style == .paper && !["감정", "말풍선"].contains(motif.category) { return nil }
            if style == .motion && motif.motion == nil { return nil }
            return StickerPackDesign(motif: motif, style: style)
        }
    }
    private static let byID = Dictionary(uniqueKeysWithValues: designs.map { ($0.id, $0) })
    static let entries = designs.map(\.entry)

    static func design(_ id: String?) -> StickerPackDesign? {
        guard let id else { return nil }
        return byID[id]
    }
    static let featured = [
        "reaction-love.pastel", "reaction-laugh.motion", "vlog-vlog.retro", "comic-wow.paper", "accent-arrow.glossy",
        "accent-sparkle.motion", "travel-camera.pastel", "food-coffee.glossy", "decor-heart.pastel",
        "decor-polaroid.pastel", "animal-cat.pastel", "season-confetti.motion", "creator-subscribe.retro",
        "weather-sun.motion", "nature-wave.glossy", "sport-trophy.motion", "music-note.pastel", "study-book.pastel",
        "work-chart.glossy", "beauty-perfume.pastel", "tech-gamepad.retro", "family-baby.motion", "daily-shopping.pastel"
    ].filter { byID[$0] != nil }.map { "pack:" + $0 }

    // 원본 모션과 사용자가 추가한 등장/퇴장/반복 효과를 함께 적용합니다.
    // 영상 내 시간만 사용하므로 미리보기와 출력에서 동일한 움직임을 유지합니다.
    static func motion(for item: CanvasOverlay, elapsed: Double) -> OverlayAnimationState {
        var result = OverlayAnimationState()
        guard item.text == nil, item.gifFile == nil, let design = design(item.stickerPackID),
              design.animated, let mode = design.motif.motion else { return result }
        let t = max(0, elapsed.isFinite ? elapsed : 0)
        let phase = t * 2 * Double.pi
        let wave = (1 - cos(phase)) / 2
        let cycle = t.truncatingRemainder(dividingBy: 1)
        switch mode {
        case "bounce":
            let jump = sin(Double.pi * min(1, cycle / 0.68))
            result.y -= 0.045 * jump * jump
            result.scale *= 1 + 0.06 * jump
        case "wiggle":
            result.rotation += 7 * sin(phase * 2)
        case "heartbeat":
            result.scale *= 1 + 0.15 * wave + 0.045 * (1 - cos(phase * 2)) / 2
        case "float":
            result.y -= 0.025 * sin(phase)
            result.rotation += 4 * sin(phase)
        case "pop":
            result.scale *= 1 + 0.19 * pow(wave, 3)
        case "shake":
            result.x += 0.017 * sin(phase * 4)
            result.rotation += 4 * sin(phase * 4)
        case "swing":
            result.rotation += 15 * sin(phase / 2)
        case "breathe":
            result.scale *= 1 + 0.12 * (1 - cos(phase / 2)) / 2
        case "slide":
            result.x += 0.045 * sin(phase)
        case "twinkle":
            result.opacity = 1 - 0.30 * wave
            result.scale *= 1 + 0.12 * wave
            result.rotation += 8 * sin(phase)
        case "spin":
            result.rotation += 360 * (t / 3).truncatingRemainder(dividingBy: 1)
        default: break
        }
        return result
    }
}
