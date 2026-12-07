import Foundation
import CoreMedia
import AVFoundation

// 카탈로그 ID와 파일명은 서로 독립적이며 기존 효과음의 값은 유지합니다.
struct AudioCatalogEntry: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable { case music, effect }
    let kind: Kind
    let index: Int
    let title: String
    let category: String

    let id: String
    let fileName: String
    let bpm: Double?
    let duration: Double
    // 음악의 카테고리 키는 언어와 독립적이며 표시명/검색어만 현지화합니다.
    let categoryLabel: String
    let keywords: [String]
    let localizedTitles: [String: String]
    let localizedCategories: [String: String]

    init(kind: Kind, index: Int, title: String, category: String, id: String, fileName: String,
         bpm: Double?, duration: Double, categoryLabel: String? = nil, keywords: [String] = [],
         localizedTitles: [String: String] = [:], localizedCategories: [String: String] = [:]) {
        self.kind = kind; self.index = index; self.title = title; self.category = category
        self.id = id; self.fileName = fileName; self.bpm = bpm; self.duration = duration
        self.categoryLabel = categoryLabel ?? category; self.keywords = keywords
        self.localizedTitles = localizedTitles; self.localizedCategories = localizedCategories
    }

    private func localized(_ values: [String: String], fallback: String, language: String) -> String {
        guard !values.isEmpty else { return FrameLocalization.text(fallback, language: language) }
        let key = FrameLocalization.resolvedLanguage(language.replacingOccurrences(of: "_", with: "-"),
                                                     available: Array(values.keys))
        return values[key] ?? values["en"] ?? fallback
    }

    func displayTitle(language: String) -> String {
        localized(localizedTitles, fallback: title, language: language)
    }

    func displayCategory(language: String) -> String {
        localized(localizedCategories, fallback: categoryLabel, language: language)
    }

    func matches(_ search: String) -> Bool {
        let fields = [title, category, categoryLabel, kind == .music ? "음악 music BGM" : "효과음 sound sfx"] + keywords // l10n-ignore: 원본 검색 키워드
        // 번들 음원의 모든 언어 제목/카테고리는 이미 키워드에 있습니다.
        if !localizedTitles.isEmpty {
            let searchable = fields + [id, fileName]
            return search.split(whereSeparator: { $0.isWhitespace }).allSatisfy { token in
                searchable.contains { $0.localizedStandardContains(String(token)) }
            }
        }
        return FrameLocalization.catalogMatches(search, fields: fields)
    }
}

enum AudioCatalog {
    private struct MusicDocument: Decodable {
        let schemaVersion: Int
        let packId: String
        let tracks: [MusicTrack]
    }
    private struct MusicTrack: Decodable {
        let id: String
        let type: String
        let file: String
        let title: [String: String]
        let categoryId: String
        let category: [String: String]
        let bpm: Double
        let durationSeconds: Double
        let keywords: [String]
    }

    // 빌드별 실제 번들만 읽습니다. 음원 데이터를 한꺼번에 메모리에 올리지 않습니다.
    static var musicResourceDirectory: URL? {
        #if JG_LITE_RESOURCES
        let path = "ResourcesLite/BuiltInMusic"
        #else
        let path = "BuiltInMusic"
        #endif
        return Bundle.main.resourceURL?.appendingPathComponent(path, isDirectory: true)
    }

    static let music: [AudioCatalogEntry] = {
        guard let directory = musicResourceDirectory else { return [] }
        // 정적 캐시는 언어와 독립적입니다. 화면은 현재 앱 언어로 표시만 변경합니다.
        return loadMusicCatalog(from: directory, language: "en")
    }()

