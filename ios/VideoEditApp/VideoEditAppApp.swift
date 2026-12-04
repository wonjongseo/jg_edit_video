import Foundation
import SwiftUI

@main
struct VideoEditAppApp: App {
    @StateObject private var library = ProjectLibrary()
    @StateObject private var backup = ProjectBackupCoordinator()
    @StateObject private var sync = ProjectSyncCoordinator()
    @AppStorage(FrameLocalization.preferenceKey) private var appLanguage = FrameLocalization.system
    @AppStorage("appearanceMode") private var appearanceMode = "dark"

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(library)
                .environmentObject(backup)
                .environmentObject(sync)
                .environment(\.locale, FrameLocalization.locale(for: appLanguage))
                .preferredColorScheme(colorScheme)
        }
    }

    private var colorScheme: ColorScheme? {
        switch appearanceMode {
        case "light": .light
        case "system": nil
        default: .dark
        }
    }
}


// UI 번역은 저장된 도구 ID·프로젝트 값·사용자가 입력한 글과 분리합니다.
// 새 .lproj 리소스는 알려진 언어 코드 목록을 변경하지 않아도 선택 목록에 표시됩니다.
enum FrameLocalization {
    static let preferenceKey = "frame.appLanguage"
    static let system = "system"
    private static let resourceBundles = NSCache<NSString, Bundle>()

    static var supportedLanguages: [String] {
        Bundle.main.localizations.filter { $0 != "Base" }
            .sorted { displayName(for: $0).localizedStandardCompare(displayName(for: $1)) == .orderedAscending }
    }

    static func displayName(for identifier: String) -> String {
        if identifier == system { return text("시스템 언어") }
        return Locale(identifier: identifier).localizedString(forIdentifier: identifier) ?? identifier
    }

    static func resolvedLanguage(_ requested: String, available: [String] = supportedLanguages,
                                 preferred: [String] = Locale.preferredLanguages) -> String {
        let candidates = requested == system ? preferred : [requested]
        for candidate in candidates {
            if let exact = available.first(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame }) { return exact }
            let matches = Bundle.preferredLocalizations(from: available, forPreferences: [candidate])
            // Foundation의 무관한 기본 언어 선택을 막고 언어가 일치할 때만 사용합니다.
            let root = Locale(identifier: candidate).language.languageCode?.identifier
            if let match = matches.first, Locale(identifier: match).language.languageCode?.identifier == root { return match }
        }
        return available.contains("en") ? "en" : (available.contains("ko") ? "ko" : available.first ?? "ko")
    }

    static func locale(for requested: String) -> Locale {
        Locale(identifier: resolvedLanguage(requested))
    }

    // SwiftUI 밖에서 사용하는 오류와 상태 문구. 선택 언어 → 영어 → 원문 순으로 안전하게 복귀.
    static func text(_ key: String, language: String? = nil, bundle: Bundle = .main) -> String {
        let requested = language ?? UserDefaults.standard.string(forKey: preferenceKey) ?? system
        let identifier = resolvedLanguage(requested, available: bundle.localizations.filter { $0 != "Base" })
        // 실제 누락과 번역 결과가 원문인 경우를 구분합니다.
        for candidate in identifier == "en" ? ["en"] : [identifier, "en"] {
            guard let path = bundle.path(forResource: candidate, ofType: "lproj") else { continue }
            let cacheKey = path as NSString
            let localized: Bundle
            if let cached = resourceBundles.object(forKey: cacheKey) { localized = cached }
            else {
                guard let loaded = Bundle(path: path) else { continue }
                resourceBundles.setObject(loaded, forKey: cacheKey)
                localized = loaded
            }
            let missing = "__FRAME_MISSING_LOCALIZATION__"
            let value = localized.localizedString(forKey: key, value: missing, table: "Localizable")
            if value != missing && !value.isEmpty { return value }
        }
        return key
    }

    static func format(_ key: String, _ arguments: CVarArg...,
                       language: String? = nil, bundle: Bundle = .main) -> String {
        let requested = language ?? UserDefaults.standard.string(forKey: preferenceKey) ?? system
        let resolved = resolvedLanguage(requested, available: bundle.localizations.filter { $0 != "Base" })
        return String(format: text(key, language: requested, bundle: bundle),
                      locale: Locale(identifier: resolved), arguments: arguments)
    }

    // 복합 카탈로그 제목(모티프 · 스타일)만 조각별 번역합니다.
    // 사용자 프로젝트명, 자막, 파일명 등에는 이 함수를 사용하지 않습니다.
    static func catalogText(_ key: String, language: String? = nil) -> String {
        let translated = text(key, language: language)
        if translated != key || !key.contains(" · ") { return translated }
        return key.components(separatedBy: " · ").map { text($0, language: language) }.joined(separator: " · ")
    }

    // 기존 한국어 제목, 영문 ID/키워드 및 현재 표시 언어 모두 검색 가능하게 유지합니다.
    static func catalogMatches(_ query: String, fields: [String], language: String? = nil) -> Bool {
        let tokens = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty else { return true }
        if tokens.allSatisfy({ term in fields.contains { $0.localizedStandardContains(term) } }) { return true }
        let searchable = fields + fields.map { catalogText($0, language: language) }
        return tokens.allSatisfy { term in searchable.contains { $0.localizedStandardContains(term) } }
    }
}
