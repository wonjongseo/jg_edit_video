import Foundation
import CoreMedia
import AVFoundation

struct ProjectTextPosition: Codable, Equatable {
    let x: Double
    let y: Double

    init?(x: Double, y: Double) {
        guard x.isFinite, y.isFinite else { return nil }
        self.x = x; self.y = y
    }
}

struct EditProject: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var schemaVersion: Int = 1
    var name: String
    var createdAt: Date = .now
    var modifiedAt: Date = .now
    // 프로젝트와 실행 취소 기록이 같은 저장 시점인지 확인합니다.
    var historyRevision: UUID? = nil
    var clips: [EditClip]
    var canvas: String? = nil
    var titleOverlay: String? = nil
    var sparkleOverlay: Bool? = nil
    var cues: [AudioCue]? = nil
    var musicStart: Double? = nil
    var musicFile: String? = nil
    var overlays: [CanvasOverlay]? = nil
    var videoLayers: [VideoLayer]? = nil
    // 타임라인 표시 순서만 저장합니다. 실제 합성 레이어의 앞뒤 순서는 유지합니다.
    var timelineTrackOrder: [String]? = nil
    var timelineTrackNames: [String: String]? = nil
    // 최근 적용한 스타일의 이름 대신 안정적인 ID를 저장합니다. 기존 프로젝트는 nil입니다.
    var recentTemplateID: String? = nil
    // 번역 언어는 프로젝트별 사용자 설정으로, 오래된 프로젝트는 nil입니다.
    var subtitleTranslationLanguages: SubtitleTranslationLanguageSettings? = nil
    // Normalized canvas coordinates, independent of preview size and device.
    var defaultTextPosition: ProjectTextPosition? = nil

    func textPosition(caption: Bool = false) -> ProjectTextPosition {
        if let saved = defaultTextPosition, saved.x.isFinite, saved.y.isFinite { return saved }
        return ProjectTextPosition(x: 0.5, y: caption ? 0.85 : 0.5)!
    }

    // 메인 클립의 ID를 사용하므로 이동, 분할, 속도 변경에도 같은 오디오 행으로 유지됩니다.
    var linkedOriginalAudioCues: [AudioCue] {
        var cursor = 0.0
        var result: [AudioCue] = []
        for (index, clip) in clips.enumerated() {
            if let cue = clip.linkedOriginalCue(at: cursor, laneID: id, label: AudioCue.originalLabel(index: index + 1)) {
                result.append(cue)
            }
            cursor += clip.duration
        }
        return result
    }

    func compoundAudioExtraction(for memberID: UUID) -> AudioCue? {
        (cues ?? []).first { $0.compoundAudioSourceIDs?.contains(memberID) == true }
    }

    func canReconnectCompoundAudio(_ cue: AudioCue) -> Bool {
        guard cue.locked != true, let ids = cue.compoundAudioSourceIDs, !ids.isEmpty,
              let group = cue.compoundAudioGroupID, let original = cue.compoundAudioGroupMembers,
              compoundMembers(for: group).map(\.id) == original,
              Set(ids).count == ids.count, cues?.contains(cue) == true,
              (cues ?? []).filter({ $0.compoundAudioSourceIDs?.contains(where: { ids.contains($0) }) == true }).count == 1 else { return false }
        return ids.allSatisfy { id in
            clips.contains { $0.id == id && $0.originalAudioDetached == true && $0.originalAudioSettings?.locked != true }
        }
    }

    // 분리된 파일을 폐기해도 Undo와 원본 복구를 위해 디스크의 미디어는 유지합니다.
    mutating func reconnectCompoundAudio(_ cue: AudioCue) -> Bool {
        guard canReconnectCompoundAudio(cue), let ids = cue.compoundAudioSourceIDs else { return false }
        for i in clips.indices where ids.contains(clips[i].id) { clips[i].originalAudioDetached = nil }
        cues?.removeAll { $0.id == cue.id }
        return true
    }

    // 이전 버전의 기준 오디오는 내부 표시 키만 있었고 그룹 UUID가 없었다.
    // 출처·원본 구간·타임라인의 대응이 정확하고 후보 그룹이 하나일 때만 복원한다.
    // 조회 중 저장 데이터를 바꾸지 않으며 사용자가 기준 변경을 확정할 때 메타데이터를 함께 기록한다.
    func resolvedMulticamReferenceCues(for groupID: UUID) -> [AudioCue] {
        (cues ?? []).compactMap { cue in
            if let explicit = cue.multicamReferenceID { return explicit == groupID ? cue : nil }
            guard cue.multicamReferenceAngle == nil,
                  cue.kind == "extracted", cue.label == AppString.p1MulticamReference.rawValue,
                  cue.pitchOriginalFile == nil, cue.neuralSpeechMode == nil,
                  abs(cue.speed-1)<0.000001,
                  let length=cue.length, length.isFinite,length>0,
                  cue.start.isFinite,cue.sourceStart.isFinite else { return nil }
            var position=0.0
            var matches=Set<UUID>()
            for clip in clips {
                defer {position += clip.duration}
                guard let settings=clip.multicam, settings.angles.indices.contains(settings.active),
                      let reference=settings.angles.first,reference.file==cue.file,
                      clip.fileName==settings.angles[settings.active].file,
                      clip.originalAudioDetached==true,abs(clip.speed-1)<0.000001,
                      cue.sourceStart >= reference.start-0.001,
                      cue.sourceStart+length <= reference.end+0.001 else {continue}
                let overlap=max(position,cue.start)
                guard min(position+clip.duration,cue.start+length)-overlap>0.001 else{continue}
                let expected=reference.start+clip.start-settings.angles[settings.active].start+overlap-position
                let actual=cue.sourceStart+overlap-cue.start
                if abs(expected-actual)<0.001 {matches.insert(settings.id)}
            }
            guard matches.count==1,matches.contains(groupID) else{return nil}
            var migrated=cue
            migrated.multicamReferenceID=groupID;migrated.multicamReferenceAngle=0
            return migrated
        }
    }

    func isLinkedOriginalAudio(_ id: UUID) -> Bool {
        clips.contains { $0.id == id && $0.originalAudioDetached != true }
    }

    func audioCue(id: UUID) -> AudioCue? {
        cues?.first { $0.id == id } ?? linkedOriginalAudioCues.first { $0.id == id }
    }

    mutating func storeAudioCueSettings(_ cue: AudioCue) {
        if let index = cues?.firstIndex(where: { $0.id == cue.id }) {
            cues?[index] = cue
        } else if let index = clips.firstIndex(where: { $0.id == cue.id && $0.originalAudioDetached != true }) {
            clips[index].volume = cue.volume
            let settings = LinkedOriginalAudioSettings(cue: cue)
            clips[index].originalAudioSettings = settings.isEmpty ? nil : settings
        }
    }

    // 연결을 해제하거나 원본 소리만 삭제할 때 합성의 원본 경로를 끕니다.
    @discardableResult
    mutating func disconnectOriginalAudio(id: UUID, replacement: AudioCue? = nil) -> Bool {
        guard let index = clips.firstIndex(where: { $0.id == id && $0.originalAudioDetached != true }),
              clips[index].originalAudioSettings?.locked != true,
              replacement == nil || (replacement?.id == id && replacement?.kind == "originalDetached"),
              cues?.contains(where: { $0.id == id }) != true else { return false }
        clips[index].originalAudioDetached = true
        if let replacement { cues = (cues ?? []) + [replacement] }
        return true
    }

    // 분리/분할/복제된 오디오의 행 ID는 원래 메인 영상의 클립 ID입니다.
    func detachedOriginalAudio(for clipID: UUID) -> [AudioCue] {
        (cues ?? []).filter { $0.kind == "originalDetached" && $0.laneID == clipID }
            .sorted { lhs, rhs in
                lhs.start == rhs.start ? lhs.id.uuidString < rhs.id.uuidString : lhs.start < rhs.start
            }
    }

    func detachedOriginalOwner(for cue: AudioCue) -> UUID? {
        guard cue.kind == "originalDetached",
              clips.contains(where: { $0.id == cue.laneID && $0.originalAudioDetached == true }),
              cues?.contains(where: { $0.id == cue.id && $0.kind == "originalDetached" && $0.laneID == cue.laneID }) == true else { return nil }
        return cue.laneID
    }

    // 분리 여부와 관계없이 현재 영상의 시간/속도에 맞는 원본 소리 후보를 만듭니다.
    func originalAudioCandidate(id clipID: UUID) -> AudioCue? {
        guard let index = clips.firstIndex(where: { $0.id == clipID }) else { return nil }
        var clip = clips[index]
        clip.originalAudioDetached = nil
        let start = clips.prefix(index).reduce(0.0) { $0 + $1.duration }
        return clip.linkedOriginalCue(at: start, laneID: id, label: AudioCue.originalLabel(index: index + 1))
    }

    // 사용자 확인 후 독립 오디오를 한 번에 원본 영상에 연결합니다.
    // 파일은 삭제하지 않아 Undo/Redo에서 다시 참조할 수 있습니다.
    @discardableResult
    mutating func reconnectOriginalAudio(id clipID: UUID, preferredCueID: UUID? = nil,
                                         sourceOffset: Double? = nil) -> Bool {
        guard let index = clips.firstIndex(where: { $0.id == clipID && $0.originalAudioDetached == true }),
              originalAudioCandidate(id: clipID) != nil, compoundAudioExtraction(for: clipID) == nil else { return false }
        let related = detachedOriginalAudio(for: clipID)
        let ids = Set(related.map(\.id))
        guard !related.contains(where: { $0.locked == true }),
              cues?.contains(where: { $0.id == clipID && !ids.contains($0.id) }) != true else { return false }
        let preferred: AudioCue?
        if let preferredCueID {
            guard let cue = related.first(where: { $0.id == preferredCueID }) else { return false }
            preferred = cue
        } else {
            preferred = related.first(where: { $0.id == clipID }) ?? related.first
        }
        if var cue = preferred {
            // 음량·페이드·음소거는 유지하며, 음량 키프레임은 원본 좌표로 변환합니다.
            // 좌표를 알 수 없는 이전 음원의 키프레임은 임의 위치에 적용하지 않습니다.
            if let offset = cue.originalAudioSourceOffset ?? sourceOffset, offset.isFinite {
                cue.volumePoints = cue.volumePoints?.compactMap { point in
                    let time = point.sourceTime - offset
                    guard time.isFinite else { return nil }
                    return AudioVolumePoint(sourceTime: time, value: point.value)
                }
                cue.balancePoints = cue.balancePoints?.compactMap { point in
                    let time = point.sourceTime-offset
                    return time.isFinite ? AudioBalancePoint(sourceTime:time,value:point.value) : nil
                }
            } else {
                cue.volumePoints = nil
                cue.balancePoints = nil
            }
            clips[index].volume = cue.volume
            let settings = LinkedOriginalAudioSettings(cue: cue)
            clips[index].originalAudioSettings = settings.isEmpty ? nil : settings
        }
        clips[index].originalAudioDetached = nil
        if !ids.isEmpty { cues?.removeAll { ids.contains($0.id) } }
        return true
    }

    var canvasOverlays: [CanvasOverlay] {
        if let overlays { return overlays }
        var legacy: [CanvasOverlay] = []
        if let titleOverlay, !titleOverlay.isEmpty { legacy.append(CanvasOverlay(text: titleOverlay, x: 0.5, y: 0.87)) }
        if sparkleOverlay == true { legacy.append(CanvasOverlay(text: nil, x: 0.82, y: 0.17)) }
        return legacy
    }

    // 삭제 구간 이후에 시작하는 레이어는 메인 영상과 같은 시간만큼 당깁니다.
    mutating func shiftLayers(afterRemoving range: Range<Double>, audioSourceEnds: [String: Double] = [:], audioSourceStarts: [String: Double] = [:]) {
        let length = max(0, range.upperBound - range.lowerBound)
        guard length > 0 else { return }
        if let file = musicFile, let sourceEnd = audioSourceEnds[file] {
            let sourceStart = audioSourceStarts[file] ?? 0
            let start = musicStart ?? 0
            let duration = sourceEnd - sourceStart
            if duration.isFinite, duration > 0, start < range.upperBound, start + duration > range.lowerBound {
                let cue = AudioCue(file: file, label: AppString.backgroundMusic.rawValue, start: start, sourceStart: sourceStart, length: duration, volume: 0.25, kind: "music")
                cues = (cues ?? []) + [cue]
                musicFile = nil
                musicStart = nil
            }
        }
        if let cues {
            self.cues = cues.flatMap { cue -> [AudioCue] in
                guard cue.locked != true, cue.kind != "originalDetached" else { return [cue] }
                guard cue.speed.isFinite, cue.speed > 0 else { return [cue] }
                let sourceEnd = audioSourceEnds[cue.file] ?? cue.length.map { cue.sourceStart + $0 }
                guard let sourceEnd, sourceEnd.isFinite else { return [cue] }
                let sourceLength = min(cue.length ?? max(0, sourceEnd - cue.sourceStart), max(0, sourceEnd - cue.sourceStart))
                let end = cue.start + sourceLength / cue.speed
                guard cue.start < range.upperBound, end > range.lowerBound else { return [cue] }
                let leftEnd = min(end, range.lowerBound)
                let rightStart = max(cue.start, range.upperBound)
                var parts: [AudioCue] = []
                if leftEnd > cue.start + 0.001 {
                    var left = cue
                    left.trackID = cue.laneID
                    left.length = (leftEnd - cue.start) * cue.speed
                    left.fadeOutDuration = nil; left.fadeOutCurve = nil
                    parts.append(left)
                }
                if rightStart < end - 0.001 {
                    var right = cue
                    right.trackID = cue.laneID
                    if !parts.isEmpty { right.id = UUID() }
                    right.start = rightStart - length
                    right.sourceStart += (rightStart - cue.start) * cue.speed
                    right.length = (end - rightStart) * cue.speed
                    right.fadeInDuration = nil; right.fadeInCurve = nil
                    parts.append(right)
                }
                // 잘린 구간에 완전히 포함된 레이어는 복구할 수 있도록 보존합니다.
                return parts.isEmpty ? [cue] : parts
            }
        }
        if var videoLayers {
            let needsSplit = videoLayers.contains { layer in
                layer.locked != true && layer.start < range.lowerBound - 0.02 && layer.start + layer.clip.duration > range.upperBound + 0.02
            }
            if needsSplit {
                for index in videoLayers.indices where videoLayers[index].layoutIndex == nil {
                    videoLayers[index].layoutIndex = index
                }
            }
            var splitLayers: [VideoLayer] = []
            for index in videoLayers.indices {
                var layer = videoLayers[index]
                if layer.locked == true { splitLayers.append(layer); continue }
                let end = layer.start + layer.clip.duration
                let rate = min(10, max(0.25, layer.clip.speed))
                if layer.start < range.lowerBound - 0.02, end > range.upperBound + 0.02 {
                    let original = layer
                    let leftDuration = range.lowerBound - layer.start
                    let rightOffset = range.upperBound - layer.start
                    layer.clip.end = min(layer.clip.end, layer.clip.start + leftDuration * rate)
                    layer.sliceMotion(from: 0, to: leftDuration)
                    splitLayers.append(layer)
                    var right = original
                    right.clip.id = UUID()
                    right.clip.start += rightOffset * rate
                    right.start = range.lowerBound
                    right.sliceMotion(from: rightOffset, to: original.clip.duration)
                    splitLayers.append(right)
                    continue
                } else if layer.start < range.lowerBound, end > range.lowerBound, end <= range.upperBound {
                    let retained = range.lowerBound - layer.start
                    if retained > 0.02 {
                        layer.clip.end = min(layer.clip.end, layer.clip.start + retained * rate)
                        layer.sliceMotion(from: 0, to: retained)
                    }
                } else if layer.start >= range.lowerBound, layer.start < range.upperBound, end > range.upperBound {
                    let removed = range.upperBound - layer.start
                    let retained = end - range.upperBound
                    if retained > 0.02 {
                        layer.clip.start = min(layer.clip.end, layer.clip.start + removed * rate)
                        layer.start = range.lowerBound
                        layer.sliceMotion(from: removed, to: removed + retained)
                    }
                }
                splitLayers.append(layer)
            }
            self.videoLayers = splitLayers
        }
        if var overlays {
            for index in overlays.indices {
                guard overlays[index].locked != true else { continue }
                let start = overlays[index].visibleFrom ?? 0
                let end = overlays[index].visibleUntil ?? duration
                guard start < range.upperBound, end > range.lowerBound else { continue }
                func mapped(_ time: Double) -> Double {
                    if time <= range.lowerBound { return time }
                    if time < range.upperBound { return range.lowerBound }
                    return time - length
                }
                if overlays[index].visibleFrom != nil { overlays[index].visibleFrom = mapped(start) }
                if overlays[index].visibleUntil != nil { overlays[index].visibleUntil = mapped(end) }
                overlays[index].mapAnimationReference(mapped)
                func mapScalar(_ points: [MotionPoint]?) -> [MotionPoint]? {
                    guard let points, !points.isEmpty else { return points }
                    var result = points.filter { $0.time < range.lowerBound || $0.time > range.upperBound }
                        .map { MotionPoint(time: mapped($0.time), x: $0.x, y: $0.y, easing: $0.easing) }
                    let sample = end > range.upperBound ? range.upperBound : range.lowerBound
                    let value = MotionPoint.position(points, at: sample, fallback: .zero)
                    result = MotionPoint.setting(result, time: range.lowerBound, position: value)
                    return result
                }
                overlays[index].scaleMotion = mapScalar(overlays[index].scaleMotion)
                overlays[index].rotationMotion = mapScalar(overlays[index].rotationMotion)
                overlays[index].opacityMotion = mapScalar(overlays[index].opacityMotion)
                if var extra = overlays[index].motionExtras {
                    for channel in VisualMotionChannel.allCases { extra[channel] = mapScalar(extra[channel]) }
                    overlays[index].motionExtras = extra
                }
                if let points = overlays[index].motion, !points.isEmpty {
                    var mappedPoints = points.filter { $0.time < range.lowerBound || $0.time > range.upperBound }
                        .map { MotionPoint(time: mapped($0.time), x: $0.x, y: $0.y, easing: $0.easing) }
                    if end > range.upperBound {
                        let position = MotionPoint.position(points, at: range.upperBound, fallback: .zero)
                        mappedPoints = MotionPoint.setting(mappedPoints, time: range.lowerBound, position: position)
                    } else if start < range.lowerBound {
                        let position = MotionPoint.position(points, at: range.lowerBound, fallback: .zero)
                        mappedPoints = MotionPoint.setting(mappedPoints, time: range.lowerBound, position: position)
                    }
                    if mappedPoints.isEmpty, let last = points.last {
                        mappedPoints = [MotionPoint(time: range.lowerBound, x: last.x, y: last.y)]
                    }
                    overlays[index].motion = mappedPoints.sorted { $0.time < $1.time }
                }
            }
            self.overlays = overlays
        }
        shiftLayers(startingAt: range.upperBound, by: -length)
    }

    // 원본이 변경되지 않았을 때만 속도를 한 번 적용하고 뒤쪽 레이어를 이동합니다.
    @discardableResult
    mutating func applyMainClipSpeed(_ draft: MainClipSpeedDraft) -> Bool {
        let oldClips = clips, oldOverlays = overlays
        defer { if clips != oldClips { followDrawingFrames(from: oldClips, oldOverlays: oldOverlays) } }
        guard draft.hasChanges, draft.proposedDuration.isFinite, draft.proposedDuration > 0,
              let index = clips.firstIndex(where: { $0.id == draft.original.id }),
              clips[index] == draft.original else { return false }
        let boundary = clips.prefix(index).reduce(0.0) { $0 + $1.duration } + draft.originalDuration
        clips[index] = draft.renderedClip()
        shiftLayers(startingAt: boundary, by: clips[index].duration - draft.originalDuration)
        return true
    }

    // 원본은 그대로 참조하고 편집 식별자만 새로 만듭니다.
    // 원래 다음 클립으로 가던 전환은 복제본 뒤의 실제 경계로 이동합니다.
    // 재생 위치가 클립 내부이면 해당 클립 앞의 경계를 사용합니다. 원본을 자동 분할하지 않습니다.
    func mainMediaInsertionIndex(at time: Double) -> Int {
        guard time.isFinite else { return clips.count }
        if time <= 0.000001 { return 0 }
        var cursor = 0.0
        for (index, clip) in clips.enumerated() {
            cursor += clip.duration
            if time < cursor - 0.000001 { return index }
            if abs(time - cursor) <= 0.000001 { return index + 1 }
        }
        return clips.count
    }

    // 삽입 경계 뒤의 연결 레이어를 기존 리플 정책에 따라 이동합니다.
    // 기존 전환은 기존 오른쪽 클립 앞 경계로 옮기고 새 미디어 사이에 임의로 적용하지 않습니다.
    @discardableResult
    mutating func insertMainMedia(_ imported: [EditClip], before rightID: UUID?, internalGroup: UUID? = nil) -> Double? {
        let oldClips = clips, oldOverlays = overlays
        defer { if clips != oldClips { followDrawingFrames(from: oldClips, oldOverlays: oldOverlays) } }
        guard !imported.isEmpty, imported.allSatisfy({ $0.duration.isFinite && $0.duration > 0 }) else { return nil }
        let index: Int
        if let rightID {
            guard let found = clips.firstIndex(where: { $0.id == rightID }) else { return nil }
            index = found
        } else { index = clips.count }
        let leftGroup = index > 0 ? clips[index - 1].compoundGroupID : nil
        let rightGroup = index < clips.count ? clips[index].compoundGroupID : nil
        if let internalGroup {
            guard leftGroup == internalGroup || rightGroup == internalGroup else { return nil }
        } else if let leftGroup, leftGroup == rightGroup { return nil }
        let boundary = clips.prefix(index).reduce(0.0) { $0 + $1.duration }
        var newClips = imported
        if let internalGroup {
            let member = compoundMembers(for: internalGroup).first
            let style = member?.compoundAppearance
            for i in newClips.indices {
                newClips[i].compoundGroupID = internalGroup
                newClips[i].compoundAppearance = style
                newClips[i].compoundAudioGain = member?.compoundAudioGain
                newClips[i].compoundAudioMuted = member?.compoundAudioMuted
                newClips[i].compoundPlaybackRate = member?.compoundPlaybackRate
                var draft = MainClipSpeedDraft(clip: newClips[i])
                draft.selectRate(newClips[i].speed * (member?.groupRate ?? 1))
                newClips[i] = draft.renderedClip()
            }
        }
        if index > 0, index < clips.count {
            let left = clips[index - 1]
            let right = clips[index]
            if TransitionTiming.raw(left: left, right: right) != nil {
                let last = newClips.count - 1
                newClips[last].transitionOut = left.transitionOut
                newClips[last].transitionTarget = right.id
                newClips[last].transitionDuration = left.transitionDuration
                newClips[last].transitionBefore = left.transitionBefore
                newClips[last].transitionAfter = left.transitionAfter
            }
            clips[index - 1].transitionOut = nil
            clips[index - 1].transitionTarget = nil
            clips[index - 1].transitionDuration = nil
            clips[index - 1].transitionBefore = nil
            clips[index - 1].transitionAfter = nil
        }
        if index < clips.count {
            shiftLayers(startingAt: boundary, by: newClips.reduce(0.0) { $0 + $1.duration })
        }
        clips.insert(contentsOf: newClips, at: index)
        return boundary
    }

    mutating func duplicateMainClip(id: UUID) -> EditClip? {
        let oldClips = clips, oldOverlays = overlays
        defer { if clips != oldClips { followDrawingFrames(from: oldClips, oldOverlays: oldOverlays) } }
        guard let index = clips.firstIndex(where: { $0.id == id }),
              clips[index].duration.isFinite, clips[index].duration > 0 else { return nil }
        let original = clips[index]
        var copy = original
        copy.id = UUID()
        copy.additionalEffects = original.additionalEffects?.map { effect in
            var value = effect
            value.id = UUID()
            return value
        }
        func clearTransition(_ clip: inout EditClip) {
            clip.transitionOut = nil; clip.transitionTarget = nil
            clip.transitionDuration = nil; clip.transitionBefore = nil; clip.transitionAfter = nil
        }
        if index + 1 >= clips.count || TransitionTiming.raw(left: original, right: clips[index + 1]) == nil {
            clearTransition(&copy)
        }
        clearTransition(&clips[index])
        let boundary = clips.prefix(index + 1).reduce(0.0) { $0 + $1.duration }
        shiftLayers(startingAt: boundary, by: copy.duration)
        clips.insert(copy, at: index + 1)
        return copy
    }

    // 사진의 논리 길이만 변경합니다. 기존 파일과 모든 레이어 소스는 그대로 유지합니다.
    // 구형 사진의 변환은 사용자 확인과 실제 트랙 검증을 마친 호출자에게만 허용합니다.
    mutating func setPhotoDuration(id: UUID, seconds: Double, confirmedLegacyPhoto: Bool = false) -> Bool {
        let oldClips = clips, oldOverlays = overlays
        defer { if clips != oldClips { followDrawingFrames(from: oldClips, oldOverlays: oldOverlays) } }
        func editedPhoto(_ original: EditClip, duration: Double) -> EditClip? {
            guard original.isStillImage || (confirmedLegacyPhoto && original.stillImage == nil) else { return nil }
            var photo = original
            photo.stillImage = true
            guard let edited = photo.settingPhotoDuration(duration), edited != original else { return nil }
            return edited
        }
        if let index = clips.firstIndex(where: { $0.id == id }) {
            let original = clips[index]
            guard let edited = editedPhoto(original, duration: seconds) else { return false }
            let boundary = clips.prefix(index + 1).reduce(0.0) { $0 + $1.duration }
            clips[index] = edited
            shiftLayers(startingAt: boundary, by: edited.duration - original.duration)
            return true
        }
        if let index = videoLayers?.firstIndex(where: { $0.id == id }), let layer = videoLayers?[index] {
            let remaining = duration - layer.start
            guard layer.locked != true, layer.hidden != true, seconds.isFinite,
                  remaining >= 0.1, seconds <= remaining + 0.000001,
                  let edited = editedPhoto(layer.clip, duration: min(seconds, remaining)) else { return false }
            videoLayers?[index].clip = edited
            return true
        }
        return false
    }

    // 편집 경계 뒤에 시작하는 레이어의 영상과의 상대 위치를 유지합니다.
    mutating func shiftLayers(startingAt boundary: Double, by delta: Double) {
        guard boundary.isFinite, delta.isFinite, abs(delta) > 0.000001 else { return }
        if let start = musicStart, start >= boundary { musicStart = max(0, start + delta) }
        if var cues {
            for index in cues.indices where cues[index].locked != true && cues[index].kind != "originalDetached" && cues[index].start >= boundary {
                cues[index].start = max(0, cues[index].start + delta)
            }
            self.cues = cues
        }
        if var videoLayers {
            for index in videoLayers.indices where videoLayers[index].locked != true && videoLayers[index].start >= boundary {
                videoLayers[index].start = max(0, videoLayers[index].start + delta)
            }
            self.videoLayers = videoLayers
        }
        if var overlays {
            for index in overlays.indices {
                guard overlays[index].locked != true else { continue }
                guard let start = overlays[index].visibleFrom, start >= boundary else { continue }
                overlays[index].visibleFrom = max(0, start + delta)
                if let end = overlays[index].visibleUntil { overlays[index].visibleUntil = max(0, end + delta) }
                overlays[index].mapAnimationReference { $0 + delta }
                if let points = overlays[index].motion {
                    overlays[index].motion = points.map { MotionPoint(time: max(0, $0.time + delta), x: $0.x, y: $0.y, easing: $0.easing) }
                }
                func shift(_ points: [MotionPoint]?) -> [MotionPoint]? {
                    points?.map { MotionPoint(time: max(0, $0.time + delta), x: $0.x, y: $0.y, easing: $0.easing) }
                }
                overlays[index].scaleMotion = shift(overlays[index].scaleMotion)
                overlays[index].rotationMotion = shift(overlays[index].rotationMotion)
                overlays[index].opacityMotion = shift(overlays[index].opacityMotion)
                overlays[index].motionExtras?.shiftTimes(by: delta)
            }
            self.overlays = overlays
        }
    }

    // 기존 텍스트는 자기 ID를 행으로 사용합니다. 복제본은 같은 행의 빈 시간에만 배치합니다.
    // 이후 이동/리플로 겹친 클립은 독립 행으로 표시하고 합성 순서는 바꾸지 않습니다.
    var textTimelineRows: [UUID: UUID] {
        timelineRows(for: canvasOverlays.filter { $0.text != nil })
    }

    var overlayTimelineRows: [UUID: UUID] {
        let stickers = timelineRows(for: canvasOverlays.filter { $0.text == nil && $0.drawing == nil })
        let drawings = timelineRows(for: canvasOverlays.filter { $0.text == nil && $0.drawing != nil })
        return textTimelineRows.merging(stickers) { first, _ in first }.merging(drawings) { first, _ in first }
    }

    // PIP rows are a display-only packing of non-overlapping clips.
    var pipTimelineRows: [UUID: UUID] {
        var result: [UUID: UUID] = [:]
        var occupied: [UUID: [ClosedRange<Double>]] = [:]
        var order: [UUID] = []
        let layers = videoLayers ?? []
        let ordered = layers.sorted { lhs, rhs in
            if (lhs.timelineRowID != nil) != (rhs.timelineRowID != nil) { return lhs.timelineRowID != nil }
            return lhs.start == rhs.start ? lhs.id.uuidString < rhs.id.uuidString : lhs.start < rhs.start
        }
        for layer in ordered {
            let end = layer.start + layer.clip.duration
            guard layer.start.isFinite, end.isFinite, end > layer.start else { result[layer.id] = layer.id; continue }
            let interval = layer.start...end
            func fits(_ row: UUID) -> Bool {
                !(occupied[row] ?? []).contains { $0.lowerBound < end && layer.start < $0.upperBound }
            }
            let key = "pip:" + layer.id.uuidString
            let row: UUID
            if let explicit = layer.timelineRowID, fits(explicit) { row = explicit }
            else if layer.timelineRowID == nil, layer.locked != true, layer.hidden != true,
                    timelineTrackNames?[key] == nil, !(timelineTrackOrder ?? []).contains(key),
                    let reusable = order.first(where: { fits($0) }) { row = reusable }
            else {
                row = fits(layer.id) ? layer.id : {
                    var bytes = layer.id.uuid
                    repeat { bytes.15 &+= 1; if bytes.15 == 0 { bytes.14 &+= 1 } }
                    while occupied[UUID(uuid: bytes)] != nil || layers.contains(where: { $0.id == UUID(uuid: bytes) || $0.timelineRowID == UUID(uuid: bytes) })
                    return UUID(uuid: bytes)
                }()
            }
            if occupied[row] == nil { order.append(row) }
            occupied[row, default: []].append(interval)
            result[layer.id] = row
        }
        return result
    }

    mutating func overwritePIPRow(id: UUID, toRow target: UUID) -> Bool {
        let layers = videoLayers ?? [], rows = pipTimelineRows
        guard let incoming = layers.first(where: { $0.id == id }), incoming.locked != true,
              incoming.hidden != true, let source = rows[id], source != target,
              layers.contains(where: { rows[$0.id] == target }) else { return false }
        let finish = incoming.start + incoming.clip.duration
        guard finish.isFinite, finish > incoming.start else { return false }
        let range = incoming.start...finish
        var result: [VideoLayer] = []
        for (index, layer) in layers.enumerated() {
            var base = layer
            base.layoutIndex = layer.layoutIndex ?? index
            base.timelineRowID = rows[layer.id]
            if layer.id == id { base.timelineRowID = target; result.append(base); continue }
            guard rows[layer.id] == target else { result.append(base); continue }
            let end = layer.start + layer.clip.duration
            guard end > layer.start else { return false }
            let original = layer.start...end
            let remaining = Self.uncoveredIntervals(original, by: range)
            if remaining == [original] { result.append(base); continue }
            guard layer.locked != true, layer.hidden != true else { return false }
            for (pieceIndex, part) in remaining.enumerated() {
                var kept = base
                let from = part.lowerBound - layer.start, to = part.upperBound - layer.start
                kept.clip = DerivedClipEdit.slice(layer.clip, from: from, to: to, id: pieceIndex == 0 ? layer.id : UUID())
                guard abs(kept.clip.duration - (to - from)) < 0.001 else { return false }
                kept.sliceMotion(from: from, to: to)
                kept.start = part.lowerBound; kept.timelineRowID = target
                result.append(kept)
            }
        }
        videoLayers = result
        return true
    }

    private func timelineRows(for texts: [CanvasOverlay]) -> [UUID: UUID] {
        let totalDuration = duration
        var occupied: [UUID: [ClosedRange<Double>]] = [:]
        var result: [UUID: UUID] = [:]
        // Row owners must precede members, independently of the visual stacking order.
        let ordered = texts.filter { $0.textTrackID == nil || $0.textTrackID == $0.id } +
            texts.filter { $0.textTrackID != nil && $0.textTrackID != $0.id }
        for item in ordered {
            let preferred = item.textTrackID ?? item.id
            let range = item.interval(duration: totalDuration)
            let overlaps = (occupied[preferred] ?? []).contains {
                range.lowerBound < $0.upperBound - 0.000001 && $0.lowerBound < range.upperBound - 0.000001
            }
            var row = overlaps ? item.id : preferred
            // A former owner can have left its original row. Avoid aliasing that row
            // when this item subsequently needs a fallback after a timing edit.
            if overlaps, occupied[row] != nil {
                var suffix = item.id.uuid
                repeat {
                    suffix.15 &+= 1
                    if suffix.15 == 0 { suffix.14 &+= 1 }
                    row = UUID(uuid: suffix)
                } while occupied[row] != nil || texts.contains(where: { $0.id == row || $0.textTrackID == row })
            }
            result[item.id] = row
            occupied[row, default: []].append(range)
        }
        return result
    }

    // Additions can reuse a compatible existing row without changing render order or timing.
    // Explicit row moves and existing row names remain intact.
    func placingNewOverlay(_ item: CanvasOverlay) -> CanvasOverlay {
        guard item.textTrackID == nil else { return item }
        let rows = overlayTimelineRows
        let total = duration
        let interval = item.interval(duration: total)
        let compatible = canvasOverlays.filter {
            ($0.text != nil) == (item.text != nil) && ($0.drawing != nil) == (item.drawing != nil)
        }
        let grouped = Dictionary(grouping: compatible) { rows[$0.id] ?? $0.id }
        var seen = Set<UUID>()
        for candidate in compatible {
            let row = rows[candidate.id] ?? candidate.id
            guard seen.insert(row).inserted, let members = grouped[row],
                  !members.contains(where: { $0.locked == true || $0.hidden == true }) else { continue }
            guard !members.contains(where: {
                let other = $0.interval(duration: total)
                return interval.lowerBound < other.upperBound - 0.000001 && other.lowerBound < interval.upperBound - 0.000001
            }) else { continue }
            var placed = item
            placed.textTrackID = row
            return placed
        }
        return item
    }

    @discardableResult
    mutating func splitNonTextOverlay(id: UUID, at time: Double) -> CanvasOverlay? {
        var items = canvasOverlays
        guard let index = items.firstIndex(where: { $0.id == id && $0.text == nil }),
              let row = overlayTimelineRows[id],
              let parts = items[index].splitOverlay(at: time, duration: duration, row: row) else { return nil }
        items.replaceSubrange(index...index, with: [parts.0, parts.1])
        overlays = items
        return parts.1
    }

    // 복제는 시간과 모든 속성을 보존하며 항상 별도 행에 생성합니다.
    mutating func duplicateTextOverlay(id: UUID) -> CanvasOverlay? {
        guard let item = canvasOverlays.first(where: { $0.id == id }), item.text != nil,
              item.locked != true else { return nil }
        var copy = item
        copy.id = UUID()
        copy.textTrackID = nil
        overlays = canvasOverlays + [copy]
        return copy
    }

    // 같은 실제 타임라인 행의 연속 구간으로 분할하며 기존 합성 순서를 유지합니다.
    @discardableResult
    mutating func splitTextOverlay(id: UUID, at time: Double) -> CanvasOverlay? {
        var items = canvasOverlays
        guard let index = items.firstIndex(where: { $0.id == id }),
              let row = textTimelineRows[id],
              let parts = items[index].splitText(at: time, duration: duration, row: row) else { return nil }
        items.replaceSubrange(index...index, with: [parts.0, parts.1])
        overlays = items
        return parts.1
    }

    // A vertical drop owns its entire interval. Keep the other clips' uncovered
    // pieces in their original composition order and retain absolute animation time.
    static func uncoveredIntervals(_ original: ClosedRange<Double>, by incoming: ClosedRange<Double>) -> [ClosedRange<Double>] {
        guard incoming.lowerBound < original.upperBound, original.lowerBound < incoming.upperBound else { return [original] }
        var result: [ClosedRange<Double>] = []
        if original.lowerBound < incoming.lowerBound {
            result.append(original.lowerBound...incoming.lowerBound)
        }
        if incoming.upperBound < original.upperBound {
            result.append(incoming.upperBound...original.upperBound)
        }
        return result
    }

    mutating func overwriteOverlayRow(id: UUID, toRow target: UUID) -> Bool {
        let items = canvasOverlays, rows = overlayTimelineRows, total = duration
        guard let incoming = items.first(where: { $0.id == id }), incoming.locked != true,
              incoming.hidden != true, let source = rows[id], source != target else { return false }
        let range = incoming.interval(duration: total)
        guard range.upperBound > range.lowerBound else { return false }
        let members = items.filter { rows[$0.id] == target }
        guard !members.isEmpty, members.allSatisfy({
            ($0.text != nil) == (incoming.text != nil) && ($0.drawing != nil) == (incoming.drawing != nil)
        }) else { return false }
        guard !members.contains(where: {
            let r = $0.interval(duration: total)
            return r.lowerBound < range.upperBound && range.lowerBound < r.upperBound &&
                ($0.locked == true || $0.hidden == true)
        }) else { return false }
        var result: [CanvasOverlay] = []
        for item in items {
            if item.id == id {
                var moved = item; moved.textTrackID = target; result.append(moved)
            } else if rows[item.id] == target {
                let original = item.interval(duration: total)
                let remaining = Self.uncoveredIntervals(original, by: range)
                for (index, part) in remaining.enumerated() {
                    var kept = item
                    if index > 0 { kept.id = UUID() }
                    kept.textTrackID = target
                    if part != original {
                        let reference = item.animationInterval(duration: total)
                        kept.animationReference = OverlayAnimationReference(start: reference.lowerBound, end: reference.upperBound)
                        kept.visibleFrom = part.lowerBound; kept.visibleUntil = part.upperBound
                    }
                    result.append(kept)
                }
            } else {
                // Freeze the actual source row for siblings, even when the moved clip owned it.
                var kept = item
                if rows[item.id] == source { kept.textTrackID = source }
                result.append(kept)
            }
        }
        overlays = result
        return true
    }

    mutating func overwriteAudioRow(id: UUID, toRow target: UUID, sourceStarts: [String: Double], sourceEnds: [String: Double]) -> Bool {
        let items = cues ?? []
        func eligible(_ item: AudioCue) -> Bool {
            ["music", "effect", "voice"].contains(item.kind ?? "") &&
                item.multicamReferenceID == nil && item.compoundAudioSourceIDs == nil
        }
        func range(_ item: AudioCue) -> AudioEditorRange? {
            AudioEditorRange.make(cue: item, sourceEnd: sourceEnds[item.file],
                sourceBeginning: sourceStarts[item.file] ?? 0, projectDuration: duration)
        }
        guard let incoming = items.first(where: { $0.id == id }), eligible(incoming),
              incoming.locked != true, incoming.laneID != target,
              let active = range(incoming) else { return false }
        let members = items.filter { $0.laneID == target }
        guard !members.isEmpty, members.allSatisfy({ eligible($0) && range($0) != nil }) else { return false }
        let occupied = active.start...active.end
        var result: [AudioCue] = []
        for item in items {
            if item.id == id {
                var moved = item; moved.trackID = target; result.append(moved)
            } else if item.laneID == target {
                guard let original = range(item) else { return false }
                let full = original.start...original.end
                let remaining = Self.uncoveredIntervals(full, by: occupied)
                if remaining == [full] { result.append(item); continue }
                guard item.locked != true else { return false }
                for (index, part) in remaining.enumerated() {
                    var kept = item
                    if index > 0 { kept.id = UUID() }
                    kept.trackID = target
                    kept.start = part.lowerBound
                    kept.sourceStart = original.sourceStart + (part.lowerBound - original.start) * item.speed
                    kept.length = (part.upperBound - part.lowerBound) * item.speed
                    if part.lowerBound != original.start { kept.fadeInDuration = nil; kept.fadeInCurve = nil }
                    if part.upperBound != original.end { kept.fadeOutDuration = nil; kept.fadeOutCurve = nil }
                    result.append(kept)
                }
            } else { result.append(item) }
        }
        cues = result
        return true
    }

    // Row-only changes never alter timing, position or composition order.
    mutating func moveTextOverlay(id: UUID, toRow row: UUID?) -> Bool {
        var items = canvasOverlays
        guard let index = items.firstIndex(where: { $0.id == id && $0.text != nil && $0.locked != true }) else { return false }
        let rows = textTimelineRows
        let target = row ?? UUID()
        guard rows[id] != target else { return false }
        let range = items[index].interval(duration: duration)
        guard !items.contains(where: { other in
            guard other.id != id, rows[other.id] == target else { return false }
            let interval = other.interval(duration: duration)
            return range.lowerBound < interval.upperBound - 0.000001 && interval.lowerBound < range.upperBound - 0.000001
        }) else { return false }
        // If the original is the owner of a multi-clip row, give it a new independent row
        // instead of moving the other members with it.
        items[index].textTrackID = target
        overlays = items
        return true
    }

    // 존재하지 않는 타임라인 행은 드롭 확정 시에만 생성합니다.
    // 행 순서 변경과 객체의 합성 순서는 독립적이며 하나의 Undo로 복원됩니다.
    mutating func insertTextTimelineRow(id: UUID, before: String?, orderedRows: [String]) -> Bool {
        let rows = textTimelineRows
        guard let source = rows[id] else { return false }
        let sourceKey = "overlay:" + source.uuidString
        guard orderedRows.contains(sourceKey) else { return false }
        if let before, !orderedRows.contains(before) { return false }
        // 원래 한 개뿐인 행의 바로 앞/뒤로 옮기는 것은 실질적인 변화가 아닙니다.
        if rows.values.filter({ $0 == source }).count == 1,
           let index = orderedRows.firstIndex(of: sourceKey) {
            let following = index + 1 < orderedRows.count ? orderedRows[index + 1] : nil
            if before == sourceKey || before == following { return false }
        }
        let newID = UUID()
        guard moveTextOverlay(id: id, toRow: newID) else { return false }
        var order = orderedRows
        let insertion = before.flatMap { order.firstIndex(of: $0) } ?? order.endIndex
        order.insert("overlay:" + newID.uuidString, at: insertion)
        if !textTimelineRows.values.contains(source) { order.removeAll { $0 == sourceKey } }
        timelineTrackOrder = order
        return true
    }

    var duration: Double { clips.reduce(0) { $0 + $1.duration } }
    static func == (lhs: EditProject, rhs: EditProject) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}


