import Foundation

// 저장 ID는 이름이나 분류 변경과 관계없이 유지합니다.
enum ColorFilterCatalog {
    enum Category: String, CaseIterable {
        case daily = "데일리"
        case mood = "감성"
        case cinema = "영화"
        case film = "필름"
        case travel = "여행"
        case portrait = "인물"
        case food = "음식"
        case nature = "자연"
        case night = "야경"
        case bw = "흑백"
    }

    // 하나의 실제 RGB 3D LUT로 각 프리셋의 색감, 대비, 노출, 톤을 표현합니다.
    struct Recipe: Equatable {
        let saturation: Double
        let contrast: Double
        let exposure: Double
        let warmth: Double
        let tint: Double
        let matte: Double
        let shoulder: Double
        let split: Double
    }
    struct Entry: Identifiable, Equatable {
        let id: String
        let title: String
        let category: Category
        let recipe: Recipe?
        let legacyFilter: String?
    }

    private static func grade(_ id: String, _ title: String, _ category: Category,
                              _ saturation: Double, _ contrast: Double, _ exposure: Double,
                              _ warmth: Double, _ tint: Double, _ matte: Double,
                              _ shoulder: Double, _ split: Double) -> Entry {
        Entry(id: id, title: title, category: category,
              recipe: Recipe(saturation: saturation, contrast: contrast, exposure: exposure,
                             warmth: warmth, tint: tint, matte: matte, shoulder: shoulder, split: split),
              legacyFilter: nil)
    }
    static let entries: [Entry] = [
        Entry(id: "warm", title: "따뜻하게", category: .daily, recipe: nil, legacyFilter: "CIPhotoEffectTransfer"),
        Entry(id: "cool", title: "차갑게", category: .daily, recipe: nil, legacyFilter: "CIPhotoEffectProcess"),
        Entry(id: "fade", title: "페이드", category: .film, recipe: nil, legacyFilter: "CIPhotoEffectFade"),
        Entry(id: "chrome", title: "크롬", category: .film, recipe: nil, legacyFilter: "CIPhotoEffectChrome"),
        Entry(id: "instant", title: "즉석사진", category: .film, recipe: nil, legacyFilter: "CIPhotoEffectInstant"),
        Entry(id: "mono", title: "흑백", category: .bw, recipe: nil, legacyFilter: "CIPhotoEffectMono"),
        Entry(id: "noir", title: "누아르", category: .bw, recipe: nil, legacyFilter: "CIPhotoEffectNoir"),
        Entry(id: "tonal", title: "토널", category: .bw, recipe: nil, legacyFilter: "CIPhotoEffectTonal"),
        grade("grade_clear_day", "맑은 하루", .daily, 1.12, 1.06, 0.08, 0.02, 0.0, 0.0, 0.03, 0.0),
        grade("grade_soft_day", "소프트 데이", .daily, 0.93, 0.91, 0.12, 0.03, 0.01, 0.018, 0.08, 0.0),
        grade("grade_clean", "클린 화이트", .daily, 0.88, 1.02, 0.16, -0.03, -0.01, 0.0, 0.05, 0.0),
        grade("grade_fresh", "프레시", .daily, 1.19, 1.1, 0.05, -0.02, 0.01, 0.0, 0.06, 0.0),
        grade("grade_natural", "내추럴", .daily, 0.96, 1.04, 0.02, 0.01, 0.0, 0.0, 0.06, 0.0),
        grade("grade_airy", "에어리", .daily, 0.82, 0.82, 0.22, 0.04, 0.02, 0.04, 0.12, 0.0),
        grade("grade_balanced", "밸런스", .daily, 1.03, 1.08, -0.02, 0.01, -0.01, 0.01, 0.08, 0.0),
        grade("grade_sunlit", "햇살", .daily, 1.1, 0.95, 0.16, 0.12, 0.02, 0.015, 0.09, 0.02),
        grade("grade_crisp", "크리스프", .daily, 1.24, 1.21, -0.01, -0.015, 0.01, 0.0, 0.05, 0.02),
        grade("grade_calm", "잔잔함", .daily, 0.84, 0.91, 0.03, -0.025, 0.01, 0.035, 0.08, 0.0),
        grade("grade_peach", "피치", .mood, 0.82, 0.88, 0.15, 0.08, 0.06, 0.06, 0.09, 0.01),
        grade("grade_rose", "로즈", .mood, 0.91, 0.92, 0.09, 0.04, 0.1, 0.04, 0.12, 0.02),
        grade("grade_lavender", "라벤더", .mood, 0.78, 0.91, 0.08, -0.06, 0.11, 0.05, 0.13, -0.02),
        grade("grade_petal", "꽃잎", .mood, 0.92, 0.82, 0.2, 0.06, 0.1, 0.035, 0.11, 0.01),
        grade("grade_cotton", "코튼 캔디", .mood, 0.67, 0.82, 0.19, -0.02, 0.1, 0.08, 0.1, 0.0),
        grade("grade_mist", "안개", .mood, 0.65, 0.85, 0.12, -0.07, 0.02, 0.07, 0.15, -0.03),
        grade("grade_dusk", "해질녘", .mood, 0.87, 1.03, -0.11, 0.11, 0.07, 0.04, 0.13, 0.08),
        grade("grade_dreamy", "몽환", .mood, 0.78, 0.77, 0.16, -0.03, 0.06, 0.08, 0.16, -0.04),
        grade("grade_memory", "추억", .mood, 0.68, 0.88, 0.05, 0.11, 0.03, 0.09, 0.14, 0.03),
        grade("grade_quiet_blue", "고요한 블루", .mood, 0.73, 0.93, -0.04, -0.12, 0.02, 0.04, 0.12, -0.05),
        grade("grade_teal_orange", "청록과 주황", .cinema, 1.09, 1.23, -0.02, 0.025, -0.035, 0.02, 0.13, 0.25),
        grade("grade_epic", "에픽", .cinema, 0.94, 1.37, -0.06, -0.01, -0.02, 0.01, 0.16, 0.14),
        grade("grade_moody", "무디", .cinema, 0.73, 1.29, -0.22, -0.045, 0.025, 0.025, 0.15, 0.12),
        grade("grade_cinema_gold", "골든 시네마", .cinema, 0.89, 1.19, -0.06, 0.15, -0.025, 0.04, 0.18, 0.12),
        grade("grade_thriller", "스릴러", .cinema, 0.64, 1.38, -0.18, -0.13, -0.045, 0.005, 0.14, 0.15),
        grade("grade_blockbuster", "블록버스터", .cinema, 1.16, 1.29, 0.02, 0.045, -0.025, 0.01, 0.16, 0.2),
        grade("grade_indie", "인디 무비", .cinema, 0.76, 1.08, 0.02, 0.06, 0.045, 0.07, 0.2, 0.08),
        grade("grade_silver_screen", "실버 스크린", .cinema, 0.43, 1.16, -0.03, -0.035, 0.015, 0.035, 0.15, 0.06),
        grade("grade_warm_drama", "웜 드라마", .cinema, 0.88, 1.12, 0.01, 0.17, 0.04, 0.035, 0.13, 0.1),
        grade("grade_night_cinema", "나이트 시네마", .cinema, 0.85, 1.26, -0.23, -0.12, 0.04, 0.035, 0.1, 0.18),
        grade("grade_analog_35", "아날로그 35mm", .film, 0.92, 1.11, 0.04, 0.07, 0.015, 0.045, 0.16, 0.05),
        grade("grade_print_70", "70년대 인화", .film, 0.74, 0.96, -0.02, 0.15, 0.035, 0.11, 0.19, 0.08),
        grade("grade_film_90", "90년대 필름", .film, 0.82, 0.98, 0.09, 0.045, -0.025, 0.08, 0.13, 0.04),
        grade("grade_matte", "매트 필름", .film, 0.79, 0.83, 0.05, 0.06, 0.01, 0.12, 0.18, 0.03),
        grade("grade_expired", "오래된 필름", .film, 0.66, 0.95, -0.07, 0.13, 0.11, 0.1, 0.23, 0.11),
        grade("grade_slide", "슬라이드 필름", .film, 1.24, 1.25, 0.04, -0.025, 0.01, 0.01, 0.07, 0.04),
        grade("grade_instant_soft", "소프트 즉석사진", .film, 0.76, 0.84, 0.18, 0.1, 0.04, 0.08, 0.18, 0.06),
        grade("grade_retro_green", "레트로 그린", .film, 0.73, 1.02, -0.01, 0.06, -0.13, 0.085, 0.12, 0.07),
        grade("grade_copper_print", "구리빛 인화", .film, 0.71, 1.11, -0.03, 0.18, 0.05, 0.07, 0.15, 0.09),
        grade("grade_film_blue", "블루 필름", .film, 0.8, 1.05, 0.06, -0.12, 0.03, 0.065, 0.15, -0.02),
        grade("grade_island", "섬 여행", .travel, 1.24, 1.02, 0.12, -0.035, -0.05, 0.015, 0.08, 0.06),
        grade("grade_mediterranean", "지중해", .travel, 1.15, 1.09, 0.09, 0.09, -0.025, 0.025, 0.09, 0.12),
        grade("grade_tropical", "트로피컬", .travel, 1.42, 1.1, 0.05, 0.025, -0.06, 0.005, 0.08, 0.06),
        grade("grade_desert", "사막", .travel, 0.89, 1.17, -0.02, 0.23, 0.02, 0.035, 0.12, 0.04),
        grade("grade_coast", "코스트", .travel, 1.07, 1.03, 0.13, -0.11, -0.02, 0.02, 0.08, 0.08),
        grade("grade_roadtrip", "로드 트립", .travel, 0.96, 1.17, 0.03, 0.08, -0.035, 0.045, 0.11, 0.08),
        grade("grade_alpine", "알파인", .travel, 1.04, 1.16, 0.08, -0.12, -0.025, 0.01, 0.11, 0.02),
        grade("grade_santorini", "하얀 마을", .travel, 0.99, 0.95, 0.22, -0.09, 0.025, 0.02, 0.09, 0.04),
        grade("grade_city_walk", "도시 산책", .travel, 1.02, 1.16, -0.01, -0.025, 0.02, 0.03, 0.1, 0.09),
        grade("grade_golden_trip", "골든 트립", .travel, 1.12, 1.05, 0.08, 0.19, 0.015, 0.03, 0.13, 0.06),
        grade("grade_skin_soft", "소프트 스킨", .portrait, 0.83, 0.92, 0.15, 0.055, 0.025, 0.025, 0.1, 0.0),
        grade("grade_portrait_light", "밝은 인물", .portrait, 0.93, 0.95, 0.2, 0.03, 0.025, 0.02, 0.12, 0.0),
        grade("grade_blush", "블러쉬", .portrait, 0.88, 0.91, 0.12, 0.04, 0.065, 0.035, 0.11, 0.0),
        grade("grade_portrait_cool", "쿨 포트레이트", .portrait, 0.86, 1.02, 0.09, -0.065, 0.045, 0.02, 0.13, 0.0),
        grade("grade_portrait_warm", "웜 포트레이트", .portrait, 0.94, 1.01, 0.1, 0.105, 0.02, 0.02, 0.12, 0.01),
        grade("grade_studio", "스튜디오", .portrait, 0.97, 1.11, 0.075, 0.015, 0.015, 0.005, 0.08, 0.0),
        grade("grade_pearl", "펄", .portrait, 0.72, 0.89, 0.19, -0.015, 0.04, 0.045, 0.15, 0.0),
        grade("grade_cream", "크림", .portrait, 0.76, 0.84, 0.16, 0.105, 0.025, 0.06, 0.17, 0.0),
        grade("grade_portrait_matte", "매트 포트레이트", .portrait, 0.82, 0.88, 0.06, 0.04, 0.015, 0.085, 0.17, 0.01),
        grade("grade_portrait_depth", "깊은 인물", .portrait, 0.87, 1.17, -0.04, 0.055, 0.04, 0.015, 0.16, 0.055),
        grade("grade_delicious", "딜리셔스", .food, 1.38, 1.12, 0.09, 0.075, 0.015, 0.005, 0.06, 0.02),
        grade("grade_cafe", "카페", .food, 0.91, 1.06, 0.03, 0.15, 0.035, 0.065, 0.16, 0.03),
        grade("grade_bakery", "베이커리", .food, 1.08, 0.98, 0.14, 0.14, 0.035, 0.025, 0.13, 0.02),
        grade("grade_fresh_food", "신선함", .food, 1.29, 1.09, 0.09, -0.035, -0.035, 0.005, 0.06, 0.02),
        grade("grade_dessert", "디저트", .food, 1.1, 0.9, 0.18, 0.055, 0.055, 0.035, 0.12, 0.01),
        grade("grade_restaurant", "레스토랑", .food, 1.1, 1.22, -0.06, 0.12, 0.025, 0.02, 0.12, 0.04),
        grade("grade_chocolate", "초콜릿", .food, 0.96, 1.21, -0.12, 0.185, 0.05, 0.04, 0.13, 0.035),
        grade("grade_fruit", "과일", .food, 1.5, 1.05, 0.1, 0.03, 0.025, 0.005, 0.08, 0.01),
        grade("grade_matcha", "말차", .food, 1.05, 1.03, 0.07, 0.055, -0.1, 0.035, 0.11, 0.01),
        grade("grade_citrus", "시트러스", .food, 1.35, 1.06, 0.13, 0.14, -0.035, 0.01, 0.1, 0.03),
        grade("grade_forest", "숲", .nature, 1.18, 1.14, -0.025, 0.015, -0.09, 0.025, 0.13, 0.06),
        grade("grade_meadow", "초원", .nature, 1.24, 0.99, 0.12, 0.07, -0.065, 0.025, 0.1, 0.04),
        grade("grade_ocean", "오션 블루", .nature, 1.25, 1.13, 0.02, -0.145, -0.025, 0.01, 0.08, 0.11),
        grade("grade_autumn", "가을빛", .nature, 1.14, 1.1, 0.03, 0.21, 0.03, 0.025, 0.13, 0.04),
        grade("grade_snow", "스노우", .nature, 0.68, 0.95, 0.2, -0.13, 0.005, 0.03, 0.16, 0.02),
        grade("grade_rain", "비 오는 날", .nature, 0.72, 1.14, -0.15, -0.1, -0.025, 0.02, 0.13, 0.06),
        grade("grade_sunset", "노을", .nature, 1.2, 1.07, -0.02, 0.23, 0.055, 0.03, 0.13, 0.12),
        grade("grade_spring", "봄날", .nature, 1.09, 0.94, 0.19, 0.05, -0.015, 0.045, 0.13, 0.02),
        grade("grade_mountain", "산맥", .nature, 0.98, 1.21, 0.04, -0.075, -0.025, 0.02, 0.12, 0.05),
        grade("grade_wild", "야생", .nature, 1.29, 1.18, -0.03, 0.02, -0.07, 0.005, 0.1, 0.07),
        grade("grade_neon", "네온 시티", .night, 1.38, 1.24, -0.14, -0.075, 0.09, 0.015, 0.1, 0.12),
        grade("grade_blue_hour", "블루 아워", .night, 1.07, 1.13, -0.15, -0.18, 0.025, 0.025, 0.12, 0.05),
        grade("grade_midnight", "미드나이트", .night, 0.91, 1.38, -0.32, -0.16, 0.02, 0.015, 0.13, 0.09),
        grade("grade_cyber", "사이버", .night, 1.35, 1.31, -0.1, -0.105, 0.13, 0.02, 0.11, 0.2),
        grade("grade_amber_lights", "앰버 라이트", .night, 1.13, 1.17, -0.16, 0.22, 0.035, 0.025, 0.14, 0.1),
        grade("grade_city_lights", "시티 라이트", .night, 1.19, 1.2, -0.04, 0.035, 0.035, 0.015, 0.15, 0.11),
        grade("grade_purple_night", "퍼플 나이트", .night, 1.04, 1.18, -0.19, -0.1, 0.16, 0.025, 0.15, 0.07),
        grade("grade_after_dark", "애프터 다크", .night, 0.75, 1.33, -0.24, -0.03, 0.015, 0.015, 0.16, 0.1),
        grade("grade_night_soft", "소프트 나이트", .night, 0.89, 0.95, -0.05, -0.07, 0.045, 0.065, 0.17, 0.08),
        grade("grade_electric", "일렉트릭", .night, 1.48, 1.33, -0.07, -0.09, -0.035, 0.005, 0.09, 0.19),
        grade("grade_classic_bw", "클래식 흑백", .bw, 0.0, 1.15, 0.02, 0.0, 0.0, 0.0, 0.12, 0.0),
        grade("grade_hard_bw", "하드 흑백", .bw, 0.0, 1.49, -0.03, 0.0, 0.0, 0.0, 0.09, 0.0),
        grade("grade_soft_bw", "소프트 흑백", .bw, 0.0, 0.9, 0.12, 0.0, 0.0, 0.04, 0.14, 0.0),
        grade("grade_matte_bw", "매트 흑백", .bw, 0.0, 0.88, 0.01, 0.0, 0.0, 0.11, 0.17, 0.0),
        grade("grade_silver_bw", "은빛 흑백", .bw, 0.0, 1.23, 0.06, -0.025, 0.0, 0.02, 0.16, 0.0),
        grade("grade_warm_bw", "웜 흑백", .bw, 0.0, 1.05, 0.02, 0.065, 0.015, 0.035, 0.13, 0.0),
        grade("grade_sepia_bw", "세피아 흑백", .bw, 0.0, 1.04, -0.02, 0.15, 0.025, 0.055, 0.14, 0.0),
        grade("grade_ink_bw", "잉크 흑백", .bw, 0.0, 1.64, -0.11, 0.0, 0.0, 0.0, 0.08, 0.0),
        grade("grade_bright_bw", "하이키 흑백", .bw, 0.0, 1.02, 0.28, 0.0, 0.0, 0.015, 0.22, 0.0),
        grade("grade_dark_bw", "로우키 흑백", .bw, 0.0, 1.34, -0.29, 0.0, 0.0, 0.015, 0.1, 0.0),
    ]
    static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    static let popularIDs = ["grade_clear_day", "grade_peach", "grade_teal_orange", "grade_analog_35",
                             "grade_island", "grade_skin_soft", "grade_cafe", "grade_ocean", "grade_neon",
                             "grade_classic_bw", "warm", "cool"]
    static let categories = ["인기", "전체", "즐겨찾기", "최근 사용"] + Category.allCases.map(\.rawValue)

