import Foundation
import CoreGraphics
import ImageIO
import UIKit

// 오리지널 벡터 데이터의 색상 역할 및 도형 정보를 저장합니다.
struct StickerVectorLayer: Decodable {
    let path: String?
    let text: String?
    let box: [Double]?
    // Optional: the filled layer underneath text; absent for free-floating marks.
    let textBackgroundRole: String?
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
        case .pastel: return AppString.pastel.rawValue
        case .line: return AppString.line.rawValue
        case .glossy: return AppString.value3d.rawValue
        case .retro: return AppString.retro.rawValue
        case .paper: return AppString.dieCut.rawValue
        case .motion: return AppString.motion.rawValue
        }
    }
    var keywords: String {
        switch self {
        case .pastel: return "pastel cute soft パステル かわいい" // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
        case .line: return "line minimal outline ミニマル 線画" // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
        case .glossy: return "3D glossy dimensional 立体 光沢" // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
        case .retro: return "retro comic pop art レトロ ポップ" // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
        case .paper: return "paper diecut scrapbook シール 紙" // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
        case .motion: return "animated motion moving animation 애니메이션 움직이는 GIF 動く アニメ" // l10n-ignore: 검색 전용 기존 키워드 (표시명 별도 번역)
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

// Xcode 빌드 설정에 따라 리소스 폴더 전체를 교체합니다.
enum BuiltInResourceMode {
    #if JG_LITE_RESOURCES
    static let isLite = true
    static let stickerDirectory: String? = "ResourcesLite"
    static let gifDirectory = "ResourcesLite/BuiltInGIFs"
    #else
    static let isLite = false
    static let stickerDirectory: String? = nil
    static let gifDirectory = "BuiltInGIFs"
    #endif
}

// Swift 코드/프로젝트 JSON에는 안정적인 디자인 ID만 저장합니다. 그림은 앱에 포함합니다.
enum StickerPackLibrary {
    static let categories = [AppString.emotions.rawValue, AppString.vlog.rawValue, AppString.speechBubble.rawValue, AppString.accents.rawValue, AppString.travel.rawValue, AppString.food.rawValue, AppString.mood.rawValue, AppString.animals.rawValue, AppString.celebrations.rawValue, AppString.creator.rawValue,
                             AppString.weather.rawValue, AppString.nature.rawValue, AppString.sports.rawValue, AppString.music.rawValue, AppString.study.rawValue, AppString.business.rawValue, AppString.beauty.rawValue, AppString.gamingTech.rawValue, AppString.familyParenting.rawValue, AppString.everydayObjects.rawValue,
                             AppString.editingMarks.rawValue, AppString.filmCamera.rawValue, AppString.desserts.rawValue, AppString.seaSummer.rawValue, AppString.space.rawValue, AppString.retro.rawValue, AppString.goodLuck.rawValue, AppString.transport.rawValue, AppString.pets.rawValue, AppString.winter.rawValue]
    static let motifs: [StickerPackMotif] = {
        guard let url = Bundle.main.url(forResource: "StickerPack", withExtension: "json", subdirectory: BuiltInResourceMode.stickerDirectory),
              let data = try? Data(contentsOf: url),
              let result = try? JSONDecoder().decode([StickerPackMotif].self, from: data) else {
            assertionFailure(AppString.couldNotLoadStickerPackResources.rawValue)
            return []
        }
        return result
    }()
    // 기본 디자인을 먼저 보여주고 동일 모티프의 다른 스타일이 연속으로 나열되지 않게 합니다.
    static let designs: [StickerPackDesign] = {
        #if JG_LITE_RESOURCES
        // 대표 스타일 20종: 원본 ID를 유지하고 색상·테두리·움직임도 테스트할 수 있습니다.
        let allowedIDs: Set<String> = [
            "reaction-smile.pastel",
            "reaction-smile.line",
            "reaction-smile.glossy",
            "reaction-smile.retro",
            "reaction-smile.paper",
            "animal-cat.pastel",
            "animal-cat.motion",
            "travel-camera.pastel",
            "travel-camera.glossy",
            "travel-plane.pastel",
            "extra2-focus.pastel",
            "extra2-focus.motion",
            "accent-sparkle.pastel",
            "accent-sparkle.motion",
            "reaction-love.pastel",
            "reaction-love.motion",
            "comic-wow.pastel",
            "comic-wow.paper",
            "food-coffee.pastel",
            "weather-sun.pastel",
        ]
        #endif
        return StickerPackStyle.allCases.flatMap { style in
            motifs.compactMap { motif -> StickerPackDesign? in
                if style == .paper && ![AppString.emotions.rawValue, AppString.speechBubble.rawValue].contains(motif.category) { return nil }
                if style == .motion && motif.motion == nil { return nil }
                let design = StickerPackDesign(motif: motif, style: style)
                #if JG_LITE_RESOURCES
                guard allowedIDs.contains(design.id) else { return nil }
                #endif
                return design
            }
        }
    }()
    private static let byID = Dictionary(uniqueKeysWithValues: designs.map { ($0.id, $0) })
    static let entries = designs.map(\.entry)

    static func design(_ id: String?) -> StickerPackDesign? {
        guard let id else { return nil }
        return byID[id]
    }
    static let featured = [
        "extra2-focus.motion", "extra2-clap.retro", "extra2-macaron.pastel", "extra2-planet.glossy",
        "extra2-paw.pastel", "extra2-snow-globe.motion",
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

// 설치 파일에 포함한 실제 GIF입니다. 카탈로그만 읽고, 프레임은 선택된 GIF만 디코딩합니다.
struct StickerGIFAsset: Decodable {
    let file: String
    let title: String
    let category: String
    let keywords: String
    var entry: StickerCatalogEntry {
        StickerCatalogEntry(title: title, category: category, keywords: keywords, kind: .gif(file))
    }
}

enum StickerGIFLibrary {
    static let assets: [StickerGIFAsset] = {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json", subdirectory: BuiltInResourceMode.gifDirectory),
              let data = try? Data(contentsOf: url),
              let result = try? JSONDecoder().decode([StickerGIFAsset].self, from: data) else { return [] }
        // 파일명과 ID는 안전한 앱 리소스만 허용합니다.
        var seen = Set<String>()
        return result.filter {
            $0.file.hasPrefix("jg_gif_v2_") && $0.file.hasSuffix(".gif") &&
                !$0.file.contains("/") && !$0.file.contains("..") && seen.insert($0.file).inserted
        }
    }()
    private static let byFile = Dictionary(uniqueKeysWithValues: assets.map { ($0.file, $0) })
    static let entries = assets.map(\.entry)
    static let featured = assets.enumerated().filter { $0.offset % 6 == 0 }.map { $0.element.entry.id }
    static func asset(_ file: String?) -> StickerGIFAsset? {
        guard let file else { return nil }
        return byFile[file]
    }
    static func url(_ file: String) -> URL? {
        guard asset(file) != nil else { return nil }
        return Bundle.main.url(forResource: String(file.dropLast(4)), withExtension: "gif", subdirectory: BuiltInResourceMode.gifDirectory)
    }

    // 그리드에서는 대표 프레임 한 장만 캐싱해 동시 GIF 디코딩으로 인한 스크롤 지연을 줄입니다.
    @MainActor private static let thumbnails: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 80
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    @MainActor static func thumbnail(_ file: String) -> UIImage? {
        if let image = thumbnails.object(forKey: file as NSString) { return image }
        guard let url = url(file), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let frame = GIFFrames.thumbnail(source, index: min(4, max(0, CGImageSourceGetCount(source) - 1)),
                                              maximumPixelSize: 96) else { return nil }
        let image = UIImage(cgImage: frame)
        thumbnails.setObject(image, forKey: file as NSString, cost: frame.width * frame.height * 4)
        return image
    }
}
