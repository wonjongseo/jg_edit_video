import Foundation
import CoreMedia
import AVFoundation

// 효과 편집 중에는 저장된 EditClip을 변경하지 않습니다.
// 레거시 기본 효과도 한 번만 ID를 부여하여 목록/미리보기/슬라이더가 동일한 항목을 참조합니다.
struct VideoEffectDraft: Equatable {
    enum Parameter: Equatable { case start, end, intensity }

    let original: EditClip
    private let initialEffects: [ClipEffect]
    private let legacyPrimaryID: UUID?
    private(set) var effects: [ClipEffect]
    var fadeIn: Bool
    var allClips = false
    let compoundGroup: UUID?
    private let compoundDuration: Double?

    init(clip: EditClip, compoundGroup: UUID? = nil, compoundDuration: Double? = nil) {
        self.compoundGroup = compoundGroup; self.compoundDuration = compoundDuration
        original = clip
        let entries: [ClipEffect]
        if compoundGroup != nil {
            if let style = clip.compoundAppearance, let kind = style.effect {
                var effect = ClipEffect(kind: kind, end: compoundDuration ?? clip.duration)
                effect.intensity = style.intensity
                effect.camcorder = style.camcorder
                entries = [effect]
            } else { entries = [] }
        } else { entries = clip.allEffects }
        initialEffects = entries
        effects = entries
        legacyPrimaryID = clip.visualEffect == nil ? nil : entries.first?.id
        fadeIn = clip.fadeIn == true
    }

    var duration: Double { compoundDuration ?? original.duration }
    var hasChanges: Bool { effects != initialEffects || fadeIn != (original.fadeIn == true) }

    func effect(_ id: UUID) -> ClipEffect? {
        guard var effect = effects.first(where: { $0.id == id }) else { return nil }
        effect.start = min(duration, max(0, effect.start))
        effect.end = min(duration, max(effect.start, effect.end))
        effect.intensity = min(1, max(0, effect.intensity))
        return effect
    }

    // 새 카드를 탐색할 때는 같은 후보의 종류만 바꿉니다.
    @discardableResult
    mutating func choose(_ kind: String, replacing id: UUID? = nil) -> UUID {
        let id = compoundGroup == nil ? id : effects.first?.id
        if let id, let index = effects.firstIndex(where: { $0.id == id }) {
            if effects[index].kind != kind {
                effects[index].kind = kind
                effects[index].camcorder = kind == "camcorder_vhs" ? CamcorderVHSSettings() : nil
            }
            return id
        }
        let effect = ClipEffect(kind: kind, end: duration,
                                camcorder: kind == "camcorder_vhs" ? CamcorderVHSSettings() : nil)
        effects.append(effect)
        return effect.id
    }

    // 일반 탐색은 효과 종류 단위로 토글합니다. 기존 중복 인스턴스는 상세에서 개별 편집 가능합니다.
    @discardableResult
    mutating func toggleCatalogEffect(_ kind: String) -> UUID? {
        if effects.contains(where: { $0.kind == kind }) {
            effects.removeAll { $0.kind == kind }
            return nil
        }
        // 병합 클립은 기존 choose의 단일 효과 제한을 유지합니다.
        return choose(kind)
    }

    mutating func set(_ parameter: Parameter, value: Double, id: UUID) {
        guard value.isFinite, let index = effects.firstIndex(where: { $0.id == id }),
              var entry = effect(id) else { return }
        let gap = min(0.05, duration)
        switch parameter {
        case .intensity:
            // 강도만 수정할 때 원래 시간 범위는 보존합니다.
            effects[index].intensity = min(1, max(0, value))
            return
        case .start:
            entry.end = min(duration, max(gap, entry.end))
            entry.start = min(max(0, value), max(0, entry.end - gap))
        case .end:
            entry.start = min(max(0, entry.start), max(0, duration - gap))
            entry.end = min(duration, max(entry.start + gap, value))
        }
        effects[index] = entry
    }

