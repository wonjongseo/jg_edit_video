#!/usr/bin/env python3
"""FRAME iOS live trim. Run from repository root. --check / --reverse supported."""
import argparse, hashlib, json, re, subprocess, sys
from pathlib import Path

MARK = '// FRAME TL-003 live trim v2'

def replace(s, old, new):
    if s.count(old) != 1:
        raise ValueError('소스가 예상과 다릅니다: ' + old[:140])
    return s.replace(old, new, 1)

def editor(s):
    if MARK in s: return s
    def r(a,b):
        nonlocal s
        s=replace(s,a,b)
    r('    @State private var trimDragClipID: UUID?', '''    // FRAME TL-003 live trim v2
    @GestureState private var mainTrimGestureActive = false
    @State private var trimActiveLeading: Bool?
    @State private var pipTrimID: UUID?
    @State private var trimPausedBoundary: (logical: Double, lower: Double)?
    @State private var trimLimitReached = false
    @State private var trimDragClipID: UUID?''')
    r('if trimDragClipID != nil, let image = trimPreviewImage {','if (trimDragClipID != nil || pipTrimID != nil), let image = trimPreviewImage {')
    r('if previewLoading || (scrubStart == nil && !wantsPlayback && previewStillTask != nil && previewStillImage == nil) {','if trimDragClipID == nil && pipTrimID == nil && (previewLoading || (scrubStart == nil && !wantsPlayback && previewStillTask != nil && previewStillImage == nil)) {')
    r('if (!wantsPlayback || isSeeking), trimDragClipID == nil, let image = previewStillImage,','if (!wantsPlayback || isSeeking), trimDragClipID == nil, pipTrimID == nil, let image = previewStillImage,')
    r('                if !trackClipGestureActive { trackDrag = nil }','''                if !trackClipGestureActive {
                    if pipTrimID != nil { clearTrimFrameSession() }
                    trackDrag = nil
                }''')
    r('        .onChange(of: timelineScrubActive) { _, active in','''        .onChange(of: mainTrimGestureActive) { _, active in
            guard !active else { return }
            DispatchQueue.main.async {
                if !mainTrimGestureActive, trimDragClipID != nil { cancelMainTrim() }
            }
        }
        .onChange(of: timelineScrubActive) { _, active in''')
    r('            if phase == .background {\n                if scrubStart != nil {','''            if phase == .background {
                cancelMainTrim()
                if pipTrimID != nil { clearTrimFrameSession() }
                if scrubStart != nil {''')
    r('        .onDisappear {\n            editorSnackbar = nil','''        .onDisappear {
            cancelMainTrim()
            if pipTrimID != nil { clearTrimFrameSession() }
            editorSnackbar = nil''')
    r('        trimPreviewImage = nil\n        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: library.mediaURL(for: clip, projectID: project.id)))','''        trimPreviewImage = previewStillImage
        cancelPreviewStill(clear: false)
        seekGeneration = UUID()
        pendingPreviewSeek = nil; playAfterPreviewSeek = false; isSeeking = false
        player.currentItem?.cancelPendingSeeks()
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: library.mediaURL(for: clip, projectID: project.id)))''')
    r('if trimPreviewRequestedTime == time { trimPreviewImage = UIImage(cgImage: frame) }','if trimDragClipID == clip.id { trimPreviewImage = UIImage(cgImage: frame) }')
    r('if trimPreviewRequestedTime == time { trimPreviewImage = trimFrameImage(frame, clip: clip) }','if trimDragClipID == clip.id { trimPreviewImage = trimFrameImage(frame, clip: clip) }')
    r('try? await Task.sleep(for: .milliseconds(80))\n            }\n        }\n    }\n\n    private func trimHandle','''try? await Task.sleep(for: .milliseconds(24))
            }
        }
    }

    private func clearTrimFrameSession(keepImage: Bool = false) {
        if keepImage, let image = trimPreviewImage {
            previewStillImage = image; previewStillTime = playhead
        }
        trimPreviewTask?.cancel(); trimPreviewTask = nil
        trimPreviewGenerator?.cancelAllCGImageGeneration(); trimPreviewGenerator = nil
        trimCompositionGenerator?.cancelAllCGImageGeneration(); trimCompositionGenerator = nil
        trimPreviewRequestedTime = nil; trimPreviewImage = nil; trimOverlayTime = nil
        pipTrimID = nil; trimActiveLeading = nil; trimLimitReached = false
    }

    private func cancelMainTrim() {
        guard trimDragClipID != nil else { return }
        if let original = trimUndoSnapshot { project.clips = original.clips }
        trimUndoSnapshot = nil; trimDragClipID = nil
        timelineViewportOffset = trimInitialViewportOffset
        clearTrimFrameSession()
    }

    // 종료 경계는 논리 시간과 실제 디코드 시간을 분리합니다.
    private func placeTrimPlayhead(start: Double, end: Double, leading: Bool) {
        timelineViewportOffset = 0
        playhead = min(project.duration, max(0, leading ? start : end))
        trimPausedBoundary = leading ? nil : (logical: playhead, lower: start)
    }

    private func trimHandle''')
    r('                .fill(AppTheme.accent)\n                .frame(width: 14, height: 48)','''                .fill(trimDragClipID == clip.id && trimActiveLeading == leading ? Color.red : AppTheme.accent)
                .frame(width: 14, height: 48)''')
    r('.highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { value in\n                guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }','''.highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .updating($mainTrimGestureActive) { _, active, transaction in
                    active = true; transaction.disablesAnimations = true
                }.onChanged { value in
                guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }''')
    r('                    trimDragClipID = clip.id\n                    trimDragStart','''                    trimDragClipID = clip.id
                    trimActiveLeading = leading
                    trimPausedBoundary = nil
                    trimDragStart''')
    r('                    trimDragSecondsPerPoint = clip.speed / Double(60 * timelineZoom)','                    trimDragSecondsPerPoint = min(2, max(0.25, clip.speed)) / Double(60 * timelineZoom)')
    r('                let target = leading ? edited.start : max(edited.start, edited.end - 1.0 / 30.0)','''                let hitLimit = leading ? (edited.start <= (edited.sourceStart ?? 0) + 0.0001 || edited.start >= trimDragEnd - 0.1001) : (edited.end >= edited.sourceDuration - 0.0001 || edited.end <= trimDragStart + 0.1001)
                if hitLimit && !trimLimitReached { UISelectionFeedbackGenerator().selectionChanged() }
                trimLimitReached = hitLimit
                let target = leading ? edited.start : max(edited.start, edited.end - min(2, max(0.25, edited.speed)) / 30.0)''')
    r('''                trimPreviewTask?.cancel(); trimPreviewTask = nil
                trimPreviewGenerator?.cancelAllCGImageGeneration(); trimPreviewGenerator = nil
                trimCompositionGenerator?.cancelAllCGImageGeneration(); trimCompositionGenerator = nil
                trimPreviewRequestedTime = nil; trimPreviewImage = nil
                trimOverlayTime = nil
                trimDragClipID = nil
                discardMainClipSpeedDraft()''','''                guard trimDragClipID == clip.id else { return }
                trimDragClipID = nil
                discardMainClipSpeedDraft()''')
    r('''                // 트림 미리보기의 임시 이동을 끝내고 기존 재생 위치를 복원합니다.
                timelineViewportOffset = trimInitialViewportOffset
                playhead = min(playhead, project.duration)
                persist()
                refreshPreview()''','''                if let edited = project.clips.first(where: { $0.id == clip.id }) {
                    let start = clipStart(edited)
                    placeTrimPlayhead(start: start, end: start + edited.duration, leading: leading)
                }
                clearTrimFrameSession(keepImage: true)
                persist()
                refreshPreview()''')
    r('    private func updateSeekPosition(_ value: Double) {\n','    private func updateSeekPosition(_ value: Double) {\n        trimPausedBoundary = nil\n')
    r('    private func togglePlayback() {\n','    private func togglePlayback() {\n        trimPausedBoundary = nil\n')
    r('        let target = PreviewFrameTime.repeatedSourceBoundary(time, clips: project.clips, frameDuration: frame)','''        if !wantsPlayback, let edge = trimPausedBoundary, abs(time - edge.logical) < 0.000001 {
            let safeFrame = frame.isFinite && frame > 0 ? frame : 1.0 / 30.0
            return PreviewFrameTime.decodable(max(edge.lower, edge.logical - safeFrame), duration: duration, frameDuration: safeFrame)
        }
        let target = PreviewFrameTime.repeatedSourceBoundary(time, clips: project.clips, frameDuration: frame)''')
    r('            guard motionDraft == nil, !isLinkedOriginalTrack(row.id), !isTrackLocked(row.id), trackRowDrag == nil,', '            guard motionDraft == nil, trimDragClipID == nil, !isLinkedOriginalTrack(row.id), !isTrackLocked(row.id), trackRowDrag == nil,')
    r('                guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }\n                selectedClipID = clip.id', '                guard pipTrimID == nil, trackDrag == nil, let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }\n                selectedClipID = clip.id')
    r('        RoundedRectangle(cornerRadius: 2).fill(AppTheme.accent).frame(width: 4, height: max(22, height - 12))', '        RoundedRectangle(cornerRadius: 2).fill(trackDrag?.id == row.id && trackDrag?.leading == leading ? Color.red : AppTheme.accent).frame(width: 4, height: max(22, height - 12))')
    # PIP: same edge rules. Old composition covers the shared original range; extension needs a draft composition.
    r('''        return drag.displayRange(duration: project.duration)
    }

    private func timelineRow''','''        if case .pip(let id) = row.id, let layer = project.videoLayers?.first(where: { $0.id == id }), let leading = drag.leading {
            let rate = max(0.25, layer.clip.speed)
            let minimum = min(0.05, max(0, end - start))
            if leading {
                let earliest = max(0, start - (layer.clip.start - (layer.clip.sourceStart ?? 0)) / rate)
                return min(end - minimum, max(earliest, drag.start + drag.delta))...end
            }
            let latest = min(project.duration, start + (layer.clip.sourceDuration - layer.clip.start) / rate)
            return start...max(start, min(latest, max(start + minimum, drag.end + drag.delta)))
        }
        return drag.displayRange(duration: project.duration)
    }

    private func timelineRow''')
    r('''            trackDrag?.delta = Double(event.translation.width / pps)
        }.onEnded { event in
            guard trackDrag?.id == row.id, trackDrag?.leading == leading else { return }''','''            trackDrag?.delta = Double(event.translation.width / pps)
            if case .pip(let id) = row.id, let leading {
                requestPIPTrimFrame(id: id, row: row, leading: leading)
            }
        }.onEnded { event in
            guard trackDrag?.id == row.id, trackDrag?.leading == leading else { return }''')
    r('''            trackDrag = nil
            guard abs(range.lowerBound - row.start) > 0.001 || abs(range.upperBound - row.end) > 0.001 else { return }
            applyTrackRange(row, range: range, edge: edge)''','''            trackDrag = nil
            if pipTrimID != nil { clearTrimFrameSession(keepImage: true) }
            guard abs(range.lowerBound - row.start) > 0.001 || abs(range.upperBound - row.end) > 0.001 else { return }
            applyTrackRange(row, range: range, edge: edge)''')
    r('''                project.videoLayers?[index] = layer
            }
            persist(); refreshPreview()
        case .music:''','''                project.videoLayers?[index] = layer
                if let edge { placeTrimPlayhead(start: layer.start, end: layer.start + layer.clip.duration, leading: edge) }
            }
            persist(); refreshPreview()
        case .music:''')
    r('    private func isTrackHidden(_ track: TrackKind) -> Bool {','''    private func requestPIPTrimFrame(id: UUID, row: StudioTrack, leading: Bool) {
        if pipTrimID != id {
            clearTrimFrameSession()
            pipTrimID = id; trimPausedBoundary = nil
            trimPreviewImage = previewStillImage
            cancelPreviewStill(clear: false)
            seekGeneration = UUID()
            pendingPreviewSeek = nil; playAfterPreviewSeek = false; isSeeking = false
            player.currentItem?.cancelPendingSeeks()
        }
        let range = displayRange(row)
        let target = leading ? range.lowerBound : max(range.lowerBound, range.upperBound - 1.0 / 30.0)
        trimPreviewRequestedTime = target
        guard trimPreviewTask == nil else { return }
        trimPreviewTask = Task { @MainActor in
            var last: Double?
            while !Task.isCancelled, pipTrimID == id {
                if let time = trimPreviewRequestedTime, time != last {
                    last = time
                    do {
                        let generator: AVAssetImageGenerator
                        if time >= row.start, time < row.end, let item = player.currentItem, !previewLoading {
                            generator = AVAssetImageGenerator(asset: item.asset)
                            generator.videoComposition = item.videoComposition
                        } else {
                            // 기존 합성 범위 밖으로 늘릴 때만 임시 합성을 준비합니다. 동시 작업은 하나로 제한합니다.
                            var draft = project
                            guard let index = draft.videoLayers?.firstIndex(where: { $0.id == id }), var layer = draft.videoLayers?[index] else { return }
                            if leading {
                                let delta = time - layer.start
                                layer.clip.start = max(layer.clip.sourceStart ?? 0, layer.clip.start + delta * layer.clip.speed)
                                layer.start = time
                            } else {
                                layer.clip.end = min(layer.clip.sourceDuration, max(layer.clip.start + 0.05, layer.clip.start + (time + 1.0 / 30.0 - layer.start) * layer.clip.speed))
                            }
                            draft.videoLayers?[index] = layer
                            let result = try await CompositionBuilder.make(project: draft, library: library, quality: .p720, forceCustomVideoComposition: true)
                            generator = AVAssetImageGenerator(asset: result.composition)
                            generator.videoComposition = result.videoComposition
                        }
                        guard !Task.isCancelled, pipTrimID == id else { return }
                        generator.maximumSize = CGSize(width: 640, height: 640)
                        generator.requestedTimeToleranceBefore = .zero
                        generator.requestedTimeToleranceAfter = .zero
                        trimCompositionGenerator = generator
                        let (frame, _) = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
                        guard !Task.isCancelled, pipTrimID == id else { return }
                        trimPreviewImage = UIImage(cgImage: frame); trimOverlayTime = time
                    } catch { /* 정상 프레임을 유지하고 최종 확정 시 정밀 합성합니다. */ }
                }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    private func isTrackHidden(_ track: TrackKind) -> Bool {''')
    r('            } else if let previewError {\n                VStack(spacing: 10) {', '            } else if trimDragClipID == nil && pipTrimID == nil, let previewError {\n                VStack(spacing: 10) {')
    r('            } else if !wantsPlayback, let stillError = previewStillError {','            } else if trimDragClipID == nil && pipTrimID == nil && !wantsPlayback, let stillError = previewStillError {')
    # Use last completed main frame's overlay time, not latest unrendered request.
    r('if trimDragClipID == clip.id { trimPreviewImage = UIImage(cgImage: frame) }','''if trimDragClipID == clip.id { trimPreviewImage = UIImage(cgImage: frame); if let edited = project.clips.first(where: { $0.id == clip.id }) { trimOverlayTime = clipStart(edited) + max(0, (time - edited.start) / min(2, max(0.25, edited.speed))) } }''')
    r('                trimOverlayTime = clipStart(edited) + (target - edited.start) / min(2, max(0.25, edited.speed))','                // 오버레이 시간은 완료된 프레임과 함께 갱신합니다.')
    r('if trimDragClipID == clip.id { trimPreviewImage = trimFrameImage(frame, clip: clip) }','''if trimDragClipID == clip.id {
                            trimPreviewImage = trimFrameImage(frame, clip: clip)
                            if let edited = project.clips.first(where: { $0.id == clip.id }) {
                                trimOverlayTime = clipStart(edited) + max(0, (time - edited.start) / min(2, max(0.25, edited.speed)))
                            }
                        }''')
    return s