    static func loadMusicCatalog(from directory: URL, language: String) -> [AudioCatalogEntry] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("catalog.json")),
              let document = try? decoder.decode(MusicDocument.self, from: data),
              document.schemaVersion == 1, document.packId == "frame_original_bgm_v1" else { return [] }
        var ids = Set<String>(), files = Set<String>()
        return document.tracks.compactMap { track in
            let fileName = URL(fileURLWithPath: track.file).lastPathComponent
            let languageKey = FrameLocalization.resolvedLanguage(language.replacingOccurrences(of: "_", with: "-"),
                                                                 available: Array(track.title.keys))
            guard track.type == "music", track.id.hasPrefix("frame_original_bgm_v1_"),
                  let number = Int(track.id.dropFirst("frame_original_bgm_v1_".count)), number > 0,
                  fileName.hasPrefix("frame_bgm_"), fileName.hasSuffix(".m4a"),
                  track.file == "full_m4a/" + fileName, !track.categoryId.isEmpty,
                  track.bpm.isFinite, track.bpm > 0, track.durationSeconds.isFinite, track.durationSeconds > 0,
                  let title = track.title[languageKey] ?? track.title["en"], !title.isEmpty,
                  let category = track.category[languageKey] ?? track.category["en"], !category.isEmpty,
                  FileManager.default.fileExists(atPath: directory.appendingPathComponent(track.file).path),
                  !ids.contains(track.id), !files.contains(fileName) else { return nil }
            ids.insert(track.id); files.insert(fileName)
            let keywords = track.keywords + Array(track.title.values) + Array(track.category.values)
            return AudioCatalogEntry(kind: .music, index: number - 1, title: title, category: track.categoryId,
                                     id: track.id, fileName: fileName, bpm: track.bpm, duration: track.durationSeconds,
                                     categoryLabel: category, keywords: keywords.sorted(),
                                     localizedTitles: track.title, localizedCategories: track.category)
        }
    }

    static func musicResourceURL(for entry: AudioCatalogEntry) -> URL? {
        guard entry.kind == .music,
              let registered = music.first(where: { $0.id == entry.id && $0.fileName == entry.fileName }),
              let root = musicResourceDirectory else { return nil }
        let url = root.appendingPathComponent("full_m4a", isDirectory: true).appendingPathComponent(registered.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // 새 녹음 음원은 실제 App Bundle 파일만 신규 사용하도록 등록합니다.
    private struct RecordedDocument: Decodable {
        let schemaVersion: Int
        let packId: String
        let tracks: [RecordedTrack]
    }
    private struct RecordedTrack: Decodable {
        struct Source: Decodable { let license: String; let freesoundId: String }
        let id: String
        let type: String
        let file: String
        let title: [String: String]
        let categoryId: String
        let category: [String: String]
        let durationSeconds: Double
        let keywords: [String]
        let lite: Bool
        let source: Source
    }

    static var effectResourceDirectory: URL? {
        #if JG_LITE_RESOURCES
        let path = "ResourcesLite/BuiltInSounds"
        #else
        let path = "BuiltInSounds"
        #endif
        return Bundle.main.resourceURL?.appendingPathComponent(path, isDirectory: true)
    }

    static func loadRecordedEffects(from directory: URL, language: String, availableOnly: Bool = true) -> [AudioCatalogEntry] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("catalog.json")),
              let document = try? decoder.decode(RecordedDocument.self, from: data),
              document.schemaVersion == 1, document.packId == "frame_recorded_sfx_v1" else { return [] }
        var ids = Set<String>(), files = Set<String>()
        let languages = Set(FrameLocalization.supportedLanguages)
        return document.tracks.enumerated().compactMap { index, track in
            let sourceID = track.source.freesoundId
            let fileName = "frame_sfx_recorded_" + sourceID + ".m4a"
            let key = FrameLocalization.resolvedLanguage(language.replacingOccurrences(of: "_", with: "-"),
                                                         available: Array(track.title.keys))
            guard track.type == "effect", track.source.license == "CC0-1.0",
                  let number = Int(sourceID), number > 0, String(number) == sourceID,
                  track.id == "frame_recorded_sfx_v1_" + sourceID, track.file == "full_m4a/" + fileName,
                  track.categoryId.hasPrefix("recorded_"),
                  Set(track.title.keys) == languages, Set(track.category.keys) == languages,
                  track.title.values.allSatisfy({ !$0.isEmpty }), track.category.values.allSatisfy({ !$0.isEmpty }),
                  track.durationSeconds.isFinite, track.durationSeconds > 0,
                  let title = track.title[key] ?? track.title["en"],
                  let category = track.category[key] ?? track.category["en"],
                  !ids.contains(track.id), !files.contains(fileName) else { return nil }
            ids.insert(track.id); files.insert(fileName)
            if availableOnly {
                #if JG_LITE_RESOURCES
                guard track.lite else { return nil }
                #endif
                guard FileManager.default.fileExists(atPath: directory.appendingPathComponent(track.file).path) else { return nil }
            }
            return AudioCatalogEntry(kind: .effect, index: index, title: title, category: track.categoryId,
                                    id: track.id, fileName: fileName, bpm: nil, duration: track.durationSeconds,
                                    categoryLabel: category, keywords: (track.keywords + Array(track.title.values) + Array(track.category.values)).sorted(),
                                    localizedTitles: track.title, localizedCategories: track.category)
        }
    }

    // Lite도 전체 메타데이터로 Full에서 추가한 프로젝트의 이름을 번역합니다.
    private static let recordedEffectDescriptors: [AudioCatalogEntry] = {
        guard let root = effectResourceDirectory else { return [] }
        return loadRecordedEffects(from: root, language: "en", availableOnly: false)
    }()
    static let effects: [AudioCatalogEntry] = {
        guard let root = effectResourceDirectory else { return [] }
        return loadRecordedEffects(from: root, language: "en")
    }()
    static func effectResourceURL(for entry: AudioCatalogEntry) -> URL? {
        guard entry.kind == .effect, effects.contains(where: { $0.id == entry.id && $0.fileName == entry.fileName }),
              let root = effectResourceDirectory else { return nil }
        let url = root.appendingPathComponent("full_m4a", isDirectory: true).appendingPathComponent(entry.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    static func resourceURL(for entry: AudioCatalogEntry) -> URL? {
        entry.kind == .music ? musicResourceURL(for: entry) : effectResourceURL(for: entry)
    }

    // 종전 합성 효과음의 메타데이터는 저장된 프로젝트의 표시명 해석 전용입니다.
    private static let legacySoundCategories: [(String, [String])] =
        [(AppString.basic.rawValue, [AppString.pop.rawValue,AppString.chime.rawValue,AppString.click.rawValue,AppString.sweep.rawValue,AppString.ding.rawValue,AppString.bounce_3da04b.rawValue,AppString.notification.rawValue,AppString.count.rawValue]),
         (AppString.click.rawValue, [AppString.buttonTap.rawValue, AppString.menuSelection.rawValue, AppString.toggleOn.rawValue, AppString.toggleOff.rawValue, AppString.confirmClick.rawValue]),
         (AppString.bells.rawValue, [AppString.clearBell.rawValue, AppString.smallBell.rawValue, AppString.glassBell.rawValue, AppString.sparkleChime.rawValue, AppString.doubleRing.rawValue]),
         (AppString.transition_e63f12.rawValue, [AppString.fastWhoosh.rawValue, AppString.softWhoosh.rawValue, AppString.risingWind.rawValue, AppString.fallingWind.rawValue, AppString.shortSwish.rawValue]),
         (AppString.pop.rawValue, [AppString.bouncingBall.rawValue, AppString.lightPop.rawValue, AppString.bubblePop.rawValue, AppString.highPop.rawValue, AppString.lowPop.rawValue]),
         (AppString.notification.rawValue, [AppString.newNotification.rawValue, AppString.message.rawValue, AppString.warningAlert.rawValue, AppString.arrivalAlert.rawValue, AppString.completionAlert.rawValue]),
         (AppString.game.rawValue, [AppString.gameStart.rawValue, AppString.scoreGained.rawValue, AppString.success.rawValue, AppString.failure.rawValue, AppString.levelUp.rawValue]),
         (AppString.tension.rawValue, [AppString.heartbeat_07ce2b.rawValue, AppString.tensionCue.rawValue, AppString.lowRumble.rawValue, AppString.mystery.rawValue, AppString.suspense.rawValue]),
         (AppString.celebration.rawValue, [AppString.brightCelebration.rawValue, AppString.fanfare.rawValue, AppString.joy.rawValue, AppString.sparkle_b02bcd.rawValue, AppString.cheerCue.rawValue]),
         (AppString.count.rawValue, [AppString.countOne.rawValue, AppString.countTwo.rawValue, AppString.countThree.rawValue, AppString.ready.rawValue, AppString.go.rawValue]),
         (AppString.electronicTones.rawValue, [AppString.robotSignal.rawValue, AppString.digitalPulse.rawValue, AppString.electronicTones.rawValue, AppString.laser.rawValue, AppString.spaceSignal.rawValue])]


    private static let legacyEffects: [AudioCatalogEntry] = legacySoundCategories.flatMap { category, titles in
        titles.map { ($0, category) }
    }.enumerated().map { index, value in
        let duration = index < 8 ? [0.16,0.8,0.05,0.55,0.45,0.32,0.65,0.42][index] : 0.12 + Double(index % 6) * 0.08
        return AudioCatalogEntry(kind: .effect, index: index, title: value.0, category: value.1,
                                 id: "sfx-\(index)", fileName: "frame_sfx_\(index).caf", bpm: nil, duration: duration)
    }
    static let all = music + effects
    static let byFileName = Dictionary((music + recordedEffectDescriptors + legacyEffects).map { ($0.fileName, $0) }, uniquingKeysWith: { first, _ in first })
    static let libraryMusic = music
    static let libraryEffects = effects
    private static let libraryEntries = libraryMusic + libraryEffects

    private static func categories(_ entries: [AudioCatalogEntry]) -> [(String, [String])] {
        var seen = Set<String>()
        return entries.compactMap { entry in
            guard seen.insert(entry.category).inserted else { return nil }
            return (entry.category, entries.filter { $0.category == entry.category }.map(\.title))
        }
    }
    static let musicCategories = categories(libraryMusic)
    static let soundCategories = categories(libraryEffects)
    static func categoryTitle(_ key: String, language: String) -> String {
        libraryEntries.first { $0.category == key }?.displayCategory(language: language)
            ?? FrameLocalization.text(key, language: language)
    }

    private static let retiredMusicIDs = Set((0..<50).map { "music-\($0)" })
    private static let retiredSoundIDs = Set(legacyEffects.map(\.id))
    private static let legacySoundIDs: [String: String] = Dictionary(
        legacyEffects.map { ("sfx-" + (FrameLocalization.legacyKey(for: $0.title) ?? $0.title), $0.id) },
        uniquingKeysWith: { first, _ in first }
    )
    static func canonicalID(_ id: String) -> String { legacySoundIDs[id] ?? id }

    // 삭제된 합성 음원의 탐색 ID만 정리하며 프로젝트 파일과 신규 Full ID는 보존합니다.
    static func removingRetiredAudioIDs(from stored: String) -> String {
        var seen = Set<String>()
        return stored.split(separator: "|").map(String.init).map(canonicalID)
            .filter { !retiredMusicIDs.contains($0) && !retiredSoundIDs.contains($0) && seen.insert($0).inserted }.joined(separator: "|")
    }

    static func filtered(kind: AudioCatalogEntry.Kind?, category: String, search: String, ids: [String]? = nil) -> [AudioCatalogEntry] {
        let source = ids.map { ordered -> [AudioCatalogEntry] in
            var seen = Set<String>()
            return ordered.map(canonicalID).filter { seen.insert($0).inserted }.compactMap { id in libraryEntries.first { $0.id == id } }
        } ?? libraryEntries
        let category = FrameLocalization.canonicalKey(for: category)
        return source.filter { (kind == nil || $0.kind == kind) && (category == AppString.all.rawValue || $0.category == category) && $0.matches(search) }
    }
}
