import Foundation
import CoreMedia
import AVFoundation

// Mac Catalyst에서는 Apple Translation이 26.0부터 제공됩니다.
// iPhone/iPad의 기존 iOS 18 조건과 편집기 나머지 기능은 그대로 유지합니다.
enum SubtitleTranslationSupport {
    static var isAvailable: Bool {
        #if targetEnvironment(macCatalyst) && !compiler(>=6.2)
        return false
        #else
        if #available(iOS 18.0, macCatalyst 26.0, *) { return true }
        return false
        #endif
    }

    static var unavailableReason: String {
        #if targetEnvironment(macCatalyst)
        return AppString.subtitleTranslationRequiresMacos26OrLaterRegularEditingRemai_956620.rawValue
        #else
        return AppString.subtitleTranslationRequiresIos18OrLater.rawValue
        #endif
    }
}

// Keep regional/script distinctions while deduplicating different spellings of
// the same identifier returned by Apple's old and new on-device engines.
enum CaptionLanguageCatalog {
    struct Entry: Identifiable, Equatable {
        let id: String
        let recognitionIdentifier: String
        let offline: Bool
    }

    static func canonicalIdentifier(_ identifier: String) -> String {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return Locale(identifier: trimmed.replacingOccurrences(of: "_", with: "-")).identifier(.bcp47)
    }

    static func entries(legacy: [String], legacyOffline: [String], modern: [String]) -> [Entry] {
        var byKey: [String: Entry] = [:]
        func add(_ identifiers: [String], offline: Bool) {
            for original in identifiers.sorted() {
                let id = canonicalIdentifier(original)
                guard !id.isEmpty else { continue }
                byKey[id.lowercased()] = Entry(id: id, recognitionIdentifier: original, offline: offline)
            }
        }
        // Later entries take priority: modern > usable legacy > unsupported legacy.
        add(legacy, offline: false)
        add(legacyOffline, offline: true)
        add(modern, offline: true)
        return byKey.values.sorted { $0.id < $1.id }
    }
}

struct SubtitleCue: Equatable {
    var start: Double
    var end: Double
    var text: String
}


// 부분 실패를 무음으로 취급하거나 성공 구간을 잃지 않습니다.
struct CaptionFailedRange: Equatable {
    let range: Range<Double>
    let detail: String
}

struct CaptionRecognitionResult {
    var cues: [SubtitleCue] = []
    var failures: [CaptionFailedRange] = []
}

// 자동 인식 결과는 명시적인 적용 전까지 저장되지 않습니다.
struct CaptionGenerationReview: Identifiable {
    let id = UUID()
    let cues: [SubtitleCue]
    let locale: String
    let shortSegments: Bool
    let translateAfter: Bool
    let scope: Range<Double>
    var failures: [CaptionFailedRange] = []
    var useMixedAudio = false
}

struct CaptionReviewRow: Identifiable, Equatable {
    let id: Int
    let original: SubtitleCue
    var text: String
    var included = true

    static func rows(from cues: [SubtitleCue]) -> [Self] {
        cues.enumerated().map { Self(id: $0.offset, original: $0.element, text: $0.element.text) }
    }

    // 사용자가 이미 수정/제외한 행의 ID, 텍스트, 포함 상태를 보존합니다.
    static func appendingRecognized(_ cues: [SubtitleCue], to rows: [Self]) -> [Self] {
        var result = rows
        var nextID = (rows.map(\.id).max() ?? -1) + 1
        for cue in cues {
            let duplicate = result.contains { row in
                let old = row.original
                return old.text == cue.text && old.start < cue.end && cue.start < old.end
            }
            guard !duplicate else { continue }
            result.append(Self(id: nextID, original: cue, text: cue.text))
            nextID += 1
        }
        return result.sorted { $0.original.start == $1.original.start ? $0.id < $1.id : $0.original.start < $1.original.start }
    }

    static func approved(_ rows: [Self], scope: Range<Double>) -> [SubtitleCue] {
        let cues = rows.compactMap { row -> SubtitleCue? in
            let value = row.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let start = max(scope.lowerBound, row.original.start), end = min(scope.upperBound, row.original.end)
            guard row.included, !value.isEmpty, start.isFinite, end.isFinite, end > start else { return nil }
            return SubtitleCue(start: start, end: end, text: value)
        }
        return CaptionRecognitionPolicy.nonOverlapping(cues)
    }
}

enum SubtitleError: LocalizedError {
    case invalidFile
    case outsideProject
    var errorDescription: String? {
        switch self {
        case .invalidFile: AppString.couldNotReadSrtSubtitlesCheckTheUtf8EncodingAndTimeFormat.localized
        case .outsideProject: AppString.subtitlesExtendPastTheVideoAdjustThemToTheVideoRangeBeforeIm_2d6295.localized
        }
    }
}

