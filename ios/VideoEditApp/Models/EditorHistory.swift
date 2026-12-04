import Foundation
import CoreMedia
import AVFoundation

// 프로젝트 목록과 화면 이동에는 UUID 기반 동일성이 필요하지만,
// 편집 화면은 같은 프로젝트의 내용 변경도 새로운 상태로 인식해야 합니다.
struct EditorProjectState: Equatable {
    let project: EditProject
    let mainClipIndex: MainClipTimeIndex
    let mainKeyTimes: [UUID: [Double]]
    let overlayIndex: FrameIntervalIndex<CanvasOverlay>
    let pipIndex: FrameIntervalIndex<Int>
    let overlayByID: [UUID: CanvasOverlay]
    let pipByID: [UUID: VideoLayer]
    let overlayKeyTimes: [UUID: [Double]]
    let pipKeyTimes: [UUID: [Double]]
    let mediaMetadataKey: String
    private let revision = UUID()

    init(project: EditProject, previous: EditorProjectState? = nil) {
        self.project = project
        if let previous, previous.project.clips == project.clips {
            mainClipIndex = previous.mainClipIndex
            mainKeyTimes = previous.mainKeyTimes
        } else {
            let index = MainClipTimeIndex(clips: project.clips)
            mainClipIndex = index
            mainKeyTimes = Dictionary(project.clips.compactMap { clip -> (UUID, [Double])? in
                guard clip.mainMotion != nil, let start = index.start(of: clip.id) else { return nil }
                return (clip.id, TimelineVisualKeyTimes.main(clip, start: start))
            }, uniquingKeysWith: { first, _ in first })
        }
        let duration = mainClipIndex.duration
        let overlays = project.canvasOverlays
        let layers = project.videoLayers ?? []
        if let previous, previous.mainClipIndex.duration == duration,
           previous.project.canvasOverlays == overlays {
            overlayIndex = previous.overlayIndex
            overlayByID = previous.overlayByID
            overlayKeyTimes = previous.overlayKeyTimes
        } else {
            overlayByID = Dictionary(overlays.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            overlayKeyTimes = Dictionary(overlays.map { ($0.id, TimelineVisualKeyTimes.overlay($0, projectDuration: duration)) },
                                         uniquingKeysWith: { first, _ in first })
            overlayIndex = FrameIntervalIndex(overlays) {
                let range = $0.interval(duration: duration)
                return (range.lowerBound, range.upperBound)
            }
        }
        if let previous, previous.mainClipIndex.duration == duration,
           previous.project.videoLayers == project.videoLayers {
            pipIndex = previous.pipIndex
            pipByID = previous.pipByID
            pipKeyTimes = previous.pipKeyTimes
        } else {
            pipByID = Dictionary(layers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            pipKeyTimes = Dictionary(layers.map { ($0.id, TimelineVisualKeyTimes.pip($0, projectDuration: duration)) },
                                     uniquingKeysWith: { first, _ in first })
            pipIndex = FrameIntervalIndex(Array(layers.indices)) {
                let layer = layers[$0]
                return (layer.start, layer.start + layer.clip.duration)
            }
        }
        let video = layers.map { $0.id.uuidString + $0.clip.fileName }
        let audio = project.clips.map(\.fileName) + (project.cues ?? []).map(\.file) + [project.musicFile].compactMap { $0 }
        mediaMetadataKey = project.id.uuidString + "|" + Set(video + audio).sorted().joined(separator: "|")
    }

    // 끝 정지 프레임은 이전 내부 구간이 아니라 프로젝트 종료까지 이어지는 오버레이만 표시합니다.
    func overlays(at time: Double) -> [CanvasOverlay] {
        let duration = mainClipIndex.duration
        let sample = time == duration && duration > 0 ? duration.nextDown : time
        return overlayIndex.at(sample).filter { $0.hidden != true && $0.isVisible(at: time, duration: duration) }
    }

    static func == (lhs: EditorProjectState, rhs: EditorProjectState) -> Bool {
        lhs.revision == rhs.revision
    }
}

struct EditorSnapshot: Codable, Equatable {
    var clips: [EditClip]
    var canvas: String? = nil
    var titleOverlay: String? = nil
    var sparkleOverlay: Bool? = nil
    var cues: [AudioCue]? = nil
    var musicStart: Double? = nil
    var musicFile: String? = nil
    var overlays: [CanvasOverlay]? = nil
    var videoLayers: [VideoLayer]? = nil
    var timelineTrackOrder: [String]? = nil
    var timelineTrackNames: [String: String]? = nil
    var recentTemplateID: String? = nil
    var name: String
}

// 저장된 전후 스냅샷에서 작업 종류를 판정합니다. 기존 이력 JSON 형식은 변경하지 않습니다.
enum EditorOperationFeedback {
    struct EffectChange: Equatable {
        let subject: String
        let verb: String
        var action: String { "\(subject) \(verb)" }
        var appliedMessage: String { "\(subject)를 \(verb)했습니다." } // l10n-ignore: 레거시 회귀용 한국어 메시지; UI는 localizedAppliedMessage 사용

        // 기존 의미 판정과 한국어 회귀 테스트용 값은 유지하고 표시 단계만 번역합니다.
        private func localizedSubject(language: String?) -> String {
            let translated = FrameLocalization.text(subject, language: language)
            if translated != subject { return translated }
            let delimiter = " 효과" // l10n-ignore: 기존 내부 작업 분류 문자열 접미사
            guard subject.hasSuffix(delimiter) else { return translated }
            let name = String(subject.dropLast(delimiter.count))
            return FrameLocalization.format("%@ 효과", FrameLocalization.text(name, language: language), language: language)
        }
        func localizedAction(language: String? = nil) -> String {
            let key: String
            switch verb {
            case "적용": key = "%@ 적용"
            case "삭제": key = "%@ 삭제"
            default: key = "%@ 조절"
            }
            return FrameLocalization.format(key, localizedSubject(language: language), language: language)
        }
        func localizedAppliedMessage(language: String? = nil) -> String {
            let key: String
            switch verb {
            case "적용": key = "%@를 적용했습니다."
            case "삭제": key = "%@를 삭제했습니다."
            default: key = "%@를 조절했습니다."
            }
            return FrameLocalization.format(key, localizedSubject(language: language), language: language)
        }

    }

    private struct EffectValue: Equatable {
        let kind: String
        let start: Double
        let end: Double
        let intensity: Double
    }

    private static func effects(_ clip: EditClip) -> [EffectValue] {
        // allEffects의 레거시 임시 UUID가 바뀌어도 동일 효과는 같은 것으로 비교합니다.
        clip.allEffects.map { EffectValue(kind: $0.kind, start: $0.start, end: $0.end, intensity: $0.intensity) }
    }

    static func effectChange(before: [EditClip], after: [EditClip]) -> EffectChange? {
        let oldByID = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changedKinds: Set<String> = []
        var increased = false, decreased = false, adjusted = false, fadeChanged = false
        for clip in after {
            guard let old = oldByID[clip.id] else { continue }
            let prior = effects(old), next = effects(clip)
            for kind in Set(prior.map(\.kind) + next.map(\.kind)) {
                let a = prior.filter { $0.kind == kind }, b = next.filter { $0.kind == kind }
                guard a != b else { continue }
                changedKinds.insert(kind)
                if a.count < b.count { increased = true }
                else if a.count > b.count { decreased = true }
                else { adjusted = true }
            }
            if (old.fadeIn == true) != (clip.fadeIn == true) {
                fadeChanged = true
                if clip.fadeIn == true { increased = true } else { decreased = true }
            }
        }
        guard !changedKinds.isEmpty || fadeChanged else { return nil }
        let subject: String
        if changedKinds.isEmpty { subject = "페이드 효과" }
        else if changedKinds.count == 1, !fadeChanged, let kind = changedKinds.first,
                let entry = VideoEffectCatalog.byID[kind] { subject = entry.title + " 효과" } // l10n-ignore: 내부 작업 분류 및 비교 문자열
        else { subject = "영상 효과" }
        let verb = increased && !decreased && !adjusted ? "적용"
            : decreased && !increased && !adjusted ? "삭제"
            : "조절"
        return EffectChange(subject: subject, verb: verb)
    }

    static func action(before: EditorSnapshot, after: EditorSnapshot) -> String {
        if before.recentTemplateID != after.recentTemplateID { return "템플릿 변경" }
        if before.name != after.name { return "프로젝트 이름 변경" }
        if before.timelineTrackNames != after.timelineTrackNames { return "트랙 이름 변경" }
        let old = before.clips, new = after.clips
        let oldIDs = Set(old.map(\.id)), newIDs = Set(new.map(\.id))
        let pairs = paired(old, new)
        if oldIDs != newIDs {
            let additions = new.filter { !oldIDs.contains($0.id) }
            if additions.contains(where: { added in added.derivedEditLabel == "정지 프레임" && !old.contains(where: { $0.fileName == added.fileName }) }) {
                return "정지 프레임 생성"
            }
            if new.count > old.count {
                // 분할은 기존 클립의 끝과 새 클립의 시작이 이어집니다.
                if additions.contains(where: { added in
                    pairs.contains { pair in pair.0.fileName == added.fileName && pair.1.end == added.start
                        && pair.0.end == added.end && pair.0.end != pair.1.end }
                }) { return "영상 분할" }
                if additions.count == 1, let added = additions.first,
                   old.contains(where: { $0.fileName == added.fileName && $0.start == added.start && $0.end == added.end && $0.speed == added.speed }) {
                    return "영상 복제"
                }
                return "미디어 추가"
            }
            if new.count < old.count { return "영상 삭제" }
            return "영상 편집"
        }
        if old.map(\.id) != new.map(\.id) { return "영상 순서 변경" }
        if let changed = pairs.first(where: { $0.0.fileName != $0.1.fileName }) {
            if let title = changed.1.derivedEditLabel { return title }
            return "영상 교체"
        }
        for pair in pairs where pair.0.originalAudioDetached != pair.1.originalAudioDetached {
            return pair.1.originalAudioDetached == true ? "원본 오디오 연결 해제" : "원본 오디오 재연결"
        }
        if pairs.contains(where: { $0.0.speed != $0.1.speed }) { return "영상 속도 변경" }
        if pairs.contains(where: { $0.0.start != $0.1.start || $0.0.end != $0.1.end }) { return "영상 길이 조절" }
        if let effect = effectChange(before: old, after: new) { return effect.action }
        if pairs.contains(where: { $0.0.transitionOut != $0.1.transitionOut || $0.0.transitionTarget != $0.1.transitionTarget ||
            $0.0.transitionDuration != $0.1.transitionDuration || $0.0.transitionBefore != $0.1.transitionBefore || $0.0.transitionAfter != $0.1.transitionAfter }) { return "화면 전환 편집" }
        if pairs.contains(where: { ClipColorGrade($0.0) != ClipColorGrade($0.1) }) { return "필터·색상 보정" }
        if pairs.contains(where: { $0.0.crop != $0.1.crop }) { return "영상 크롭" }
        if pairs.contains(where: { $0.0.rotationDegrees != $0.1.rotationDegrees || $0.0.mirrored != $0.1.mirrored }) { return "영상 회전·반전" }
        if pairs.contains(where: { $0.0.mainMotion != $0.1.mainMotion || $0.0.mainPanRange != $0.1.mainPanRange }) { return "키프레임 편집" }
        if pairs.contains(where: { $0.0.advancedMask != $0.1.advancedMask }) { return "마스크 편집" }
        if pairs.contains(where: { $0.0.advancedChroma != $0.1.advancedChroma }) { return "크로마키 편집" }
        if pairs.contains(where: { $0.0.automaticCutout != $0.1.automaticCutout }) { return "배경 제거" }
        if before.canvas != after.canvas { return "캔버스 비율 변경" }
        if pairs.contains(where: { $0.0.originalAudioSettings != $0.1.originalAudioSettings || $0.0.volume != $0.1.volume }) { return "원본 오디오 편집" }
        if pairs.contains(where: { $0.0.backdrop != $0.1.backdrop || $0.0.backgroundFile != $0.1.backgroundFile ||
            $0.0.canvasScale != $0.1.canvasScale || $0.0.canvasFill != $0.1.canvasFill || $0.0.alignment != $0.1.alignment ||
            $0.0.canvasX != $0.1.canvasX || $0.0.canvasY != $0.1.canvasY || $0.0.canvasCenterX != $0.1.canvasCenterX || $0.0.canvasCenterY != $0.1.canvasCenterY }) { return "캔버스 편집" }
        let oldCues = before.cues ?? [], newCues = after.cues ?? []
        if oldCues != newCues {
            let audioPairs = paired(oldCues, newCues)
            if newCues.count > oldCues.count {
                let added = newCues.filter { cue in !oldCues.contains(where: { $0.id == cue.id }) }
                if added.count == 1, let item = added.first {
                    if audioPairs.contains(where: { $0.0.file == item.file && $0.0.length != $0.1.length }) {
                        return "오디오 분할"
                    }
                    if oldCues.contains(where: { $0.laneID == item.laneID && $0.file == item.file &&
                        $0.sourceStart == item.sourceStart && $0.speed == item.speed }) {
                        return "오디오 복제"
                    }
                }
                return "오디오 추가"
            }
            if newCues.count < oldCues.count { return "오디오 삭제" }
            if audioPairs.contains(where: { $0.0.speed != $0.1.speed }) { return "오디오 속도 변경" }
            if audioPairs.contains(where: { $0.0.fadeInDuration != $0.1.fadeInDuration || $0.0.fadeOutDuration != $0.1.fadeOutDuration }) { return "오디오 페이드 조절" }
            if audioPairs.contains(where: { $0.0.volume != $0.1.volume || $0.0.muted != $0.1.muted || $0.0.volumePoints != $0.1.volumePoints }) { return "오디오 음량 조절" }
            if audioPairs.contains(where: { $0.0.sourceStart != $0.1.sourceStart || $0.0.length != $0.1.length }) { return "오디오 길이 조절" }
            if audioPairs.contains(where: { $0.0.start != $0.1.start }) { return "오디오 위치 이동" }
            return "오디오 편집"
        }
        if before.musicFile != after.musicFile || before.musicStart != after.musicStart { return "음악 편집" }
        let oldOverlays = before.overlays ?? [], newOverlays = after.overlays ?? []
        if oldOverlays != newOverlays {
            let oldText = oldOverlays.filter { $0.text != nil }, newText = newOverlays.filter { $0.text != nil }
            let oldSticker = oldOverlays.filter { $0.text == nil }, newSticker = newOverlays.filter { $0.text == nil }
            if oldText != newText && oldSticker != newSticker { return "오버레이 편집" }
            let isText = oldText != newText
            let a = isText ? oldText : oldSticker, b = isText ? newText : newSticker
            let name = isText ? "텍스트" : "스티커"
            if a.count < b.count { return name + " 추가" } // l10n-ignore: 내부 작업 분류 및 비교 문자열
            if a.count > b.count { return name + " 삭제" } // l10n-ignore: 내부 작업 분류 및 비교 문자열
            let changes = paired(a, b)
            if changes.contains(where: { $0.0.visibleFrom != $0.1.visibleFrom || $0.0.visibleUntil != $0.1.visibleUntil }) { return name + " 표시 구간 변경" } // l10n-ignore: 내부 작업 분류 및 비교 문자열
            if changes.contains(where: { $0.0.x != $0.1.x || $0.0.y != $0.1.y }) { return name + " 위치 이동" } // l10n-ignore: 내부 작업 분류 및 비교 문자열
            return name + " 편집" // l10n-ignore: 내부 작업 분류 및 비교 문자열
        }
        if before.videoLayers != after.videoLayers {
            let a = before.videoLayers ?? [], b = after.videoLayers ?? []
            if a.count < b.count { return "영상 레이어 추가" }
            if a.count > b.count { return "영상 레이어 삭제" }
            return "영상 레이어 편집"
        }
        if before.timelineTrackOrder != after.timelineTrackOrder { return "트랙 순서 변경" }
        if before.titleOverlay != after.titleOverlay { return "텍스트 편집" }
        if before.sparkleOverlay != after.sparkleOverlay { return "스티커 편집" }
        if old != new { return "영상 편집" }
        return "편집 변경"
    }

    private static func paired<T: Identifiable>(_ before: [T], _ after: [T]) -> [(T, T)] {
        let previous = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return after.compactMap { item in previous[item.id].map { ($0, item) } }
    }

    static func localizedHistoryMessage(before: EditorSnapshot, after: EditorSnapshot, undo: Bool,
                                        language: String? = nil) -> String {
        guard before != after else {
            return FrameLocalization.text(undo ? "되돌릴 변경 사항이 없습니다." : "다시 실행할 변경 사항이 없습니다.",
                                          language: language)
        }
        let name = action(before: before, after: after)
        let localized: String
        if let effect = effectChange(before: before.clips, after: after.clips), effect.action == name {
            localized = effect.localizedAction(language: language)
        } else {
            localized = FrameLocalization.text(name, language: language)
        }
        return FrameLocalization.format(undo ? "%@ 작업을 되돌렸습니다." : "%@ 작업을 다시 실행했습니다.",
                                        localized, language: language)
    }

    static func historyMessage(before: EditorSnapshot, after: EditorSnapshot, undo: Bool) -> String {
        guard before != after else { return undo ? "되돌릴 변경 사항이 없습니다." : "다시 실행할 변경 사항이 없습니다." }
        let name = action(before: before, after: after)
        return "\(name) 작업을 \(undo ? "되돌렸습니다." : "다시 실행했습니다.")" // l10n-ignore: 레거시 회귀용 한국어 메시지; UI는 localizedHistoryMessage 사용
    }
}

struct EditorHistory: Codable, Equatable {
    var undo: [EditorSnapshot] = []
    var redo: [EditorSnapshot] = []
    var revision: UUID? = nil
}


// 최근 사용은 프로젝트 데이터 및 Undo와 분리한 기기별 기록입니다.
enum EditorRecentUsage {
    static let key = "frame.editorRecentUsage.v1"
    enum Scope: String {
        case caption, translationSource, translationTarget, dictation, font, transition, effect
        case clipAnimation, textIn, textOut, textLoop, stickerIn, stickerOut, stickerLoop
        case motionPreset, panZoom, template
        var limit: Int {
            switch self {
            case .caption, .translationSource, .translationTarget, .dictation: 5
            default: 20
            }
        }
    }

    static func ids(_ scope: Scope, in data: Data) -> [String] {
        let stored = ((try? JSONDecoder().decode([String: [String]].self, from: data)) ?? [:])[scope.rawValue] ?? []
        var seen = Set<String>()
        return Array(stored.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(scope.limit))
    }

    static func recording(_ id: String, scope: Scope, in data: Data) -> Data {
        guard !id.isEmpty else { return data }
        var stored = (try? JSONDecoder().decode([String: [String]].self, from: data)) ?? [:]
        stored[scope.rawValue] = Array(([id] + ids(scope, in: data).filter { $0 != id }).prefix(scope.limit))
        return (try? JSONEncoder().encode(stored)) ?? data
    }

    // 삭제된 항목/기기에서 사용할 수 없는 항목을 표시하지 않습니다.
    static func ordered<T>(_ entries: [T], ids: [String], id: (T) -> String) -> [T] {
        var byID: [String: T] = [:]
        for entry in entries { byID[id(entry)] = entry }
        var seen = Set<String>()
        return ids.compactMap { seen.insert($0).inserted ? byID[$0] : nil }
    }

    static func prioritized<T>(_ entries: [T], ids: [String], id: (T) -> String) -> [T] {
        let recent = ordered(entries, ids: ids, id: id)
        let keys = Set(recent.map(id))
        return recent + entries.filter { !keys.contains(id($0)) }
    }

    @MainActor static func remember(_ id: String, scope: Scope, defaults: UserDefaults = .standard) {
        guard !id.isEmpty else { return }
        let data = defaults.data(forKey: key) ?? Data()
        guard ids(scope, in: data).first != id else { return }
        defaults.set(recording(id, scope: scope, in: data), forKey: key)
    }
}
