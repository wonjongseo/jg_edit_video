import SwiftUI
import UIKit
import AVKit
import PhotosUI
import Photos
import UniformTypeIdentifiers
import ImageIO
import Speech
import Translation
import AudioToolbox
import Vision

// 편집 상태는 EditorView가 단일 소유하며 기능별 메서드만 분리합니다.
extension EditorView {
    func chooseTool(_ title: String) {
        if title == "경계선" { showCanvasBoundary.toggle(); return }
        let previousRoute = captureToolReturnRoute()
        discardMainClipRotationDraft()
        finishMotionEditor(save:true)
        mainClipTool = nil; mainClipSpeedDraft = nil; globalToolReturn = nil
        if title == "텍스트" { beginTextMode(nil); return }
        if title == "스티커" { beginStickerMode(nil); return }
        if title == "오디오" { beginAudioMode(); return }
        if ["캔버스", "효과", "필터"].contains(title) {
            globalToolReturn = previousRoute
            if title == "캔버스" { beginCanvasMode() }
            else if title == "효과" { beginEffectMode() }
            else { beginColorMode() }
            if !canvasMode && effectDraft == nil && colorDraft == nil { returnFromMainClipGlobalTool() }
            return
        }
        audioFadeDraft = nil
        audioTimelineTool = nil; audioSpeedDraft = nil; audioOpenedFromMore = false
        activeTool = title
        inspectorOpen = true
        if ["자르기", "캔버스", "효과", "필터"].contains(title) {
            selectedTrack = nil; pipSelection = nil; overlaySelection = nil
            if selectedClip == nil {
                selectedClipID = project.clips.first(where: { playhead < clipStart($0) + $0.duration })?.id ?? project.clips.last?.id
            }
            if title == "자르기", selectedClip != nil { mainClipTool = .actions }
        } else if title == "텍스트" || title == "스티커" {
            if let item = project.canvasOverlays.last(where: { ($0.text != nil) == (title == "텍스트") && $0.interval(duration: project.duration).contains(playhead) }) {
                overlaySelection = item.id; selectedTrack = .overlay(item.id); pipSelection = nil
            } else { overlaySelection = nil }
        }
    }

    func trackOverlay(_ item: CanvasOverlay, boxSize: Double) {
        guard !trackingOverlay, item.locked != true else { return }
        let interval = item.interval(duration: project.duration)
        let start = max(interval.lowerBound, playhead)
        guard interval.upperBound > start + 0.05 else { return }
        let snapshot = project
        let initial = MotionPoint.position(item.motion, at: start, fallback: CGPoint(x: item.x, y: item.y))
        pausePlayback(); trackingOverlay = true
        Task {
            defer { trackingOverlay = false }
            do {
                var scene = snapshot
                scene.videoLayers = scene.videoLayers?.map { layer in var copy = layer; copy.hidden = true; return copy }
                let composition = try await CompositionBuilder.make(project: scene, library: library, quality: .p480)
                let positions = try await Task.detached(priority: .userInitiated) {
                    try ObjectTracker.positions(asset: composition.composition, videoComposition: composition.videoComposition,
                                                from: start, to: interval.upperBound, center: initial, boxSize: boxSize)
                }.value
                guard project.id == snapshot.id, project.clips == snapshot.clips, project.canvas == snapshot.canvas,
                      let index = project.overlays?.firstIndex(where: { $0.id == item.id }), project.overlays?[index] == item else { throw ObjectTrackingError.changed }
                pushUndo()
                let old = (item.motion ?? []).filter { $0.time < start || $0.time > interval.upperBound }
                project.overlays?[index].motion = (old + positions).sorted { $0.time < $1.time }
                persist(); refreshPreview()
            } catch { importError = error.localizedDescription }
        }
    }

