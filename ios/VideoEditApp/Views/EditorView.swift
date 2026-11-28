import SwiftUI
import UIKit
import AVKit
import PhotosUI
import UniformTypeIdentifiers

private struct ClipThumbnailStrip: View {
    let url: URL
    let start: Double
    let end: Double
    @State private var images: [UIImage] = []

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geometry.size.width / CGFloat(max(images.count, 1)), height: geometry.size.height)
                        .clipped()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .task(id: "\(url.path)-\(start)-\(end)") {
            images = []
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 120, height: 120)
            for index in 0..<4 {
                if Task.isCancelled { return }
                let seconds = start + (end - start) * (Double(index) + 0.5) / 4
                if let (image, _) = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)) {
                    images.append(UIImage(cgImage: image))
                }
            }
        }
    }
}

// AVPlayerLayer는 시스템 재생 버튼과 편집기 재생 버튼의 충돌을 방지합니다.
private final class EditorPlayerSurface: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
private struct EditorPlayerView: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> EditorPlayerSurface {
        let view = EditorPlayerSurface()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }
    func updateUIView(_ view: EditorPlayerSurface, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}

private struct ArtworkPreview: View {
    let item: CanvasOverlay
    let size: CGSize
    let gifURL: URL?
    let time: Double
    @State private var frames: [(CGImage, Double)] = []
    @State private var image: UIImage?
    // 크기 조절 중 매 프레임 텍스트와 스티커 이미지를 다시 그리지 않습니다.
    private var renderSize: CGSize {
        let width = max(64, (size.width * 2 / 64).rounded(.up) * 64)
        let aspect = size.width > 0 ? size.height / size.width : 1
        return CGSize(width: width, height: max(1, (width * aspect).rounded()))
    }
    var body: some View {
        Color.clear.overlay {
            if let frame = GIFFrames.frame(frames, at: time) { Image(uiImage: UIImage(cgImage: frame)).resizable().scaledToFit() }
            else if let image { Image(uiImage: image).resizable().scaledToFit() }
        }
        .frame(width: size.width, height: size.height)
        .task(id: "\(item.text ?? "")-\(item.style ?? "")-\(item.sticker ?? "")-\(item.textColor ?? "")-\(item.fontName ?? "")-\(item.textAlignment ?? "")-\(item.isItalic ?? false)-\(item.isUnderlined ?? false)-\(item.outline ?? false)-\(item.letterSpacing ?? 0)-\(renderSize.width)-\(renderSize.height)") {
            // 미리보기용 2배 해상도 래스터는 위치 변경 중 재생성하지 않습니다.
            frames = gifURL.map { GIFFrames.load($0) } ?? []
            image = OverlayArtwork.image(for: item, size: renderSize)
        }
    }
}

private enum TrackKind: Hashable {
    case overlay(UUID), pip(UUID), cue(UUID), music
}
private struct StudioTrack: Identifiable {
    var id: TrackKind
    var title: String
    var icon: String
    var color: Color
    var start: Double
    var end: Double
    var editableEdges: Bool
}
private struct TransitionBoundary: Identifiable {
    let id: UUID
    let nextID: UUID
}

private struct TrackDrag {
    var id: TrackKind
    var start: Double
    var end: Double
    var leading: Bool? = nil
    var delta: Double = 0
}