    static func filtered(category: String, search: String, favorites: Set<String>, recent: [String] = []) -> [Entry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            return entries.filter { $0.title.localizedStandardContains(query) ||
                $0.id.localizedStandardContains(query) || $0.category.rawValue.localizedStandardContains(query) }
        }
        if category == "인기" { return popularIDs.compactMap { byID[$0] } }
        if category == "전체" { return entries }
        if category == "최근 사용" { return recent.compactMap { byID[$0] } }
        if category == "즐겨찾기" { return entries.filter { favorites.contains($0.id) } }
        return entries.filter { $0.category.rawValue == category }
    }
}

// 모든 신규 색상 보정 필드는 선택적이므로 기존 프로젝트를 그대로 읽습니다.
struct ColorWheelValue: Codable, Equatable {
    var x: Double = 0
    var y: Double = 0
    var isNeutral: Bool { abs(x) + abs(y) < 0.0001 }
}

struct AdvancedColorGrade: Codable, Equatable {
    var vibrance: Double = 0
    var dehaze: Double = 0
    var grain: Double = 0
    var shadows = ColorWheelValue()
    var midtones = ColorWheelValue()
    var highlights = ColorWheelValue()

    var hasWheel: Bool { !shadows.isNeutral || !midtones.isNeutral || !highlights.isNeutral }
    var isNeutral: Bool { !hasWheel && abs(vibrance) + abs(dehaze) + abs(grain) < 0.0001 }
}