// 자동 편집은 분석과 확정을 분리합니다. 지원하지 않는 복합 타임라인은 변경하지 않습니다.
enum SmartClipEditMode: String {
    case silence
    case transients
    case beats
    case highlights
    var titleKey: AppString {
        switch self {
        case .silence: return .removeSilentAndQuietSections
        case .transients: return .splitAtVolumeSpikes
        case .beats: return .splitAtEstimatedMusicBeats
        case .highlights: return .extractVisualAndAudioActivity
        }
    }
    var displayKey: String { titleKey.rawValue }

    static let sectionTitle = AppString.analysisBasedEditing.rawValue

    var removesTime: Bool { self == .silence || self == .highlights }

    var noCandidateMessage: String {
        switch self {
        case .silence:
            return AppString.noSafeRemovalMatchesTheSelectedSilenceCriteriaNothingIsRemov_2e5121.rawValue
        case .transients:
            return AppString.noAudioPeaksStrongEnoughToSplitWereFound.rawValue
        case .beats:
            return AppString.noRepeatingBeatCouldBeEstimatedAddAtLeast3SecondsOfSteadyRhy_1882ec.rawValue
        case .highlights:
            return AppString.noSufficientlyStrongSceneChangesOrLoudSegmentsWereFoundAnaly_4dc1e3.rawValue
        }
    }
}