struct EditorView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @Environment(\.dismiss) private var dismiss
    @State var project: EditProject
    @State private var player = AVPlayer()
    @State private var wantsPlayback = false
    @State private var isSeeking = false
    @State private var seekGeneration = UUID()
    @State private var selectedTrack: TrackKind?
    @State private var trackDrag: TrackDrag?
    @State private var pipSelection: UUID?
    @State private var pipDragStart: CGPoint?
    @State private var pipDragPosition: CGPoint?
    @State private var pipSizes: [UUID: CGSize] = [:]
    @State private var audioDurations: [String: Double] = [:]
    @State private var inspectorOpen = true
    @State private var showGIFPicker = false
    @State private var showStickerPalette = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var playhead: Double = 0
    @State private var transitionBoundary: TransitionBoundary?
    @State private var cutMark: (id: UUID, source: Double)?
    @State private var selectedClipID: UUID?
    @State private var previewTask: Task<Void, Never>?
    @State private var previewLoading = false
    @State private var previewError: String?
    @State private var history: [EditorSnapshot] = []
    @State private var redoHistory: [EditorSnapshot] = []
    @State private var showExport = false
    @State private var previewCanvas: CGSize = .zero
    @State private var overlaySelection: UUID?
    @State private var editingOverlay: UUID?
    @State private var overlayDragStart: CGPoint?
    @State private var addingVideoLayer = false
    @State private var titleDraft = ""
    @State private var showTitleEditor = false
    @State private var canvasMode = false
    @State private var canvasTab = "비율"
    @State private var canvasBackgroundPrepared = false
    @State private var canvasPinchBase: Double?
    @State private var canvasRefreshTask: Task<Void, Never>?
    @State private var canvasOriginal: EditorSnapshot?
    @State private var canvasHistory: [EditorSnapshot] = []
    @State private var canvasRedo: [EditorSnapshot] = []
    @State private var showBackgroundPicker = false
    @State private var backgroundItem: PhotosPickerItem?
    @State private var textMode = false
    @State private var textModeOriginal: [CanvasOverlay] = []
    @State private var textModeHistory: [EditorSnapshot] = []
    @State private var textModeRedo: [EditorSnapshot] = []
    @State private var textTab = "입력"
    @State private var animationTab = "인"
    @State private var textAnimationPreviewTime: Double = 0
    @FocusState private var textFocused: Bool
    @State private var recorder: AVAudioRecorder?
    @State private var recordingStart = 0.0
    @State private var preparingRecording = false
    @State private var showAudioLibrary = false
    @State private var audioLibraryTab = "음악"
    @State private var audioSearch = ""
    @State private var audioCategory = "전체"
    @State private var audioPreview: AVAudioPlayer?
    @State private var playingAudio: String?
    @State private var showMusicPicker = false
    @State private var showAddPicker = false
    @State private var addItems: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var importError: String?
    @State private var showFullPreview = false
    @State private var exportError: String?
    @State private var activeTool = "자르기"
    @State private var playerTimeObserver: Any?
    @State private var clipDragID: UUID?
    @State private var clipDragOffset: CGSize = .zero
    @State private var trimDragClipID: UUID?
    @State private var trimDragStart: Double = 0
    @State private var trimDragEnd: Double = 0
    @State private var trimPreviewImage: UIImage?
    @State private var trimPreviewGenerator: AVAssetImageGenerator?
    @State private var trimPreviewTask: Task<Void, Never>?
    @State private var trimPreviewRequestedTime: Double?
    @State private var trimDragSecondsPerPoint: Double = 0
    @State private var timelineViewportOffset: Double = 0
    @State private var trimInitialViewportOffset: Double = 0
    private var timelineCenterTime: Double { playhead + timelineViewportOffset }
    @State private var lastScale: CGFloat = 1
    @State private var timelineZoom: CGFloat = 1
    @State private var userTimelineHeight: CGFloat?
    @GestureState private var timelineResizeTranslation: CGFloat = 0
    @State private var scrubStart: Double?

    private let tools = [("scissors", "자르기"), ("arrow.left.arrow.right", "순서"), ("speedometer", "속도"), ("rectangle", "캔버스"), ("speaker.wave.2", "오디오"), ("sparkles", "효과"), ("textformat", "텍스트"), ("star", "스티커"), ("camera.filters", "필터"), ("rectangle.on.rectangle", "영상 레이어")]

    var body: some View {
        GeometryReader { geometry in
            Group {
                if canvasMode {
                    if geometry.size.width > geometry.size.height {
                        HStack(spacing: 0) { VStack { canvasPreview.frame(maxWidth: .infinity, maxHeight: .infinity); playbackBar }; canvasPanel.frame(width: geometry.size.width * 0.43) }
                    } else {
                        VStack(spacing: 0) { canvasPreview.frame(maxWidth: .infinity, maxHeight: .infinity); playbackBar; canvasPanel }
                    }
                } else if textMode {
                    if geometry.size.width > geometry.size.height {
                        HStack(spacing: 0) { preview.frame(maxWidth: .infinity, maxHeight: .infinity); textModePanel.frame(width: geometry.size.width * 0.43) }
                    } else {
                        VStack(spacing: 0) { preview.frame(maxWidth: .infinity, maxHeight: .infinity); textModePanel }
                    }
                } else if geometry.size.width > geometry.size.height {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            preview.frame(maxWidth: .infinity, maxHeight: .infinity)
                            playbackBar
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        VStack(spacing: 0) {
                            topBar
                            timeline.frame(maxHeight: .infinity)
                            toolPanel
                        }
                        .frame(width: geometry.size.width * 0.48)
                    }
                } else {
                    VStack(spacing: 0) {
                        topBar
                        preview.frame(maxHeight: .infinity)
                        playbackBar
                            .padding(.top, 10)
                            .background(AppTheme.surface)
                            .overlay(alignment: .top) {
                                Capsule().fill(AppTheme.secondaryText.opacity(0.65))
                                    .frame(width: 36, height: 4).padding(.top, 2)
                                    .allowsHitTesting(false)
                            }
                            .contentShape(Rectangle())
                            .simultaneousGesture(timelineResizeGesture(availableHeight: geometry.size.height))
                            .accessibilityHint("위아래로 드래그하여 타임라인 높이 조절")
                        timeline.frame(height: timelineHeight(availableHeight: geometry.size.height, translation: timelineResizeTranslation))
                        toolPanel
                    }
                }
            }
            .task(id: "\(textMode)-\(textTab)-\(animationTab)") {
                guard textMode, textTab == "애니메이션" else { return }
                while !Task.isCancelled {
                    textAnimationPreviewTime += 1.0 / 30.0
                    try? await Task.sleep(for: .milliseconds(33))
                }
            }
            .interactiveDismissDisabled(importing)
            .background(AppTheme.background)
            .disabled(importing)
            .overlay {
                if importing {
                    VStack(spacing: 10) {
                        ProgressView().tint(AppTheme.accent)
                        Text("미디어 불러오는 중…").font(.footnote)
                    }.padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { notification in
            guard let item = notification.object as? AVPlayerItem, item === player.currentItem else { return }
            pausePlayback()
            playhead = project.duration
        }
        .task(id: mediaMetadataKey) { await loadTrackMetadata() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { pausePlayback(); finishRecording() }
        }
        .onAppear {
            guard playerTimeObserver == nil else { return }
            selectedClipID = project.clips.first?.id
            let savedHistory = library.loadHistory(projectID: project.id)
            history = savedHistory.undo
            redoHistory = savedHistory.redo
            if project.overlays == nil { project.overlays = project.canvasOverlays }
            refreshPreview()
        }
        .onDisappear {
            // 전체화면 미리보기 전환 중에는 플레이어를 유지합니다.
            guard !showFullPreview else { return }
            finishRecording(); previewTask?.cancel(); trimPreviewTask?.cancel(); trimPreviewGenerator?.cancelAllCGImageGeneration(); pausePlayback()
            if let playerTimeObserver { player.removeTimeObserver(playerTimeObserver); self.playerTimeObserver = nil }
            persist()
        }
        .fileImporter(isPresented: $showGIFPicker, allowedContentTypes: [.gif]) { result in
            do {
                let source = try result.get()
                let access = source.startAccessingSecurityScopedResource()
                defer { if access { source.stopAccessingSecurityScopedResource() } }
                let name = "sticker_\(UUID().uuidString).gif"
                try FileManager.default.copyItem(at: source, to: library.projectFile(name, projectID: project.id))
                pushUndo()
                let start = min(playhead, max(0, project.duration - 0.1))
                var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5, visibleFrom: start, visibleUntil: min(project.duration, start + 3))
                item.gifFile = name
                project.overlays = project.canvasOverlays + [item]
                overlaySelection = item.id; selectedTrack = .overlay(item.id); activeTool = "스티커"
                persist()
            } catch { importError = error.localizedDescription }
        }
        .photosPicker(isPresented: $showBackgroundPicker, selection: $backgroundItem, matching: .images)
        .onChange(of: backgroundItem) { _, item in
            guard let item, let clipID = selectedClipID else { return }
            Task {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data), let encoded = image.jpegData(compressionQuality: 0.9) else { throw ProjectError.cannotReadSelectedMedia }
                    let name = "background_\(UUID().uuidString).jpg"
                    try encoded.write(to: library.projectFile(name, projectID: project.id), options: .atomic)
                    guard let index = project.clips.firstIndex(where: { $0.id == clipID }) else { return }
                    project.clips[index].backgroundFile = name; project.clips[index].backdrop = "image"
                    persist(); refreshPreview()
                } catch { importError = error.localizedDescription }
                backgroundItem = nil
            }
        }
        .photosPicker(isPresented: $showAddPicker, selection: $addItems, maxSelectionCount: 20,
                      selectionBehavior: .ordered, matching: .any(of: [.videos, .images]))
        .onChange(of: addItems) { _, items in
            guard !items.isEmpty, !importing else { return }
            importing = true
            Task { await appendMedia(items) }
        }
        .alert("미디어를 추가하지 못했습니다", isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("확인", role: .cancel) { importError = nil }
        } message: { Text(importError ?? "") }
        .alert("영상 제목", isPresented: $showTitleEditor) {
            TextField("제목", text: $titleDraft)
            Button("취소", role: .cancel) {}
            Button("적용") {
                let title = String(titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
                guard !title.isEmpty, project.duration > 0 else { return }
                pushUndo()
                var overlays = project.canvasOverlays
                if let index = overlays.firstIndex(where: { $0.id == editingOverlay }) {
                    overlays[index].text = title
                } else {
                    let start = min(playhead, max(0, project.duration - 0.1))
                    let item = CanvasOverlay(text: title, x: 0.5, y: 0.65 + Double(overlays.count % 4) * 0.07,
                                             visibleFrom: start, visibleUntil: min(project.duration, start + 3))
                    overlays.append(item)
                    overlaySelection = item.id
                    selectedTrack = .overlay(item.id)
                    pipSelection = nil
                    if playhead >= project.duration { seek(to: start) }
                }
                project.overlays = overlays
                persist()
            }
        }
        .fileImporter(isPresented: $showMusicPicker, allowedContentTypes: [.audio, .movie]) { result in
            guard !importing else { return }
            importing = true
            Task {
                defer { importing = false }
                do {
                    let name = try await library.importMusic(result.get(), projectID: project.id)
                    pushUndo()
                    project.musicFile = name
                    project.musicStart = min(playhead, max(0, project.duration - 0.1))
                    persist()
                    refreshPreview()
                } catch {
                    importError = error.localizedDescription
                }
            }
        }
        .sheet(isPresented: $showAudioLibrary, onDismiss: { audioPreview?.stop(); audioPreview = nil; playingAudio = nil }) {
            audioLibraryView()
        }
        .sheet(item: $transitionBoundary) { boundary in transitionPicker(boundary) }
        .sheet(isPresented: $showStickerPalette) { stickerPalette }
        .sheet(isPresented: $showExport) { ExportSheet(project: project, library: library) }
        .fullScreenCover(isPresented: $showFullPreview) {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                EditorPlayerView(player: player).ignoresSafeArea()
                overlayPreview.ignoresSafeArea()
                VStack { Spacer(); playbackBar.padding(10).background(.black.opacity(0.7)) }.foregroundStyle(.white)
                Button { showFullPreview = false } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(.black.opacity(0.58), in: Circle())
                }.accessibilityLabel("전체 화면 미리보기 닫기").padding(.top, 14).padding(.trailing, 16)
            }.preferredColorScheme(.dark)
        }
        .alert("내보내기 오류", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) { Button("확인", role: .cancel) {} } message: { Text(exportError ?? "") }
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            Button { persist(); dismiss() } label: { Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).frame(width: 40, height: 44) }.disabled(importing)
            VStack(alignment: .leading, spacing: 2) { Text(project.name).font(.system(size: 15, weight: .semibold)).lineLimit(1); Button(library.indexSaveFailed ? "저장 실패 · 재시도" : "자동 저장됨") { persist() }
                    .disabled(!library.indexSaveFailed)
                    .font(.system(size: 11))
                    .foregroundStyle(library.indexSaveFailed ? Color.red : AppTheme.secondaryText) }
            Spacer()
            Button(action: undo) { Image(systemName: "arrow.uturn.backward").frame(width: 34, height: 40) }.disabled(history.isEmpty).opacity(history.isEmpty ? 0.35 : 1)
            Button(action: redo) { Image(systemName: "arrow.uturn.forward").frame(width: 34, height: 40) }.disabled(redoHistory.isEmpty).opacity(redoHistory.isEmpty ? 0.35 : 1)
            Button { pausePlayback(); showExport = true } label: { Label("내보내기", systemImage: "arrow.up.right").font(.system(size: 13, weight: .bold)).foregroundStyle(AppTheme.accentForeground).padding(.horizontal, 13).padding(.vertical, 10).background(AppTheme.accent, in: Capsule()) }.accessibilityIdentifier("editor.export")
        }.foregroundStyle(AppTheme.primaryText).padding(.horizontal, 10).padding(.vertical, 6)
            .background(AppTheme.surface)
    }

    private var preview: some View {
        ZStack {
            Color.black
            EditorPlayerView(player: player)
            if trimDragClipID != nil, let image = trimPreviewImage {
                Color.black
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
            } else {
                overlayPreview
            }
            if previewLoading {
                ProgressView().tint(.white).accessibilityLabel("미리보기 준비 중")
            } else if let previewError {
                Text(previewError).foregroundStyle(.white).padding()
            }
            VStack { HStack {
                Text(project.canvas ?? "원본 비율").font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .padding(7).foregroundStyle(.white).background(.black.opacity(0.6), in: Capsule())
                Spacer()
            }; Spacer(); HStack { Spacer(); Button { showFullPreview = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 14)).foregroundStyle(.white).frame(width: 44, height: 44).background(.black.opacity(0.45), in: Circle()) }.accessibilityLabel("전체 화면 미리보기") } }.padding(12)
        }.clipped().accessibilityIdentifier("editor.preview")
    }

    private var overlayPreview: some View {
        GeometryReader { proxy in
            if previewCanvas.width > 0, previewCanvas.height > 0, !previewLoading, previewError == nil {
                let scale = min(proxy.size.width / previewCanvas.width, proxy.size.height / previewCanvas.height)
                let width = previewCanvas.width * scale
                let height = previewCanvas.height * scale
                ZStack(alignment: .topLeading) {
                    Color.clear
                    if !showFullPreview { pipHandles(canvas: CGSize(width: width, height: height)) }
                    ForEach(project.canvasOverlays.filter { $0.interval(duration: project.duration).contains(playhead) }) { item in
                        let position = MotionPoint.position(item.motion, at: playhead, fallback: CGPoint(x: item.x, y: item.y))
                        let size = item.size(in: CGSize(width: width, height: height))
                        let range = item.interval(duration: project.duration)
                        let cycle = textAnimationPreviewTime.truncatingRemainder(dividingBy: 1.5)
                        let animationTime = textMode && editingOverlay == item.id && textTab == "애니메이션"
                            ? (animationTab == "아웃" ? max(range.lowerBound, range.upperBound - 0.6 + min(cycle, 0.6)) : min(range.upperBound, range.lowerBound + cycle))
                            : playhead
                        let animation = textMode && editingOverlay == item.id && textTab != "애니메이션"
                            ? OverlayAnimationState() : OverlayAnimationState.value(for: item, time: animationTime, duration: project.duration)
                        ArtworkPreview(item: item, size: size, gifURL: item.gifFile.map { library.projectFile($0, projectID: project.id) }, time: playhead - (item.visibleFrom ?? 0))
                        .scaleEffect(animation.scale)
                        .opacity(item.safeOpacity * animation.opacity)
                        .offset(x: animation.x * width, y: animation.y * height)
                        .overlay {
                            if !showFullPreview && overlaySelection == item.id {
                                RoundedRectangle(cornerRadius: 5).strokeBorder(AppTheme.accent, lineWidth: 1.5)
                            }
                        }
                        .rotationEffect(.degrees(item.safeRotation))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            inspectorOpen = true
                            overlaySelection = item.id
                            selectedTrack = .overlay(item.id)
                            pipSelection = nil
                            activeTool = item.text == nil ? "스티커" : "텍스트"
                        }
                        .gesture(DragGesture(coordinateSpace: .global).onChanged { value in
                            if overlayDragStart == nil {
                                pushUndo()
                                pausePlayback()
                                overlayDragStart = position
                                overlaySelection = item.id
                                selectedTrack = .overlay(item.id)
                                pipSelection = nil
                                activeTool = item.text == nil ? "스티커" : "텍스트"
                            }
                            guard let start = overlayDragStart else { return }
                            var overlays = project.canvasOverlays
                            guard let index = overlays.firstIndex(where: { $0.id == item.id }) else { return }
                            let insetX = size.width / width / 2
                            let insetY = size.height / height / 2
                            overlays[index].x = min(1 - insetX, max(insetX, start.x + value.translation.width / width))
                            overlays[index].y = min(1 - insetY, max(insetY, start.y + value.translation.height / height))
                            if item.motion != nil {
                                let value = CGPoint(x: overlays[index].x, y: overlays[index].y)
                                overlays[index].motion = MotionPoint.setting(overlays[index].motion, time: playhead, position: value)
                            }
                            project.overlays = overlays
                        }.onEnded { _ in
                            overlayDragStart = nil
                            persist()
                        })
                        .position(x: position.x * width, y: position.y * height)
                    }
                }.frame(width: width, height: height)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }.allowsHitTesting(!showFullPreview)
    }

    // 재생 버튼의 탭은 유지하고 세로 드래그만 타임라인 높이에 반영합니다.
    private func timelineHeight(availableHeight: CGFloat, translation: CGFloat = 0) -> CGFloat {
        let minimum = min(availableHeight * 0.22, 158 + CGFloat(min(studioTracks.count, 1)) * 38)
        let maximum = max(minimum, availableHeight * 0.52)
        return min(maximum, max(minimum, (userTimelineHeight ?? minimum) - translation))
    }

    private func timelineResizeGesture(availableHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($timelineResizeTranslation) { value, state, transaction in
                transaction.animation = nil
                if abs(value.translation.height) > abs(value.translation.width) { state = value.translation.height }
            }
            .onEnded { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                userTimelineHeight = timelineHeight(availableHeight: availableHeight, translation: value.translation.height)
            }
    }

    private var playbackBar: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(format: "%02d:%02d.%02d", Int(playhead) / 60, Int(playhead) % 60, Int(playhead * 30) % 30))
                    .font(.system(size: 14, weight: .semibold, design: .monospaced)).foregroundStyle(AppTheme.primaryText)
                Text(" / " + project.duration.timeLabel).font(.system(size: 10, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
            }.accessibilityLabel("현재 \(playhead.timeLabel), 전체 \(project.duration.timeLabel)")
            Spacer(minLength: 2)
            Button { seek(by: -1.0 / 30.0) } label: { Image(systemName: "backward.frame.fill").frame(width: 32, height: 44) }.accessibilityLabel("이전 프레임")
            Button { togglePlayback() } label: {
                Image(systemName: wantsPlayback ? "pause.fill" : "play.fill").font(.system(size: 18, weight: .semibold))
                    .frame(width: 48, height: 44).foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 14))
            }.disabled(previewLoading || player.currentItem == nil).accessibilityLabel(wantsPlayback ? "일시정지" : "재생").accessibilityIdentifier("editor.playPause")
            Button { pausePlayback(); seek(to: 0) } label: { Image(systemName: "stop.fill").frame(width: 35, height: 44) }.accessibilityLabel("정지 및 처음으로")
            Button { seek(by: 1.0 / 30.0) } label: { Image(systemName: "forward.frame.fill").frame(width: 32, height: 44) }.accessibilityLabel("다음 프레임")
            Spacer(minLength: 2)
            Text("30 FPS").font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
        }.font(.system(size: 14)).foregroundStyle(AppTheme.primaryText).padding(.horizontal, 12).padding(.vertical, 5)
            .background(AppTheme.surface)
    }

    private var mediaMetadataKey: String {
        let video = (project.videoLayers ?? []).map { $0.id.uuidString + $0.clip.fileName }
        let audio = (project.cues ?? []).map(\.file) + [project.musicFile].compactMap { $0 }
        return (video + audio).joined(separator: "|")
    }

    private func loadTrackMetadata() async {
        for layer in project.videoLayers ?? [] where pipSizes[layer.id] == nil {
            let asset = AVURLAsset(url: library.mediaURL(for: layer.clip, projectID: project.id))
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let size = try? await track.load(.naturalSize),
               let transform = try? await track.load(.preferredTransform), !Task.isCancelled {
                pipSizes[layer.id] = CGRect(origin: .zero, size: size).applying(transform).standardized.size
            }
        }
        let files = Set((project.cues ?? []).map(\.file) + [project.musicFile].compactMap { $0 })
        for file in files where audioDurations[file] == nil {
            let asset = AVURLAsset(url: library.projectFile(file, projectID: project.id))
            if let track = try? await asset.loadTracks(withMediaType: .audio).first,
               let range = try? await track.load(.timeRange), !Task.isCancelled, range.duration.seconds.isFinite {
                audioDurations[file] = max(0, range.duration.seconds)
            }
        }
    }

    private var studioTracks: [StudioTrack] {
        var rows: [StudioTrack] = []
        for (index, layer) in (project.videoLayers ?? []).enumerated() {
            rows.append(StudioTrack(id: .pip(layer.id), title: "영상 \(index + 2)", icon: "rectangle.on.rectangle",
                                    color: AppTheme.video, start: layer.start, end: min(project.duration, layer.start + layer.clip.duration), editableEdges: true))
        }
        for item in project.canvasOverlays {
            let interval = item.interval(duration: project.duration)
            rows.append(StudioTrack(id: .overlay(item.id), title: item.label, icon: item.text == nil ? "star.fill" : "textformat",
                                    color: item.text == nil ? AppTheme.sticker : AppTheme.text,
                                    start: interval.lowerBound, end: interval.upperBound, editableEdges: true))
        }
        if let file = project.musicFile {
            let start = project.musicStart ?? 0
            rows.append(StudioTrack(id: .music, title: "배경 음악", icon: "music.note", color: AppTheme.audio,
                                    start: start, end: min(project.duration, start + (audioDurations[file] ?? 0)), editableEdges: false))
        }
        for cue in project.cues ?? [] {
            let available = max(0, (audioDurations[cue.file] ?? (cue.sourceStart + (cue.length ?? 0))) - cue.sourceStart)
            let duration = min(cue.length ?? available, available) / max(0.25, cue.speed)
            rows.append(StudioTrack(id: .cue(cue.id), title: cue.label, icon: "waveform", color: AppTheme.audio,
                                    start: cue.start, end: min(project.duration, cue.start + duration), editableEdges: false))
        }
        return rows
    }

    private var timeline: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("TIMELINE").font(.system(size: 10, weight: .heavy, design: .monospaced)).tracking(1.2)
                Text("\(studioTracks.count + 1) TRACKS").font(.system(size: 9, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
                Spacer(minLength: 0)
                Button { zoomTimeline(by: 1 / 1.5) } label: { Image(systemName: "minus.magnifyingglass").frame(width: 32, height: 36) }.accessibilityLabel("타임라인 축소")
                Button { zoomTimeline(by: 1.5) } label: { Image(systemName: "plus.magnifyingglass").frame(width: 32, height: 36) }.accessibilityLabel("타임라인 확대")
                Button {
                    pausePlayback(); addingVideoLayer = false; showAddPicker = true
                } label: {
                    Label("영상·사진", systemImage: "plus").font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 10).frame(height: 32)
                        .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 9))
                }.disabled(importing).accessibilityLabel("메인 영상 또는 사진 추가").accessibilityIdentifier("editor.addTrack")
            }.padding(.horizontal, 12).foregroundStyle(AppTheme.primaryText)
            GeometryReader { proxy in
                let labelWidth: CGFloat = 48
                let width = max(1, proxy.size.width - labelWidth)
                let pps = 60 * timelineZoom
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Image(systemName: "clock").font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText).frame(width: labelWidth)
                        studioRuler(width: width, pps: pps)
                    }.frame(height: 26)
                    ZStack(alignment: .topLeading) {
                        ScrollView(.vertical) {
                            VStack(spacing: 4) {
                                HStack(spacing: 0) {
                                    laneLabel("V1", icon: "film.fill", color: AppTheme.video, width: labelWidth)
                                    ZStack(alignment: .leading) {
                                        AppTheme.elevated.opacity(0.6)
                                        HStack(spacing: 0) {
                                            ForEach(project.clips) { clip in
                                                clipTile(clip).frame(width: max(1, pps * clip.duration))
                                                    .zIndex((selectedClipID == clip.id && selectedTrack == nil) ? 3 : 0)
                                            }
                                        }.fixedSize(horizontal: true, vertical: false)
                                            .offset(x: width / 2 - CGFloat(timelineCenterTime) * pps)
                                        ForEach(Array(project.clips.dropLast().enumerated()), id: \.element.id) { index, clip in
                                            let boundary = project.clips.prefix(index + 1).reduce(0.0) { $0 + $1.duration }
                                            let target = project.clips[index + 1]
                                            Button {
                                                pausePlayback(); transitionBoundary = TransitionBoundary(id: clip.id, nextID: target.id)
                                            } label: {
                                                Image(systemName: "arrow.left.arrow.right")
                                                    .font(.system(size: 11, weight: .bold))
                                                    .foregroundStyle(clip.transitionTarget == target.id && clip.transitionOut != nil ? AppTheme.accentForeground : AppTheme.primaryText).frame(width: 32, height: 32)
                                                    .background(clip.transitionTarget == target.id && clip.transitionOut != nil ? AppTheme.accent : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
                                            }.buttonStyle(.plain).accessibilityLabel("클립 사이 화면 전환")
                                                .position(x: width / 2 + CGFloat(boundary - timelineCenterTime) * pps, y: 28)
                                                .zIndex(2)
                                        }
                                    }.frame(width: width, height: 56, alignment: .leading).clipped()
                                        .contentShape(Rectangle()).simultaneousGesture(scrubGesture(pps: pps))
                                }
                                ForEach(studioTracks) { row in
                                    HStack(spacing: 0) {
                                        Button { selectTrack(row) } label: {
                                            laneLabel(row.icon == "rectangle.on.rectangle" ? "V+" : (row.icon == "textformat" ? "T" : ""), icon: row.icon, color: row.color, width: labelWidth)
                                        }.buttonStyle(.plain).accessibilityLabel("트랙 선택: \(row.title)")
                                        timelineRow(row, width: width, pps: pps)
                                    }
                                }
                            }.padding(.bottom, 4)
                        }.scrollIndicators(.visible)
                        Rectangle().fill(AppTheme.accent).frame(width: 2)
                            .frame(maxHeight: .infinity).offset(x: labelWidth + width / 2 - 1 - CGFloat(timelineViewportOffset) * pps).allowsHitTesting(false)
                    }
                }
                .clipped()
                .simultaneousGesture(MagnificationGesture().onChanged { scale in
                    timelineZoom = min(6, max(0.25, lastScale * scale))
                }.onEnded { _ in lastScale = timelineZoom })
            }
            HStack {
                Text("\(playhead.timeLabel) / \(project.duration.timeLabel)").monospacedDigit()
                Spacer()
                Button { zoomTimeline(by: 1, fit: true) } label: { Label("전체 보기", systemImage: "arrow.left.and.right").frame(minHeight: 30) }
            }.font(.system(size: 10, weight: .medium)).foregroundStyle(AppTheme.secondaryText).padding(.horizontal, 12)
        }.padding(.top, 3).background(AppTheme.surface).accessibilityIdentifier("editor.timeline")
    }

    private var layerManagementMenu: some View {
        Menu("레이어 관리") {
            ForEach(Array((project.videoLayers ?? []).enumerated()), id: \.element.id) { index, layer in
                Section("PIP \(index + 1) · \(layer.start.timeLabel)") {
                    Button(layer.greenScreen == true ? "그린스크린 해제" : "그린스크린 적용") {
                        pushUndo()
                        project.videoLayers?[index].greenScreen = layer.greenScreen != true
                        persist(); refreshPreview()
                    }
                    Button(layer.circleMask == true ? "마스크 해제" : "원형 마스크") {
                        pushUndo()
                        project.videoLayers?[index].circleMask = layer.circleMask != true
                        persist(); refreshPreview()
                    }
                    Menu("위치 키프레임") {
                        ForEach(["왼쪽 위","오른쪽 위","중앙","왼쪽 아래","오른쪽 아래"], id: \.self) { label in
                            Button(label) {
                                let x = label.contains("왼쪽") ? 0.18 : (label.contains("오른쪽") ? 0.82 : 0.5)
                                let y = label.contains("위") ? 0.18 : (label.contains("아래") ? 0.82 : 0.5)
                                pushUndo()
                                project.videoLayers?[index].motion = MotionPoint.setting(layer.motion, time: playhead - layer.start, position: CGPoint(x: x,y: y))
                                persist(); refreshPreview()
                            }
                        }
                    }.disabled(playhead < layer.start || playhead > layer.start + layer.clip.duration)
                    Button("레이어 시작으로 이동") { seek(to: layer.start) }
                    Button("재생 헤드로 시작점 이동") {
                        guard let index = project.videoLayers?.firstIndex(where: { $0.id == layer.id }) else { return }
                        pushUndo()
                        project.videoLayers?[index].start = playhead
                        persist()
                        refreshPreview()
                    }.disabled(playhead >= project.duration)
                Button("PIP \(index + 1) 삭제", role: .destructive) {
                    pushUndo()
                    project.videoLayers?.removeAll { $0.id == layer.id }
                    persist()
                    refreshPreview()
                }
                }
            }
        }.disabled(project.videoLayers?.isEmpty != false)
    }

    private func zoomTimeline(by factor: CGFloat, fit: Bool = false) {
        timelineZoom = fit ? max(0.1, min(6, 2.2 / max(0.1, project.duration))) : max(0.1, min(6, timelineZoom * factor))
        lastScale = timelineZoom
    }

    private func laneLabel(_ title: String, icon: String, color: Color, width: CGFloat) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
            if !title.isEmpty { Text(title).font(.system(size: 8, weight: .bold, design: .monospaced)) }
        }.foregroundStyle(color).frame(width: width).frame(maxHeight: .infinity)
            .background(AppTheme.background.opacity(0.55))
    }

    private func studioRuler(width: CGFloat, pps: CGFloat) -> some View {
        ZStack {
            Canvas { context, size in
                let interval: Double = pps >= 120 ? 0.5 : pps >= 60 ? 1 : pps >= 30 ? 2 : pps >= 12 ? 5 : 10
                let low = max(0, timelineCenterTime - Double(width / 2 / pps))
                let high = min(project.duration, timelineCenterTime + Double(width / 2 / pps))
                let first = Int(ceil(low / interval)), last = Int(floor(high / interval))
                guard first <= last else { return }
                for tick in first...last {
                    let time = Double(tick) * interval
                    let x = width / 2 + CGFloat(time - timelineCenterTime) * pps
                    context.fill(Path(CGRect(x: x, y: 16, width: 1, height: 8)), with: .color(AppTheme.secondaryText))
                    context.draw(Text(interval < 1 ? String(format: "%.1fs", time) : time.timeLabel)
                        .font(.system(size: 9, design: .monospaced)).foregroundStyle(AppTheme.secondaryText),
                        at: CGPoint(x: x, y: 8))
                }
            }.allowsHitTesting(false)
            Image(systemName: "triangle.fill").rotationEffect(.degrees(180)).font(.system(size: 10))
                .foregroundStyle(AppTheme.accent).offset(x: -CGFloat(timelineViewportOffset) * pps, y: 8).allowsHitTesting(false)
        }.frame(width: width).contentShape(Rectangle())
            .gesture(scrubGesture(pps: pps))
            .simultaneousGesture(SpatialTapGesture().onEnded { event in
                seek(to: timelineCenterTime + Double((event.location.x - width / 2) / pps))
            })
    }

    private func scrubGesture(pps: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global).onChanged { value in
            guard trimDragClipID == nil, clipDragID == nil, trackDrag == nil else { return }
            guard scrubStart != nil || abs(value.translation.width) > abs(value.translation.height) else { return }
            if scrubStart == nil { pausePlayback(); scrubStart = timelineCenterTime }
            seek(to: (scrubStart ?? playhead) - Double(value.translation.width / pps))
        }.onEnded { _ in scrubStart = nil }
    }

    private func selectTrack(_ row: StudioTrack, seekIfOutside: Bool = true) {
        selectedTrack = row.id
        overlaySelection = nil; pipSelection = nil
        switch row.id {
        case .overlay(let id):
            overlaySelection = id
            activeTool = project.canvasOverlays.first(where: { $0.id == id })?.text == nil ? "스티커" : "텍스트"
        case .pip(let id): pipSelection = id; activeTool = "영상 레이어"
        case .cue, .music: activeTool = "오디오"
        }
        inspectorOpen = true
        if seekIfOutside && (playhead < row.start || playhead >= row.end) { seek(to: row.start) }
    }

    private func displayRange(_ row: StudioTrack) -> ClosedRange<Double> {
        let start = min(project.duration, max(0, row.start)), end = max(start, min(project.duration, row.end))
        guard let drag = trackDrag, drag.id == row.id else { return start...end }
        if let leading = drag.leading {
            return TimelineMath.trimmed(start: drag.start, end: drag.end, delta: drag.delta, leading: leading, duration: project.duration)
        }
        let length = max(0, drag.end - drag.start)
        let moved = TimelineMath.moved(start: drag.start, length: length, delta: drag.delta, duration: project.duration)
        return moved...min(project.duration, moved + length)
    }

    private func timelineRow(_ row: StudioTrack, width: CGFloat, pps: CGFloat) -> some View {
        let range = displayRange(row)
        let selected = selectedTrack == row.id
        let tileWidth = max(12, CGFloat(range.upperBound - range.lowerBound) * pps)
        return ZStack(alignment: .leading) {
            AppTheme.elevated.opacity(0.48)
                .contentShape(Rectangle()).gesture(scrubGesture(pps: pps))
            HStack(spacing: 0) {
                if selected && row.editableEdges && tileWidth >= 48 { laneHandle(row, leading: true, pps: pps) }
                HStack(spacing: 4) {
                    Image(systemName: row.icon).font(.system(size: 10, weight: .medium))
                    Text(row.title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                }.padding(.horizontal, 5).frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { selectTrack(row) }
                .gesture(trackGesture(row, leading: nil, pps: pps))
                if selected && row.editableEdges && tileWidth >= 48 { laneHandle(row, leading: false, pps: pps) }
            }
            .frame(width: tileWidth, height: 34)
            .foregroundStyle(row.color)
            .background(row.color.opacity(selected ? 0.33 : 0.19), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(selected ? AppTheme.accent : row.color.opacity(0.4), lineWidth: selected ? 2 : 1))
            .offset(x: width / 2 + CGFloat(range.lowerBound - timelineCenterTime) * pps)
            .accessibilityLabel("\(row.title), \(range.lowerBound.timeLabel)부터 \(range.upperBound.timeLabel)까지")
            .accessibilityAddTraits(selected ? .isSelected : [])
        }.frame(width: width, height: 38, alignment: .leading).clipped()
    }

    private func laneHandle(_ row: StudioTrack, leading: Bool, pps: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(AppTheme.accent).frame(width: 4, height: 22)
            .frame(width: 18, height: 34).contentShape(Rectangle())
            .highPriorityGesture(trackGesture(row, leading: leading, pps: pps))
            .accessibilityLabel(leading ? "시작점 조절" : "종료점 조절")
    }

    private func trackGesture(_ row: StudioTrack, leading: Bool?, pps: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global).onChanged { event in
            if trackDrag == nil {
                guard abs(event.translation.width) > abs(event.translation.height) else { return }
                pausePlayback(); selectTrack(row, seekIfOutside: false)
                trackDrag = TrackDrag(id: row.id, start: min(project.duration, max(0, row.start)), end: min(project.duration, max(row.start, row.end)), leading: leading)
            }
            guard trackDrag?.id == row.id else { return }
            trackDrag?.delta = Double(event.translation.width / pps)
        }.onEnded { _ in
            guard trackDrag?.id == row.id else { return }
            let range = displayRange(row)
            let edge = trackDrag?.leading
            trackDrag = nil
            guard abs(range.lowerBound - row.start) > 0.001 || abs(range.upperBound - row.end) > 0.001 else { return }
            applyTrackRange(row, range: range, edge: edge)
        }
    }

    private func applyTrackRange(_ row: StudioTrack, range: ClosedRange<Double>, edge: Bool?) {
        pushUndo()
        switch row.id {
        case .overlay(let id):
            if let index = project.overlays?.firstIndex(where: { $0.id == id }) {
                project.overlays?[index].visibleFrom = range.lowerBound
                project.overlays?[index].visibleUntil = range.upperBound
                if edge == nil, let points = project.overlays?[index].motion {
                    project.overlays?[index].motion = points.map { MotionPoint(time: $0.time + range.lowerBound - row.start, x: $0.x, y: $0.y) }
                }
            }
            persist()
        case .pip(let id):
            if let index = project.videoLayers?.firstIndex(where: { $0.id == id }), var layer = project.videoLayers?[index] {
                if let edge {
                    if edge {
                        let old = layer.clip.start
                        let gap = min(0.05, layer.clip.end - old)
                        layer.clip.start = min(layer.clip.end - gap, max(layer.clip.sourceStart ?? 0, old + (range.lowerBound - row.start) * layer.clip.speed))
                        layer.start += (layer.clip.start - old) / layer.clip.speed
                        if let motion = layer.motion {
                            layer.motion = motion.map { MotionPoint(time: max(0, $0.time - (layer.start - row.start)), x: $0.x, y: $0.y) }.sorted { $0.time < $1.time }
                        }
                    } else {
                        layer.clip.end = min(layer.clip.sourceDuration, max(layer.clip.start + 0.05, layer.clip.start + (range.upperBound - row.start) * layer.clip.speed))
                    }
                } else { layer.start = range.lowerBound }
                project.videoLayers?[index] = layer
            }
            persist(); refreshPreview()
        case .music:
            project.musicStart = range.lowerBound; persist(); refreshPreview()
        case .cue(let id):
            if let index = project.cues?.firstIndex(where: { $0.id == id }) { project.cues?[index].start = range.lowerBound }
            persist(); refreshPreview()
        }
    }

    private func pipHandles(canvas: CGSize) -> some View {
        ForEach(Array((project.videoLayers ?? []).enumerated()), id: \.element.id) { index, layer in
            if playhead >= layer.start && playhead < layer.start + layer.clip.duration,
               let source = pipSizes[layer.id] {
                let size = layer.fittedSize(in: canvas, source: source)
                let position = layer.position(index: index, in: canvas, size: size, at: playhead)
                let shown = pipSelection == layer.id ? pipDragPosition ?? position : position
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(pipSelection == layer.id ? AppTheme.video : Color.clear, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .frame(width: size.width, height: size.height)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if let row = studioTracks.first(where: { $0.id == .pip(layer.id) }) { selectTrack(row) }
                    }
                    .gesture(DragGesture(coordinateSpace: .global).onChanged { event in
                        if pipDragStart == nil {
                            pausePlayback()
                            if let row = studioTracks.first(where: { $0.id == .pip(layer.id) }) { selectTrack(row, seekIfOutside: false) }
                            pipDragStart = position
                        }
                        guard pipSelection == layer.id, let anchor = pipDragStart else { return }
                        pipDragPosition = CGPoint(x: min(1, max(0, anchor.x + event.translation.width / canvas.width)),
                                                  y: min(1, max(0, anchor.y + event.translation.height / canvas.height)))
                    }.onEnded { _ in
                        defer { pipDragPosition = nil; pipDragStart = nil }
                        guard let target = pipDragPosition else { return }
                        editLayer(layer) { value in
                            value.x = target.x; value.y = target.y
                            if value.motion != nil { value.motion = MotionPoint.setting(value.motion, time: playhead - value.start, position: target) }
                        }
                    })
                    .position(x: shown.x * canvas.width, y: shown.y * canvas.height)
            }
        }
    }

    private func editLayer(_ layer: VideoLayer, change: (inout VideoLayer) -> Void) {
        guard let index = project.videoLayers?.firstIndex(where: { $0.id == layer.id }), var updated = project.videoLayers?[index] else { return }
        pushUndo(); change(&updated); project.videoLayers?[index] = updated
        persist(); refreshPreview()
    }

    private func clipTile(_ clip: EditClip) -> some View {
        let selected = selectedClipID == clip.id && selectedTrack == nil
        return ZStack {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 7).fill(AppTheme.elevated)
                ClipThumbnailStrip(url: library.mediaURL(for: clip, projectID: project.id),
                                   start: trimDragClipID == clip.id ? trimDragStart : clip.start,
                                   end: trimDragClipID == clip.id ? trimDragEnd : clip.end)
                Text(clip.duration.timeLabel).foregroundStyle(.white).font(.system(size: 9, weight: .medium, design: .monospaced)).padding(4).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4)).padding(5)
            }.overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? AppTheme.accent : .clear, lineWidth: 2))
                .simultaneousGesture(TapGesture().onEnded {
                    selectedClipID = clip.id
                    selectedTrack = nil; pipSelection = nil; overlaySelection = nil
                    activeTool = "자르기"; inspectorOpen = true
                    if localTime(global: playhead, clipID: clip.id) == nil { seek(to: clipStart(clip)) }
                })
                .gesture(
                    LongPressGesture(minimumDuration: 0.28)
                        .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
                        .onChanged { value in
                            guard case .second(true, let drag?) = value else { return }
                            pausePlayback()
                            selectedClipID = clip.id
                            selectedTrack = nil; pipSelection = nil; overlaySelection = nil
                            clipDragID = clip.id
                            clipDragOffset = drag.translation
                        }
                        .onEnded { value in
                            guard case .second(true, let drag?) = value else { resetClipDrag(); return }
                            reorderClip(clip.id, translation: drag.translation.width)
                        }
                )
                .offset(clipDragID == clip.id ? clipDragOffset : .zero)
        }
        .overlay(alignment: .leading) {
            if selected || trimDragClipID == clip.id {
                trimHandle(clip: clip, leading: true).frame(width: 36).offset(x: -18)
            }
        }
        .overlay(alignment: .trailing) {
            if selected || trimDragClipID == clip.id {
                trimHandle(clip: clip, leading: false).frame(width: 36).offset(x: 18)
            }
        }
    }

    private func beginTrimPreview(for clip: EditClip) {
        trimPreviewTask?.cancel()
        trimPreviewGenerator?.cancelAllCGImageGeneration()
        trimPreviewImage = nil
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: library.mediaURL(for: clip, projectID: project.id)))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 720)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)
        trimPreviewGenerator = generator
        trimPreviewTask = Task { @MainActor in
            var lastTime: Double?
            while !Task.isCancelled {
                if let time = trimPreviewRequestedTime, time != lastTime {
                    lastTime = time
                    if let (frame, _) = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)), !Task.isCancelled {
                        trimPreviewImage = UIImage(cgImage: frame)
                    }
                }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private func trimHandle(clip: EditClip, leading: Bool) -> some View {
        ZStack {
            Color.clear
            RoundedRectangle(cornerRadius: 6)
                .fill(AppTheme.accent)
                .frame(width: 24, height: 48)
                .overlay {
                    Capsule().fill(.white).frame(width: 3, height: 18)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.7), lineWidth: 1)
                }
        }
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { value in
                guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                selectedClipID = clip.id
                if trimDragClipID != clip.id {
                    pausePlayback()
                    trimDragClipID = clip.id
                    trimDragStart = project.clips[index].start
                    trimDragEnd = project.clips[index].end
                    trimDragSecondsPerPoint = clip.speed / Double(60 * timelineZoom)
                    trimInitialViewportOffset = timelineViewportOffset
                    beginTrimPreview(for: clip)
                    pushUndo()
                }
                let delta = Double(value.translation.width) * trimDragSecondsPerPoint
                if leading {
                    project.clips[index].start = min(trimDragEnd - 0.1, max(project.clips[index].sourceStart ?? 0, trimDragStart + delta))
                    // 앞부분을 줄이면 뒤 클립의 시간도 당겨지므로 화면 중심을 함께 이동합니다.
                    timelineViewportOffset = trimInitialViewportOffset - (project.clips[index].start - trimDragStart) / max(0.25, min(2, clip.speed))
                } else {
                    project.clips[index].end = max(trimDragStart + 0.1, min(project.clips[index].sourceDuration, trimDragEnd + delta))
                }
                let target = leading ? project.clips[index].start : max(project.clips[index].start, project.clips[index].end - 1.0 / 30.0)
                trimPreviewRequestedTime = target
            }.onEnded { _ in
                trimPreviewTask?.cancel(); trimPreviewTask = nil
                trimPreviewGenerator?.cancelAllCGImageGeneration(); trimPreviewGenerator = nil
                trimPreviewRequestedTime = nil; trimPreviewImage = nil
                trimDragClipID = nil
                if let edited = project.clips.first(where: { $0.id == clip.id }) {
                    let target = clipStart(edited) + (leading ? 0 : max(0, edited.duration - 1.0 / 30.0))
                    timelineViewportOffset += playhead - target
                    playhead = target
                }
                if playhead > project.duration {
                    timelineViewportOffset += playhead - project.duration
                    playhead = project.duration
                }
                persist()
                refreshPreview()
            })
            .frame(minWidth: 36, minHeight: 48)
            .accessibilityLabel(leading ? "클립 시작 부분 자르기" : "클립 끝 부분 자르기")
    }

    private var toolPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: tools.first(where: { $0.1 == activeTool })?.0 ?? "slider.horizontal.3")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.accent)
                Text(activeTool).font(.system(size: 12, weight: .semibold))
                Spacer()
                Button { inspectorOpen.toggle() } label: {
                    Image(systemName: inspectorOpen ? "chevron.down" : "chevron.up").frame(width: 38, height: 30)
                }.accessibilityLabel(inspectorOpen ? "도구 접기" : "도구 펼치기")
            }.padding(.horizontal, 12)
            if inspectorOpen {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
            if activeTool == "자르기", let clip = selectedClip {
                HStack(spacing: 10) {
                    Button { trimSelected(to: playhead, leading: true) } label: { Label("앞 자르기", systemImage: "bracket.left") }.disabled(!canCut(clip, margin: 0.1))
                    Button { splitSelected() } label: { Label("분할", systemImage: "scissors") }.disabled(!canCut(clip, margin: 0.12))
                    Button { trimSelected(to: playhead, leading: false) } label: { Label("뒤 자르기", systemImage: "bracket.right") }.disabled(!canCut(clip, margin: 0.1))
                    Menu {
                        Button("중간 삭제 시작 표시") {
                            if let local = localTime(global: playhead, clipID: clip.id) {
                                cutMark = (clip.id, local)
                            }
                        }.disabled(!canCut(clip, margin: 0.1))
                        if let mark = cutMark, mark.id == clip.id {
                            Button("표시부터 여기까지 삭제", role: .destructive) {
                                guard let local = localTime(global: playhead, clipID: clip.id),
                                      let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                                let low = min(mark.source, local), high = max(mark.source, local)
                                guard low > clip.start, high < clip.end, high - low >= 1.0 / 30 else { return }
                                let target = clipStart(clip) + (low - clip.start) / clip.speed
                                pushUndo()
                                var left = clip, right = clip
                                left.end = low
                                right.id = UUID()
                                right.start = high
                                project.clips.replaceSubrange(index...index, with: [left,right])
                                selectedClipID = right.id
                                playhead = target
                                cutMark = nil
                                persist()
                                refreshPreview()
                            }.disabled(!canCut(clip, margin: 0.1))
                            Button("구간 표시 취소") { cutMark = nil }
                        }
                        Button("90도 회전", systemImage: "rotate.right") { editClip(clip) { $0.rotationDegrees = (($0.rotationDegrees ?? 0) + 90).truncatingRemainder(dividingBy: 360) } }
                        Button("좌우 반전", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") { editClip(clip) { $0.mirrored = !($0.mirrored ?? false) } }
                        Button(clip.volume == 0 ? "소리 켜기" : "음소거", systemImage: "speaker.slash") { editClip(clip) { $0.volume = ($0.volume == 0) ? 1 : 0 } }
                        Button { duplicateClip(clip) } label: { Label("클립 복제", systemImage: "plus.square.on.square") }
                        Button(role: .destructive) { removeClip(clip) } label: { Label("클립 삭제", systemImage: "trash") }.disabled(project.clips.count <= 1)
                    } label: {
                        Image(systemName: "ellipsis").accessibilityLabel("클립 더 보기")
                    }
                }.font(.system(size: 12, weight: .medium)).buttonStyle(.bordered).tint(AppTheme.accent)
            }
            if activeTool == "속도", selectedClip != nil {
                HStack {
                    Text("클립 속도").font(.system(size: 12, weight: .medium))
                    Slider(value: Binding(get: { selectedClip?.speed ?? 1 }, set: { setSelectedSpeed($0) }), in: 0.25...2, step: 0.05, onEditingChanged: { editing in if !editing { isAdjustingSpeed = false; persist(); refreshPreview() } }).tint(AppTheme.accent).frame(width: 160)
                    Text(String(format: "%.2g×", selectedClip?.speed ?? 1)).font(.system(size: 11, design: .monospaced)).frame(width: 36)
                }.padding(.horizontal, 18)
            }
            if activeTool == "순서", let clip = selectedClip {
                HStack(spacing: 12) {
                    Button { moveSelectedClip(direction: -1) } label: { Label("왼쪽으로", systemImage: "arrow.left") }
                    Button { moveSelectedClip(direction: 1) } label: { Label("오른쪽으로", systemImage: "arrow.right") }
                }.font(.system(size: 12, weight: .medium)).buttonStyle(.bordered).tint(AppTheme.accent)
                    .accessibilityLabel("선택한 클립 \(clip.fileName)의 순서 변경")
            }
            if activeTool == "캔버스" {
                HStack {
                    ForEach(["원본", "9:16", "16:9", "1:1"], id: \.self) { ratio in
                        Button(ratio) {
                            let canvas = ratio == "원본" ? nil : ratio
                            guard project.canvas != canvas else { return }
                            pushUndo()
                            project.canvas = canvas
                            persist()
                            refreshPreview()
                        }.tint((project.canvas ?? "원본") == ratio ? AppTheme.accent : AppTheme.secondaryText)
                    }
                }.buttonStyle(.bordered)
            }
            if activeTool == "캔버스", let clip = selectedClip {
                Menu("여백 · 화면 배치") {
                    ForEach(["검정","흰색","크림","블루","흐림"], id: \.self) { label in
                        Button(label) { editClip(clip) { $0.backdrop = ["흐림":"blur","흰색":"white","크림":"cream","블루":"blue"][label] } }
                    }
                    ForEach(["시작 가장자리","가운데","끝 가장자리"], id: \.self) { label in
                        Button(label) { editClip(clip) { $0.alignment = label == "가운데" ? 0.5 : (label == "끝 가장자리" ? 1 : 0) } }
                    }
                }
            }
            if activeTool == "오디오", let clip = selectedClip {
                Menu {
                    ForEach([0, 25, 50, 75, 100], id: \.self) { percent in
                        Button(percent == 0 ? "음소거" : "\(percent)%") {
                            guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                            let volume = Float(percent) / 100
                            guard volume != (clip.volume ?? 1) else { return }
                            pushUndo()
                            project.clips[index].volume = volume
                            persist()
                            refreshPreview()
                        }
                    }
                } label: {
                    Label("원본 음량 \(Int((clip.volume ?? 1) * 100))%", systemImage: "speaker.wave.2")
                }.frame(minHeight: 44)
            }
            if activeTool == "오디오" {
                audioInspector()
                HStack {
                    Menu("사운드") {
                        if let clip = selectedClip {
                            Button("선택 영상의 소리 분리") {
                                Task {
                                    do {
                                        let asset = AVURLAsset(url: library.mediaURL(for: clip, projectID: project.id))
                                        guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else { throw ProjectError.cannotReadSelectedMedia }
                                        guard let index = project.clips.firstIndex(of: clip) else { return }
                                        pushUndo()
                                        let cue = AudioCue(file: clip.fileName, label: "분리한 소리", start: clipStart(clip),
                                                           sourceStart: clip.start, length: clip.end - clip.start, speed: clip.speed, volume: clip.volume ?? 1)
                                        project.cues = (project.cues ?? []) + [cue]
                                        project.clips[index].volume = 0
                                        persist(); refreshPreview()
                                    } catch { importError = error.localizedDescription }
                                }
                            }.disabled(clip.volume == 0)
                        }
                        Menu("효과음") {
                            ForEach(["팝","차임","클릭","스윕","띵","통통","알림","카운트"], id: \.self) { sound in
                                Button(sound) {
                                    do {
                                        let file = try library.soundEffect(sound, projectID: project.id)
                                        addCue(AudioCue(file: file, label: sound, start: playhead))
                                    } catch { importError = error.localizedDescription }
                                }
                            }
                        }.disabled(playhead >= project.duration)
                        ForEach(project.cues ?? []) { cue in
                            Menu("\(cue.label) · \(cue.start.timeLabel)") {
                                Button("현재 위치로 이동") {
                                    guard let index = project.cues?.firstIndex(where: { $0.id == cue.id }) else { return }
                                    pushUndo(); project.cues?[index].start = playhead; persist(); refreshPreview()
                                }.disabled(playhead >= project.duration)
                                Button("소리 삭제", role: .destructive) {
                                    pushUndo(); project.cues?.removeAll { $0.id == cue.id }; persist(); refreshPreview()
                                }
                            }
                        }
                    }
                    Button(recorder == nil ? "녹음" : "녹음 완료") {
                        if recorder != nil { finishRecording() } else { Task { await beginRecording() } }
                    }.disabled(preparingRecording || (recorder == nil && playhead >= project.duration))

                    Button { pausePlayback(); audioLibraryTab = "음악"; showAudioLibrary = true } label: {
                        Label("음악·효과음", systemImage: "music.note.list")
                    }.disabled(importing)
                    if project.musicFile != nil {
                        Button("여기서 시작") {
                            pushUndo(); project.musicStart = playhead; persist(); refreshPreview()
                        }.disabled(playhead >= project.duration)
                        Button("음악 제거", role: .destructive) {
                            pushUndo()
                            project.musicFile = nil
                            project.musicStart = nil
                            persist()
                            refreshPreview()
                        }
                    }
                }.buttonStyle(.bordered)
            }
            if activeTool == "효과", let clip = selectedClip {
                Menu {
                    Button("원본") { editClip(clip) { $0.visualEffect = nil } }
                    ForEach(["움직임", "필름", "색상과 빛", "왜곡과 블러"], id: \.self) { category in
                        Menu(category) {
                            ForEach(videoEffects(category), id: \.self) { effect in
                                Button { editClip(clip) { $0.visualEffect = effect } } label: {
                                    if clip.visualEffect == effect { Label(effectTitle(effect), systemImage: "checkmark") } else { Text(effectTitle(effect)) }
                                }
                            }
                        }
                    }
                } label: { Label("영상 효과", systemImage: "sparkles.tv") }

                Button {
                    guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                    pushUndo()
                    project.clips[index].fadeIn = !(clip.fadeIn ?? false)
                    persist()
                    refreshPreview()
                } label: {
                    Label("페이드 인", systemImage: clip.fadeIn == true ? "checkmark.circle.fill" : "circle")
                        .frame(minHeight: 44)
                }
            }
            if activeTool == "텍스트" || activeTool == "스티커" {
                Button(activeTool == "텍스트" ? "텍스트 추가" : "스티커 선택", systemImage: "plus") {
                    pausePlayback()
                    if activeTool == "텍스트" { beginTextMode(nil) }
                    else { showStickerPalette = true }
                }.buttonStyle(.borderedProminent)
                if let item = project.canvasOverlays.first(where: { $0.id == overlaySelection && ($0.text != nil) == (activeTool == "텍스트") }) {
                    overlayInspector(item)
                }
            }
            if activeTool == "영상 레이어" {
                HStack {
                    Button("PIP 추가") {
                        pausePlayback(); addingVideoLayer = true; showAddPicker = true
                    }.disabled(importing || project.duration <= playhead)
                    if let layer = project.videoLayers?.first(where: { $0.id == pipSelection }) {
                        layerInspector(layer)
                    }
                    layerManagementMenu
                }.buttonStyle(.bordered)
            }
            if activeTool == "필터", let clip = selectedClip {
                Menu("색감 선택") {
                    ForEach(["원본", "따뜻하게", "차갑게","흑백","누아르","페이드","크롬","즉석사진","토널"], id: \.self) { label in
                        let filter: String? = ["따뜻하게":"warm","차갑게":"cool","흑백":"mono","누아르":"noir","페이드":"fade","크롬":"chrome","즉석사진":"instant","토널":"tonal"][label]
                        Button(label) {
                            guard clip.tintFilter != filter,
                                  let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                            pushUndo()
                            project.clips[index].tintFilter = filter
                            persist()
                            refreshPreview()
                        }.tint(clip.tintFilter == filter ? AppTheme.accent : AppTheme.secondaryText)
                    }
                }.buttonStyle(.bordered)
            }
                    }.padding(.horizontal, 12).padding(.vertical, 5)
                        .fixedSize(horizontal: true, vertical: false)
                }.font(.system(size: 12, weight: .medium)).frame(height: 48)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(tools, id: \.1) { icon, title in Button { if activeTool == "오디오" && title != activeTool { finishRecording() }; chooseTool(title) } label: {
                        VStack(spacing: 4) {
                            Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                            Text(title).font(.system(size: 10, weight: .medium))
                        }.foregroundStyle(activeTool == title ? AppTheme.accent : AppTheme.secondaryText)
                            .frame(minWidth: 60, minHeight: 48)
                            .background(activeTool == title ? AppTheme.accent.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain) }
                }.padding(.horizontal, 17)
            }
        }.padding(.vertical, 5).background(AppTheme.background)
    }

    private func transitionPicker(_ boundary: TransitionBoundary) -> some View {
        NavigationStack {
            ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("화면 전환").font(.title2.bold())
                if let index = project.clips.firstIndex(where: { $0.id == boundary.id }), index + 1 < project.clips.count, project.clips[index + 1].id == boundary.nextID {
                    Text("클립 \(index + 1) → 클립 \(index + 2)").font(.subheadline).foregroundStyle(AppTheme.secondaryText)
                    let clip = project.clips[index]
                    let next = project.clips[index + 1]
                    let selected = clip.transitionTarget == next.id ? clip.transitionOut : nil
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 10) {
                        ForEach(["없음", "페이드 블랙", "페이드 화이트", "왼쪽 슬라이드", "오른쪽 슬라이드", "줌"], id: \.self) { title in
                            let value = ["페이드 블랙":"fade_black", "페이드 화이트":"fade_white", "왼쪽 슬라이드":"slide_left", "오른쪽 슬라이드":"slide_right", "줌":"zoom"][title]
                            Button {
                                pushUndo(); project.clips[index].transitionOut = value
                                project.clips[index].transitionTarget = value == nil ? nil : next.id
                                project.clips[index].transitionDuration = value == nil ? nil : (clip.transitionDuration ?? 0.6)
                                if value == nil {
                                    project.clips[index].transitionBefore = nil
                                    project.clips[index].transitionAfter = nil
                                }
                                persist(); refreshPreview()
                            } label: {
                                VStack(spacing: 8) {
                                    Image(systemName: ["없음":"circle.slash", "페이드 블랙":"circle.lefthalf.filled", "페이드 화이트":"circle.righthalf.filled", "왼쪽 슬라이드":"arrow.left", "오른쪽 슬라이드":"arrow.right", "줌":"arrow.up.left.and.arrow.down.right"][title] ?? "circle").font(.title2)
                                    Text(title).font(.caption)
                                }.frame(maxWidth: .infinity, minHeight: 76)
                                    .background(selected == value ? AppTheme.accent.opacity(0.25) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected == value ? AppTheme.accent : .clear, lineWidth: 2))
                            }.buttonStyle(.plain)
                        }
                    }
                    if selected != nil {
                        let boundaryTime = project.clips.prefix(index + 1).reduce(0.0) { $0 + $1.duration }
                        let before = min(clip.duration, max(0, clip.transitionBefore ?? min(clip.transitionDuration ?? 0.6, clip.duration, next.duration) / 2))
                        let after = min(next.duration, max(0, clip.transitionAfter ?? min(clip.transitionDuration ?? 0.6, clip.duration, next.duration) / 2))
                        VStack(alignment: .leading, spacing: 12) {
                            Text("전환 범위").font(.headline)
                            HStack {
                                Text("시작 \((boundaryTime - before).timeLabel)")
                                Spacer()
                                Text("경계 \(boundaryTime.timeLabel)")
                                Spacer()
                                Text("끝 \((boundaryTime + after).timeLabel)")
                            }.font(.caption).monospacedDigit().foregroundStyle(AppTheme.secondaryText)
                            HStack { Text("앞 클립 시작점"); Spacer(); Text(String(format: "경계 %.1f초 전", before)) }
                            Slider(value: Binding(get: {
                                min(project.clips[index].duration, max(0, project.clips[index].transitionBefore ?? min(project.clips[index].transitionDuration ?? 0.6, project.clips[index].duration, project.clips[index + 1].duration) / 2))
                            }, set: { project.clips[index].transitionBefore = $0 }), in: 0...max(0.001, clip.duration), onEditingChanged: { editing in
                                if editing { pushUndo() } else { persist(); refreshPreview() }
                            }).tint(AppTheme.accent)
                            HStack { Text("뒤 클립 끝점"); Spacer(); Text(String(format: "경계 %.1f초 후", after)) }
                            Slider(value: Binding(get: {
                                min(project.clips[index + 1].duration, max(0, project.clips[index].transitionAfter ?? min(project.clips[index].transitionDuration ?? 0.6, project.clips[index].duration, project.clips[index + 1].duration) / 2))
                            }, set: { project.clips[index].transitionAfter = $0 }), in: 0...max(0.001, next.duration), onEditingChanged: { editing in
                                if editing { pushUndo() } else { persist(); refreshPreview() }
                            }).tint(AppTheme.accent)
                            Text("슬라이더로 각 클립에 적용되는 시작점과 끝점을 조절하세요.")
                                .font(.caption).foregroundStyle(AppTheme.secondaryText)
                        }
                    }
                } else {
                    Text("클립 순서가 변경되어 이 전환을 편집할 수 없습니다.").foregroundStyle(AppTheme.secondaryText)
                }
            }.padding(20)
            }.background(AppTheme.background).toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { transitionBoundary = nil } } }
        }.presentationDetents([.medium, .large])
    }

    private func videoEffects(_ category: String) -> [String] {
        switch category {
        case "움직임": return ["zoom_in", "zoom_out", "pulse_zoom", "shake", "flash", "flicker", "beat"]
        case "필름": return ["noise", "retro", "vignette", "sepia", "mono", "noir", "fade"]
        case "색상과 빛": return ["warm", "cool", "vivid", "dream", "bloom", "invert", "poster"]
        default: return ["glitch", "mosaic", "blur", "motion_blur", "crystal", "comic", "edges", "mirror"]
        }
    }

    private func effectTitle(_ id: String) -> String {
        ["zoom_in":"슬로 줌 인", "zoom_out":"슬로 줌 아웃", "pulse_zoom":"비트 줌", "shake":"흔들림", "flash":"플래시", "flicker":"필름 깜빡임", "beat":"비트 밝기", "noise":"필름 그레인", "retro":"레트로 DV", "vignette":"비네트", "sepia":"세피아", "mono":"흑백", "noir":"느와르", "fade":"바랜 필름", "warm":"따뜻한 빛", "cool":"차가운 빛", "vivid":"선명한 색감", "dream":"드리미", "bloom":"빛 번짐", "invert":"네거티브", "poster":"포스터", "glitch":"글리치", "mosaic":"모자이크", "blur":"소프트 블러", "motion_blur":"모션 블러", "crystal":"크리스털", "comic":"코믹", "edges":"윤곽선", "mirror":"좌우 반전"][id] ?? id
    }

    private func beginTextMode(_ existing: CanvasOverlay?) {
        guard project.duration > 0 else { return }
        pausePlayback()
        textModeOriginal = project.canvasOverlays
        textModeHistory = history
        textModeRedo = redoHistory
        let start = min(playhead, max(0, project.duration - 0.1))
        let item = existing ?? CanvasOverlay(text: "", x: 0.5, y: 0.5, visibleFrom: start, visibleUntil: min(project.duration, start + 3))
        if existing == nil { project.overlays = project.canvasOverlays + [item] }
        editingOverlay = item.id
        overlaySelection = item.id
        selectedTrack = .overlay(item.id)
        titleDraft = item.text ?? ""
        project.overlays = project.canvasOverlays
        activeTool = "텍스트"
        textTab = "입력"
        textMode = true
        if playhead >= project.duration { seek(to: start) }
        textFocused = true
    }

    private func updateTextDraft(_ change: (inout CanvasOverlay) -> Void) {
        guard let id = editingOverlay, let index = project.overlays?.firstIndex(where: { $0.id == id }) else { return }
        var overlays = project.canvasOverlays
        change(&overlays[index])
        project.overlays = overlays
    }

    private func finishTextMode(save: Bool) {
        textFocused = false
        let value = String(titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        if !save || value.isEmpty {
            project.overlays = textModeOriginal
            history = textModeHistory
            redoHistory = textModeRedo
            overlaySelection = nil; selectedTrack = nil
        } else {
            updateTextDraft { $0.text = value }
            let final = project.overlays
            project.overlays = textModeOriginal
            history = textModeHistory; redoHistory = textModeRedo
            pushUndo()
            project.overlays = final
        }
        textMode = false; editingOverlay = nil
        persist()
    }

    private var textModePanel: some View {
        VStack(spacing: 0) {
            if textTab == "입력" {
                TextField("여기에 입력", text: $titleDraft, axis: .vertical)
                    .lineLimit(1...3).focused($textFocused)
                    .padding(14).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12)).padding(12)
                    .onChange(of: titleDraft) { _, value in updateTextDraft { $0.text = String(value.prefix(80)) } }
            }
            HStack {
                Button { finishTextMode(save: false) } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }.accessibilityLabel("텍스트 편집 취소")
                Spacer()
                ForEach(["입력", "스타일", "색상", "글꼴", "정렬", "애니메이션"], id: \.self) { tab in
                    Button { textTab = tab; textFocused = tab == "입력" } label: {
                        Image(systemName: ["입력":"keyboard", "스타일":"textformat.alt", "색상":"paintpalette.fill", "글꼴":"textformat", "정렬":"text.alignleft", "애니메이션":"circle.lefthalf.filled"][tab] ?? "circle")
                            .font(.system(size: 19, weight: .medium)).frame(minWidth: 36, minHeight: 44)
                            .foregroundStyle(textTab == tab ? AppTheme.accent : AppTheme.primaryText)
                            .background(textTab == tab ? AppTheme.elevated : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain).accessibilityLabel(tab)
                }
                Spacer()
                Button { finishTextMode(save: true) } label: { Image(systemName: "checkmark").frame(width: 44, height: 44) }.accessibilityLabel("텍스트 편집 완료")
            }.padding(.horizontal, 6)
            if textTab != "입력", let item = project.canvasOverlays.first(where: { $0.id == editingOverlay }) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        if textTab == "애니메이션" {
                            ForEach(["인", "아웃", "루프"], id: \.self) { section in
                                Button(section) { animationTab = section }
                                    .buttonStyle(.bordered).tint(animationTab == section ? AppTheme.accent : AppTheme.secondaryText)
                            }
                            let choices = animationTab == "루프" ? ["없음", "두근", "둥실", "깜빡"] : ["없음", "페이드", "확대", "왼쪽", "오른쪽", "위", "아래"]
                            ForEach(choices, id: \.self) { label in
                                let value = ["페이드":"fade", "확대":"zoom", "왼쪽":"left", "오른쪽":"right", "위":"up", "아래":"down", "두근":"pulse", "둥실":"float", "깜빡":"blink"][label]
                                let current = animationTab == "인" ? item.animationIn : animationTab == "아웃" ? item.animationOut : item.animationLoop
                                Button(label) {
                                    updateTextDraft { overlay in
                                        if animationTab == "인" { overlay.animationIn = value }
                                        else if animationTab == "아웃" { overlay.animationOut = value }
                                        else { overlay.animationLoop = value }
                                    }
                                }.buttonStyle(.bordered).tint(current == value ? AppTheme.accent : AppTheme.secondaryText)
                            }
                        } else if textTab == "색상" {
                            ForEach(["FFFFFF", "000000", "FF334F", "FF8C42", "FFD84D", "73DC82", "58A6FF", "B48BFF"], id: \.self) { hex in
                                let rgb = UInt(hex, radix: 16) ?? 0
                                let selected = (item.textColor ?? (item.style == "paper" ? "1F1F1F" : "FFFFFF")) == hex
                                Button { updateTextDraft { $0.textColor = hex } } label: {
                                    Circle().fill(Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255))
                                        .frame(width: 36, height: 36).overlay(Circle().strokeBorder(selected ? AppTheme.accent : AppTheme.secondaryText.opacity(0.5), lineWidth: selected ? 3 : 1))
                                        .padding(4)
                                }.accessibilityLabel("텍스트 색상 \(hex)")
                            }
                        } else if textTab == "글꼴" {
                            ForEach(["시스템", "HelveticaNeue", "Georgia", "Menlo", "AvenirNext-Bold"], id: \.self) { font in
                                let selected = (item.fontName ?? "시스템") == font
                                Button { updateTextDraft { $0.fontName = font == "시스템" ? nil : font } } label: {
                                    Text(font).font(font == "시스템" ? .system(size: 15) : .custom(font, size: 15))
                                        .padding(.horizontal, 14).frame(height: 44)
                                        .background(selected ? AppTheme.accent.opacity(0.25) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? AppTheme.accent : .clear, lineWidth: 2))
                                }.buttonStyle(.plain)
                            }
                        } else if textTab == "정렬" {
                            ForEach(["left", "center", "right"], id: \.self) { value in
                                let label = value == "left" ? "왼쪽" : value == "right" ? "오른쪽" : "가운데"
                                let icon = value == "left" ? "text.alignleft" : value == "right" ? "text.alignright" : "text.aligncenter"
                                Button { updateTextDraft { $0.textAlignment = value } } label: {
                                    Label(label, systemImage: icon).padding(10)
                                        .background((item.textAlignment ?? "center") == value ? AppTheme.accent.opacity(0.25) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                                }.buttonStyle(.plain)
                            }
                            Button("밑줄") { updateTextDraft { $0.isUnderlined = !($0.isUnderlined ?? false) } }.tint(item.isUnderlined == true ? AppTheme.accent : AppTheme.secondaryText).buttonStyle(.bordered)
                            Button("기울임") { updateTextDraft { $0.isItalic = !($0.isItalic ?? false) } }.tint(item.isItalic == true ? AppTheme.accent : AppTheme.secondaryText).buttonStyle(.bordered)
                        } else {
                            ForEach(["기본", "클린", "페이퍼", "바이올렛", "시네마"], id: \.self) { label in
                                let style = ["기본":"default", "클린":"clean", "페이퍼":"paper", "바이올렛":"violet", "시네마":"cinema"][label] ?? "default"
                                Button { updateTextDraft { $0.style = style == "default" ? nil : style; $0.textColor = nil } } label: {
                                    Text(label).padding(.horizontal, 14).frame(height: 44)
                                        .background((item.style ?? "default") == style ? AppTheme.accent.opacity(0.25) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
                                        .overlay(RoundedRectangle(cornerRadius: 10).stroke((item.style ?? "default") == style ? AppTheme.accent : .clear, lineWidth: 2))
                                }.buttonStyle(.plain)
                            }
                            Button("외곽선") { updateTextDraft { $0.outline = !($0.outline ?? false) } }.tint(item.outline == true ? AppTheme.accent : AppTheme.secondaryText).buttonStyle(.bordered)
                        }
                    }.padding(12)
                }.frame(minHeight: 70)
            }
        }.background(AppTheme.surface)
    }

    private func scheduleCanvasPreview() {
        canvasRefreshTask?.cancel()
        canvasRefreshTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            persist(); refreshPreview()
        }
    }

    private var canvasPreview: some View {
        preview.simultaneousGesture(MagnificationGesture().onChanged { value in
            guard let id = selectedClipID, let index = project.clips.firstIndex(where: { $0.id == id }) else { return }
            if canvasPinchBase == nil { canvasPinchBase = project.clips[index].canvasScale ?? 1 }
            project.clips[index].canvasScale = min(3, max(0.3, (canvasPinchBase ?? 1) * value))
            scheduleCanvasPreview()
        }.onEnded { _ in canvasPinchBase = nil; scheduleCanvasPreview() })
    }

    private func beginCanvasMode() {
        guard !project.clips.isEmpty else { return }
        pausePlayback()
        if selectedClip == nil { selectedClipID = project.clips.first?.id }
        canvasOriginal = snapshot(); canvasHistory = history; canvasRedo = redoHistory
        canvasTab = "비율"; canvasBackgroundPrepared = false; canvasMode = true
    }

    private func finishCanvasMode(save: Bool) {
        if let original = canvasOriginal {
            if save {
                let finalClips = project.clips, finalCanvas = project.canvas
                project.clips = original.clips; project.canvas = original.canvas
                history = canvasHistory; redoHistory = canvasRedo
                if finalClips != original.clips || finalCanvas != original.canvas { pushUndo() }
                project.clips = finalClips; project.canvas = finalCanvas
            } else {
                project.clips = original.clips; project.canvas = original.canvas
                history = canvasHistory; redoHistory = canvasRedo
            }
        }
        canvasRefreshTask?.cancel(); canvasOriginal = nil; canvasMode = false; persist(); refreshPreview()
    }

    private func updateCanvasClip(_ change: (inout EditClip) -> Void) {
        guard let id = selectedClipID, let index = project.clips.firstIndex(where: { $0.id == id }) else { return }
        change(&project.clips[index]); persist(); refreshPreview()
    }

    private var canvasPanel: some View {
        VStack(spacing: 14) {
            HStack {
                Button("취소") { finishCanvasMode(save: false) }
                Spacer()
                ForEach(["비율", "확대", "배경"], id: \.self) { tab in
                    Button(tab) {
                        canvasTab = tab
                        if tab == "배경", !canvasBackgroundPrepared {
                            canvasBackgroundPrepared = true
                            if let clip = selectedClip, (clip.canvasScale ?? 1) >= 1 {
                                updateCanvasClip { $0.canvasScale = 0.85 }
                            }
                        }
                    }.font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(canvasTab == tab ? AppTheme.accent : AppTheme.elevated, in: Capsule())
                        .foregroundStyle(canvasTab == tab ? AppTheme.accentForeground : AppTheme.primaryText)
                }
                Spacer()
                Button("완료") { finishCanvasMode(save: true) }
            }
            if canvasTab == "비율" {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(["원본", "1:1", "4:5", "9:16", "16:9", "4:3", "3:4"], id: \.self) { ratio in
                        Button(ratio) { project.canvas = ratio == "원본" ? nil : ratio; persist(); refreshPreview() }
                            .buttonStyle(.bordered).tint((project.canvas ?? "원본") == ratio ? AppTheme.accent : AppTheme.secondaryText)
                    } }
                }
            } else if canvasTab == "확대", let clip = selectedClip {
                HStack { Text("확대"); Slider(value: Binding(get: { selectedClip?.canvasScale ?? 1 }, set: { value in
                    if let index = project.clips.firstIndex(where: { $0.id == clip.id }) { project.clips[index].canvasScale = value; scheduleCanvasPreview() }
                }), in: 0.3...3, onEditingChanged: { editing in if !editing { persist(); refreshPreview() } }); Text(String(format: "%.1f×", clip.canvasScale ?? 1)) }
                ScrollView(.horizontal, showsIndicators: false) { HStack {
                    Button("위로") { updateCanvasClip { $0.canvasY = 0 } }
                    Button("가운데") { updateCanvasClip { $0.canvasX = 0.5; $0.canvasY = 0.5 } }
                    Button("아래로") { updateCanvasClip { $0.canvasY = 1 } }
                    Button("딱 맞게") { updateCanvasClip { $0.canvasScale = 1; $0.canvasX = 0.5; $0.canvasY = 0.5 } }
                }.buttonStyle(.bordered) }
            } else if canvasTab == "배경" {
                ScrollView(.horizontal, showsIndicators: false) { HStack {
                    Button("사진", systemImage: "photo") { showBackgroundPicker = true }
                    ForEach(["검정", "흐림", "흰색", "크림", "파랑", "분홍"], id: \.self) { label in
                        Button(label) { updateCanvasClip { $0.backdrop = ["검정":"black", "흐림":"blur", "흰색":"white", "크림":"cream", "파랑":"blue", "분홍":"pink"][label] } }
                    }
                }.buttonStyle(.bordered) }
            }
        }.padding(12).background(AppTheme.surface)
    }

    private func chooseTool(_ title: String) {
        if title == "텍스트" { beginTextMode(nil); return }
        if title == "캔버스" { beginCanvasMode(); return }
        activeTool = title
        inspectorOpen = true
        if ["자르기", "순서", "속도", "캔버스", "효과", "필터"].contains(title) {
            selectedTrack = nil; pipSelection = nil; overlaySelection = nil
            if selectedClip == nil {
                selectedClipID = project.clips.first(where: { playhead < clipStart($0) + $0.duration })?.id ?? project.clips.last?.id
            }
        } else if title == "텍스트" || title == "스티커" {
            if let item = project.canvasOverlays.last(where: { ($0.text != nil) == (title == "텍스트") && $0.interval(duration: project.duration).contains(playhead) }) {
                overlaySelection = item.id; selectedTrack = .overlay(item.id); pipSelection = nil
            } else { overlaySelection = nil }
        }
    }

    private var stickerPalette: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("스티커 컬렉션").font(.title2.bold())
                    Text("캔버스에 추가한 뒤 자유롭게 배치하세요.").font(.subheadline).foregroundStyle(AppTheme.secondaryText)
                    Button { showStickerPalette = false; showGIFPicker = true } label: { Label("기기에서 GIF 가져오기", systemImage: "photo.on.rectangle.angled").frame(maxWidth: .infinity).padding().background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 14)) }
                    ForEach(["감정", "여행", "포인트", "음식", "동물"], id: \.self) { category in
                        Text(category).font(.headline)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                            ForEach(stickers(for: category), id: \.self) { sticker in
                                Button {
                                    insertSticker(sticker); showStickerPalette = false
                                } label: {
                                    Text(sticker).font(.system(size: 35)).frame(maxWidth: .infinity, minHeight: 62)
                                        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 14))
                                }.buttonStyle(.plain).accessibilityLabel("스티커 \(sticker)")
                            }
                        }
                    }
                    Button {
                        insertSticker(nil); showStickerPalette = false
                    } label: {
                        HStack { Image("FrameSparkle").resizable().scaledToFit().frame(width: 44, height: 44); Text("FRAME 반짝이"); Spacer(); Image(systemName: "plus") }
                            .padding().background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                    }.buttonStyle(.plain)
                }.padding(20)
            }.background(AppTheme.background)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { showStickerPalette = false } } }
                .navigationBarTitleDisplayMode(.inline)
        }.presentationDetents([.medium, .large])
    }

    private func stickers(for category: String) -> [String] {
        switch category {
        case "감정": return ["❤️","😊","😂","🥹","😍","😎","🤩","🙌","🥰","💜"]
        case "여행": return ["✈️","🌴","🌊","🗼","🌅","📸","⛩️","🍜","🏕️","🚗"]
        case "음식": return ["🍕","🍔","🍰","🍦","🍣","🍓","☕️","🍺","🍩","🍿"]
        case "동물": return ["🐶","🐱","🐻","🐰","🦊","🐼","🐸","🐯","🐧","🦋"]
        default: return ["✨","⭐️","🔥","🎉","🎬","💫","⚡️","💯","🎵","🌸"]
        }
    }

    private func insertSticker(_ sticker: String?) {
        pausePlayback()
        guard project.duration > 0 else { return }
        pushUndo()
        let start = min(playhead, max(0, project.duration - 0.1))
        let item = CanvasOverlay(text: nil, x: 0.72, y: 0.25, visibleFrom: start, visibleUntil: min(project.duration, start + 3), sticker: sticker)
        project.overlays = project.canvasOverlays + [item]
        selectedTrack = .overlay(item.id); overlaySelection = item.id; pipSelection = nil
        activeTool = "스티커"; inspectorOpen = true
        if playhead >= project.duration { seek(to: start) }
        persist()
    }

    private func overlayInspector(_ item: CanvasOverlay) -> some View {
        HStack(spacing: 8) {
            if let title = item.text {
                Button("내용", systemImage: "square.and.pencil") {
                    beginTextMode(item)
                }
                Menu("글꼴") {
                    Button("시스템") { editOverlay(item) { $0.fontName = nil } }
                    ForEach(["HelveticaNeue", "Georgia", "Menlo", "AvenirNext-Bold"], id: \.self) { font in
                        Button(font) { editOverlay(item) { $0.fontName = font } }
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
                }
                Menu("스타일") {
                    ForEach(["기본", "클린", "페이퍼", "바이올렛", "시네마"], id: \.self) { label in
                        Button(label) { editOverlay(item) { $0.style = ["클린":"clean", "페이퍼":"paper", "바이올렛":"violet", "시네마":"cinema"][label] } }
                    }
                }
            }
            Menu("변형") {
                Button("크게 +") { editOverlay(item) { $0.scale = min(2, $0.safeScale + 0.15) } }
                Button("작게 −") { editOverlay(item) { $0.scale = max(0.35, $0.safeScale - 0.15) } }
                Button("왼쪽 15°") { editOverlay(item) { $0.rotation = $0.safeRotation - 15 } }
                Button("오른쪽 15°") { editOverlay(item) { $0.rotation = $0.safeRotation + 15 } }
                Button("초기화") { editOverlay(item) { $0.scale = nil; $0.rotation = nil; $0.opacity = nil } }
            }
            Menu("투명도") {
                ForEach([25, 50, 75, 100], id: \.self) { value in
                    Button("\(value)%") { editOverlay(item) { $0.opacity = Double(value) / 100 } }
                }
            }
            Menu("시간·모션") {
                Button("재생 헤드부터 표시") { editOverlay(item) { $0.visibleFrom = playhead } }
                    .disabled(playhead >= (item.visibleUntil ?? project.duration))
                Button("재생 헤드까지 표시") { editOverlay(item) { $0.visibleUntil = playhead } }
                    .disabled(playhead <= (item.visibleFrom ?? 0))
                Button("키프레임 추가") {
                    pausePlayback()
                    editOverlay(item) {
                        let point = MotionPoint.position($0.motion, at: playhead, fallback: CGPoint(x: $0.x, y: $0.y))
                        $0.motion = MotionPoint.setting($0.motion, time: playhead, position: point)
                    }
                }
                Button("키프레임 초기화") { editOverlay(item) { $0.motion = nil } }
            }
            Menu {
                Button("복제", systemImage: "plus.square.on.square") {
                    pushUndo(); var copy = item; copy.id = UUID()
                    copy.x = min(0.95, copy.x + 0.05); copy.y = min(0.95, copy.y + 0.05)
                    copy.motion = nil
                    project.overlays = project.canvasOverlays + [copy]; overlaySelection = copy.id; selectedTrack = .overlay(copy.id); persist()
                }
                Button("맨 앞으로", systemImage: "square.3.layers.3d.top.filled") {
                    pushUndo(); project.overlays = project.canvasOverlays.filter { $0.id != item.id } + [item]; persist()
                }
                Button("삭제", role: .destructive) {
                    pushUndo(); project.overlays = project.canvasOverlays.filter { $0.id != item.id }; overlaySelection = nil; selectedTrack = nil; persist()
                }
            } label: { Image(systemName: "ellipsis.circle").font(.system(size: 19)).accessibilityLabel("오버레이 더 보기") }
        }.buttonStyle(.bordered)
    }

    private func layerInspector(_ layer: VideoLayer) -> some View {
        HStack(spacing: 8) {
            Menu("크기") {
                ForEach([50, 100, 150, 200, 300], id: \.self) { value in
                    Button("\(value)%") { editLayer(layer) { $0.scale = Double(value) / 100 } }
                }
            }
            Menu("투명도") {
                ForEach([25, 50, 75, 100], id: \.self) { value in
                    Button("\(value)%") { editLayer(layer) { $0.opacity = Double(value) / 100 } }
                }
            }
            Menu("속도") {
                ForEach([0.5, 1, 1.5, 2], id: \.self) { value in
                    Button(String(format: "%.1f×", value)) { editLayer(layer) { $0.clip.speed = value } }
                }
            }
            Menu("음량") {
                ForEach([0, 25, 50, 100], id: \.self) { value in
                    Button("\(value)%") { editLayer(layer) { $0.clip.volume = Float(value) / 100 } }
                }
            }
            Menu {
                Button("복제", systemImage: "plus.square.on.square") {
                    pushUndo(); var copy = layer; copy.clip.id = UUID()
                    project.videoLayers = (project.videoLayers ?? []) + [copy]; pipSelection = copy.id; selectedTrack = .pip(copy.id)
                    persist(); refreshPreview()
                }
                Button("맨 앞으로", systemImage: "square.3.layers.3d.top.filled") {
                    pushUndo(); project.videoLayers = (project.videoLayers ?? []).filter { $0.id != layer.id } + [layer]; persist(); refreshPreview()
                }
                Button("위치 초기화") { editLayer(layer) { $0.x = nil; $0.y = nil; $0.motion = nil } }
                Button("삭제", role: .destructive) {
                    pushUndo(); project.videoLayers?.removeAll { $0.id == layer.id }; pipSelection = nil; selectedTrack = nil; persist(); refreshPreview()
                }
            } label: { Image(systemName: "ellipsis.circle").font(.system(size: 19)).accessibilityLabel("레이어 더 보기") }
        }.buttonStyle(.bordered)
    }

    private var musicCategories: [(String, [String])] {
        [("밝은", ["햇살 산책", "가벼운 발걸음", "반짝이는 하루", "맑은 아침", "행복한 순간"]),
         ("편안한", ["작은 카페", "느린 구름", "고요한 밤", "따뜻한 오후", "포근한 휴식"]),
         ("활기찬", ["오늘의 순간", "도시의 오후", "신나는 여행", "달려가는 길", "에너지 업"]),
         ("감성적인", ["우리의 기록", "별빛 아래", "그날의 기억", "저녁 노을", "마음의 편지"]),
         ("여행", ["새로운 길", "바다로", "기차 창밖", "낯선 거리", "여행의 시작"]),
         ("브이로그", ["일상의 한 장면", "주말 기록", "나의 하루", "소소한 이야기", "오늘의 장면"]),
         ("로맨틱", ["두 사람", "설레는 오후", "첫 만남", "너와 함께", "사랑의 순간"]),
         ("집중", ["차분한 생각", "작은 작업실", "깊은 몰입", "새벽 공부", "고요한 책상"]),
         ("신나는", ["댄스 타임", "반짝이는 밤", "즐거운 축제", "리듬을 따라", "기분 좋은 출발"]),
         ("몽환적인", ["꿈의 조각", "달빛 여행", "푸른 새벽", "별들의 춤", "구름 너머"])]
    }

    private var soundCategories: [(String, [String])] {
        [("클릭", ["버튼 톡", "메뉴 선택", "토글 켜기", "토글 끄기", "확인 클릭"]),
         ("종소리", ["맑은 종", "작은 종", "유리 종", "반짝 차임", "두 번 울림"]),
         ("전환", ["빠른 이동", "부드러운 이동", "상승 바람", "하강 바람", "짧은 스침"]),
         ("팝", ["통통 공", "가벼운 팝", "거품 팝", "높은 팝", "낮은 팝"]),
         ("알림", ["새 알림", "메시지", "주의 알림", "도착 알림", "완료 알림"]),
         ("게임", ["게임 시작", "점수 획득", "성공", "실패", "레벨 상승"]),
         ("긴장", ["심장 박동", "긴장 신호", "낮은 울림", "미스터리", "서스펜스"]),
         ("축하", ["밝은 축하", "축포", "기쁨", "반짝임", "환호 신호"]),
         ("카운트", ["카운트 하나", "카운트 둘", "카운트 셋", "준비", "출발"]),
         ("전자음", ["로봇 신호", "디지털 펄스", "전자음", "레이저", "우주 신호"])]
    }

    private var builtInTracks: [(title: String, category: String)] {
        musicCategories.flatMap { category, titles in titles.map { ($0, category) } }
    }

    private func audioLibraryView() -> some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("오디오 종류", selection: $audioLibraryTab) {
                    Text("음악").tag("음악")
                    Text("효과음").tag("효과음")
                }.pickerStyle(.segmented).padding(.horizontal)
                TextField("음악 또는 효과음 검색", text: $audioSearch)
                    .textFieldStyle(.roundedBorder).padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(["전체"] + (audioLibraryTab == "음악" ? musicCategories : soundCategories).map { $0.0 }, id: \.self) { category in
                            Button(category) { audioCategory = category }
                                .buttonStyle(.bordered)
                                .tint(audioCategory == category ? AppTheme.accent : .gray)
                        }
                    }.padding(.horizontal)
                }
                List {
                    if audioLibraryTab == "음악" {
                        Button { showAudioLibrary = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showMusicPicker = true } } label: {
                            Label("기기에서 음악 또는 영상 가져오기", systemImage: "folder")
                        }
                        Section("앱 제공 음악 · 직접 생성한 짧은 연주") {
                            ForEach(Array(builtInTracks.enumerated()), id: \.offset) { index, track in
                                if (audioCategory == "전체" || audioCategory == track.category) && (audioSearch.isEmpty || track.title.localizedCaseInsensitiveContains(audioSearch) || track.category.localizedCaseInsensitiveContains(audioSearch)) {
                                    audioLibraryRow(title: track.title, subtitle: track.category, key: "music-\(index)", makeFile: {
                                        try library.builtInMusic(index, projectID: project.id)
                                    }, add: { file in
                                        pushUndo(); project.musicFile = file
                                        project.musicStart = min(playhead, max(0, project.duration - 0.1))
                                        persist(); refreshPreview()
                                    })
                                }
                            }
                        }
                    } else {
                        ForEach(soundCategories.indices, id: \.self) { categoryIndex in
                            let (category, names) = soundCategories[categoryIndex]
                            if audioCategory == "전체" || audioCategory == category {
                                Section(category) {
                                    ForEach(names, id: \.self) { name in
                                        if audioSearch.isEmpty || name.localizedCaseInsensitiveContains(audioSearch) || category.localizedCaseInsensitiveContains(audioSearch) {
                                            audioLibraryRow(title: name, subtitle: category, key: "sfx-\(name)", makeFile: {
                                                try library.soundEffect(name, projectID: project.id)
                                            }, add: { file in
                                                addCue(AudioCue(file: file, label: name, start: playhead))
                                            })
                                        }
                                    }
                                }
                            }
                        }
                    }
                }.listStyle(.plain)
            }
            .onChange(of: audioLibraryTab) { _, _ in audioCategory = "전체" }
            .navigationTitle("오디오 라이브러리")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("완료") { showAudioLibrary = false } } }
        }
    }

    private func audioLibraryRow(title: String, subtitle: String, key: String, makeFile: @escaping () throws -> String, add: @escaping (String) -> Void) -> some View {
        HStack(spacing: 12) {
            Button {
                if playingAudio == key && audioPreview?.isPlaying == true { audioPreview?.stop(); playingAudio = nil; return }
                do {
                    let file = try makeFile()
                    audioPreview?.stop()
                    let preview = try AVAudioPlayer(contentsOf: library.projectFile(file, projectID: project.id))
                    preview.prepareToPlay(); preview.play(); audioPreview = preview; playingAudio = key
                } catch { importError = error.localizedDescription }
            } label: { Image(systemName: playingAudio == key && audioPreview?.isPlaying == true ? "pause.circle.fill" : "play.circle.fill").font(.title2) }
            .buttonStyle(.plain).accessibilityLabel("\(title) 미리듣기")
            VStack(alignment: .leading) { Text(title); Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Button("사용") {
                do {
                    let file = try makeFile(); audioPreview?.stop(); playingAudio = nil
                    add(file); showAudioLibrary = false
                } catch { importError = error.localizedDescription }
            }.buttonStyle(.bordered).disabled(project.duration <= 0 || playhead >= project.duration)
        }
    }

    private func audioInspector() -> some View {
        HStack(spacing: 8) {
            if case .some(.cue(let id)) = selectedTrack,
               let cue = project.cues?.first(where: { $0.id == id }) {
                Text(cue.label).lineLimit(1)
                Menu("음량") {
                    ForEach([0, 25, 50, 75, 100], id: \.self) { value in
                        Button("\(value)%") {
                            guard let i = project.cues?.firstIndex(where: { $0.id == id }) else { return }
                            pushUndo(); project.cues?[i].volume = Float(value) / 100; persist(); refreshPreview()
                        }
                    }
                }
                Button("삭제", role: .destructive) {
                    pushUndo(); project.cues?.removeAll { $0.id == id }; selectedTrack = nil; persist(); refreshPreview()
                }
            }
        }.buttonStyle(.bordered)
    }

    private func addCue(_ cue: AudioCue) {
        pushUndo()
        project.cues = (project.cues ?? []) + [cue]
        persist()
        refreshPreview()
    }

    private func beginRecording() async {
        guard !preparingRecording, recorder == nil else { return }
        preparingRecording = true
        defer { preparingRecording = false }
        guard await AVAudioApplication.requestRecordPermission() else {
            importError = "설정에서 마이크 접근을 허용해 주세요."
            return
        }
        guard scenePhase == .active else { return }
        pausePlayback()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            let file = library.projectFile("voice_\(UUID()).m4a", projectID: project.id)
            let recording = try AVAudioRecorder(url: file, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1
            ])
            guard recording.record() else { throw ProjectError.cannotReadSelectedMedia }
            recordingStart = playhead
            recorder = recording
        } catch {
            try? session.setCategory(.playback)
            importError = error.localizedDescription
        }
    }

    private func finishRecording() {
        guard let recording = recorder else { return }
        recording.stop()
        recorder = nil
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        addCue(AudioCue(file: recording.url.lastPathComponent, label: "내레이션", start: recordingStart))
    }

    private func editOverlay(_ item: CanvasOverlay, change: (inout CanvasOverlay) -> Void) {
        var overlays = project.canvasOverlays
        guard let index = overlays.firstIndex(where: { $0.id == item.id }) else { return }
        pausePlayback()
        pushUndo()
        change(&overlays[index])
        project.overlays = overlays
        persist()
    }

    private func editClip(_ clip: EditClip, change: (inout EditClip) -> Void) {
        guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        pushUndo()
        change(&project.clips[index])
        persist()
        refreshPreview()
    }

    private var selectedClip: EditClip? { project.clips.first { $0.id == selectedClipID } }

    private func updateClip(_ id: UUID, mutation: (inout EditClip) -> Void) {
        guard let index = project.clips.firstIndex(where: { $0.id == id }) else { return }
        mutation(&project.clips[index]); persist()
    }

    private func snapshot() -> EditorSnapshot { EditorSnapshot(clips: project.clips, canvas: project.canvas, titleOverlay: project.titleOverlay, sparkleOverlay: project.sparkleOverlay, cues: project.cues, musicStart: project.musicStart, musicFile: project.musicFile, overlays: project.overlays, videoLayers: project.videoLayers, name: project.name) }
    private func pushUndo() { cutMark = nil; history.append(snapshot()); if history.count > 50 { history.removeFirst() }; redoHistory.removeAll() }
    private func undo() { guard let state = history.popLast() else { return }; redoHistory.append(snapshot()); project.clips = state.clips; project.name = state.name; project.canvas = state.canvas; project.titleOverlay = state.titleOverlay; project.sparkleOverlay = state.sparkleOverlay; project.cues = state.cues; project.musicStart = state.musicStart; project.musicFile = state.musicFile; project.overlays = state.overlays; if project.overlays == nil { project.overlays = project.canvasOverlays }; project.videoLayers = state.videoLayers; selectedTrack = nil; pipSelection = nil; overlaySelection = nil; persist(); refreshPreview() }
    private func redo() { guard let state = redoHistory.popLast() else { return }; history.append(snapshot()); project.clips = state.clips; project.name = state.name; project.canvas = state.canvas; project.titleOverlay = state.titleOverlay; project.sparkleOverlay = state.sparkleOverlay; project.cues = state.cues; project.musicStart = state.musicStart; project.musicFile = state.musicFile; project.overlays = state.overlays; if project.overlays == nil { project.overlays = project.canvasOverlays }; project.videoLayers = state.videoLayers; selectedTrack = nil; pipSelection = nil; overlaySelection = nil; persist(); refreshPreview() }

    private func trimSelected(to time: Double, leading: Bool) {
        guard let clip = selectedClip else { return }
        guard let local = localTime(global: time, clipID: clip.id), canCut(clip, margin: 0.1) else { return }
        pushUndo(); updateClip(clip.id) { item in
            if leading { item.start = min(max(item.start, local), item.end - 0.1) }
            else { item.end = max(item.start + 0.1, min(item.end, local)) }
        }; refreshPreview()
    }

    private func splitSelected() {
        guard let clip = selectedClip else { return }
        guard let local = localTime(global: playhead, clipID: clip.id), canCut(clip, margin: 0.12),
              let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        pushUndo(); var left = clip; left.end = local; left.transitionOut = nil; left.transitionTarget = nil; left.transitionDuration = nil; left.transitionBefore = nil; left.transitionAfter = nil; var right = clip; right.id = UUID(); right.start = local
        project.clips.replaceSubrange(index...index, with: [left, right])
        selectedClipID = right.id
        persist()
        // 단순 분할은 재생 구간을 바꾸지 않으므로 준비된 미리보기를 계속 씁니다.
        if previewLoading || player.currentItem == nil || clip.fadeIn == true { refreshPreview() }
    }

    private func setSelectedSpeed(_ speed: Double) {
        guard let clip = selectedClip, abs(clip.speed - speed) > 0.001 else { return }
        if !isAdjustingSpeed { pushUndo(); isAdjustingSpeed = true }
        guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        project.clips[index].speed = speed
    }

    @State private var isAdjustingSpeed = false

    private func clipStart(_ clip: EditClip) -> Double {
        project.clips.prefix { $0.id != clip.id }.reduce(0) { $0 + $1.duration }
    }

    private func localTime(global: Double, clipID: UUID) -> Double? {
        guard let clip = project.clips.first(where: { $0.id == clipID }) else { return nil }
        let elapsed = global - clipStart(clip)
        guard elapsed >= 0, elapsed <= clip.duration else { return nil }
        return clip.start + elapsed * clip.speed
    }

    private func canCut(_ clip: EditClip, margin: Double) -> Bool {
        guard let time = localTime(global: playhead, clipID: clip.id) else { return false }
        return time > clip.start + margin && time < clip.end - margin
    }

    private func appendMedia(_ items: [PhotosPickerItem]) async {
        defer { importing = false; addItems = []; addingVideoLayer = false }
        do {
            let clips = try await library.importClips(from: items, projectID: project.id)
            let insertionTime = project.duration
            pushUndo()
            if addingVideoLayer {
                let layers = clips.map { clip -> VideoLayer in
                    var muted = clip
                    muted.volume = 0
                    return VideoLayer(clip: muted, start: min(playhead, max(0, project.duration - 0.1)))
                }
                project.videoLayers = (project.videoLayers ?? []) + layers
                if let first = layers.first { pipSelection = first.id; selectedTrack = .pip(first.id) }
                persist()
                refreshPreview()
                return
            }
            project.clips.append(contentsOf: clips)
            selectedClipID = clips.first?.id
            selectedTrack = nil; pipSelection = nil; overlaySelection = nil
            activeTool = "자르기"
            playhead = insertionTime
            persist()
            refreshPreview()
        } catch {
            importError = error.localizedDescription
        }
    }

    private func duplicateClip(_ clip: EditClip) {
        guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        pushUndo()
        var copy = clip
        copy.id = UUID()
        project.clips.insert(copy, at: index + 1)
        selectedClipID = copy.id
        playhead = clipStart(copy)
        persist()
        refreshPreview()
    }

    private func removeClip(_ clip: EditClip) {
        guard project.clips.count > 1 else { return }
        guard let index = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        pushUndo()
        project.clips.remove(at: index)
        selectedClipID = nil
        persist()
        refreshPreview()
    }

    private func moveSelectedClip(direction: Int) {
        guard let id = selectedClipID, let index = project.clips.firstIndex(where: { $0.id == id }) else { return }
        let destination = min(project.clips.count - 1, max(0, index + direction))
        guard destination != index else { return }
        pushUndo(); let clip = project.clips.remove(at: index); project.clips.insert(clip, at: destination); persist(); refreshPreview()
    }
    private func pausePlayback() {
        wantsPlayback = false
        player.pause()
    }

    private func seek(by delta: Double) { seek(to: playhead + delta) }
    private func seek(to value: Double) {
        timelineViewportOffset = 0
        pausePlayback()
        playhead = min(project.duration, max(0, value))
        guard !previewLoading else { return }
        seekPreview()
    }

    private func seekPreview(playAfter: Bool = false) {
        let token = UUID()
        seekGeneration = token
        guard let item = player.currentItem else { isSeeking = false; return }
        isSeeking = true
        item.cancelPendingSeeks()
        player.seek(to: CMTime(seconds: playhead, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { finished in
            Task { @MainActor in
                guard seekGeneration == token else { return }
                isSeeking = false
                if playAfter && wantsPlayback {
                    if finished { player.play() } else { pausePlayback() }
                }
            }
        }
    }

    private func togglePlayback() {
        if wantsPlayback || player.timeControlStatus != .paused {
            pausePlayback()
            let stoppedAt = player.currentTime().seconds
            if stoppedAt.isFinite && !isSeeking { playhead = min(project.duration, max(0, stoppedAt)) }
        } else {
            guard player.currentItem != nil, !previewLoading else { return }
            timelineViewportOffset = 0
            wantsPlayback = true
            if playhead >= project.duration - 0.02 { playhead = 0; seekPreview(playAfter: true) }
            else if isSeeking { seekPreview(playAfter: true) }
            else { player.play() }
        }
    }

    private func refreshPreview() {
        previewTask?.cancel()
        pausePlayback()
        seekGeneration = UUID()
        isSeeking = false
        player.currentItem?.cancelPendingSeeks()
        playhead = min(playhead, project.duration)
        if selectedClip == nil && selectedTrack == nil {
            selectedClipID = project.clips.first(where: { playhead < clipStart($0) + $0.duration })?.id
                ?? project.clips.last?.id
        }
        previewError = nil
        guard !project.clips.isEmpty else {
            player.replaceCurrentItem(with: nil)
            previewLoading = false
            return
        }
        previewLoading = true
        var snapshot = project
        // 편집 경계는 유지하되 연속된 원본 구간은 디코더에서 하나로 읽습니다.
        snapshot.clips = project.clips.reduce(into: []) { clips, clip in
            if let previous = clips.last,
               previous.fileName == clip.fileName,
               previous.end == clip.start,
               previous.speed == clip.speed,
               previous.transitionOut == nil,
               previous.visualEffect == clip.visualEffect, previous.backdrop == clip.backdrop, previous.alignment == clip.alignment,
               previous.rotationDegrees == clip.rotationDegrees, previous.mirrored == clip.mirrored,
               previous.canvasScale == clip.canvasScale, previous.canvasX == clip.canvasX, previous.canvasY == clip.canvasY, previous.backgroundFile == clip.backgroundFile,
               previous.volume == clip.volume,
               previous.tintFilter == clip.tintFilter,
               clip.fadeIn != true {
                clips[clips.count - 1].end = clip.end
            } else {
                clips.append(clip)
            }
        }
        previewTask = Task { @MainActor in
            do {
                let result = try await CompositionBuilder.make(project: snapshot, library: library, quality: .p720)
                try Task.checkCancellation()
                let item = AVPlayerItem(asset: result.composition)
                previewCanvas = result.videoComposition.renderSize
                item.audioMix = result.audioMix
                item.videoComposition = result.videoComposition
                player.replaceCurrentItem(with: item)
                player.actionAtItemEnd = .pause
                seekPreview()
                previewLoading = false
                if playerTimeObserver == nil {
                    playerTimeObserver = player.addPeriodicTimeObserver(
                        forInterval: CMTime(value: 1, timescale: 30), queue: .main
                    ) { time in
                        MainActor.assumeIsolated {
                            guard !previewLoading, !isSeeking, time.seconds.isFinite else { return }
                            if wantsPlayback && player.timeControlStatus == .playing {
                                playhead = min(project.duration, max(0, time.seconds))
                            }
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                player.replaceCurrentItem(with: nil)
                previewError = error.localizedDescription
                previewLoading = false
            }
        }
    }
    private func resetClipDrag() { clipDragID = nil; clipDragOffset = .zero }
    private func reorderClip(_ id: UUID, translation: CGFloat) {
        defer { resetClipDrag() }
        guard let source = project.clips.firstIndex(where: { $0.id == id }),
              let clip = project.clips.first(where: { $0.id == id }) else { return }
        let proposedCenter = clipStart(clip) + clip.duration / 2 + Double(translation / (60 * timelineZoom))
        var cursor = 0.0
        var target = 0
        for other in project.clips {
            if other.id != id && proposedCenter > cursor + other.duration / 2 { target += 1 }
            cursor += other.duration
        }
        guard target != source else { return }
        pushUndo()
        let item = project.clips.remove(at: source)
        project.clips.insert(item, at: target)
        persist()
        refreshPreview()
    }

    private func persist() {
        library.save(project)
        library.saveHistory(EditorHistory(undo: history, redo: redoHistory), projectID: project.id)
    }
}
