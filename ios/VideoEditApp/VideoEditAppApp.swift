import Foundation
import SwiftUI
#if compiler(>=6.2) && !targetEnvironment(macCatalyst)
import BackgroundTasks
import UIKit
#endif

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
        #if targetEnvironment(macCatalyst)
        .commands { FrameMacEditorCommands() }
        #endif
    }

    private var colorScheme: ColorScheme? {
        switch appearanceMode {
        case "light": .light
        case "system": nil
        default: .dark
        }
    }
}


// A lease is tied to a user-started operation, not to a view's scene phase.
// A rejected submission leaves the existing foreground execution path intact.
@MainActor
final class FrameContinuedWork {
    private(set) var isProtected = false
    private(set) var expired = false
    private var finished = false
    private var succeeded = false
    private var monitor: Task<Void, Never>?
    private var cancelWorker: (() -> Void)?
    private var readProgress: (() -> Double?)?
    #if compiler(>=6.2) && !targetEnvironment(macCatalyst)
    private var identifier: String?
    private var systemTask: BGTask?
    #endif

    init(title: String, gpu: Bool = false, enabled: Bool = true,
         progress: @escaping () -> Double?, cancel: @escaping () -> Void) {
        #if compiler(>=6.2) && !targetEnvironment(macCatalyst)
        guard enabled, #available(iOS 26.0, *), UIApplication.shared.applicationState != .background,
              let bundle = Bundle.main.bundleIdentifier else { return }
        let id = bundle + ".frame-work." + UUID().uuidString
        let scheduler = BGTaskScheduler.shared
        guard scheduler.register(forTaskWithIdentifier: id, using: nil, launchHandler: { [weak self] task in
            Task { @MainActor in
                guard let self else { task.setTaskCompleted(success: false); return }
                self.attach(task)
            }
        }) else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: id, title: title,
            subtitle: AppString.processing.localized)
        request.strategy = .fail
        if gpu && BGTaskScheduler.supportedResources.contains(.gpu) {
            request.requiredResources = .gpu
        }
        do {
            try scheduler.submit(request)
            identifier = id
            isProtected = true
            cancelWorker = cancel
            readProgress = progress
        } catch {
            // A foreground job is still allowed to complete when scheduling is denied.
            return
        }
        #endif
    }

    #if compiler(>=6.2) && !targetEnvironment(macCatalyst)
    @available(iOS 26.0, *)
    private func attach(_ raw: BGTask) {
        guard let task = raw as? BGContinuedProcessingTask else {
            raw.setTaskCompleted(success: false); return
        }
        if finished {
            task.setTaskCompleted(success: succeeded && !expired); return
        }
        systemTask = task
        task.progress.totalUnitCount = 1000
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                guard let self, !self.finished else { return }
                self.expired = true
                self.isProtected = false
                self.cancelWorker?()
            }
        }
        monitor = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, !self.finished else { return }
                if let value = self.readProgress?(), value.isFinite {
                    let count = Int64(min(0.999, max(0, value)) * 1000)
                    task.progress.completedUnitCount = max(task.progress.completedUnitCount, count)
                }
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            }
        }
    }
    #endif

    func succeed() { succeeded = true }

    func finish() {
        guard !finished else { return }
        finished = true; isProtected = false
        monitor?.cancel(); monitor = nil
        cancelWorker = nil; readProgress = nil
        #if compiler(>=6.2) && !targetEnvironment(macCatalyst)
        if #available(iOS 26.0, *) {
            if let task = systemTask as? BGContinuedProcessingTask {
                if succeeded && !expired { task.progress.completedUnitCount = task.progress.totalUnitCount }
                task.expirationHandler = nil
                task.setTaskCompleted(success: succeeded && !expired)
            } else if let identifier {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            }
            systemTask = nil
        }
        #endif
    }
}

