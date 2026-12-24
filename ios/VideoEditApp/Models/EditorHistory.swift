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
    var defaultTextPosition: ProjectTextPosition? = nil
    var name: String
}

// 저장된 전후 스냅샷에서 작업 종류를 판정합니다. 기존 이력 JSON 형식은 변경하지 않습니다.
enum EditorOperationFeedback {
    enum EffectSubject: Equatable {
        case fade, named(String), video
        func localized(language: String?) -> String {
            switch self {
            case .fade: return AppString.fadeEffect.localized(language: language)
            case .video: return AppString.videoEffects.localized(language: language)
            case .named(let key): return AppString.valueEffect.format(FrameLocalization.text(key, language: language), language: language)
            }
        }
    }
    enum EffectVerb: Equatable { case apply, remove, adjust }
    struct EffectChange: Equatable {
        let subject: EffectSubject
        let verb: EffectVerb
        var action: String { localizedAction(language: "ko") }
        var appliedMessage: String { localizedAppliedMessage(language: "ko") }

        func localizedAction(language: String? = nil) -> String {
            let key: AppString
            switch verb {
            case .apply: key = AppString.applyValue_4cbea5
            case .remove: key = AppString.deleteValue
            case .adjust: key = AppString.adjustValue
            }
            return key.format(subject.localized(language: language), language: language)
        }
        func localizedAppliedMessage(language: String? = nil) -> String {
            let key: AppString
            switch verb {
            case .apply: key = AppString.appliedValue
            case .remove: key = AppString.deletedValue
            case .adjust: key = AppString.adjustedValue
            }
            return key.format(subject.localized(language: language), language: language)
        }
    }

    enum Operation {
        case message(AppString), effect(EffectChange), unknown(String)
        func localized(language: String?) -> String {
            switch self {
            case .message(let key): return key.localized(language: language)
            case .effect(let change): return change.localizedAction(language: language)
            case .unknown(let value): return FrameLocalization.text(value, language: language)
            }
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
        let subject: EffectSubject
        if changedKinds.isEmpty { subject = .fade }
        else if changedKinds.count == 1, !fadeChanged, let kind = changedKinds.first,
                let entry = VideoEffectCatalog.byID[kind] { subject = .named(entry.title) }
        else { subject = .video }
        let verb: EffectVerb = increased && !decreased && !adjusted ? .apply
            : decreased && !increased && !adjusted ? .remove
            : .adjust
        return EffectChange(subject: subject, verb: verb)
    }