    func trackVideoLayer(_ layer: VideoLayer, boxSize: Double) {
        guard !trackingOverlay, layer.locked != true, previewCanvas.width > 0, previewCanvas.height > 0 else { return }
        let start = max(layer.start, playhead)
        let end = min(project.duration, layer.start + layer.clip.duration)
        guard end > start + 0.05 else { return }
        let snapshot = project
        let index = (project.videoLayers ?? []).firstIndex(where: { $0.id == layer.id }) ?? 0
        let size = layer.fittedSize(in: previewCanvas, source: pipSizes[layer.id] ?? CGSize(width: 1, height: 1))
        let initial = layer.position(index: index, in: previewCanvas, size: size, at: start)
        pausePlayback(); trackingOverlay = true
        Task {
            defer { trackingOverlay = false }
            do {
                var scene = snapshot
                scene.videoLayers = scene.videoLayers?.map { item in var copy = item; copy.hidden = true; return copy }
                let composition = try await CompositionBuilder.make(project: scene, library: library, quality: .p480)
                let positions = try await Task.detached(priority: .userInitiated) {
                    try ObjectTracker.positions(asset: composition.composition, videoComposition: composition.videoComposition, from: start, to: end, center: initial, boxSize: boxSize)
                }.value
                guard project.id == snapshot.id, project.clips == snapshot.clips, project.canvas == snapshot.canvas,
                      let index = project.videoLayers?.firstIndex(where: { $0.id == layer.id }), project.videoLayers?[index] == layer else { throw ObjectTrackingError.changed }
                pushUndo()
                let old = (layer.motion ?? []).filter { $0.time < start - layer.start || $0.time > end - layer.start }
                let relative = positions.map { MotionPoint(time: $0.time - layer.start, x: $0.x, y: $0.y, easing: $0.easing) }
                project.videoLayers?[index].motion = (old + relative).sorted { $0.time < $1.time }
                persist(); refreshPreview()
            } catch { importError = error.localizedDescription }
        }
    }

    func generateSpeech(for item: CanvasOverlay, language: String) {
        guard !generatingSpeech, let text = item.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let projectID = project.id
        let start = min(max(0, item.visibleFrom ?? playhead), project.duration)
        guard start < project.duration else { return }
        let name = "speech_\(UUID().uuidString).caf"
        let destination = library.projectFile(name, projectID: projectID)
        pausePlayback(); generatingSpeech = true
        Task {
            defer { generatingSpeech = false }
            do {
                let writer = SpeechFileWriter()
                try await writer.render(text: text, language: language, destination: destination)
                guard project.id == projectID else { try? FileManager.default.removeItem(at: destination); return }
                addCue(AudioCue(file: name, label: "음성 내레이션", start: start, kind: "voice"))
            } catch {
                try? FileManager.default.removeItem(at: destination)
                importError = error.localizedDescription
            }
        }
    }

    func applyTranslatedCaptions(original: [CanvasOverlay], translated: [String], keepOriginal: Bool) {
        guard original.count == translated.count,
              original.allSatisfy({ old in project.canvasOverlays.contains(where: { $0 == old }) }) else {
            importError = "번역하는 동안 원본 텍스트가 변경되어 결과를 적용하지 않았습니다."
            return
        }
        pausePlayback(); pushUndo()
        var overlays = project.canvasOverlays
        for (item, text) in zip(original, translated) {
            guard let index = overlays.firstIndex(where: { $0.id == item.id }) else { continue }
            if keepOriginal {
                var copy = item
                copy.id = UUID(); copy.text = text
                copy.y = max(0.05, item.y - 0.1)
                copy.motion = item.motion?.map { point in
                    var value = point; value.y = max(0.05, point.y - 0.1); return value
                }
                overlays.append(copy)
            } else { overlays[index].text = text }
        }
        project.overlays = overlays
        persist(); refreshPreview()
    }

    func generateCaptions(locale: String) {
        guard !generatingCaptions else { return }
        pausePlayback(); generatingCaptions = true
        let clips = project.clips
        let projectID = project.id
        Task {
            defer { generatingCaptions = false }
            do {
                let cues = try await OnDeviceCaptions.transcribe(clips: clips, projectID: projectID, library: library, locale: locale)
                guard project.id == projectID, project.clips == clips else { throw CaptionRecognitionError.projectChanged }
                guard !cues.isEmpty else { importError = "인식된 음성이 없습니다."; return }
                pushUndo()
                project.overlays = project.canvasOverlays + cues.map { CanvasOverlay(text: $0.text, x: 0.5, y: 0.85, visibleFrom: $0.start, visibleUntil: $0.end) }
                persist(); refreshPreview()
            } catch { importError = error.localizedDescription }
        }
    }