enum SubtitleCodec {
    static func parse(_ data: Data) throws -> [SubtitleCue] {
        guard var value = String(data: data, encoding: .utf8) else { throw SubtitleError.invalidFile }
        if value.hasPrefix("\u{FEFF}") { value.removeFirst() }
        value = value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let blocks = value.components(separatedBy: try NSRegularExpression(pattern: "\\n[ \\t]*\\n+").matches(in: value, range: NSRange(value.startIndex..., in: value)).reversed().map { Range($0.range, in: value)! })
        var cues: [SubtitleCue] = []
        for block in blocks {
            let lines = block.components(separatedBy: "\n")
            if lines.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { continue }
            guard let timeIndex = lines.firstIndex(where: { $0.contains("-->") }), timeIndex <= 1 else { throw SubtitleError.invalidFile }
            let times = lines[timeIndex].components(separatedBy: "-->")
            guard times.count == 2, let start = timestamp(times[0]), let end = timestamp(times[1]), end > start else { throw SubtitleError.invalidFile }
            let text = lines.dropFirst(timeIndex + 1).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw SubtitleError.invalidFile }
            cues.append(SubtitleCue(start: start, end: end, text: text))
        }
        guard !cues.isEmpty else { throw SubtitleError.invalidFile }
        return cues
    }

    private static func timestamp(_ raw: String) -> Double? {
        let parts = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard parts.count == 3, let hour = Int(parts[0]), let minute = Int(parts[1]), let second = Double(parts[2]),
              (0...999).contains(hour), (0..<60).contains(minute), second.isFinite, second >= 0, second < 60 else { return nil }
        return Double(hour * 3600 + minute * 60) + second
    }

    static func encode(_ cues: [SubtitleCue]) -> String {
        cues.enumerated().map { index, cue in
            "\(index + 1)\n\(format(cue.start)) --> \(format(cue.end))\n\(cue.text)"
        }.joined(separator: "\n\n") + "\n"
    }

    private static func format(_ seconds: Double) -> String {
        let milliseconds = Int((max(0, seconds) * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", milliseconds / 3_600_000, (milliseconds / 60_000) % 60, (milliseconds / 1000) % 60, milliseconds % 1000)
    }
}

private extension String {
    func components(separatedBy ranges: [Range<String.Index>]) -> [String] {
        var current = endIndex
        var result: [String] = []
        for range in ranges {
            result.append(String(self[range.upperBound..<current]))
            current = range.lowerBound
        }
        result.append(String(self[startIndex..<current]))
        return result.reversed()
    }
}

enum SubtitleTranslationScope: String, CaseIterable, Identifiable {
    case all, selected, range
    var titleKey: AppString {
        switch self {
        case .all: return .all
        case .selected: return .select
        case .range: return .timeRange
        }
    }
    var displayKey: String { titleKey.rawValue }
    var id: String { rawValue }
}

// 프로젝트별 언어 설정만 저장합니다. 빈 원본 언어는 자동 감지, 빈 번역 언어는 미선택입니다.
struct SubtitleTranslationLanguageSettings: Codable, Equatable {
    var sourceLanguage: String
    var targetLanguage: String

    static func restored(_ saved: Self?, supportedIdentifiers: [String]) -> Self {
        let supported = Set(supportedIdentifiers)
        let fallback = supported.contains("en") ? "en" : (supportedIdentifiers.first ?? "")
        let source = saved?.sourceLanguage ?? ""
        let target = saved.map { value in
            value.targetLanguage.isEmpty || supported.contains(value.targetLanguage) ? value.targetLanguage : fallback
        } ?? fallback
        return Self(sourceLanguage: supported.contains(source) ? source : "", targetLanguage: target)
    }
}

// 같은 언어 조합이라도 새 요청으로 구분하여 이전 세션의 응답을 받지 않습니다.
struct SubtitleTranslationAttempt: Identifiable, Equatable {
    let id = UUID()
    let languages: SubtitleTranslationLanguageSettings
    var useContext = true
}

struct SubtitleTranslationOptions {
    var keepOriginal = true
    var verticalOffset = -0.12
    var scaleMultiplier = 1.0
    var color: String? = nil
    var language: String
}

enum SubtitleTranslationPolicy {
    static func eligible(_ items: [CanvasOverlay]) -> [CanvasOverlay] {
        items.filter { $0.hidden != true && $0.locked != true &&
            !($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func targets(_ items: [CanvasOverlay], scope: SubtitleTranslationScope,
                        selected: Set<UUID>, includeGeneralText: Bool,
                        start: Double, end: Double, duration: Double) -> [CanvasOverlay] {
        eligible(items).filter { item in
            if scope == .selected { return selected.contains(item.id) }
            guard includeGeneralText || item.subtitleRole == "caption" else { return false }
            if scope == .range {
                guard start.isFinite, end.isFinite, start >= 0, end <= duration, end > start else { return false }
                let interval = item.interval(duration: duration)
                return interval.lowerBound < end && interval.upperBound > start
            }
            return true
        }.sorted {
            let a = $0.interval(duration: duration).lowerBound, b = $1.interval(duration: duration).lowerBound
            return a == b ? $0.id.uuidString < $1.id.uuidString : a < b
        }
    }

    // 번역 확정 전에는 프로젝트를 건드리지 않으며 오래된 스냅샷도 적용하지 않습니다.
    static func applying(original: [CanvasOverlay], translated: [String], to current: [CanvasOverlay],
                         options: SubtitleTranslationOptions, rows: [UUID: UUID] = [:]) -> [CanvasOverlay]? {
        guard validResults(original: original, translated: translated, current: current),
              !options.language.isEmpty, options.verticalOffset.isFinite,
              options.scaleMultiplier.isFinite, options.scaleMultiplier > 0 else { return nil }
        var result = current
        let indices = Dictionary(uniqueKeysWithValues: current.enumerated().map { ($0.element.id, $0.offset) })
        let group = UUID()
        var groupRows: [UUID: UUID] = [:]
        for (item, text) in zip(original, translated) {
            guard let index = indices[item.id] else { return nil }
            var copy = item
            copy.text = text
            var design = copy.effectiveTextDesign
            design.wrapping = "none"; design.fitExplicitLines = true
            copy.textDesign = design
            copy.subtitleLanguage = options.language
            if item.subtitleRole == "caption" || item.subtitleRole == "translation" {
                copy.subtitleRole = options.keepOriginal ? "translation" : item.subtitleRole
            }
            if options.keepOriginal {
                copy.id = UUID()
                copy.subtitleRole = "translation"
                copy.subtitleTranslationGroup = group
                copy.subtitleTranslationSourceID = item.id
                // 원문 행과 별도의 번역 행. 실제 원문 행이 같으면 번역도 같은 행에 배치합니다.
                let row = rows[item.id] ?? item.textTrackID ?? item.id
                let translatedRow = groupRows[row] ?? UUID()
                groupRows[row] = translatedRow
                copy.textTrackID = translatedRow
                let offset = options.verticalOffset
                copy.y = min(0.95, max(0.05, item.y + offset))
                copy.motion = item.motion?.map { point in
                    var p = point; p.y = min(0.95, max(0.05, p.y + offset)); return p
                }
            }
            if options.scaleMultiplier != 1 {
                let factor = options.scaleMultiplier
                copy.scale = min(2, max(0.35, item.safeScale * factor))
                copy.scaleMotion = item.scaleMotion?.map { point in
                    var p = point; p.x = min(2, max(0.35, p.x * factor)); return p
                }
            }
            if let color = options.color { copy.textColor = color }
            if options.keepOriginal { result.append(copy) } else { result[index] = copy }
        }
        return result
    }

    static func validResults(original: [CanvasOverlay], translated: [String], current: [CanvasOverlay]) -> Bool {
        guard !original.isEmpty, original.count == translated.count,
              Set(original.map(\.id)).count == original.count,
              Set(current.map(\.id)).count == current.count,
              translated.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return false }
        let byID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        return original.allSatisfy { byID[$0.id] == $0 && $0.locked != true && $0.hidden != true &&
            !($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

// 같은 행의 인접 자막을 한 요청의 문맥으로 전달합니다. 자막 사이에 시간/
// 언어/행 경계를 두고, 원문과 결과의 경계 식별자가 완전히 일치할 때만 채택합니다.
struct SubtitleContextWindow {
    let items: [CanvasOverlay]
    static let maxItems = 6
    static let maxUTF8Bytes = 3600
    static let maxGap = 2.0

    private static func marker(_ index: Int) -> String { "⟦" + String(index + 1) + "⟧" }

    private static func canMark(_ text: String) -> Bool {
        !text.contains("⟦") && !text.contains("⟧") && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var markedText: String? {
        guard items.count > 1, items.count <= Self.maxItems,
              items.allSatisfy({ Self.canMark($0.text ?? "") }) else { return nil }
        let text = items.enumerated().map { Self.marker($0.offset) + " " + ($0.element.text ?? "") }.joined(separator: "\n")
        return text.utf8.count <= Self.maxUTF8Bytes ? text : nil
    }

    func decode(_ translated: String) -> [UUID: String]? {
        guard markedText != nil, Set(items.map(\.id)).count == items.count else { return nil }
        var ranges: [Range<String.Index>] = []
        var cursor = translated.startIndex
        for index in items.indices {
            guard let range = translated.range(of: Self.marker(index), range: cursor..<translated.endIndex) else { return nil }
            if index == 0, !String(translated[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
            ranges.append(range)
            cursor = range.upperBound
        }
        var result: [UUID: String] = [:]
        for index in items.indices {
            let upper = index + 1 < ranges.count ? ranges[index + 1].lowerBound : translated.endIndex
            let value = String(translated[ranges[index].upperBound..<upper]).trimmingCharacters(in: .whitespacesAndNewlines)
            // 누락/변형/중복/재정렬된 경계나 빈 구간은 전체 창을 개별 번역합니다.
            guard Self.canMark(value) else { return nil }
            result[items[index].id] = value
        }
        return result
    }

    static func plan(_ items: [CanvasOverlay], rows: [UUID: UUID], duration: Double,
                     sourceLanguage: String, enabled: Bool) -> [Self] {
        guard enabled, duration.isFinite, duration > 0 else { return items.map { Self(items: [$0]) } }
        func start(_ item: CanvasOverlay) -> Double { item.interval(duration: duration).lowerBound }
        func earlier(_ a: CanvasOverlay, _ b: CanvasOverlay) -> Bool {
            start(a) == start(b) ? a.id.uuidString < b.id.uuidString : start(a) < start(b)
        }
        func language(_ item: CanvasOverlay) -> String {
            CaptionLanguageCatalog.canonicalIdentifier(item.subtitleLanguage ?? "")
        }
        let byRow = Dictionary(grouping: items) { rows[$0.id] ?? $0.textTrackID ?? $0.id }
        var windows: [Self] = []
        for row in byRow.values {
            var pending: [CanvasOverlay] = []
            func flush() {
                if !pending.isEmpty { windows.append(Self(items: pending)); pending = [] }
            }
            for item in row.sorted(by: earlier) {
                let interval = item.interval(duration: duration)
                // 제목/스티커·분리된 언어·알 수 없는 자동 감지는 문맥 창에 섞지 않습니다.
                let known = language(item)
                guard item.subtitleRole == "caption" || item.subtitleRole == "translation",
                      Self.canMark(item.text ?? ""), interval.upperBound > interval.lowerBound,
                      !sourceLanguage.isEmpty || !known.isEmpty,
                      (item.text ?? "").utf8.count < maxUTF8Bytes else {
                    flush(); windows.append(Self(items: [item])); continue
                }
                if let previous = pending.last {
                    let gap = start(item) - previous.interval(duration: duration).upperBound
                    let candidate = Self(items: pending + [item])
                    let knownLanguages = Set((pending + [item]).map(language).filter { !$0.isEmpty })
                    let sameLanguage = knownLanguages.count <= 1
                    if gap < -0.000001 || gap > maxGap || !sameLanguage || candidate.markedText == nil { flush() }
                }
                pending.append(item)
            }
            flush()
        }
        return windows.sorted { earlier($0.items[0], $1.items[0]) }
    }
}

// 그룹은 적용 작업 단위입니다. 원문은 여러 그룹의 입력이 될 수 있으므로
// 원문에 단일 그룹 ID를 강제하지 않고 번역본의 선택형 출처 ID로 연결합니다.
struct SubtitleTranslationGroup: Identifiable, Equatable {
    let id: UUID
    let members: [CanvasOverlay]

    var languages: [String] { Set(members.compactMap(\.subtitleLanguage).filter { !$0.isEmpty }).sorted() }
    var anyLocked: Bool { members.contains { $0.locked == true } }
    var allLocked: Bool { members.allSatisfy { $0.locked == true } }
    var allHidden: Bool { members.allSatisfy { $0.hidden == true } }

    // 명시적인 그룹 내보내기는 숨김 여부와 무관하게 해당 그룹만 내보냅니다.
    func exportCues(duration: Double) -> [SubtitleCue] {
        guard duration.isFinite, duration > 0 else { return [] }
        return members.compactMap { item in
            guard let text = item.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let interval = item.interval(duration: duration)
            guard interval.upperBound > interval.lowerBound else { return nil }
            return SubtitleCue(start: interval.lowerBound, end: interval.upperBound, text: text)
        }
    }

    static func groups(_ items: [CanvasOverlay], duration: Double) -> [Self] {
        let pairs = items.compactMap { item -> (UUID, CanvasOverlay)? in
            // 이전 버전은 일반 텍스트 번역본에 role을 기록하지 않았습니다.
            guard let group = item.subtitleTranslationGroup, item.text != nil,
                  item.subtitleRole != "source", item.subtitleRole != "caption" else { return nil }
            return (group, item)
        }
        func earlier(_ a: CanvasOverlay, _ b: CanvasOverlay) -> Bool {
            let x = a.interval(duration: duration).lowerBound, y = b.interval(duration: duration).lowerBound
            return x == y ? a.id.uuidString < b.id.uuidString : x < y
        }
        return Dictionary(grouping: pairs, by: { $0.0 }).map { entry in
            Self(id: entry.key, members: entry.value.map { $0.1 }.sorted(by: earlier))
        }.sorted { earlier($0.members[0], $1.members[0]) }
    }

    // 정확한 ID 연결과 1:1 원문이 모두 존재하는 경우에만 제자리 재번역합니다.
    // 분할/복제·삭제·과거 그룹은 추정하지 않고 일반 번역/수동 수정으로 남겨 둡니다.
    func retranslationSources(in items: [CanvasOverlay], duration: Double) -> [CanvasOverlay]? {
        guard !anyLocked, !members.contains(where: { $0.hidden == true }),
              Set(items.map(\.id)).count == items.count else { return nil }
        let lookup = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let memberIDs = Set(members.map(\.id))
        let sources = members.compactMap { member -> CanvasOverlay? in
            guard let source = member.subtitleTranslationSourceID, !memberIDs.contains(source) else { return nil }
            guard let original = lookup[source],
                  original.interval(duration: duration) == member.interval(duration: duration) else { return nil }
            return original
        }
        guard !sources.isEmpty, sources.count == members.count, Set(sources.map(\.id)).count == sources.count,
              SubtitleTranslationPolicy.eligible(sources).count == sources.count else { return nil }
        return sources
    }
}

enum SubtitleGroupAction: Equatable {
    case visibility(hidden: Bool)
    case lock(locked: Bool)
    case ungroup
    case delete
}

enum SubtitleGroupPolicy {
    static func applying(_ action: SubtitleGroupAction, group: SubtitleTranslationGroup,
                         to current: [CanvasOverlay], duration: Double) -> [CanvasOverlay]? {
        guard !group.members.isEmpty, Set(current.map(\.id)).count == current.count,
              SubtitleTranslationGroup.groups(current, duration: duration).first(where: { $0.id == group.id }) == group else { return nil }
        switch action {
        case .lock: break
        default: guard !group.anyLocked else { return nil }
        }
        let ids = Set(group.members.map(\.id))
        if action == .delete { return current.filter { !ids.contains($0.id) } }
        return current.map { member in
            guard ids.contains(member.id) else { return member }
            var copy = member
            switch action {
            case .visibility(let hidden): if (copy.hidden == true) != hidden { copy.hidden = hidden }
            case .lock(let locked): if (copy.locked == true) != locked { copy.locked = locked }
            case .ungroup: copy.subtitleTranslationGroup = nil
            case .delete: break
            }
            return copy
        }
    }

    static func replacing(group: SubtitleTranslationGroup, original: [CanvasOverlay], translated: [String],
                          language: String, in current: [CanvasOverlay], duration: Double) -> [CanvasOverlay]? {
        guard !language.isEmpty,
              SubtitleTranslationGroup.groups(current, duration: duration).first(where: { $0.id == group.id }) == group,
              let sources = group.retranslationSources(in: current, duration: duration),
              Set(sources.map(\.id)) == Set(original.map(\.id)),
              SubtitleTranslationPolicy.validResults(original: original, translated: translated, current: current) else { return nil }
        let values = Dictionary(uniqueKeysWithValues: zip(original.map(\.id), translated))
        let ids = Set(group.members.map(\.id))
        return current.map { member in
            guard ids.contains(member.id), let source = member.subtitleTranslationSourceID, let value = values[source] else { return member }
            var copy = member
            copy.text = value; copy.subtitleLanguage = language
            // Existing explicit user wrapping choices are retained once the translation layout has been set.
            if copy.effectiveTextDesign.fitExplicitLines == nil {
                var design = copy.effectiveTextDesign
                design.wrapping = "none"; design.fitExplicitLines = true
                copy.textDesign = design
            }
            return copy
        }
    }
}

enum SubtitleLineLayout {
    static func lines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
    }
    static func singleLine(_ text: String) -> String {
        lines(text).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}