// 분석 설정은 프로젝트 저장과 분리하고 실제 후보 계산에만 사용합니다.
struct SmartClipAnalysisOptions: Equatable, Sendable {
    var silenceThresholdDB: Double = -42
    var minimumSilence: Double = 0.65
    var silencePadding: Double = 0.12
    var transientSpacing: Double = 0.35
    var highlightFraction: Double = 0.4

    var validated: Self {
        func bound(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : fallback
        }
        var result = self
        result.silenceThresholdDB = bound(silenceThresholdDB, -60 ... -24, -42)
        result.silencePadding = bound(silencePadding, 0.05 ... 0.3, 0.12)
        result.minimumSilence = max(result.silencePadding * 2 + 0.08, bound(minimumSilence, 0.4 ... 2.0, 0.65))
        result.transientSpacing = bound(transientSpacing, 0.2 ... 2.0, 0.35)
        result.highlightFraction = bound(highlightFraction, 0.2 ... 0.8, 0.4)
        return result
    }
}

struct SmartClipEditRequest: Identifiable {
    let id = UUID()
    let clip: EditClip
    let mode: SmartClipEditMode
    var compound: CompoundEditScope? = nil
}

struct SmartClipEditPlan: Identifiable {
    let original: EditClip
    let mode: SmartClipEditMode
    let ranges: [Range<Double>]
    var compound: CompoundEditScope? = nil
    var id: UUID { original.id }
    var removedDuration: Double {
        max(0, original.duration - ranges.reduce(0) { $0 + $1.upperBound - $1.lowerBound })
    }
    var hasEffectiveChange: Bool {
        mode.removesTime ? removedDuration > 0.05 && !ranges.isEmpty : ranges.count > 1
    }

