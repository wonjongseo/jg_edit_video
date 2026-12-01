import XCTest
import UIKit
import ImageIO
import AVFoundation
import CoreImage
@testable import VideoEditApp

final class SubtitleTests: XCTestCase {
    func testProjectTranslationLanguagesRoundTripAndLegacyCompatibility() throws {
        let legacy = EditProject(name: "legacy", clips: [])
        let legacyDecoded = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(legacy))
        XCTAssertNil(legacyDecoded.subtitleTranslationLanguages)
        var project = legacy
        project.subtitleTranslationLanguages = SubtitleTranslationLanguageSettings(sourceLanguage: "ja", targetLanguage: "ko")
        let decoded = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(decoded.subtitleTranslationLanguages, project.subtitleTranslationLanguages)
        XCTAssertNil(EditProject(name: "other", clips: []).subtitleTranslationLanguages)
    }

    func testTranslationLanguagesRestoreSelectionAndFallback() {
        let supported = ["ja", "ko", "en"]
        XCTAssertEqual(SubtitleTranslationLanguageSettings.restored(nil, supportedIdentifiers: supported),
                       SubtitleTranslationLanguageSettings(sourceLanguage: "", targetLanguage: "en"))
        let saved = SubtitleTranslationLanguageSettings(sourceLanguage: "ja", targetLanguage: "ko")
        XCTAssertEqual(SubtitleTranslationLanguageSettings.restored(saved, supportedIdentifiers: supported), saved)
        let autoDetect = SubtitleTranslationLanguageSettings(sourceLanguage: "", targetLanguage: "ja")
        XCTAssertEqual(SubtitleTranslationLanguageSettings.restored(autoDetect, supportedIdentifiers: supported), autoDetect)
        let cleared = SubtitleTranslationLanguageSettings(sourceLanguage: "ja", targetLanguage: "")
        XCTAssertEqual(SubtitleTranslationLanguageSettings.restored(cleared, supportedIdentifiers: supported), cleared)
        XCTAssertEqual(SubtitleTranslationLanguageSettings.restored(saved, supportedIdentifiers: ["en"]),
                       SubtitleTranslationLanguageSettings(sourceLanguage: "", targetLanguage: "en"))
        XCTAssertEqual(SubtitleTranslationLanguageSettings.restored(saved, supportedIdentifiers: []),
                       SubtitleTranslationLanguageSettings(sourceLanguage: "", targetLanguage: ""))
    }

    func testTranslationStyleArbitraryScaleAndColorPreservesOriginal() throws {
        var caption = CanvasOverlay(text: "원본", x: 0.5, y: 0.8, visibleFrom: 0, visibleUntil: 2)
        caption.scale = 1
        caption.textColor = "FFFFFF"
        let options = SubtitleTranslationOptions(keepOriginal: true, verticalOffset: -0.12,
            scaleMultiplier: 1.35, color: "12ABEF", language: "en")
        let result = try XCTUnwrap(SubtitleTranslationPolicy.applying(original: [caption],
            translated: ["Original"], to: [caption], options: options))
        XCTAssertEqual(result.first, caption)
        XCTAssertEqual(try XCTUnwrap(result.last).safeScale, 1.35, accuracy: 0.001)
        XCTAssertEqual(result.last?.textColor, "12ABEF")
        let unchanged = try XCTUnwrap(SubtitleTranslationPolicy.applying(original: [caption],
            translated: ["Original"], to: [caption], options: SubtitleTranslationOptions(language: "en")))
        XCTAssertEqual(unchanged.last?.scale, caption.scale)
        XCTAssertEqual(unchanged.last?.textColor, caption.textColor)
    }

    func testRepeatedTranslationAttemptsHaveIndependentIdentities() {
        let settings = SubtitleTranslationLanguageSettings(sourceLanguage: "ko", targetLanguage: "ja")
        let first = SubtitleTranslationAttempt(languages: settings)
        let second = SubtitleTranslationAttempt(languages: settings)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first.languages, second.languages)
    }

    func testTranslationTargetsExcludeGeneralTextAndRespectSelectionAndRange() {
        let caption = CanvasOverlay(text: "hello", x: 0.5, y: 0.85, visibleFrom: 1, visibleUntil: 3, subtitleRole: "caption")
        let title = CanvasOverlay(text: "Title", x: 0.5, y: 0.2, visibleFrom: 0, visibleUntil: 6)
        var locked = caption; locked.id = UUID(); locked.locked = true
        let all = [caption, title, locked]
        XCTAssertEqual(SubtitleTranslationPolicy.targets(all, scope: .all, selected: [], includeGeneralText: false, start: 0, end: 6, duration: 6), [caption])
        XCTAssertEqual(SubtitleTranslationPolicy.targets(all, scope: .selected, selected: [title.id, locked.id], includeGeneralText: false, start: 0, end: 6, duration: 6), [title])
        XCTAssertTrue(SubtitleTranslationPolicy.targets(all, scope: .range, selected: [], includeGeneralText: false, start: 3, end: 6, duration: 6).isEmpty)
        XCTAssertEqual(SubtitleTranslationPolicy.targets(all, scope: .range, selected: [], includeGeneralText: false, start: 2, end: 4, duration: 6), [caption])
    }

    func testTranslationDraftPreservesTimingOriginalAndRejectsStaleSource() throws {
        let caption = CanvasOverlay(text: "hello", x: 0.5, y: 0.85, visibleFrom: 1, visibleUntil: 3, subtitleRole: "caption")
        let options = SubtitleTranslationOptions(keepOriginal: true, verticalOffset: -0.12, scaleMultiplier: 0.8, color: "FFFFFF", language: "ko")
        let result = try XCTUnwrap(SubtitleTranslationPolicy.applying(original: [caption], translated: ["안녕"], to: [caption], options: options))
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[0], caption)
        XCTAssertNotEqual(result[1].id, caption.id)
        XCTAssertEqual(result[1].visibleFrom, caption.visibleFrom)
        XCTAssertEqual(result[1].visibleUntil, caption.visibleUntil)
        XCTAssertEqual(result[1].subtitleRole, "translation")
        XCTAssertEqual(result[1].y, 0.73, accuracy: 0.001)
        XCTAssertEqual(result[1].safeScale, 0.8, accuracy: 0.001)
        var changed = caption; changed.text = "changed"
        XCTAssertNil(SubtitleTranslationPolicy.applying(original: [caption], translated: ["안녕"], to: [changed], options: options))
        XCTAssertNil(SubtitleTranslationPolicy.applying(original: [caption], translated: [""], to: [caption], options: options))
        let replaced = try XCTUnwrap(SubtitleTranslationPolicy.applying(original: [caption], translated: ["안녕"], to: [caption], options: SubtitleTranslationOptions(keepOriginal: false, language: "ko")))
        XCTAssertEqual(replaced.first?.id, caption.id)
        XCTAssertEqual(replaced.first?.text, "안녕")
    }


    func testCaptionConditionerDoesNotAmplifySilence() {
        let silent = CaptionAudioConditioner.profile(levels: [0, 0.000001], peak: 0.000002)
        XCTAssertFalse(silent.usable)
        XCTAssertEqual(silent.gain, 1)
        XCTAssertEqual(silent.gateFloor, 0)
    }

    func testCaptionConditionerLimitsGainAndPreservesQuietSpeech() {
        let quiet = CaptionAudioConditioner.profile(levels: [0.001, 0.001, 0.02, 0.03, 0.04], peak: 0.10)
        XCTAssertTrue(quiet.usable)
        XCTAssertGreaterThan(quiet.gain, 1)
        XCTAssertLessThanOrEqual(quiet.gain, 6)
        XCTAssertLessThanOrEqual(quiet.gain * 0.10, 0.92)
        XCTAssertGreaterThan(quiet.gateFloor, 0)
        XCTAssertEqual(CaptionAudioConditioner.gateGain(level: 0, floor: quiet.gateFloor), 0.5, accuracy: 0.001)
        XCTAssertEqual(CaptionAudioConditioner.gateGain(level: 0.04, floor: quiet.gateFloor), 1, accuracy: 0.001)
        let steady = CaptionAudioConditioner.profile(levels: [0.04, 0.05, 0.05, 0.06], peak: 0.8)
        XCTAssertEqual(steady.gateFloor, 0)
        XCTAssertLessThanOrEqual(steady.gain * 0.8, 0.920001)
    }

    func testCaptionLanguageCatalogDeduplicatesEngineIdentifiers() throws {
        let rows = CaptionLanguageCatalog.entries(
            legacy: ["ko_KR", "ja_JP", "en_US", "en_GB", "zh_Hant_TW", "zh_Hans_CN", "fr_FR"],
            legacyOffline: ["ko_KR", "en_US", "en_GB", "zh_Hant_TW", "zh_Hans_CN"],
            modern: ["ko-KR", "ja-JP", "en-US"])
        XCTAssertEqual(rows.count, 7)
        let korean = try XCTUnwrap(rows.first { $0.id.lowercased() == "ko-kr" })
        XCTAssertTrue(korean.offline)
        XCTAssertEqual(korean.recognitionIdentifier, "ko-KR")
        let japanese = try XCTUnwrap(rows.first { $0.id.lowercased() == "ja-jp" })
        XCTAssertTrue(japanese.offline)
        XCTAssertTrue(rows.contains { $0.id.lowercased() == "en-gb" && $0.offline })
        XCTAssertTrue(rows.contains { $0.id.lowercased() == "en-us" && $0.offline })
        XCTAssertTrue(rows.contains { $0.id.lowercased() == "zh-hant-tw" })
        XCTAssertTrue(rows.contains { $0.id.lowercased() == "zh-hans-cn" })
        XCTAssertTrue(rows.contains { $0.id.lowercased() == "fr-fr" && !$0.offline })
    }

    func testCaptionLanguageCatalogKeepsLegacyOfflineAndModernOnlyLocales() {
        let rows = CaptionLanguageCatalog.entries(legacy: ["ja_JP", "en_US", "en-GB"],
            legacyOffline: ["ja-JP"], modern: ["it-IT"])
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows.filter(\.offline).count, 2)
        XCTAssertEqual(CaptionLanguageCatalog.canonicalIdentifier("ko_KR").lowercased(),
                       CaptionLanguageCatalog.canonicalIdentifier("ko-KR").lowercased())
    }

    func testCaptionNoSpeechIsNotARecognitionServiceFailure() {
        XCTAssertTrue(CaptionRecognitionPolicy.isNoSpeech(NSError(domain: "kAFAssistantErrorDomain", code: 1110)))
        XCTAssertFalse(CaptionRecognitionPolicy.isNoSpeech(NSError(domain: "kAFAssistantErrorDomain", code: 1101)))
        XCTAssertFalse(CaptionRecognitionPolicy.isNoSpeech(NSError(domain: "other", code: 1110)))
    }

    func testCaptionChunksPreserveSourceOffsets() {
        let chunks = CaptionRecognitionPolicy.chunks(from: 12, to: 110)
        XCTAssertEqual(chunks, [12.0..<57.0, 57.0..<102.0, 102.0..<110.0])
        XCTAssertTrue(CaptionRecognitionPolicy.chunks(from: 1, to: 1).isEmpty)
        XCTAssertTrue(CaptionRecognitionPolicy.chunks(from: .nan, to: 10).isEmpty)
    }

    func testCaptionTimingAfterSilentChunkAndSpeedChange() {
        let silent = CaptionRecognitionPolicy.cues(segments: [], sourceStart: 10, sourceEnd: 55,
            clipStart: 10, clipDuration: 30, speed: 2, cursor: 4, locale: "ko-KR")
        XCTAssertTrue(silent.isEmpty)
        let spoken = CaptionRecognitionPolicy.cues(segments: [("안녕하세요", 2, 1), ("반갑습니다", 3.1, 1)],
            sourceStart: 55, sourceEnd: 70, clipStart: 10, clipDuration: 30, speed: 2, cursor: 4, locale: "ko-KR")
        XCTAssertEqual(spoken.count, 1)
        XCTAssertEqual(spoken.first?.text, "안녕하세요 반갑습니다")
        XCTAssertEqual(spoken.first?.start ?? -1, 27.5, accuracy: 0.001)
        XCTAssertEqual(spoken.first?.end ?? -1, 28.55, accuracy: 0.001)
        let end = CaptionRecognitionPolicy.cues(segments: [("끝", 1.8, 5)], sourceStart: 68, sourceEnd: 70,
            clipStart: 10, clipDuration: 30, speed: 2, cursor: 4, locale: "ko-KR")
        XCTAssertEqual(end.first?.end ?? -1, 34, accuracy: 0.001)
    }

    func testSRTImportAndExportKeepsTimingAndMultilineText() throws {
        let input = "\u{FEFF}1\r\n00:00:01,250 --> 00:00:03,750\r\n안녕하세요\r\nHello\r\n\r\n2\r\n00:01:02,000 --> 00:01:03,500\r\n다음"
        let cues = try SubtitleCodec.parse(Data(input.utf8))
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].start, 1.25, accuracy: 0.001)
        XCTAssertEqual(cues[0].end, 3.75, accuracy: 0.001)
        XCTAssertEqual(cues[0].text, "안녕하세요\nHello")
        XCTAssertEqual(try SubtitleCodec.parse(Data(SubtitleCodec.encode(cues).utf8)), cues)
    }

    func testSRTRejectsMalformedAndReversedTimes() {
        XCTAssertThrowsError(try SubtitleCodec.parse(Data("1\n00:00:04,000 --> 00:00:03,000\n자막".utf8)))
        XCTAssertThrowsError(try SubtitleCodec.parse(Data("1\n00:00:01,000 --> broken\n자막".utf8)))
    }
    func testPeriodicBeatAndShortCaptionCandidates() throws {
        var peaks = [Float](repeating: 0.01, count: 1000)
        for i in stride(from: 25, to: 1000, by: 50) { peaks[i] = 0.85 }
        let wave = AudioWaveform(start: 0, duration: 10, peaks: peaks)
        let ranges = try XCTUnwrap(wave.smartEditRanges(clipStart: 0, clipEnd: 10, speed: 1, mode: .beats))
        XCTAssertGreaterThan(ranges.count, 5)
        XCTAssertEqual(ranges.first?.lowerBound ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(ranges.last?.upperBound ?? -1, 10, accuracy: 0.001)
        let cues = CaptionRecognitionPolicy.cues(segments: [("하나", 0, 0.4), ("둘", 0.5, 0.4)],
            sourceStart: 0, sourceEnd: 2, clipStart: 0, clipDuration: 2, speed: 1, cursor: 0, locale: "ko-KR", shortSegments: true)
        XCTAssertEqual(cues.map(\.text), ["하나", "둘"])
    }


}