enum ColorFilterHistory {
    static func adding(_ id: String, to recent: [String]) -> [String] {
        guard ColorFilterCatalog.byID[id] != nil else { return recent }
        return Array(([id] + recent.filter { $0 != id && ColorFilterCatalog.byID[$0] != nil }).prefix(20))
    }
}

struct ClipColorGrade: Codable, Equatable {
    var tintFilter: String?
    var filterIntensity: Double?
    var lutFile: String?
    var lutIntensity: Double?
    var rgbCurves: RGBCurves?
    var hslAdjustments: HSLAdjustments?
    var brightness: Double?
    var contrast: Double?
    var saturation: Double?
    var exposure: Double?
    var warmth: Double?
    var hue: Double?
    var highlights: Double?
    var shadows: Double?
    var sharpness: Double?
    var vignetteAmount: Double?
    var advancedColor: AdvancedColorGrade?

    init() {}
    init(_ clip: EditClip) {
        tintFilter = clip.tintFilter
        filterIntensity = clip.filterIntensity
        lutFile = clip.lutFile
        lutIntensity = clip.lutIntensity
        rgbCurves = clip.rgbCurves
        hslAdjustments = clip.hslAdjustments
        brightness = clip.brightness
        contrast = clip.contrast
        saturation = clip.saturation
        exposure = clip.exposure
        warmth = clip.warmth
        hue = clip.hue
        highlights = clip.highlights
        shadows = clip.shadows
        sharpness = clip.sharpness
        vignetteAmount = clip.vignetteAmount
        advancedColor = clip.advancedColor
    }
    func apply(to clip: inout EditClip) {
        clip.tintFilter = tintFilter
        clip.filterIntensity = filterIntensity
        clip.lutFile = lutFile
        clip.lutIntensity = lutIntensity
        clip.rgbCurves = rgbCurves
        clip.hslAdjustments = hslAdjustments
        clip.brightness = brightness
        clip.contrast = contrast
        clip.saturation = saturation
        clip.exposure = exposure
        clip.warmth = warmth
        clip.hue = hue
        clip.highlights = highlights
        clip.shadows = shadows
        clip.sharpness = sharpness
        clip.vignetteAmount = vignetteAmount
        clip.advancedColor = advancedColor
    }

