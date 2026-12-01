import Foundation
import CoreMedia
import AVFoundation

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

    // 메인 클립의 ID를 사용하므로 이동, 분할, 속도 변경에도 같은 오디오 행으로 유지됩니다.
    var linkedOriginalAudioCues: [AudioCue] {
        var cursor = 0.0
        var result: [AudioCue] = []
        for (index, clip) in clips.enumerated() {
            if let cue = clip.linkedOriginalCue(at: cursor, laneID: id, label: "영상 \(index + 1) · 원본 소리") {
                result.append(cue)
            }
            cursor += clip.duration
        }
        return result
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
        return clip.linkedOriginalCue(at: start, laneID: id, label: "영상 \(index + 1) · 원본 소리")
    }

    // 사용자 확인 후 독립 오디오를 한 번에 원본 영상에 연결합니다.
    // 파일은 삭제하지 않아 Undo/Redo에서 다시 참조할 수 있습니다.
    @discardableResult
    mutating func reconnectOriginalAudio(id clipID: UUID, preferredCueID: UUID? = nil,
                                         sourceOffset: Double? = nil) -> Bool {
        guard let index = clips.firstIndex(where: { $0.id == clipID && $0.originalAudioDetached == true }),
              originalAudioCandidate(id: clipID) != nil else { return false }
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
            } else {
                cue.volumePoints = nil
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
                let cue = AudioCue(file: file, label: "배경 음악", start: start, sourceStart: sourceStart, length: duration, volume: 0.25, kind: "music")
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
                    left.fadeOutDuration = nil
                    parts.append(left)
                }
                if rightStart < end - 0.001 {
                    var right = cue
                    right.trackID = cue.laneID
                    if !parts.isEmpty { right.id = UUID() }
                    right.start = rightStart - length
                    right.sourceStart += (rightStart - cue.start) * cue.speed
                    right.length = (end - rightStart) * cue.speed
                    right.fadeInDuration = nil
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
    // 재생 위치가 클립 내부이면 해당 클립 뒤의 경계를 사용합니다. 원본을 자동 분할하지 않습니다.
    func mainMediaInsertionIndex(at time: Double) -> Int {
        guard time.isFinite else { return clips.count }
        if time <= 0.000001 { return 0 }
        var cursor = 0.0
        for (index, clip) in clips.enumerated() {
            cursor += clip.duration
            if time <= cursor + 0.000001 { return index + 1 }
        }
        return clips.count
    }

    // 삽입 경계 뒤의 연결 레이어를 기존 리플 정책에 따라 이동합니다.
    // 기존 전환은 기존 오른쪽 클립 앞 경계로 옮기고 새 미디어 사이에 임의로 적용하지 않습니다.
    @discardableResult
    mutating func insertMainMedia(_ imported: [EditClip], before rightID: UUID?) -> Double? {
        guard !imported.isEmpty, imported.allSatisfy({ $0.duration.isFinite && $0.duration > 0 }) else { return nil }
        let index: Int
        if let rightID {
            guard let found = clips.firstIndex(where: { $0.id == rightID }) else { return nil }
            index = found
        } else { index = clips.count }
        let boundary = clips.prefix(index).reduce(0.0) { $0 + $1.duration }
        var newClips = imported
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
                if let points = overlays[index].motion {
                    overlays[index].motion = points.map { MotionPoint(time: max(0, $0.time + delta), x: $0.x, y: $0.y, easing: $0.easing) }
                }
                func shift(_ points: [MotionPoint]?) -> [MotionPoint]? {
                    points?.map { MotionPoint(time: max(0, $0.time + delta), x: $0.x, y: $0.y, easing: $0.easing) }
                }
                overlays[index].scaleMotion = shift(overlays[index].scaleMotion)
                overlays[index].rotationMotion = shift(overlays[index].rotationMotion)
                overlays[index].opacityMotion = shift(overlays[index].opacityMotion)
            }
            self.overlays = overlays
        }
    }

    // 기존 텍스트는 자기 ID를 행으로 사용합니다. 복제본은 같은 행의 빈 시간에만 배치합니다.
    // 이후 이동/리플로 겹친 클립은 독립 행으로 표시하고 합성 순서는 바꾸지 않습니다.
    var textTimelineRows: [UUID: UUID] {
        var occupied: [UUID: [ClosedRange<Double>]] = [:]
        var result: [UUID: UUID] = [:]
        let texts = canvasOverlays.filter { $0.text != nil }
        // Row owners must precede members, independently of the visual stacking order.
        let ordered = texts.filter { $0.textTrackID == nil || $0.textTrackID == $0.id } +
            texts.filter { $0.textTrackID != nil && $0.textTrackID != $0.id }
        for item in ordered {
            let preferred = item.textTrackID ?? item.id
            let range = item.interval(duration: duration)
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

    // 동일 시간 복제 또는 빈 공간이 없으면 별도 행을 사용합니다. 프로젝트 길이를 늘리지 않습니다.
    mutating func duplicateTextOverlay(id: UUID, sameTime: Bool = false) -> CanvasOverlay? {
        guard let item = canvasOverlays.first(where: { $0.id == id }), item.text != nil,
              item.locked != true else { return nil }
        let originalRange = item.interval(duration: duration)
        let length = originalRange.upperBound - originalRange.lowerBound
        guard length > 0.000001 else { return nil }
        var copy = item
        copy.id = UUID()
        copy.textTrackID = nil
        let row = textTimelineRows[id] ?? id
        let next = originalRange.upperBound...(originalRange.upperBound + length)
        let rows = textTimelineRows
        let available = next.upperBound <= duration + 0.000001 &&
            !canvasOverlays.contains { candidate in
                guard rows[candidate.id] == row else { return false }
                let range = candidate.interval(duration: duration)
                return next.lowerBound < range.upperBound - 0.000001 && range.lowerBound < next.upperBound - 0.000001
            }
        var items = canvasOverlays
        if !sameTime && available {
            copy.textTrackID = row
            copy.move(to: next.lowerBound...min(duration, next.upperBound), from: originalRange.lowerBound)
            // A previously overlapping member may have been displayed on its own row.
            // Promote that row to a stable owner before attaching another member.
            if row == item.id, let index = items.firstIndex(where: { $0.id == item.id }) {
                items[index].textTrackID = nil
            }
        }
        overlays = items + [copy]
        return copy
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

    var duration: Double { clips.reduce(0) { $0 + $1.duration } }
    static func == (lhs: EditProject, rhs: EditProject) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