    static func operation(before: EditorSnapshot, after: EditorSnapshot) -> Operation {
        if before.recentTemplateID != after.recentTemplateID { return .message(AppString.changeTemplate) }
        if before.name != after.name { return .message(AppString.renameProject) }
        if before.timelineTrackNames != after.timelineTrackNames { return .message(AppString.renameTrack) }
        let old = before.clips, new = after.clips
        let oldIDs = Set(old.map(\.id)), newIDs = Set(new.map(\.id))
        let pairs = paired(old, new)
        if oldIDs != newIDs {
            let additions = new.filter { !oldIDs.contains($0.id) }
            if additions.contains(where: { added in added.derivedEditType == .freeze && !old.contains(where: { $0.fileName == added.fileName }) }) {
                return .message(AppString.createFreezeFrame)
            }
            if new.count > old.count {
                // 분할은 기존 클립의 끝과 새 클립의 시작이 이어집니다.
                if additions.contains(where: { added in
                    pairs.contains { pair in pair.0.fileName == added.fileName && pair.1.end == added.start
                        && pair.0.end == added.end && pair.0.end != pair.1.end }
                }) { return .message(AppString.splitVideo) }
                if additions.count == 1, let added = additions.first,
                   old.contains(where: { $0.fileName == added.fileName && $0.start == added.start && $0.end == added.end && $0.speed == added.speed }) {
                    return .message(AppString.duplicateVideo)
                }
                return .message(AppString.addMedia_43d62a)
            }
            if new.count < old.count { return .message(AppString.deleteVideo) }
            return .message(AppString.editVideo)
        }
        if old.map(\.id) != new.map(\.id) { return .message(AppString.reorderVideos) }
        if let changed = pairs.first(where: { $0.0.fileName != $0.1.fileName }) {
            if let type = changed.1.derivedEditType { return .message(type.titleKey) }; if let title = changed.1.derivedEditLabel { return .unknown(title) }
            return .message(AppString.replaceVideo)
        }
        for pair in pairs where pair.0.originalAudioDetached != pair.1.originalAudioDetached {
            return .message(pair.1.originalAudioDetached == true ? AppString.unlinkOriginalAudio : AppString.relinkOriginalAudio)
        }
        if pairs.contains(where: { $0.0.speed != $0.1.speed }) { return .message(AppString.changeVideoSpeed) }
        if pairs.contains(where: { $0.0.start != $0.1.start || $0.0.end != $0.1.end }) { return .message(AppString.adjustVideoDuration) }
        if let effect = effectChange(before: old, after: new) { return .effect(effect) }
        if pairs.contains(where: { $0.0.transitionOut != $0.1.transitionOut || $0.0.transitionTarget != $0.1.transitionTarget ||
            $0.0.transitionDuration != $0.1.transitionDuration || $0.0.transitionBefore != $0.1.transitionBefore || $0.0.transitionAfter != $0.1.transitionAfter }) { return .message(AppString.editTransition) }
        if pairs.contains(where: { ClipColorGrade($0.0) != ClipColorGrade($0.1) }) { return .message(AppString.filterAndColorCorrection) }
        if pairs.contains(where: { $0.0.crop != $0.1.crop }) { return .message(AppString.videoCrop) }
        if pairs.contains(where: { $0.0.rotationDegrees != $0.1.rotationDegrees || $0.0.mirrored != $0.1.mirrored }) { return .message(AppString.rotateOrFlipVideo) }
        if pairs.contains(where: { $0.0.mainMotion != $0.1.mainMotion || $0.0.mainPanRange != $0.1.mainPanRange }) { return .message(AppString.keyframeEditor) }
        if pairs.contains(where: { $0.0.advancedMask != $0.1.advancedMask }) { return .message(AppString.editMask) }
        if pairs.contains(where: { $0.0.advancedChroma != $0.1.advancedChroma }) { return .message(AppString.editChromaKey) }
        if pairs.contains(where: { $0.0.automaticCutout != $0.1.automaticCutout }) { return .message(AppString.removeBackground) }
        if before.canvas != after.canvas { return .message(AppString.changeCanvasRatio) }
        if pairs.contains(where: { $0.0.originalAudioSettings != $0.1.originalAudioSettings || $0.0.volume != $0.1.volume }) { return .message(AppString.editOriginalAudio) }
        if pairs.contains(where: { $0.0.backdrop != $0.1.backdrop || $0.0.backgroundFile != $0.1.backgroundFile ||
            $0.0.canvasScale != $0.1.canvasScale || $0.0.canvasFill != $0.1.canvasFill || $0.0.alignment != $0.1.alignment ||
            $0.0.canvasX != $0.1.canvasX || $0.0.canvasY != $0.1.canvasY || $0.0.canvasCenterX != $0.1.canvasCenterX || $0.0.canvasCenterY != $0.1.canvasCenterY }) { return .message(AppString.editCanvas) }
        let oldCues = before.cues ?? [], newCues = after.cues ?? []
        if oldCues != newCues {
            let audioPairs = paired(oldCues, newCues)
            if newCues.count > oldCues.count {
                let added = newCues.filter { cue in !oldCues.contains(where: { $0.id == cue.id }) }
                if added.count == 1, let item = added.first {
                    if audioPairs.contains(where: { $0.0.file == item.file && $0.0.length != $0.1.length }) {
                        return .message(AppString.splitAudio)
                    }
                    if oldCues.contains(where: { $0.laneID == item.laneID && $0.file == item.file &&
                        $0.sourceStart == item.sourceStart && $0.speed == item.speed }) {
                        return .message(AppString.duplicateAudio)
                    }
                }
                return .message(AppString.addAudio)
            }
            if newCues.count < oldCues.count { return .message(AppString.deleteAudio) }
            if audioPairs.contains(where: { $0.0.speed != $0.1.speed }) { return .message(AppString.changeAudioSpeed) }
            if audioPairs.contains(where: { $0.0.fadeInDuration != $0.1.fadeInDuration || $0.0.fadeOutDuration != $0.1.fadeOutDuration }) { return .message(AppString.adjustAudioFades) }
            if audioPairs.contains(where: { $0.0.volume != $0.1.volume || $0.0.muted != $0.1.muted || $0.0.volumePoints != $0.1.volumePoints }) { return .message(AppString.adjustAudioVolume) }
            if audioPairs.contains(where: { $0.0.sourceStart != $0.1.sourceStart || $0.0.length != $0.1.length }) { return .message(AppString.adjustAudioDuration) }
            if audioPairs.contains(where: { $0.0.start != $0.1.start }) { return .message(AppString.moveAudio) }
            return .message(AppString.editAudio)
        }
        if before.musicFile != after.musicFile || before.musicStart != after.musicStart { return .message(AppString.editMusic) }
        let oldOverlays = before.overlays ?? [], newOverlays = after.overlays ?? []
        if oldOverlays != newOverlays {
            let oldText = oldOverlays.filter { $0.text != nil }, newText = newOverlays.filter { $0.text != nil }
            let oldSticker = oldOverlays.filter { $0.text == nil }, newSticker = newOverlays.filter { $0.text == nil }
            if oldText != newText && oldSticker != newSticker { return .message(AppString.editOverlay) }
            let isText = oldText != newText
            let a = isText ? oldText : oldSticker, b = isText ? newText : newSticker
            if a.count < b.count { return .message(isText ? AppString.addText : AppString.addSticker) }
            if a.count > b.count { return .message(isText ? AppString.deleteText : AppString.deleteSticker) }
            let changes = paired(a, b)
            if changes.contains(where: { $0.0.visibleFrom != $0.1.visibleFrom || $0.0.visibleUntil != $0.1.visibleUntil }) { return .message(isText ? AppString.changeTextDisplayRange : AppString.changeStickerDisplayRange) }
            if changes.contains(where: { $0.0.x != $0.1.x || $0.0.y != $0.1.y }) { return .message(isText ? AppString.moveText : AppString.moveSticker) }
            return .message(isText ? AppString.editText_023eaa : AppString.editSticker)
        }
        if before.videoLayers != after.videoLayers {
            let a = before.videoLayers ?? [], b = after.videoLayers ?? []
            if a.count < b.count { return .message(AppString.addVideoLayer) }
            if a.count > b.count { return .message(AppString.deleteVideoLayer) }
            return .message(AppString.editVideoLayer)
        }
        if before.timelineTrackOrder != after.timelineTrackOrder { return .message(AppString.reorderTracks) }
        if before.titleOverlay != after.titleOverlay { return .message(AppString.editText_023eaa) }
        if before.sparkleOverlay != after.sparkleOverlay { return .message(AppString.editSticker) }
        if old != new { return .message(AppString.editVideo) }
        return .message(AppString.editChange)
    }