    // 제거 모드는 제외할 구간, 분할 모드는 실제 경계만 제시합니다.
    // 검토 결과는 새 계획이며 원본의 후보 배열과 프로젝트를 변경하지 않습니다.
    var reviewCandidates: [Range<Double>] {
        if !mode.removesTime { return ranges.dropLast().map { $0.upperBound..<$0.upperBound } }
        var removed: [Range<Double>] = []
        var cursor = 0.0
        for part in ranges {
            if part.lowerBound > cursor + 0.000001 { removed.append(cursor..<part.lowerBound) }
            cursor = part.upperBound
        }
        if original.duration > cursor + 0.000001 { removed.append(cursor..<original.duration) }
        return removed
    }

    func reviewed(including indices: Set<Int>) -> Self? {
        let selected = reviewCandidates.enumerated().filter { indices.contains($0.offset) }.map(\.element)
        guard !selected.isEmpty else { return nil }
        var kept: [Range<Double>] = []
        var cursor = 0.0
        for candidate in selected {
            if candidate.lowerBound > cursor + 0.000001 { kept.append(cursor..<candidate.lowerBound) }
            cursor = candidate.upperBound
        }
        if original.duration > cursor + 0.000001 { kept.append(cursor..<original.duration) }
        // 분할 모드의 후보는 0폭 경계이므로 동일 알고리즘이 연속 구간을 만듭니다.
        guard !kept.isEmpty, kept.count <= 120, kept.allSatisfy({ $0.upperBound - $0.lowerBound >= 0.08 }) else { return nil }
        let result = Self(original: original, mode: mode, ranges: kept, compound: compound)
        return result.hasEffectiveChange ? result : nil
    }

