import Foundation

// 저장 ID는 이름이나 분류 변경과 관계없이 유지합니다.
enum ColorFilterCatalog {
    enum Category: String, CaseIterable {
        case daily
        case mood
        case cinema
        case film
        case travel
        case portrait
        case food
        case nature
        case night
        case bw
        var titleKey: AppString {
            switch self {
            case .daily: return .daily
            case .mood: return .mood
            case .cinema: return .cinema_1f0a9d
            case .film: return .film
            case .travel: return .travel
            case .portrait: return .portrait
            case .food: return .food
            case .nature: return .nature
            case .night: return .night
            case .bw: return .blackWhite
            }
        }
        var displayKey: String { titleKey.rawValue }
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
        Entry(id: "warm", title: AppString.warm.rawValue, category: .daily, recipe: nil, legacyFilter: "CIPhotoEffectTransfer"),
        Entry(id: "cool", title: AppString.cool_567c0d.rawValue, category: .daily, recipe: nil, legacyFilter: "CIPhotoEffectProcess"),
        Entry(id: "fade", title: AppString.fade.rawValue, category: .film, recipe: nil, legacyFilter: "CIPhotoEffectFade"),
        Entry(id: "chrome", title: AppString.chrome.rawValue, category: .film, recipe: nil, legacyFilter: "CIPhotoEffectChrome"),
        Entry(id: "instant", title: AppString.instantPhoto.rawValue, category: .film, recipe: nil, legacyFilter: "CIPhotoEffectInstant"),
        Entry(id: "mono", title: AppString.blackWhite.rawValue, category: .bw, recipe: nil, legacyFilter: "CIPhotoEffectMono"),
        Entry(id: "noir", title: AppString.noir_e89a15.rawValue, category: .bw, recipe: nil, legacyFilter: "CIPhotoEffectNoir"),
        Entry(id: "tonal", title: AppString.tonal.rawValue, category: .bw, recipe: nil, legacyFilter: "CIPhotoEffectTonal"),
        grade("grade_clear_day", AppString.clearDay.rawValue, .daily, 1.12, 1.06, 0.08, 0.02, 0.0, 0.0, 0.03, 0.0),
        grade("grade_soft_day", AppString.softDay.rawValue, .daily, 0.93, 0.91, 0.12, 0.03, 0.01, 0.018, 0.08, 0.0),
        grade("grade_clean", AppString.cleanWhite.rawValue, .daily, 0.88, 1.02, 0.16, -0.03, -0.01, 0.0, 0.05, 0.0),
        grade("grade_fresh", AppString.fresh.rawValue, .daily, 1.19, 1.1, 0.05, -0.02, 0.01, 0.0, 0.06, 0.0),
        grade("grade_natural", AppString.natural.rawValue, .daily, 0.96, 1.04, 0.02, 0.01, 0.0, 0.0, 0.06, 0.0),
        grade("grade_airy", AppString.airy.rawValue, .daily, 0.82, 0.82, 0.22, 0.04, 0.02, 0.04, 0.12, 0.0),
        grade("grade_balanced", AppString.balance.rawValue, .daily, 1.03, 1.08, -0.02, 0.01, -0.01, 0.01, 0.08, 0.0),
        grade("grade_sunlit", AppString.sunshine.rawValue, .daily, 1.1, 0.95, 0.16, 0.12, 0.02, 0.015, 0.09, 0.02),
        grade("grade_crisp", AppString.crisp.rawValue, .daily, 1.24, 1.21, -0.01, -0.015, 0.01, 0.0, 0.05, 0.02),
        grade("grade_calm", AppString.calm.rawValue, .daily, 0.84, 0.91, 0.03, -0.025, 0.01, 0.035, 0.08, 0.0),
        grade("grade_peach", AppString.peach_477906.rawValue, .mood, 0.82, 0.88, 0.15, 0.08, 0.06, 0.06, 0.09, 0.01),
        grade("grade_rose", AppString.rose_14b155.rawValue, .mood, 0.91, 0.92, 0.09, 0.04, 0.1, 0.04, 0.12, 0.02),
        grade("grade_lavender", AppString.lavender_c7b3fa.rawValue, .mood, 0.78, 0.91, 0.08, -0.06, 0.11, 0.05, 0.13, -0.02),
        grade("grade_petal", AppString.petals.rawValue, .mood, 0.92, 0.82, 0.2, 0.06, 0.1, 0.035, 0.11, 0.01),
        grade("grade_cotton", AppString.cottonCandy.rawValue, .mood, 0.67, 0.82, 0.19, -0.02, 0.1, 0.08, 0.1, 0.0),
        grade("grade_mist", AppString.mist.rawValue, .mood, 0.65, 0.85, 0.12, -0.07, 0.02, 0.07, 0.15, -0.03),
        grade("grade_dusk", AppString.dusk.rawValue, .mood, 0.87, 1.03, -0.11, 0.11, 0.07, 0.04, 0.13, 0.08),
        grade("grade_dreamy", AppString.dreamy_c5403a.rawValue, .mood, 0.78, 0.77, 0.16, -0.03, 0.06, 0.08, 0.16, -0.04),
        grade("grade_memory", AppString.memories_4cd2b5.rawValue, .mood, 0.68, 0.88, 0.05, 0.11, 0.03, 0.09, 0.14, 0.03),
        grade("grade_quiet_blue", AppString.quietBlue.rawValue, .mood, 0.73, 0.93, -0.04, -0.12, 0.02, 0.04, 0.12, -0.05),
        grade("grade_teal_orange", AppString.tealOrange.rawValue, .cinema, 1.09, 1.23, -0.02, 0.025, -0.035, 0.02, 0.13, 0.25),
        grade("grade_epic", AppString.epic.rawValue, .cinema, 0.94, 1.37, -0.06, -0.01, -0.02, 0.01, 0.16, 0.14),
        grade("grade_moody", AppString.moody.rawValue, .cinema, 0.73, 1.29, -0.22, -0.045, 0.025, 0.025, 0.15, 0.12),
        grade("grade_cinema_gold", AppString.goldenCinema.rawValue, .cinema, 0.89, 1.19, -0.06, 0.15, -0.025, 0.04, 0.18, 0.12),
        grade("grade_thriller", AppString.thriller.rawValue, .cinema, 0.64, 1.38, -0.18, -0.13, -0.045, 0.005, 0.14, 0.15),
        grade("grade_blockbuster", AppString.blockbuster.rawValue, .cinema, 1.16, 1.29, 0.02, 0.045, -0.025, 0.01, 0.16, 0.2),
        grade("grade_indie", AppString.indieMovie.rawValue, .cinema, 0.76, 1.08, 0.02, 0.06, 0.045, 0.07, 0.2, 0.08),
        grade("grade_silver_screen", AppString.silverScreen.rawValue, .cinema, 0.43, 1.16, -0.03, -0.035, 0.015, 0.035, 0.15, 0.06),
        grade("grade_warm_drama", AppString.warmDrama.rawValue, .cinema, 0.88, 1.12, 0.01, 0.17, 0.04, 0.035, 0.13, 0.1),
        grade("grade_night_cinema", AppString.nightCinema.rawValue, .cinema, 0.85, 1.26, -0.23, -0.12, 0.04, 0.035, 0.1, 0.18),
        grade("grade_analog_35", AppString.analog35mm.rawValue, .film, 0.92, 1.11, 0.04, 0.07, 0.015, 0.045, 0.16, 0.05),
        grade("grade_print_70", AppString.value70sPrint.rawValue, .film, 0.74, 0.96, -0.02, 0.15, 0.035, 0.11, 0.19, 0.08),
        grade("grade_film_90", AppString.value90sFilm.rawValue, .film, 0.82, 0.98, 0.09, 0.045, -0.025, 0.08, 0.13, 0.04),
        grade("grade_matte", AppString.matteFilm.rawValue, .film, 0.79, 0.83, 0.05, 0.06, 0.01, 0.12, 0.18, 0.03),
        grade("grade_expired", AppString.oldFilm.rawValue, .film, 0.66, 0.95, -0.07, 0.13, 0.11, 0.1, 0.23, 0.11),
        grade("grade_slide", AppString.slideFilm.rawValue, .film, 1.24, 1.25, 0.04, -0.025, 0.01, 0.01, 0.07, 0.04),
        grade("grade_instant_soft", AppString.softInstant.rawValue, .film, 0.76, 0.84, 0.18, 0.1, 0.04, 0.08, 0.18, 0.06),
        grade("grade_retro_green", AppString.retroGreen.rawValue, .film, 0.73, 1.02, -0.01, 0.06, -0.13, 0.085, 0.12, 0.07),
        grade("grade_copper_print", AppString.copperPrint.rawValue, .film, 0.71, 1.11, -0.03, 0.18, 0.05, 0.07, 0.15, 0.09),
        grade("grade_film_blue", AppString.blueFilm.rawValue, .film, 0.8, 1.05, 0.06, -0.12, 0.03, 0.065, 0.15, -0.02),
        grade("grade_island", AppString.islandTrip.rawValue, .travel, 1.24, 1.02, 0.12, -0.035, -0.05, 0.015, 0.08, 0.06),
        grade("grade_mediterranean", AppString.mediterranean.rawValue, .travel, 1.15, 1.09, 0.09, 0.09, -0.025, 0.025, 0.09, 0.12),
        grade("grade_tropical", AppString.tropical.rawValue, .travel, 1.42, 1.1, 0.05, 0.025, -0.06, 0.005, 0.08, 0.06),
        grade("grade_desert", AppString.desert.rawValue, .travel, 0.89, 1.17, -0.02, 0.23, 0.02, 0.035, 0.12, 0.04),
        grade("grade_coast", AppString.coast.rawValue, .travel, 1.07, 1.03, 0.13, -0.11, -0.02, 0.02, 0.08, 0.08),
        grade("grade_roadtrip", AppString.roadTrip.rawValue, .travel, 0.96, 1.17, 0.03, 0.08, -0.035, 0.045, 0.11, 0.08),
        grade("grade_alpine", AppString.alpine.rawValue, .travel, 1.04, 1.16, 0.08, -0.12, -0.025, 0.01, 0.11, 0.02),
        grade("grade_santorini", AppString.whiteVillage.rawValue, .travel, 0.99, 0.95, 0.22, -0.09, 0.025, 0.02, 0.09, 0.04),
        grade("grade_city_walk", AppString.cityWalk.rawValue, .travel, 1.02, 1.16, -0.01, -0.025, 0.02, 0.03, 0.1, 0.09),
        grade("grade_golden_trip", AppString.goldenTrip.rawValue, .travel, 1.12, 1.05, 0.08, 0.19, 0.015, 0.03, 0.13, 0.06),
        grade("grade_skin_soft", AppString.softSkin.rawValue, .portrait, 0.83, 0.92, 0.15, 0.055, 0.025, 0.025, 0.1, 0.0),
        grade("grade_portrait_light", AppString.brightPortrait.rawValue, .portrait, 0.93, 0.95, 0.2, 0.03, 0.025, 0.02, 0.12, 0.0),
        grade("grade_blush", AppString.blush.rawValue, .portrait, 0.88, 0.91, 0.12, 0.04, 0.065, 0.035, 0.11, 0.0),
        grade("grade_portrait_cool", AppString.coolPortrait.rawValue, .portrait, 0.86, 1.02, 0.09, -0.065, 0.045, 0.02, 0.13, 0.0),
        grade("grade_portrait_warm", AppString.warmPortrait.rawValue, .portrait, 0.94, 1.01, 0.1, 0.105, 0.02, 0.02, 0.12, 0.01),
        grade("grade_studio", AppString.studio_3cf7fb.rawValue, .portrait, 0.97, 1.11, 0.075, 0.015, 0.015, 0.005, 0.08, 0.0),
        grade("grade_pearl", AppString.pearl.rawValue, .portrait, 0.72, 0.89, 0.19, -0.015, 0.04, 0.045, 0.15, 0.0),
        grade("grade_cream", AppString.cream.rawValue, .portrait, 0.76, 0.84, 0.16, 0.105, 0.025, 0.06, 0.17, 0.0),
        grade("grade_portrait_matte", AppString.mattePortrait.rawValue, .portrait, 0.82, 0.88, 0.06, 0.04, 0.015, 0.085, 0.17, 0.01),
        grade("grade_portrait_depth", AppString.deepPortrait.rawValue, .portrait, 0.87, 1.17, -0.04, 0.055, 0.04, 0.015, 0.16, 0.055),
        grade("grade_delicious", AppString.delicious.rawValue, .food, 1.38, 1.12, 0.09, 0.075, 0.015, 0.005, 0.06, 0.02),
        grade("grade_cafe", AppString.cafe.rawValue, .food, 0.91, 1.06, 0.03, 0.15, 0.035, 0.065, 0.16, 0.03),
        grade("grade_bakery", AppString.bakery.rawValue, .food, 1.08, 0.98, 0.14, 0.14, 0.035, 0.025, 0.13, 0.02),
        grade("grade_fresh_food", AppString.freshness.rawValue, .food, 1.29, 1.09, 0.09, -0.035, -0.035, 0.005, 0.06, 0.02),
        grade("grade_dessert", AppString.desserts.rawValue, .food, 1.1, 0.9, 0.18, 0.055, 0.055, 0.035, 0.12, 0.01),
        grade("grade_restaurant", AppString.restaurant.rawValue, .food, 1.1, 1.22, -0.06, 0.12, 0.025, 0.02, 0.12, 0.04),
        grade("grade_chocolate", AppString.chocolate.rawValue, .food, 0.96, 1.21, -0.12, 0.185, 0.05, 0.04, 0.13, 0.035),
        grade("grade_fruit", AppString.fruit.rawValue, .food, 1.5, 1.05, 0.1, 0.03, 0.025, 0.005, 0.08, 0.01),
        grade("grade_matcha", AppString.matcha.rawValue, .food, 1.05, 1.03, 0.07, 0.055, -0.1, 0.035, 0.11, 0.01),
        grade("grade_citrus", AppString.citrus.rawValue, .food, 1.35, 1.06, 0.13, 0.14, -0.035, 0.01, 0.1, 0.03),
        grade("grade_forest", AppString.forest.rawValue, .nature, 1.18, 1.14, -0.025, 0.015, -0.09, 0.025, 0.13, 0.06),
        grade("grade_meadow", AppString.meadow.rawValue, .nature, 1.24, 0.99, 0.12, 0.07, -0.065, 0.025, 0.1, 0.04),
        grade("grade_ocean", AppString.oceanBlue.rawValue, .nature, 1.25, 1.13, 0.02, -0.145, -0.025, 0.01, 0.08, 0.11),
        grade("grade_autumn", AppString.autumnLight.rawValue, .nature, 1.14, 1.1, 0.03, 0.21, 0.03, 0.025, 0.13, 0.04),
        grade("grade_snow", AppString.snow.rawValue, .nature, 0.68, 0.95, 0.2, -0.13, 0.005, 0.03, 0.16, 0.02),
        grade("grade_rain", AppString.rainyDay.rawValue, .nature, 0.72, 1.14, -0.15, -0.1, -0.025, 0.02, 0.13, 0.06),
        grade("grade_sunset", AppString.sunset.rawValue, .nature, 1.2, 1.07, -0.02, 0.23, 0.055, 0.03, 0.13, 0.12),
        grade("grade_spring", AppString.springDay.rawValue, .nature, 1.09, 0.94, 0.19, 0.05, -0.015, 0.045, 0.13, 0.02),
        grade("grade_mountain", AppString.mountains.rawValue, .nature, 0.98, 1.21, 0.04, -0.075, -0.025, 0.02, 0.12, 0.05),
        grade("grade_wild", AppString.wild.rawValue, .nature, 1.29, 1.18, -0.03, 0.02, -0.07, 0.005, 0.1, 0.07),
        grade("grade_neon", AppString.neonCity.rawValue, .night, 1.38, 1.24, -0.14, -0.075, 0.09, 0.015, 0.1, 0.12),
        grade("grade_blue_hour", AppString.blueHour.rawValue, .night, 1.07, 1.13, -0.15, -0.18, 0.025, 0.025, 0.12, 0.05),
        grade("grade_midnight", AppString.midnight.rawValue, .night, 0.91, 1.38, -0.32, -0.16, 0.02, 0.015, 0.13, 0.09),
        grade("grade_cyber", AppString.cyber.rawValue, .night, 1.35, 1.31, -0.1, -0.105, 0.13, 0.02, 0.11, 0.2),
        grade("grade_amber_lights", AppString.amberLight.rawValue, .night, 1.13, 1.17, -0.16, 0.22, 0.035, 0.025, 0.14, 0.1),
        grade("grade_city_lights", AppString.cityLights.rawValue, .night, 1.19, 1.2, -0.04, 0.035, 0.035, 0.015, 0.15, 0.11),
        grade("grade_purple_night", AppString.purpleNight.rawValue, .night, 1.04, 1.18, -0.19, -0.1, 0.16, 0.025, 0.15, 0.07),
        grade("grade_after_dark", AppString.afterDark.rawValue, .night, 0.75, 1.33, -0.24, -0.03, 0.015, 0.015, 0.16, 0.1),
        grade("grade_night_soft", AppString.softNight.rawValue, .night, 0.89, 0.95, -0.05, -0.07, 0.045, 0.065, 0.17, 0.08),
        grade("grade_electric", AppString.electric.rawValue, .night, 1.48, 1.33, -0.07, -0.09, -0.035, 0.005, 0.09, 0.19),
        grade("grade_classic_bw", AppString.classicBW.rawValue, .bw, 0.0, 1.15, 0.02, 0.0, 0.0, 0.0, 0.12, 0.0),
        grade("grade_hard_bw", AppString.hardBW.rawValue, .bw, 0.0, 1.49, -0.03, 0.0, 0.0, 0.0, 0.09, 0.0),
        grade("grade_soft_bw", AppString.softBW.rawValue, .bw, 0.0, 0.9, 0.12, 0.0, 0.0, 0.04, 0.14, 0.0),
        grade("grade_matte_bw", AppString.matteBW.rawValue, .bw, 0.0, 0.88, 0.01, 0.0, 0.0, 0.11, 0.17, 0.0),
        grade("grade_silver_bw", AppString.silverBW.rawValue, .bw, 0.0, 1.23, 0.06, -0.025, 0.0, 0.02, 0.16, 0.0),
        grade("grade_warm_bw", AppString.warmBW.rawValue, .bw, 0.0, 1.05, 0.02, 0.065, 0.015, 0.035, 0.13, 0.0),
        grade("grade_sepia_bw", AppString.sepiaBW.rawValue, .bw, 0.0, 1.04, -0.02, 0.15, 0.025, 0.055, 0.14, 0.0),
        grade("grade_ink_bw", AppString.inkBW.rawValue, .bw, 0.0, 1.64, -0.11, 0.0, 0.0, 0.0, 0.08, 0.0),
        grade("grade_bright_bw", AppString.highKeyBW.rawValue, .bw, 0.0, 1.02, 0.28, 0.0, 0.0, 0.015, 0.22, 0.0),
        grade("grade_dark_bw", AppString.lowKeyBW.rawValue, .bw, 0.0, 1.34, -0.29, 0.0, 0.0, 0.015, 0.1, 0.0),
    ]
    static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    static let popularIDs = ["grade_clear_day", "grade_peach", "grade_teal_orange", "grade_analog_35",
                             "grade_island", "grade_skin_soft", "grade_cafe", "grade_ocean", "grade_neon",
                             "grade_classic_bw", "warm", "cool"]
    static let categories = [AppString.popular.rawValue, AppString.all.rawValue, AppString.favorites.rawValue, AppString.recentlyUsed.rawValue] + Category.allCases.map(\.displayKey)

    static func filtered(category: String, search: String, favorites: Set<String>, recent: [String] = []) -> [Entry] {
        let category = FrameLocalization.canonicalKey(for: category)
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            return entries.filter { FrameLocalization.catalogMatches(query, fields: [$0.title, $0.id, $0.category.displayKey]) }
        }
        if category == AppString.popular.rawValue { return popularIDs.compactMap { byID[$0] } }
        if category == AppString.all.rawValue { return entries }
        if category == AppString.recentlyUsed.rawValue { return recent.compactMap { byID[$0] } }
        if category == AppString.favorites.rawValue { return entries.filter { favorites.contains($0.id) } }
        return entries.filter { $0.category.displayKey == category }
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