    private static func paired<T: Identifiable>(_ before: [T], _ after: [T]) -> [(T, T)] {
        let previous = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return after.compactMap { item in previous[item.id].map { ($0, item) } }
    }

    static func action(before: EditorSnapshot, after: EditorSnapshot) -> String {
        operation(before: before, after: after).localized(language: "ko")
    }

    static func localizedHistoryMessage(before: EditorSnapshot, after: EditorSnapshot, undo: Bool,
                                        language: String? = nil) -> String {
        guard before != after else {
            return (undo ? AppString.thereAreNoChangesToUndo : AppString.thereAreNoChangesToRedo).localized(language: language)
        }
        let localized = operation(before: before, after: after).localized(language: language)
        return (undo ? AppString.undidValue : AppString.redidValue).format(localized, language: language)
    }

    static func historyMessage(before: EditorSnapshot, after: EditorSnapshot, undo: Bool) -> String {
        localizedHistoryMessage(before: before, after: after, undo: undo, language: "ko")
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
        let normalized = scope == .clipAnimation ? stored.map { value in
            ClipAnimationPreset.allCases.first { $0.rawValue == value || $0.displayKey == FrameLocalization.canonicalKey(for: value) }?.rawValue ?? value
        } : stored
        return Array(normalized.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(scope.limit))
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
