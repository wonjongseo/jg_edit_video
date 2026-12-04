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
        return "자막 번역은 macOS 26 이상에서 지원합니다. 일반 편집은 계속 이용할 수 있습니다."
        #else
        return "자막 번역은 iOS 18 이상에서 사용할 수 있습니다."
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


// 자동 인식 결과는 명시적인 적용 전까지 저장되지 않습니다.
struct CaptionGenerationReview: Identifiable {
    let id = UUID()
    let cues: [SubtitleCue]
    let locale: String
    let shortSegments: Bool
    let translateAfter: Bool
    let scope: Range<Double>
}

struct CaptionReviewRow: Identifiable, Equatable {
    let id: Int
    let original: SubtitleCue
    var text: String
    var included = true

    static func rows(from cues: [SubtitleCue]) -> [Self] {
        cues.enumerated().map { Self(id: $0.offset, original: $0.element, text: $0.element.text) }
    }

    static func approved(_ rows: [Self], scope: Range<Double>) -> [SubtitleCue] {
        let cues = rows.compactMap { row -> SubtitleCue? in
            let value = row.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let start = max(scope.lowerBound, row.original.start), end = min(scope.upperBound, row.original.end)
            guard row.included, !value.isEmpty, start.isFinite, end.isFinite, end > start else { return nil }
            return SubtitleCue(start: start, end: end, text: value)
        }
        return cues.sorted { $0.start < $1.start }
    }
}

enum SubtitleError: LocalizedError {
    case invalidFile
    case outsideProject
    var errorDescription: String? {
        switch self {
        case .invalidFile: FrameLocalization.text("SRT 자막 형식을 읽을 수 없습니다. UTF-8 파일과 시간 형식을 확인해 주세요.")
        case .outsideProject: FrameLocalization.text("자막이 영상 길이를 벗어납니다. 영상 범위에 맞춘 뒤 다시 가져와 주세요.")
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
    case all = "전체", selected = "선택", range = "시간 구간"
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
                         options: SubtitleTranslationOptions) -> [CanvasOverlay]? {
        guard !original.isEmpty, original.count == translated.count,
              Set(original.map(\.id)).count == original.count,
              original.allSatisfy({ current.contains($0) && $0.locked != true && $0.hidden != true }),
              translated.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return nil }
        var result = current
        let group = UUID()
        for (item, text) in zip(original, translated) {
            guard let index = result.firstIndex(where: { $0.id == item.id }) else { return nil }
            var copy = item
            copy.text = text
            copy.subtitleLanguage = options.language
            if item.subtitleRole == "caption" || item.subtitleRole == "translation" {
                copy.subtitleRole = options.keepOriginal ? "translation" : item.subtitleRole
            }
            if options.keepOriginal {
                copy.id = UUID()
                copy.subtitleTranslationGroup = group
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
}