    var summary: String {
        switch mode {
        case .silence, .highlights:
            let basis = FrameLocalization.text(mode == .highlights ? AppString.sceneChangeAndVolume.rawValue : AppString.originalVolume.rawValue)
            return AppString.valueValueRemoveValueSKeepValueSegmentsLockedLayersStayFixed_c62174.format( mode.titleKey.localized, basis, removedDuration, ranges.count)
        case .beats: return AppString.valueBeatCandidatesEstimatesRepeatingMusicalRhythm.format( String(describing: ranges.count - 1))
        case .transients: return AppString.valueAudioPeakCandidates.format( String(describing: ranges.count - 1))
        }
    }
}

extension EditProject {
    func supportsSmartClipEdit(_ clip: EditClip, mode: SmartClipEditMode) -> Bool {
        smartClipEditIssue(clip, mode: mode) == nil
    }

    func smartClipEditIssue(_ clip: EditClip, mode: SmartClipEditMode) -> String? {
        guard clips.contains(clip) else { return AppString.selectTheMainVideoToAnalyzeAgain.rawValue }
        guard clip.duration.isFinite, clip.duration >= 0.4 else { return AppString.videoIsTooShortToAnalyzeSelectAtLeast04Seconds.rawValue }
        guard clip.originalAudioSettings?.locked != true else { return AppString.originalAudioIsLockedUnlockItAndAnalyzeAgain.rawValue }
        if mode == .silence || mode == .transients {
            guard clip.originalAudioDetached != true else { return AppString.originalAudioIsDetachedReconnectItAndAnalyzeAgain.rawValue }
            guard (clip.volume ?? 1) > 0 else { return AppString.originalAudioIsMutedIncreaseVolumeAndAnalyzeAgain.rawValue }
        }
        return nil
    }