// UI 번역은 저장된 도구 ID·프로젝트 값·사용자가 입력한 글과 분리합니다.
// 새 .lproj 리소스는 알려진 언어 코드 목록을 변경하지 않아도 선택 목록에 표시됩니다.
enum FrameLocalization {
    static let preferenceKey = "frame.appLanguage"
    static let system = "system"
    private static let resourceBundles = NSCache<NSString, Bundle>()
    // 편집 타임라인에서 반복되는 문구는 실제 번역 결과만 캐시합니다.
    // 키에 번들/언어를 포함하므로 언어를 바꿔도 과거 언어의 문구를 재사용하지 않습니다.
    private static let localizedValues: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 4096
        cache.totalCostLimit = 2 * 1024 * 1024
        return cache
    }()
    private static let languageCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 32
        return cache
    }()

    private static func resourceLanguage(_ requested: String, bundle: Bundle) -> String {
        let preferred = requested == system ? Locale.preferredLanguages : []
        let cacheKey = ([bundle.bundlePath, requested] + preferred).joined(separator: "\u{1F}") as NSString
        if let cached = languageCache.object(forKey: cacheKey) { return cached as String }
        let language = resolvedLanguage(requested, available: bundle.localizations.filter { $0 != "Base" }, preferred: preferred)
        languageCache.setObject(language as NSString, forKey: cacheKey)
        return language
    }

    static var supportedLanguages: [String] {
        Bundle.main.localizations.filter { $0 != "Base" }
            .sorted { displayName(for: $0).localizedStandardCompare(displayName(for: $1)) == .orderedAscending }
    }

    static func displayName(for identifier: String) -> String {
        if identifier == system { return AppString.systemLanguage.localized }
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

    static var currentLanguage: String { UserDefaults.standard.string(forKey: preferenceKey) ?? system }
    static var currentLocale: Locale { locale(for: currentLanguage) }

    static func locale(for requested: String) -> Locale {
        Locale(identifier: resourceLanguage(requested, bundle: .main))
    }

    // 레거시 저장/카탈로그 데이터 전용 별칭. 새 정적 문구는 AppString에서 직접 조회합니다.
    private struct KeyRecord: Decodable { let key: String }
    private static let legacyToKey: [String: String] = {
        guard let url = Bundle.main.url(forResource: "LocalizationKeys", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let records = try? JSONDecoder().decode([String: KeyRecord].self, from: data) else { return [:] }
        return records.mapValues(\.key)
    }()
    private static let keyToLegacy = Dictionary(uniqueKeysWithValues: legacyToKey.map { ($0.value, $0.key) })

    static func canonicalKey(for value: String) -> String {
        if value.hasPrefix("ui.") || value.hasPrefix("editor.") { return value }
        return legacyToKey[value] ?? value
    }
    static func legacyKey(for value: String) -> String? { keyToLegacy[value] }

    static func text(_ value: String, language: String? = nil, bundle: Bundle = .main) -> String {
        lookup(canonicalKey(for: value), fallback: value, language: language, bundle: bundle)
    }

    static func text(_ key: AppString, language: String? = nil, bundle: Bundle = .main) -> String {
        // 정적 타입 경로는 레거시 별칭 사전 검색을 거치지 않습니다.
        lookup(key.rawValue, fallback: key.rawValue, language: language, bundle: bundle)
    }

    private static func lookup(_ key: String, fallback: String, language: String?, bundle: Bundle) -> String {
        let requested = language ?? currentLanguage
        let identifier = resourceLanguage(requested, bundle: bundle)
        let valueKey = [bundle.bundlePath, identifier, key].joined(separator: "\u{1F}") as NSString
        if let cached = localizedValues.object(forKey: valueKey) { return cached as String }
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
            if value != missing && !value.isEmpty {
                localizedValues.setObject(value as NSString, forKey: valueKey, cost: valueKey.length * 2 + value.utf16.count * 2)
                return value
            }
        }
        return legacyKey(for: key) ?? fallback
    }

    static func format(_ key: String, _ arguments: CVarArg...,
                       language: String? = nil, bundle: Bundle = .main) -> String {
        let requested = language ?? currentLanguage
        let resolved = resourceLanguage(requested, bundle: bundle)
        return String(format: text(key, language: requested, bundle: bundle),
                      locale: Locale(identifier: resolved), arguments: arguments)
    }

    static func format(_ key: AppString, arguments: [CVarArg], language: String? = nil, bundle: Bundle = .main) -> String {
        let requested = language ?? currentLanguage
        let resolved = resourceLanguage(requested, bundle: bundle)
        return String(format: text(key, language: requested, bundle: bundle),
                      locale: Locale(identifier: resolved), arguments: arguments)
    }

    static func byteCount(_ count: Int64, style: ByteCountFormatStyle.Style, language: String? = nil) -> String {
        ByteCountFormatStyle(style: style, locale: locale(for: language ?? currentLanguage)).format(count)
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
        let searchable = fields + fields.map { catalogText($0, language: language) } + fields.flatMap { field in field.components(separatedBy: " · ").compactMap { legacyKey(for: $0) } }
        return tokens.allSatisfy { term in searchable.contains { $0.localizedStandardContains(term) } }
    }
}