def spec(s):
    if 'TL-003 live trim v2' in s:return s
    old='- 트림 중 합성 결과를 유지하고 변경 후 같은 재생시간에서 화면과 레이어가 맞는지 확인. 기존 짧은 연속 원본은 프리뷰 최적화로 내부 병합될 수 있으나 사용자에게 보이는 클립 경계·편집 이력은 유지한다.'
    new='''- 영상/PIP 트림 중 실제 재생헤드 시간은 고정하고 조작하는 시작/종료 프레임을 별도로 미리보기한다. 손을 떼면 해당 영상 경계로 재생헤드를 이동한다. 오른쪽 경계에서는 다음 클립이 아니라 현재 클립의 마지막 유효 프레임을 표시한다. 일반 재생/탐색을 시작하면 경계 전용 디코딩을 해제한다.
- 빠른 프레임은 완료되는 순서로 표시하며 최신 요청으로 이어간다. 드래그 중 일반 로딩 표시를 피하고 마지막 정상 프레임을 유지한다. 원본 범위를 확장할 때 임시 미리보기는 최종 정밀 합성과 다를 수 있으며 확정 후 실제 합성으로 검증한다.
- 연결 원본 소리의 타임라인 길이/파형은 영상과 동기화한다. 드래그 완료 시 Undo 한 번, 취소 시 원래 구간 복원. 텍스트·스티커·GIF·오디오·효과는 실시간 표시를 유지하고 트림 종료 시 재생헤드를 강제로 이동하지 않는다.
- 기존 짧은 연속 원본은 프리뷰 최적화로 내부 병합될 수 있으나 사용자에게 보이는 클립 경계·편집 이력은 유지한다. 스냅은 추가 검증/개선 목표로 유지한다.'''
    # Accept document after the previous build-fix patch too, without clobbering its changes.
    s=replace(s,old,new)
    def bump(m):
        a,b,c=map(int,m.groups());return f'| 문서 버전 | {a}.{b}.{c+1} |'
    s,n=re.subn(r'\| 문서 버전 \| (\d+)\.(\d+)\.(\d+) \|',bump,s,count=1)
    if n!=1:raise ValueError('사양서 버전 행 없음')
    anchor='## 17. 변경 이력 / 의사결정 기록'
    s=replace(s,anchor,anchor+'\n\n- 2026-11-30 — TL-003 live trim v2: 영상/PIP 경계 미리보기 및 커서 이동, 빠른 프레임 표시, 취소 복원. iOS 패치 제공 단계; Xcode/실기기 미검증. QA-05 확장: 좌우 늘리기/줄이기, 인접 영상 경계, PIP, 연결 오디오, 취소/Undo, 스크럽 재개, Full/Lite 빌드 확인.')
    return s