    // 정확한 삭제 구간에서만 분할 및 리플을 수행합니다. 시간은 원본 프로젝트 기준이며
    // 뒤쪽부터 적용하므로 여러 삭제 구간이 서로의 좌표를 변경하지 않습니다.
    mutating func rippleSmartLayers(removing cut: Range<Double>, oldDuration: Double,
                                    audioSourceEnds: [String: Double], audioSourceStarts: [String: Double]) -> Bool {
        let delta = cut.upperBound - cut.lowerBound
        guard delta > 0 else { return true }
        func retained(_ start: Double, _ end: Double) -> [Range<Double>] {
            guard end > start else { return [] }
            if end <= cut.lowerBound || start >= cut.upperBound { return [start..<end] }
            var result: [Range<Double>] = []
            if start < cut.lowerBound { result.append(start..<min(end, cut.lowerBound)) }
            if end > cut.upperBound { result.append(max(start, cut.upperBound)..<end) }
            return result
        }
        func mapped(_ time: Double) -> Double { time >= cut.upperBound ? time - delta : time }
        var audio = cues ?? []
        if let file = musicFile {
            let from = audioSourceStarts[file] ?? 0
            guard let end = audioSourceEnds[file], end > from else { return false }
            audio.append(AudioCue(file: file, label: AppString.backgroundMusic.rawValue, start: musicStart ?? 0,
                                  sourceStart: from, length: end - from, volume: 0.25, kind: "music"))
            musicFile = nil; musicStart = nil
        }
        var nextAudio: [AudioCue] = []
        for cue in audio {
            if cue.locked == true { nextAudio.append(cue); continue }
            guard cue.speed.isFinite, cue.speed > 0,
                  let end = audioSourceEnds[cue.file] ?? cue.length.map({ cue.sourceStart + $0 }),
                  end.isFinite else { return false }
            let length = min(cue.length ?? (end - cue.sourceStart), end - cue.sourceStart)
            let finish = cue.start + max(0, length) / cue.speed
            if finish <= cut.lowerBound { nextAudio.append(cue); continue }
            if cue.start >= cut.upperBound { var shifted = cue; shifted.start -= delta; nextAudio.append(shifted); continue }
            for (i, part) in retained(cue.start, finish).enumerated() where part.upperBound - part.lowerBound > 0.001 {
                var piece = cue
                if i > 0 { piece.id = UUID() }
                piece.trackID = cue.laneID
                piece.start = mapped(part.lowerBound)
                piece.sourceStart += (part.lowerBound - cue.start) * cue.speed
                piece.length = (part.upperBound - part.lowerBound) * cue.speed
                if part.lowerBound > cue.start { piece.fadeInDuration = nil; piece.fadeInCurve = nil }
                if part.upperBound < finish { piece.fadeOutDuration = nil; piece.fadeOutCurve = nil }
                nextAudio.append(piece)
            }
        }
        cues = nextAudio.isEmpty ? nil : nextAudio
        var nextVideo: [VideoLayer] = []
        for (index, layer) in (videoLayers ?? []).enumerated() {
            if layer.locked == true || layer.start + layer.clip.duration <= cut.lowerBound { nextVideo.append(layer); continue }
            if layer.start >= cut.upperBound { var shifted = layer; shifted.start -= delta; nextVideo.append(shifted); continue }
            for (i, part) in retained(layer.start, layer.start + layer.clip.duration).enumerated() where part.upperBound - part.lowerBound > 0.02 {
                var piece = layer
                piece.clip = DerivedClipEdit.slice(layer.clip, from: part.lowerBound - layer.start,
                    to: part.upperBound - layer.start, id: i == 0 ? layer.id : UUID())
                piece.sliceMotion(from: part.lowerBound - layer.start, to: part.upperBound - layer.start)
                piece.start = mapped(part.lowerBound)
                piece.layoutIndex = layer.layoutIndex ?? index
                nextVideo.append(piece)
            }
        }
        videoLayers = nextVideo.isEmpty ? nil : nextVideo
        var nextText: [CanvasOverlay] = []
        for item in canvasOverlays {
            if item.locked == true { nextText.append(item); continue }
            let range = item.interval(duration: oldDuration)
            if range.upperBound <= cut.lowerBound { nextText.append(item); continue }
            if range.lowerBound >= cut.upperBound {
                var shifted = item
                shifted.visibleFrom = item.visibleFrom.map { $0 - delta }
                shifted.visibleUntil = item.visibleUntil.map { $0 - delta }
                shifted.mapAnimationReference { $0 - delta }
                var tracks = item.visualTracks; tracks.shiftTimes(by: -delta); shifted.visualTracks = tracks
                nextText.append(shifted); continue
            }
            for (i, part) in retained(range.lowerBound, range.upperBound).enumerated() where part.upperBound - part.lowerBound > 0.001 {
                var piece = item
                if i > 0 { piece.id = UUID() }
                if item.text != nil { piece.textTrackID = item.textTrackID ?? item.id }
                let newStart = mapped(part.lowerBound)
                piece.visibleFrom = newStart
                piece.visibleUntil = newStart + part.upperBound - part.lowerBound
                piece.mapAnimationReference { $0 + newStart - part.lowerBound }
                var tracks = item.visualTracks
                for channel in VisualMotionChannel.allCases {
                    tracks[channel] = MotionPoint.slice(tracks[channel], from: part.lowerBound, to: part.upperBound)?.map {
                        var point = $0; point.time += newStart; return point
                    }
                }
                piece.visualTracks = tracks
                nextText.append(piece)
            }
        }
        overlays = nextText
        titleOverlay = nil; sparkleOverlay = nil
        return true
    }