#if targetEnvironment(macCatalyst)
// Scene-focused commands avoid global notifications and cross-window project mutation.
struct FrameMacEditorMenuContext {
    let enabled: Bool
    let save: () -> Void
    let importMedia: () -> Void
    let export: () -> Void
    let split: (() -> Void)?
    let duplicate: (() -> Void)?
    let delete: (() -> Void)?
    let zoomIn: () -> Void
    let zoomOut: () -> Void
    let fit: () -> Void
    let guide: () -> Void
    let settings: () -> Void
}

private struct FrameMacEditorMenuKey: FocusedValueKey {
    typealias Value = FrameMacEditorMenuContext
}

extension FocusedValues {
    var frameMacEditorMenu: FrameMacEditorMenuContext? {
        get { self[FrameMacEditorMenuKey.self] }
        set { self[FrameMacEditorMenuKey.self] = newValue }
    }
}

struct FrameMacEditorCommands: Commands {
    @FocusedValue(\.frameMacEditorMenu) private var context

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button(AppString.save.localized) { context?.save() }.disabled(context?.enabled != true)
            Button(AppString.importMedia.localized) { context?.importMedia() }.disabled(context?.enabled != true)
            Button(AppString.export.localized) { context?.export() }.disabled(context?.enabled != true)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button(AppString.split.localized) { context?.split?() }.disabled(context?.enabled != true || context?.split == nil)
            Button(AppString.duplicate.localized) { context?.duplicate?() }.disabled(context?.enabled != true || context?.duplicate == nil)
            Button(AppString.delete.localized) { context?.delete?() }.disabled(context?.enabled != true || context?.delete == nil)
        }
        CommandGroup(after: .toolbar) {
            Button(AppString.zoomIn_11c2e8.localized) { context?.zoomIn() }.disabled(context?.enabled != true)
            Button(AppString.zoomOut_69d1c5.localized) { context?.zoomOut() }.disabled(context?.enabled != true)
            Button(AppString.fitTimeline.localized) { context?.fit() }.disabled(context?.enabled != true)
        }
        CommandGroup(after: .help) {
            Button(AppString.macTooltipTimelineFocus.localized) { context?.guide() }.disabled(context?.enabled != true)
            Button(AppString.editingSettings.localized) { context?.settings() }.disabled(context?.enabled != true)
        }
    }
}

struct MacEditorShortcutGuide: View {
    @Environment(\.dismiss) private var dismiss
    private let items: [(AppString, String)] = [
        (.macTooltipPlay, EditorShortcutHint.playPause.display),
        (.macTooltipPreviousFrame, EditorShortcutHint.previousFrame.display),
        (.macTooltipNextFrame, EditorShortcutHint.nextFrame.display),
        (.macTooltipUndo, EditorShortcutHint.undo.display),
        (.macTooltipRedo, EditorShortcutHint.redo.display),
        (.macTooltipExport, EditorShortcutHint.export.display),
        (.save, "⌘S"), (.importMedia, "⌘I"),
        (.macTooltipSplit, "⌘B"), (.macTooltipDuplicate, "⌘D"),
        (.macTooltipDelete, "⌫"),
        (.zoomIn_11c2e8, "+"), (.zoomOut_69d1c5, "−"),
        (.zoomIn_11c2e8, "⌘ + ↕"), (.zoomOut_69d1c5, "⌘ + ↕"),
        (.pause_4f51c0, "K"), (.play, "L")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(AppString.macTooltipTimelineFocus.localized).font(.headline)
                Spacer()
                Button(AppString.close.localized) { dismiss() }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(items.indices, id: \.self) { index in
                        HStack {
                            Text(items[index].0.localized)
                            Spacer(minLength: 16)
                            Text(verbatim: items[index].1).monospaced().foregroundStyle(AppTheme.secondaryText)
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(minWidth: 360, idealWidth: 440, minHeight: 320, idealHeight: 520)
        .background(AppTheme.background)
        .foregroundStyle(AppTheme.primaryText)
    }
}
#endif
