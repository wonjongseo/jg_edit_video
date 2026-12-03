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
            let matches = Bundle.preferredLocalizations(from: available, forPreferences: [candidate])
            if let exact = available.first(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame }) { return exact }
            // Foundation의 무관한 기본 언어 선택을 막고 언어가 일치할 때만 사용합니다.
            let root = Locale(identifier: candidate).language.languageCode?.identifier
            if let match = matches.first, Locale(identifier: match).language.languageCode?.identifier == root { return match }
        }
        return available.contains("en") ? "en" : (available.contains("ko") ? "ko" : available.first ?? "ko")
    }

    static func locale(for requested: String) -> Locale {
        Locale(identifier: resolvedLanguage(requested))
    }

    // SwiftUI 밖에서 사용하는 오류와 상태 문구. 없는 키는 한국어 원문으로 안전하게 복귀.
    static func text(_ key: String, language: String? = nil, bundle: Bundle = .main) -> String {
        let requested = language ?? UserDefaults.standard.string(forKey: preferenceKey) ?? system
        let identifier = resolvedLanguage(requested, available: bundle.localizations.filter { $0 != "Base" })
        guard let path = bundle.path(forResource: identifier, ofType: "lproj"),
              let localized = Bundle(path: path) else { return key }
        return localized.localizedString(forKey: key, value: key, table: "Localizable")
    }
}