    // 병합 범위 전체의 검토 결과를 원본 구간으로 환산하고 삭제 리플은 한 번만 수행합니다.
    mutating func applyCompoundSmartEdit(_ scope: CompoundEditScope, plan: SmartClipEditPlan,
        audioSourceEnds: [String: Double], audioSourceStarts: [String: Double]) -> Bool {
        guard compoundEditScope(scope.group) == scope, plan.hasEffectiveChange,
              scope.members.allSatisfy({ supportsSmartClipEdit($0, mode: plan.mode) }),
              let first = clips.firstIndex(of: scope.members[0]), !plan.ranges.isEmpty,
              plan.ranges.count <= 120 else { return false }
        var cursor = 0.0
        for range in plan.ranges {
            guard range.lowerBound.isFinite, range.upperBound.isFinite,
                  range.lowerBound >= cursor - 0.000001, range.upperBound <= scope.duration + 0.000001,
                  range.upperBound-range.lowerBound >= 0.08 else { return false }
            if !plan.mode.removesTime && abs(range.lowerBound-cursor)>0.000001 { return false }
            cursor=range.upperBound
        }
        if !plan.mode.removesTime && abs(cursor-scope.duration)>0.000001 { return false }
        var next = self
        let offset = clips.prefix(first).reduce(0.0) { $0+$1.duration }
        if plan.mode.removesTime {
            var oldDuration = duration
            for removed in plan.reviewCandidates.reversed() {
                let cut=(offset+removed.lowerBound)..<(offset+removed.upperBound)
                guard next.rippleSmartLayers(removing:cut,oldDuration:oldDuration,
                    audioSourceEnds:audioSourceEnds,audioSourceStarts:audioSourceStarts) else{return false}
                oldDuration -= cut.upperBound-cut.lowerBound
            }
        }
        var parts:[EditClip]=[]
        for segment in scope.segments {
            let original=segment.clip
            var memberParts:[EditClip]=[]
            for range in plan.ranges {
                let a=max(range.lowerBound,segment.offset),b=min(range.upperBound,segment.end)
                guard b>a+0.000001 else{continue}
                guard b-a>=0.04 else{return false}
                let piece = abs(a-segment.offset)<0.000001 && abs(b-segment.end)<0.000001
                    ? original : DerivedClipEdit.slice(original,from:a-segment.offset,to:b-segment.offset,
                    id:memberParts.isEmpty ? original.id:UUID())
                memberParts.append(piece)
            }
            if !memberParts.isEmpty {
                let last=memberParts.count-1
                memberParts[last].transitionOut=original.transitionOut
                memberParts[last].transitionTarget=original.transitionTarget
                memberParts[last].transitionDuration=original.transitionDuration
                memberParts[last].transitionBefore=original.transitionBefore
                memberParts[last].transitionAfter=original.transitionAfter
            }
            parts += memberParts
        }
        guard !parts.isEmpty, parts != scope.members else{return false}
        // 원래 다음 클립이 남아 있을 때만 전환을 유지합니다.
        let last=first+scope.members.count-1
        next.clips.replaceSubrange(first...last,with:parts)
        if first>0 && next.clips[first-1].transitionTarget==scope.members.first?.id {
            next.clips[first-1].transitionTarget=parts.first?.id
        }
        for i in next.clips.indices where next.clips[i].transitionTarget != nil {
            if i+1>=next.clips.count || next.clips[i].transitionTarget != next.clips[i+1].id {
                next.clips[i].transitionOut=nil;next.clips[i].transitionTarget=nil
                next.clips[i].transitionDuration=nil;next.clips[i].transitionBefore=nil;next.clips[i].transitionAfter=nil
            }
        }
        next.normalizeCompoundGroups()
        self=next
        return true
    }

