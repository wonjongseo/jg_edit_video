import Foundation
import CoreMedia
import AVFoundation

struct SubtitleCue: Equatable {
    var start: Double
    var end: Double
    var text: String
}

enum SubtitleError: LocalizedError {
    case invalidFile
    case outsideProject
    var errorDescription: String? {
        switch self {
        case .invalidFile: "SRT 자막 형식을 읽을 수 없습니다. UTF-8 파일과 시간 형식을 확인해 주세요."
        case .outsideProject: "자막이 영상 길이를 벗어납니다. 영상 범위에 맞춘 뒤 다시 가져와 주세요."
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