    func overlayInspector(_ item: CanvasOverlay) -> some View {
        HStack(spacing: 8) {
            Button(item.locked == true ? "잠금 해제" : "잠금", systemImage: item.locked == true ? "lock.open" : "lock") {
                guard let index = project.overlays?.firstIndex(where: { $0.id == item.id }) else { return }
                pushUndo(); project.overlays?[index].locked = item.locked != true; persist()
            }
            HStack(spacing: 8) {
            if item.text != nil {
                if item.textBoxHeight != nil {
                    Button("높이 자동", systemImage: "arrow.up.and.down") { editOverlay(item) { $0.textBoxHeight = nil } }
                }
                Menu(generatingSpeech ? "음성 생성 중…" : "음성으로 만들기") {
                    Button("한국어") { generateSpeech(for: item, language: "ko-KR") }
                    Button("English") { generateSpeech(for: item, language: "en-US") }
                    Button("日本語") { generateSpeech(for: item, language: "ja-JP") }
                }.disabled(generatingSpeech || (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Menu("글꼴") {
                    Button("글꼴 가져오기") { beginFontImport(for: item) }
                    Button("시스템") { editOverlay(item) { $0.fontName = nil; $0.fontFile = nil } }
                    ForEach(["HelveticaNeue", "Georgia", "Menlo", "AvenirNext-Bold"], id: \.self) { font in
                        Button(font) { editOverlay(item) { $0.fontName = font; $0.fontFile = nil } }
                    }
                }
                Menu("색상") {
                    ForEach(["흰색", "검정", "빨강", "노랑", "파랑"], id: \.self) { label in
                        Button(label) { editOverlay(item) { $0.textColor = ["흰색":"FFFFFF", "검정":"000000", "빨강":"FF334F", "노랑":"FFD84D", "파랑":"58A6FF"][label] } }
                    }
                }
                Menu("서식") {
                    Button("왼쪽 정렬") { editOverlay(item) { $0.textAlignment = "left" } }
                    Button("가운데 정렬") { editOverlay(item) { $0.textAlignment = "center" } }
                    Button("오른쪽 정렬") { editOverlay(item) { $0.textAlignment = "right" } }
                    Button("기울임") { editOverlay(item) { $0.isItalic = !($0.isItalic ?? false) } }
                    Button("밑줄") { editOverlay(item) { $0.isUnderlined = !($0.isUnderlined ?? false) } }
                    Button("외곽선") { editOverlay(item) { $0.outline = !($0.outline ?? false) } }
                    Button("자간 넓게") { editOverlay(item) { $0.letterSpacing = min(10, ($0.letterSpacing ?? 0) + 1) } }
                    Button("자간 좁게") { editOverlay(item) { $0.letterSpacing = max(-2, ($0.letterSpacing ?? 0) - 1) } }
                    Button("행간 넓게") { editOverlay(item) { $0.lineSpacing = min(12, ($0.lineSpacing ?? 0) + 1) } }
                    Button("행간 좁게") { editOverlay(item) { $0.lineSpacing = max(0, ($0.lineSpacing ?? 0) - 1) } }
                    Button(item.textShadow == true ? "그림자 끄기" : "그림자 켜기") { editOverlay(item) { $0.textShadow = $0.textShadow != true } }
                }
                Menu("배경") {
                    Button("스타일 기본값") { editOverlay(item) { $0.textBackground = nil; $0.textBackgroundOpacity = nil } }
                    Button("투명") { editOverlay(item) { $0.textBackground = "transparent"; $0.textBackgroundOpacity = nil } }
                    ForEach(["검정", "흰색", "빨강", "파랑"], id: \.self) { label in
                        Button(label) { editOverlay(item) { $0.textBackground = ["검정":"000000", "흰색":"FFFFFF", "빨강":"FF334F", "파랑":"58A6FF"][label] } }
                    }
                }
                Button("서식 전체 적용") {
                    pushUndo()
                    for index in (project.overlays ?? []).indices where project.overlays?[index].text != nil && project.overlays?[index].locked != true {
                        project.overlays?[index].applyTextStyle(from: item)
                    }
                    persist()
                }
                Menu("스타일") {
                    ForEach(["기본", "클린", "페이퍼", "바이올렛", "시네마"], id: \.self) { label in
                        Button(label) { editOverlay(item) { $0.style = ["클린":"clean", "페이퍼":"paper", "바이올렛":"violet", "시네마":"cinema"][label] } }
                    }
                }
            }
            if item.text != nil {
                Menu("변형") {
                    Button("크게 +") { editOverlay(item) { $0.setScale(min(2, $0.scale(at: playhead) + 0.15), at: playhead) } }
                    Button("작게 −") { editOverlay(item) { $0.setScale(max(0.35, $0.scale(at: playhead) - 0.15), at: playhead) } }
                    Button("왼쪽 15°") { editOverlay(item) { $0.setRotation($0.rotation(at: playhead) - 15, at: playhead) } }
                    Button("오른쪽 15°") { editOverlay(item) { $0.setRotation($0.rotation(at: playhead) + 15, at: playhead) } }
                    Button("초기화") { editOverlay(item) { $0.scale = nil; $0.rotation = nil; $0.opacity = nil; $0.scaleMotion = nil; $0.rotationMotion = nil; $0.opacityMotion = nil } }
                }
                Menu("투명도") {
                    ForEach([25, 50, 75, 100], id: \.self) { value in
                        Button("\(value)%") { editOverlay(item) { $0.setOpacity(Double(value) / 100, at: playhead) } }
                    }
                }
            }
            Menu(trackingOverlay ? "피사체 추적 중…" : "피사체 추적") {
                Button("작은 피사체") { trackOverlay(item, boxSize: 0.1) }
                Button("중간 피사체") { trackOverlay(item, boxSize: 0.2) }
                Button("큰 피사체") { trackOverlay(item, boxSize: 0.4) }
            }.disabled(trackingOverlay || playhead < (item.visibleFrom ?? 0) || playhead >= (item.visibleUntil ?? project.duration))
            Menu("시간·모션") {
                Button("재생 헤드부터 표시") { editOverlay(item) { $0.visibleFrom = playhead } }
                    .disabled(playhead >= (item.visibleUntil ?? project.duration))
                Button("재생 헤드까지 표시") { editOverlay(item) { $0.visibleUntil = playhead } }
                    .disabled(playhead <= (item.visibleFrom ?? 0))
            }
            Button("복제", systemImage: "plus.square.on.square") {
                pushUndo(); var copy = item; copy.id = UUID()
                copy.x = min(0.95, copy.x + 0.05); copy.y = min(0.95, copy.y + 0.05)
                copy.motion = nil
                project.overlays = project.canvasOverlays + [copy]; overlaySelection = copy.id; selectedTrack = .overlay(copy.id); persist()
            }
            Button("맨 앞으로", systemImage: "square.3.layers.3d.top.filled") {
                pushUndo(); project.overlays = project.canvasOverlays.filter { $0.id != item.id } + [item]; persist()
            }
            Button(item.hidden == true ? "표시" : "숨기기", systemImage: item.hidden == true ? "eye" : "eye.slash") {
                editOverlay(item) { $0.hidden = $0.hidden != true }
            }
            Button("삭제", role: .destructive) {
                pushUndo(); project.overlays = project.canvasOverlays.filter { $0.id != item.id }; overlaySelection = nil; selectedTrack = nil; persist()
            }

            }.disabled(item.locked == true)
        }.buttonStyle(.bordered)
    }

    func layerInspector(_ layer: VideoLayer) -> some View {
        HStack(spacing: 8) {
            Button(layer.locked == true ? "잠금 해제" : "잠금", systemImage: layer.locked == true ? "lock.open" : "lock") {
                guard let index = project.videoLayers?.firstIndex(where: { $0.id == layer.id }) else { return }
                pushUndo(); project.videoLayers?[index].locked = layer.locked != true; persist()
            }
            HStack(spacing: 8) {
            Menu("크기") {
                ForEach([50, 100, 150, 200, 300], id: \.self) { value in
                    Button("\(value)%") { editLayer(layer) { $0.setScale(Double(value) / 100, at: playhead) } }
                }
            }
            Menu("회전") {
                Button("왼쪽 15°") { editLayer(layer) { $0.setRotation($0.rotation(at: playhead) - 15, at: playhead) } }
                Button("오른쪽 15°") { editLayer(layer) { $0.setRotation($0.rotation(at: playhead) + 15, at: playhead) } }
                Button("초기화") { editLayer(layer) { $0.setRotation(0, at: playhead) } }
            }
            Button("합성 편집",systemImage:"square.on.square") { beginAdvancedVisual(.mask,layer:layer) }
                .disabled(layer.locked == true || layer.hidden == true)
            Menu("투명도") {
                ForEach([25, 50, 75, 100], id: \.self) { value in
                    Button("\(value)%") { editLayer(layer) { $0.setOpacity(Double(value) / 100, at: playhead) } }
                }
            }
            Menu("속도") {
                ForEach([0.5, 1, 1.5, 2], id: \.self) { value in
                    Button(String(format: "%.1f×", value)) {
                        editLayer(layer) { updated in
                            let ratio = min(10, max(0.25, updated.clip.speed))/min(2,max(0.25,value))
                            var tracks = updated.visualTracks
                            for channel in VisualMotionChannel.allCases {
                                tracks[channel] = tracks[channel]?.map { point in
                                    var p = point; p.time *= ratio; return p
                                }
                            }
                            updated.visualTracks = tracks; updated.clip.speed = value
                        }
                    }
                }
            }
            Menu("음량") {
                ForEach([0, 25, 50, 100], id: \.self) { value in
                    Button("\(value)%") { editLayer(layer) { $0.clip.volume = Float(value) / 100 } }
                }
            }
            Button("복제", systemImage: "plus.square.on.square") {
                pushUndo(); var copy = layer; copy.clip.id = UUID()
                project.videoLayers = (project.videoLayers ?? []) + [copy]; pipSelection = copy.id; selectedTrack = .pip(copy.id)
                persist(); refreshPreview()
            }
            Button("맨 앞으로", systemImage: "square.3.layers.3d.top.filled") {
                pushUndo(); project.videoLayers = (project.videoLayers ?? []).filter { $0.id != layer.id } + [layer]; persist(); refreshPreview()
            }
            Menu(trackingOverlay ? "피사체 추적 중…" : "피사체 추적") {
                Button("작은 피사체") { trackVideoLayer(layer, boxSize: 0.1) }
                Button("중간 피사체") { trackVideoLayer(layer, boxSize: 0.2) }
                Button("큰 피사체") { trackVideoLayer(layer, boxSize: 0.4) }
            }.disabled(trackingOverlay || playhead < layer.start || playhead >= layer.start + layer.clip.duration)
            Button("위치 초기화") { editLayer(layer) { $0.x = nil; $0.y = nil; $0.motion = nil } }
            Button(layer.hidden == true ? "표시" : "숨기기", systemImage: layer.hidden == true ? "eye" : "eye.slash") {
                editLayer(layer) { $0.hidden = $0.hidden != true }
            }
            Button("삭제", role: .destructive) {
                pushUndo(); project.videoLayers?.removeAll { $0.id == layer.id }; pipSelection = nil; selectedTrack = nil; persist(); refreshPreview()
            }

            }.disabled(layer.locked == true)
        }.buttonStyle(.bordered)
    }

    // MARK: - 오디오 전용 편집 화면
}
