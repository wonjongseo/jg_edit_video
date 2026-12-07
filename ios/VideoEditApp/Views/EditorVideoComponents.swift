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

// 속도는 패널에 진입한 시점의 클립을 기준으로 계산하고 완료 버튼에서만 저장합니다.
// 배속 바 전체를 터치 영역으로 사용하고 터치 절대 위치에서 배속을 계산합니다.
struct MainClipRateSlider: View {
    @Environment(\.locale) private var frameDisplayLocale
    let rate: Double
    let onChange: (Double) -> Void
    private let thumbDiameter: CGFloat = 24

    var body: some View {
        let _ = frameDisplayLocale
        GeometryReader { geometry in
            let width = max(0, geometry.size.width - thumbDiameter)
            let inset = thumbDiameter / 2
            let fraction = CGFloat(MainClipSpeedDraft.normalizedPosition(forRate: rate))
            ZStack(alignment: .leading) {
                Capsule().fill(AppTheme.elevated)
                    .frame(width: width, height: 6)
                    .offset(x: inset)
                Capsule().fill(AppTheme.accent)
                    .frame(width: width * fraction, height: 6)
                    .offset(x: inset)
                Circle().fill(AppTheme.accent)
                    .frame(width: thumbDiameter, height: thumbDiameter)
                    .overlay(Circle().strokeBorder(AppTheme.accentForeground.opacity(0.7), lineWidth: 1))
                    .offset(x: width * fraction)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { touch in
                    update(at: touch.location.x, width: width)
                }
                .onEnded { touch in
                    // 손을 뗀 마지막 좌표도 반영하여 마지막 값이 누락되지 않게 합니다.
                    update(at: touch.location.x, width: width)
                })
            .transaction { $0.animation = nil }
        }
        .frame(height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppString.videoSpeed.localized)
        .accessibilityValue(AppString.value_efcc15.format( rate))
        .accessibilityAdjustableAction { direction in
            let next: Double
            switch direction {
            case .increment: next = rate + MainClipSpeedDraft.rateStep
            case .decrement: next = rate - MainClipSpeedDraft.rateStep
            @unknown default: return
            }
            onChange(MainClipSpeedDraft.rate(atNormalizedPosition: MainClipSpeedDraft.normalizedPosition(forRate: next)))
        }
        .accessibilityIdentifier("editor.mainClipSpeed.slider")
    }

    private func update(at x: CGFloat, width: CGFloat) {
        guard width > 0, x.isFinite else { return }
        onChange(MainClipSpeedDraft.rate(atNormalizedPosition: Double((x - thumbDiameter / 2) / width)))
    }
}

// 원본 프레임 위에서만 크롭 초안을 수정합니다. 완료하기 전에는 프로젝트를 변경하지 않습니다.
struct MainClipCropEditor: View {
    @Environment(\.locale) private var frameDisplayLocale
    let url: URL
    let time: Double
    let finish: (EditClip?, Bool) -> Void
    let canApplyAll: Bool
    let compound: Bool
    @State private var allClips = false
    @State private var groupReset = false
    @AppStorage("editor.sharedDetailPortraitFraction") private var portraitPanelFraction = 0.65
    @AppStorage("editor.sharedDetailLandscapeFraction") private var landscapePanelFraction = 0.55
    @State private var draft: ClipCropDraft
    @State private var frame: UIImage?
    @State private var sourceSize: CGSize = .zero
    @State private var loadError: String?
    @State private var loadRevision = 0
    @State private var dragOrigin: ClipCrop?
    @State private var pinchOrigin: ClipCrop?
    @GestureState private var dragging = false
    @GestureState private var pinching = false

    init(clip: EditClip, url: URL, time: Double, canApplyAll: Bool, compound: Bool = false, finish: @escaping (EditClip?, Bool) -> Void) {
        self.url = url; self.time = time; self.finish = finish; self.canApplyAll = canApplyAll; self.compound = compound
        _draft = State(initialValue: ClipCropDraft(clip: clip))
    }

    var body: some View {
        let _ = frameDisplayLocale
        GeometryReader { geometry in
            VStack(spacing: 0) {
                header
                EditorResetRow { draft.reset(); if compound { groupReset = true } }.disabled(frame == nil)
                Divider()
                GeometryReader { content in
                    let landscape = EditorAdaptiveLayout.isLandscape(content.size)
                    EditorResizableSplit(size: content.size,
                        storedFraction: landscape ? landscapePanelFraction : portraitPanelFraction,
                        defaultFraction: landscape ? 0.55 : 0.65, label: AppString.cropEditingAreaSize.rawValue,
                        save: { value in
                            if landscape { landscapePanelFraction = Double(value) }
                            else { portraitPanelFraction = Double(value) }
                        }, preview: stage,
                        panel: VStack(spacing: 0) {
                            ScrollView { controls }
                            scopeFooter
                        })
                }
            }
        }
        .background(AppTheme.background)
        .task(id: loadRevision) { await loadFrame() }
        .onChange(of: dragging) { _, active in if !active { dragOrigin = nil } }
        .onChange(of: pinching) { _, active in if !active { pinchOrigin = nil } }
        .accessibilityIdentifier("editor.crop")
    }