    mutating func applySmartClipEdit(_ plan: SmartClipEditPlan, audioSourceEnds: [String: Double] = [:],
                                     audioSourceStarts: [String: Double] = [:]) -> Bool {
        if let scope=plan.compound {
            return applyCompoundSmartEdit(scope,plan:plan,audioSourceEnds:audioSourceEnds,audioSourceStarts:audioSourceStarts)
        }
        guard supportsSmartClipEdit(plan.original, mode: plan.mode),
              let index = clips.firstIndex(of: plan.original),
              !plan.ranges.isEmpty, plan.ranges.count <= 120 else { return false }
        let duration = plan.original.duration
        var cursor = 0.0
        for range in plan.ranges {
            guard range.lowerBound.isFinite, range.upperBound.isFinite,
                  range.lowerBound >= cursor - 0.000001, range.upperBound <= duration + 0.000001,
                  range.upperBound - range.lowerBound >= 0.08 else { return false }
            if !plan.mode.removesTime && abs(range.lowerBound - cursor) > 0.000001 { return false }
            cursor = range.upperBound
        }
        guard plan.hasEffectiveChange else { return false }
        if !plan.mode.removesTime, abs(cursor - duration) >= 0.000001 { return false }
        var next = self
        let offset = clips.prefix(index).reduce(0.0) { $0 + $1.duration }
        if plan.mode.removesTime {
            var removed: [Range<Double>] = []
            var position = 0.0
            for part in plan.ranges {
                if part.lowerBound > position + 0.000001 { removed.append((offset + position)..<(offset + part.lowerBound)) }
                position = part.upperBound
            }
            if duration > position + 0.000001 { removed.append((offset + position)..<(offset + duration)) }
            var oldDuration = self.duration
            for cut in removed.reversed() {
                guard next.rippleSmartLayers(removing: cut, oldDuration: oldDuration,
                    audioSourceEnds: audioSourceEnds, audioSourceStarts: audioSourceStarts) else { return false }
                oldDuration -= cut.upperBound - cut.lowerBound
            }
        }
        var parts = plan.ranges.enumerated().map { index, range in
            DerivedClipEdit.slice(plan.original, from: range.lowerBound,
                to: min(duration, range.upperBound), id: index == 0 ? plan.original.id : UUID())
        }
        // 기존 인접 클립 전환은 마지막 조각에서만 유지합니다.
        if !parts.isEmpty {
            let last = parts.count - 1
            parts[last].transitionOut = plan.original.transitionOut
            parts[last].transitionTarget = plan.original.transitionTarget
            parts[last].transitionDuration = plan.original.transitionDuration
            parts[last].transitionBefore = plan.original.transitionBefore
            parts[last].transitionAfter = plan.original.transitionAfter
        }
        next.clips.replaceSubrange(index...index, with: parts)
        self = next
        return true
    }
}

extension EditProject {
    /// 그리기는 메인 영상에서 살아남은 원본 프레임을 따릅니다. 잠긴 레이어는 고정합니다.
    mutating func followDrawingFrames(from oldClips: [EditClip], oldOverlays: [CanvasOverlay]?) {
        guard let oldOverlays, oldOverlays.contains(where: { $0.drawing != nil && $0.locked != true }) else { return }
        let epsilon = 0.000001
        struct Segment {
            let oldStart: Double, oldEnd: Double, newStart: Double, newEnd: Double
            var rate: Double { (newEnd-newStart)/(oldEnd-oldStart) }
            func map(_ t: Double) -> Double { newStart+(t-oldStart)*rate }
        }
        var oldOffsets: [UUID: Double] = [:], newOffsets: [UUID: Double] = [:]
        var oldDuration = 0.0, newDuration = 0.0
        for clip in oldClips { oldOffsets[clip.id] = oldDuration; oldDuration += clip.duration }
        for clip in clips { newOffsets[clip.id] = newDuration; newDuration += clip.duration }
        let oldIDs = Set(oldClips.map(\.id))
        let newByID = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) })
        var segments: [Segment] = []
        for old in oldClips {
            guard let main = newByID[old.id], let base = oldOffsets[old.id], old.duration > epsilon,
                  let target = newOffsets[main.id], main.duration > epsilon else { continue }
            if main.fileName != old.fileName {
                segments.append(Segment(oldStart: base, oldEnd: base+old.duration, newStart: target, newEnd: target+main.duration))
                continue
            }
            var descendants = [main]
            if main.start > old.start+epsilon || main.end < old.end-epsilon,
               let index = clips.firstIndex(where: { $0.id == main.id }) {
                var last = main.end
                for candidate in clips.dropFirst(index+1) {
                    guard !oldIDs.contains(candidate.id), candidate.fileName == old.fileName,
                          candidate.start >= last-epsilon, candidate.end <= old.end+epsilon else { break }
                    descendants.append(candidate); last = candidate.end
                }
            }
            for clip in descendants {
                guard let offset = newOffsets[clip.id], clip.duration > epsilon, clip.end > clip.start,
                      old.end > old.start else { continue }
                let lower = max(old.start, clip.start), upper = min(old.end, clip.end)
                guard upper-lower > epsilon else { continue }
                segments.append(Segment(oldStart: base+(lower-old.start)*old.duration/(old.end-old.start),
                    oldEnd: base+(upper-old.start)*old.duration/(old.end-old.start),
                    newStart: offset+(lower-clip.start)*clip.duration/(clip.end-clip.start),
                    newEnd: offset+(upper-clip.start)*clip.duration/(clip.end-clip.start)))
            }
        }
        segments.sort { $0.oldStart < $1.oldStart }
        var merged: [Segment] = []
        for segment in segments {
            if let last = merged.last, abs(last.oldEnd-segment.oldStart) < epsilon,
               abs(last.newEnd-segment.newStart) < epsilon, abs(last.rate-segment.rate) < epsilon {
                merged[merged.count-1] = Segment(oldStart:last.oldStart,oldEnd:segment.oldEnd,newStart:last.newStart,newEnd:segment.newEnd)
            } else { merged.append(segment) }
        }
        if merged.count == 1, let only = merged.first, abs(only.oldStart) < epsilon,
           abs(only.oldEnd-oldDuration) < epsilon, abs(only.newStart) < epsilon,
           abs(only.newEnd-oldDuration) < epsilon, abs(only.rate-1) < epsilon { return }
        let originals = oldOverlays.filter { $0.drawing != nil && $0.locked != true }
        let originalIDs = Set(originals.map(\.id))
        var replacement: [UUID: [CanvasOverlay]] = [:]
        for item in originals {
            let range = item.interval(duration: oldDuration)
            var pieces: [CanvasOverlay] = []
            for segment in merged {
                let lo = max(range.lowerBound,segment.oldStart), hi = min(range.upperBound,segment.oldEnd)
                guard hi-lo > epsilon else { continue }
                var piece = item
                if !pieces.isEmpty { piece.id = UUID() }
                let start = segment.map(lo), end = segment.map(hi)
                let full = abs(lo-range.lowerBound) < epsilon && abs(hi-range.upperBound) < epsilon
                if abs(start-lo) < epsilon && abs(end-hi) < epsilon && full { pieces.append(piece); continue }
                piece.visibleFrom = start; piece.visibleUntil = end
                piece.mapAnimationReference(segment.map)
                func remap(_ tracks: VisualMotionTracks) -> VisualMotionTracks {
                    var output = tracks
                    for channel in VisualMotionChannel.allCases {
                        if let keys = tracks[channel], !keys.isEmpty {
                            if full {
                                output[channel] = keys.map { var p = $0; p.time = segment.map(p.time); return p }
                            } else {
                                output[channel] = MotionPoint.slice(keys, from: lo, to: hi)?.map {
                                    var p = $0; p.time = segment.map(lo+p.time); return p
                                }
                            }
                        }
                    }
                    return output
                }
                piece.visualTracks = remap(item.visualTracks)
                if var tracking = item.subjectTracking {
                    tracking.original = remap(tracking.original); tracking.generated = remap(tracking.generated)
                    piece.subjectTracking = tracking
                }
                piece.animationKeyframeCache = nil
                pieces.append(piece)
            }
            replacement[item.id] = pieces
        }
        var result: [CanvasOverlay] = []
        var emitted = Set<UUID>()
        for item in overlays ?? [] {
            if originalIDs.contains(item.id) {
                if emitted.insert(item.id).inserted { result += replacement[item.id] ?? [] }
            } else { result.append(item) }
        }
        for item in originals where !emitted.contains(item.id) { result += replacement[item.id] ?? [] }
        overlays = result
    }
}