def main():
    p=argparse.ArgumentParser();p.add_argument('--check',action='store_true');p.add_argument('--reverse',action='store_true');a=p.parse_args()
    root=Path.cwd(); paths=['ios/VideoEditApp/Views/EditorView.swift','FRAME_SPEC.md']; backup=root/'.git/frame_live_trim_backup.json'
    if not all((root/x).is_file() for x in paths):raise ValueError('FRAME 저장소 최상위에서 실행하세요.')
    old={x:(root/x).read_text() for x in paths}
    if a.reverse:
        data=json.loads(backup.read_text());new=data['before']
        if any(old[x]!=data['after'][x] for x in paths):raise ValueError('후속 수정이 존재하여 안전한 롤백을 중단합니다.')
    else:
        new={paths[0]:editor(old[paths[0]]),paths[1]:spec(old[paths[1]])}
    if old==new: print('이미 적용됨');return
    if a.check: print('패치 가능: '+', '.join(paths));return
    if not a.reverse:
        if backup.exists():raise ValueError('기존 백업이 있습니다. 덮어쓰지 않습니다.')
        backup.write_text(json.dumps({'before':old,'after':new},ensure_ascii=False))
    try:
        for x in paths:(root/x).write_text(new[x])
    except Exception:
        for x in paths:(root/x).write_text(old[x])
        raise
    if a.reverse:backup.unlink()
    print('롤백 완료' if a.reverse else '패치 적용 완료: '+', '.join(paths))
if __name__=='__main__':
    try: main()
    except Exception as e:print('패치 중단:',e,file=sys.stderr);sys.exit(1)