    private var header: some View {
        EditorWorkspaceHeader(title: AppString.videoCrop.rawValue, subtitle: AppString.cropSourceVideo.rawValue) {
            EditorHeaderActionButton(.cancel, label: AppString.cancelCropEditing.rawValue) { finish(nil, false) }.accessibilityIdentifier("editor.crop.cancel")
        } trailing: {
            EditorHeaderActionButton(.confirm, label: AppString.finishCropEditing.rawValue) { finish(draft.renderedClip(), allClips || groupReset) }
                .disabled(frame == nil)
                .accessibilityIdentifier("editor.crop.done")
        }
    }

    private var scopeFooter: some View {
        HStack(spacing: 8) {
            Text(verbatim: compound ? AppString.p1Compound.localized : (allClips ? AppString.allClipsRelativePosition.localized : AppString.currentClip.localized))
                .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
            Spacer(minLength: 0)
            if !compound {
                AllClipsScopeButton(isOn: allClips) { allClips.toggle() }.disabled(!canApplyAll)
            }
        }.padding(.horizontal, 10).frame(minHeight: 44).background(AppTheme.surface)
    }

    @ViewBuilder private var stage: some View {
        if let frame, sourceSize.width > 0, sourceSize.height > 0 {
            GeometryReader { geometry in
                let pixels = draft.stageSize(source: sourceSize)
                let factor = max(0.001, min(max(1, geometry.size.width - 48) / pixels.width,
                                            max(1, geometry.size.height - 48) / pixels.height))
                let size = CGSize(width: pixels.width * factor, height: pixels.height * factor)
                cropSurface(frame, pixels: pixels, size: size)
                    .frame(width: size.width, height: size.height)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }.background(Color.black.opacity(0.88))
        } else if let loadError {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle").font(.title2)
                Text(FrameLocalization.text(loadError)).font(.footnote).multilineTextAlignment(.center)
                Button(AppString.retry.localized) { self.loadError = nil; loadRevision += 1 }
                    .buttonStyle(.bordered).tint(AppTheme.accent)
            }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView(AppString.loadingVideoFrame.localized)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func cropSurface(_ frame: UIImage, pixels: CGSize, size: CGSize) -> some View {
        let rect = draft.region.rect(in: size)
        return ZStack(alignment: .topLeading) {
            // 출력과 동일한 방향/반전/각도 변환을 좌상단 좌표계에서 사용합니다.
            Canvas { context, canvasSize in
                let transform = ClipCropGeometry.stageTransform(source: sourceSize, degrees: draft.degrees,
                                                                mirrored: draft.mirrored, straighten: draft.region.straighten)
                    .concatenating(CGAffineTransform(scaleX: canvasSize.width / pixels.width,
                                                     y: canvasSize.height / pixels.height))
                var drawing = context
                drawing.clip(to: Path(CGRect(origin: .zero, size: canvasSize)))
                drawing.concatenate(transform)
                drawing.draw(Image(uiImage: frame), in: CGRect(origin: .zero, size: sourceSize))
            }
            .frame(width: size.width, height: size.height)
            .background(.black)
            .allowsHitTesting(false)
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRect(rect)
            }.fill(.black.opacity(0.62), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)
            Path { path in
                path.addRect(rect)
                for index in 1...2 {
                    let fraction = CGFloat(index) / 3
                    path.move(to: CGPoint(x: rect.minX + rect.width * fraction, y: rect.minY))
                    path.addLine(to: CGPoint(x: rect.minX + rect.width * fraction, y: rect.maxY))
                    path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * fraction))
                    path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * fraction))
                }
            }.stroke(.white.opacity(0.9), lineWidth: 1)
                .allowsHitTesting(false)
            Rectangle().fill(.white.opacity(0.001))
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .contentShape(Rectangle())
                .gesture(cropDrag(horizontal: 0, vertical: 0, size: size, pixels: pixels))
                .accessibilityLabel(AppString.moveCropArea.localized)
            ForEach(0..<4) { index in
                let horizontal = index % 2 == 0 ? -1 : 1
                let vertical = index < 2 ? -1 : 1
                corner(horizontal: horizontal, vertical: vertical)
                    .position(x: horizontal < 0 ? rect.minX : rect.maxX,
                              y: vertical < 0 ? rect.minY : rect.maxY)
                    .highPriorityGesture(cropDrag(horizontal: horizontal, vertical: vertical, size: size, pixels: pixels))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .simultaneousGesture(MagnificationGesture()
            .updating($pinching) { _, active, transaction in
                active = true; transaction.disablesAnimations = true
            }
            .onChanged { scale in
                if pinchOrigin == nil { pinchOrigin = draft.region; dragOrigin = nil }
                if let origin = pinchOrigin { draft.region = origin.zoomed(by: Double(scale)) }
            }
            .onEnded { scale in
                if let origin = pinchOrigin { draft.region = origin.zoomed(by: Double(scale)) }
                pinchOrigin = nil
            })
        .transaction { $0.animation = nil }
    }

    private func corner(horizontal: Int, vertical: Int) -> some View {
        Path { path in
            let center = CGPoint(x: 22, y: 22)
            path.move(to: CGPoint(x: center.x - CGFloat(horizontal) * 14, y: center.y))
            path.addLine(to: center)
            path.addLine(to: CGPoint(x: center.x, y: center.y - CGFloat(vertical) * 14))
        }.stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            .shadow(color: .black.opacity(0.5), radius: 1)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(FrameLocalization.text(vertical < 0 ? (horizontal < 0 ? AppString.topLeftCorner.rawValue : AppString.topRightCorner.rawValue) : (horizontal < 0 ? AppString.bottomLeftCorner.rawValue : AppString.bottomRightCorner.rawValue)))
    }

    private func cropDrag(horizontal: Int, vertical: Int, size: CGSize, pixels: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($dragging) { _, active, transaction in
                active = true; transaction.disablesAnimations = true
            }
            .onChanged { value in
                guard !pinching, pinchOrigin == nil else { return }
                if dragOrigin == nil { dragOrigin = draft.region }
                if let origin = dragOrigin {
                    let dx = Double(value.translation.width / size.width)
                    let dy = Double(value.translation.height / size.height)
                    draft.region = horizontal == 0 ? origin.moved(dx: dx, dy: dy)
                        : origin.resized(horizontal: horizontal, vertical: vertical, dx: dx, dy: dy,
                                         aspect: draft.preset.aspect(in: pixels), in: pixels)
                }
            }
            .onEnded { value in
                if !pinching, pinchOrigin == nil, let origin = dragOrigin {
                    let dx = Double(value.translation.width / size.width)
                    let dy = Double(value.translation.height / size.height)
                    draft.region = horizontal == 0 ? origin.moved(dx: dx, dy: dy)
                        : origin.resized(horizontal: horizontal, vertical: vertical, dx: dx, dy: dy,
                                         aspect: draft.preset.aspect(in: pixels), in: pixels)
                }
                dragOrigin = nil
            }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(AppString.aspectRatio_4f2b88.localized).font(.system(size: 12, weight: .semibold))
                Spacer()
                let pixels = draft.region.rect(in: draft.stageSize(source: sourceSize))
                if pixels.width > 0, pixels.height > 0 {
                    Text("\(Int(pixels.width.rounded())) × \(Int(pixels.height.rounded()))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(AppTheme.secondaryText)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ClipCropPreset.allCases) { preset in
                        presetButton(preset)
                    }
                }
            }
            EditorLayerValueSlider(title: AppString.straighten.rawValue, value: draft.region.straighten, range: -45...45,
                step: 0.5, format: "%+.1f°", resetValue: 0) { draft.region.straighten = $0 }
            HStack(spacing: 5) {
                action(AppString.left90.rawValue, icon: "rotate.left") { draft.turn(clockwise: false) }
                action(AppString.right90.rawValue, icon: "rotate.right") { draft.turn(clockwise: true) }
                action(AppString.flipHorizontally.rawValue, icon: "arrow.left.and.right.righttriangle.left.righttriangle.right") { draft.flip() }
            }
            Text(AppString.adjustWithCornersDragInsideToMovePinchToZoom.localized)
                .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(AppTheme.background)
        .disabled(frame == nil)
    }

    private func presetButton(_ preset: ClipCropPreset) -> some View {
        let selected = draft.preset == preset
        let aspect = preset.aspect(in: draft.stageSize(source: sourceSize)) ?? 1.2
        let ratio = CGFloat(max(0.15, min(6, aspect)))
        let width = ratio >= 1 ? 27 : 27 * ratio
        let height = ratio >= 1 ? 27 / ratio : 27
        return Button {
            draft.choosePreset(preset, source: sourceSize)
        } label: {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(selected ? AppTheme.accent : AppTheme.secondaryText,
                                  style: StrokeStyle(lineWidth: 1.5, dash: preset == .free ? [3, 2] : []))
                    .frame(width: width, height: height)
                    .frame(width: 30, height: 29)
                Text(FrameLocalization.text(preset.displayKey)).font(.system(size: 11, weight: .semibold))
            }.foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
                .frame(width: 58, height: 60)
                .background(selected ? AppTheme.accent.opacity(0.14) : AppTheme.elevated,
                            in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            EditorActionTile(title: title, icon: icon)
        }.buttonStyle(.plain)
    }

    @MainActor private func loadFrame() async {
        do {
            let asset = AVURLAsset(url: url)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                loadError = AppString.videoFrameNotFound.rawValue; return
            }
            let size = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let oriented = CGRect(origin: .zero, size: size).applying(transform).standardized.size
            guard oriented.width.isFinite, oriented.height.isFinite, oriented.width > 0, oriented.height > 0 else {
                loadError = AppString.couldNotDetermineVideoDimensions.rawValue; return
            }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1280, height: 1280)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
            let (image, _) = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
            guard !Task.isCancelled else { return }
            sourceSize = oriented
            frame = UIImage(cgImage: image)
        } catch {
            if !Task.isCancelled { loadError = AppString.cannotLoadVideoTryAgain.rawValue }
        }
    }
}