    mutating func resetFilter() { tintFilter = nil; filterIntensity = nil }

    mutating func resetAdjustments() {
        rgbCurves = nil; hslAdjustments = nil
        brightness = nil; contrast = nil; saturation = nil; exposure = nil; warmth = nil; hue = nil
        highlights = nil; shadows = nil; sharpness = nil; vignetteAmount = nil; advancedColor = nil
    }
}

struct ColorEditDraft: Equatable {
    let original: EditClip
    var grade: ClipColorGrade
    var allClips = false
    var additionalClipIDs: Set<UUID> = []

    func affects(_ clip: EditClip) -> Bool { allClips || clip.id == original.id || additionalClipIDs.contains(clip.id) }

    init(clip: EditClip) { original = clip; grade = ClipColorGrade(clip) }

    // 다른 클립의 기존 색 보정은 유지하면서 변경한 속성만 적용합니다.
    func grade(for clip: EditClip) -> ClipColorGrade {
        if clip.id == original.id { return grade }
        let initial = ClipColorGrade(original)
        var result = ClipColorGrade(clip)
        if grade.tintFilter != initial.tintFilter {
            result.tintFilter = grade.tintFilter; result.filterIntensity = grade.filterIntensity
        } else if grade.filterIntensity != initial.filterIntensity {
            result.filterIntensity = grade.filterIntensity
        }
        if grade.lutFile != initial.lutFile {
            result.lutFile = grade.lutFile; result.lutIntensity = grade.lutIntensity
        } else if grade.lutIntensity != initial.lutIntensity {
            result.lutIntensity = grade.lutIntensity
        }
        if grade.rgbCurves != initial.rgbCurves { result.rgbCurves = grade.rgbCurves }
        if grade.hslAdjustments != initial.hslAdjustments { result.hslAdjustments = grade.hslAdjustments }
        if grade.brightness != initial.brightness { result.brightness = grade.brightness }
        if grade.contrast != initial.contrast { result.contrast = grade.contrast }
        if grade.saturation != initial.saturation { result.saturation = grade.saturation }
        if grade.exposure != initial.exposure { result.exposure = grade.exposure }
        if grade.warmth != initial.warmth { result.warmth = grade.warmth }
        if grade.hue != initial.hue { result.hue = grade.hue }
        if grade.highlights != initial.highlights { result.highlights = grade.highlights }
        if grade.shadows != initial.shadows { result.shadows = grade.shadows }
        if grade.sharpness != initial.sharpness { result.sharpness = grade.sharpness }
        if grade.vignetteAmount != initial.vignetteAmount { result.vignetteAmount = grade.vignetteAmount }
        if grade.advancedColor != initial.advancedColor { result.advancedColor = grade.advancedColor }
        return result
    }

    func applying(to clips: [EditClip], compareOriginal: Bool = false) -> [EditClip] {
        clips.map { clip in
            guard affects(clip) else { return clip }
            var changed = clip
            (compareOriginal ? ClipColorGrade() : grade(for: clip)).apply(to: &changed)
            return changed
        }
    }
}

// LUT 자체는 프로젝트에 종속되므로 내 필터 폴더에 별도 보관하고 적용 시 복사합니다.
struct SavedColorPreset: Identifiable, Codable, Equatable {
    let id: UUID
    let name: String
    let createdAt: Date
    let grade: ClipColorGrade
    let hasLUT: Bool
}