    mutating func setCamcorder(_ settings: CamcorderVHSSettings, id: UUID) {
        guard let index = effects.firstIndex(where: { $0.id == id && $0.kind == "camcorder_vhs" }) else { return }
        var value = settings
        value.noise = settings.noiseAmount
        effects[index].camcorder = value
    }

    mutating func remove(_ id: UUID) { effects.removeAll { $0.id == id } }
    mutating func removeAll() { effects.removeAll() }

    mutating func fullRange(_ id: UUID) {
        guard let index = effects.firstIndex(where: { $0.id == id }) else { return }
        effects[index].start = 0
        effects[index].end = duration
    }

    // 이번 세션에서 추가·수정한 효과만 복제합니다.
    // 서로 다른 길이의 클립에서도 같은 상대 구간에 적용하고, 기존의 다른 효과는 보존합니다.
    func applying(to clips: [EditClip]) -> [EditClip] {
        guard clips.contains(original), hasChanges else { return clips }
        if let group = compoundGroup {
            return clips.map { clip in
                guard clip.compoundGroupID == group else { return clip }
                var result = clip
                var style = clip.compoundAppearance ?? CompoundAppearance()
                if style.effect != effects.first?.kind {
                    style.effectWindowStart = nil; style.effectWindowEnd = nil
                }
                style.effect = effects.first?.kind
                style.intensity = effects.first?.intensity ?? 1
                style.camcorder = effects.first?.kind == "camcorder_vhs" ? effects.first?.camcorder : nil
                result.compoundAppearance = style.isEmpty ? nil : style
                return result
            }
        }
        let changed = effects.filter { effect in
            initialEffects.first(where: { $0.id == effect.id }) != effect
        }
        let removed = Set(initialEffects.map(\.id)).subtracting(effects.map(\.id))
        return clips.map { value in
            if value.id == original.id { return renderedClip() }
            guard allClips, value.duration > 0 else { return value }
            var result = value
            var additional = value.additionalEffects ?? []
            // 같은 세션에서 복제된 동일 ID의 효과만 제거합니다. 다른 효과는 삭제하지 않습니다.
            additional.removeAll { removed.contains($0.id) }
            for effect in changed {
                var copy = effect
                let factor = value.duration / max(0.001, duration)
                copy.start = min(value.duration, max(0, effect.start * factor))
                copy.end = min(value.duration, max(copy.start, effect.end * factor))
                guard copy.end > copy.start else { continue }
                if let index = additional.firstIndex(where: { $0.id == copy.id }) {
                    additional[index] = copy
                } else if !value.allEffects.contains(where: {
                    $0.kind == copy.kind && abs($0.start-copy.start) < 0.00001 &&
                    abs($0.end-copy.end) < 0.00001 && abs($0.intensity-copy.intensity) < 0.00001 &&
                    $0.camcorder == copy.camcorder
                }) {
                    additional.append(copy)
                }
            }
            if additional != (value.additionalEffects ?? []) {
                result.additionalEffects = additional.isEmpty ? nil : additional
            }
            if fadeIn != (original.fadeIn == true) { result.fadeIn = fadeIn }
            return result
        }
    }

    // 실제 렌더러와 내보내기가 읽는 기존 필드를 사용합니다. 변경 없이는 기존 파일 형식도 그대로 유지합니다.
    func renderedClip() -> EditClip {
        var clip = original
        if effects != initialEffects {
            clip.visualEffect = nil
            clip.effectStart = nil
            clip.effectEnd = nil
            clip.effectIntensity = nil
            var additional = effects
            if let primary = additional.first, primary.id == legacyPrimaryID, primary.kind != "camcorder_vhs" {
                clip.visualEffect = primary.kind
                clip.effectStart = primary.start
                clip.effectEnd = primary.end
                clip.effectIntensity = primary.intensity
                additional.removeFirst()
            }
            clip.additionalEffects = additional.isEmpty ? nil : additional
        }
        if fadeIn != (original.fadeIn == true) { clip.fadeIn = fadeIn }
        return clip
    }
}
