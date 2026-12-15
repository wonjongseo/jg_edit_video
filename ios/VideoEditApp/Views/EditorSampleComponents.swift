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

// 화면에서 실제로 보이는 셀만 샘플 렌더링 및 반복 재생을 요청합니다.
struct TransitionSampleThumbnail: View {
    @Environment(\.locale) private var frameDisplayLocale
    static let viewport = "transitionSampleViewport"
    let entry: TransitionCatalog.Entry
    let viewportHeight: CGFloat
    let autoplay: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorPanelResizing) private var resizing
    @State private var visible = false
    @State private var poster: CGImage?
    @State private var loop: VideoEffectSampleCache.Preview?
    @State private var failed = false

    private var mode: Int { visible && !resizing ? (autoplay && !reduceMotion ? 2 : 1) : 0 }
    var body: some View {
        let _ = frameDisplayLocale
        ZStack {
            AppTheme.surface
            if mode == 2, let loop {
                TimelineView(.animation(minimumInterval: loop.interval, paused: !visible)) { tick in
                    if let frame = loop.frame(at: tick.date) { sample(frame) }
                }
            } else if let poster { sample(poster) }
            else {
                VStack(spacing: 4) {
                    Image(systemName: entry.icon).font(.system(size: 20, weight: .medium))
                    Text(verbatim: failed ? AppString.noSample.localized : AppString.preparing_0fc20f.localized).font(.system(size: EditorPlatformUI.label(9)))
                }.foregroundStyle(AppTheme.secondaryText)
            }
        }.frame(width: EditorPlatformUI.sample(112), height: EditorPlatformUI.sample(63)).clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: mode == 2 && loop != nil ? "repeat" : "play.fill")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(.white)
                    .padding(5).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 5)).padding(3)
            }
            .background {
                GeometryReader { geo in
                    let frame = geo.frame(in: .named(Self.viewport))
                    Color.clear.onAppear { update(frame) }
                        .onChange(of: frame) { _, rect in update(rect) }
                        .onChange(of: viewportHeight) { _, _ in update(frame) }
                        .onChange(of: resizing) { _, active in if !active { update(frame) } }
                }
            }
            .task(id: mode) {
                let request = mode
                guard request > 0 else { return }
                failed = false
                do {
                    // 빠르게 지나가는 행은 디코딩을 시작하지 않고 기존 포스터를 유지합니다.
                    try await Task.sleep(for: .milliseconds(150))
                    try Task.checkCancellation()
                    if poster == nil {
                        let still = try await TransitionSampleCache.shared.preview(kind: entry.id, animated: false)
                        try Task.checkCancellation()
                        poster = still.frames.first
                    }
                    if request == 2 && loop == nil {
                        let frames = try await TransitionSampleCache.shared.preview(kind: entry.id, animated: true)
                        try Task.checkCancellation(); loop = frames
                    }
                } catch { if !Task.isCancelled { failed = true } }
            }
            .onChange(of: mode) { _, request in if request != 2 && !resizing { loop = nil } }
            .onDisappear { visible = false; poster = nil; loop = nil }
            .accessibilityHidden(true)
    }

    private func update(_ frame: CGRect) {
        guard !resizing else { return }
        let overlap = min(frame.maxY,viewportHeight) - max(frame.minY,0)
        visible = viewportHeight > 0 && overlap > 8
        if !visible && !resizing { loop = nil }
    }
    private func sample(_ frame: CGImage) -> some View {
        Image(decorative: frame, scale: 1, orientation: .up).resizable().scaledToFill()
            .frame(width: EditorPlatformUI.sample(112), height: EditorPlatformUI.sample(63)).clipped()
    }
}

struct EffectSampleThumbnail: View {
    @Environment(\.locale) private var frameDisplayLocale
    static let viewport = "videoEffectSampleViewport"
    let entry: VideoEffectCatalog.Entry
    let viewportHeight: CGFloat
    let autoplay: Bool
    let renderAllowed: Bool
    let tint: Color
    var catalogTile = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorPanelResizing) private var resizing
    @State private var isVisible = false
    @State private var poster: CGImage?
    @State private var loop: VideoEffectSampleCache.Preview?
    @State private var failed = false

    private var requestMode: Int {
        guard isVisible, renderAllowed, !resizing else { return 0 }
        return entry.animated && autoplay && !reduceMotion ? 2 : 1
    }

    var body: some View {
        let _ = frameDisplayLocale
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(AppTheme.surface)
            if requestMode == 2, let loop {
                TimelineView(.animation(minimumInterval: loop.interval, paused: !isVisible)) { tick in
                    if let frame = loop.frame(at: tick.date) {
                        sampleImage(frame)
                    } else if let poster {
                        sampleImage(poster)
                    }
                }
            } else if let poster {
                sampleImage(poster)
            } else {
                VStack(spacing: 4) {
                    Image(systemName: failed ? "film" : "film.stack")
                        .font(.system(size: 19, weight: .medium)).foregroundStyle(tint)
                    Text(verbatim: failed ? AppString.noPreview.localized : AppString.preparingSample.localized).font(.system(size: EditorPlatformUI.label(9)))
                        .foregroundStyle(AppTheme.secondaryText)
                }
            }
        }
        .aspectRatio(16.0 / 9, contentMode: .fit)
        .frame(width: catalogTile ? nil : EditorPlatformUI.sample(124), height: catalogTile ? nil : EditorPlatformUI.sample(70))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(alignment: .bottomTrailing) {
            if entry.animated {
                Image(systemName: requestMode == 2 && loop != nil ? "repeat" : "play.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(5)
                    .background(.black.opacity(0.64), in: RoundedRectangle(cornerRadius: 5))
                    .padding(4)
            }
        }
        .background {
            GeometryReader { proxy in
                let frame = proxy.frame(in: .named(Self.viewport))
                Color.clear
                    .onAppear { updateVisibility(frame) }
                    .onChange(of: frame) { _, rect in updateVisibility(rect) }
                    .onChange(of: viewportHeight) { _, _ in updateVisibility(frame) }
                    .onChange(of: resizing) { _, active in if !active { updateVisibility(frame) } }
            }
        }
        .task(id: requestMode) {
            let mode = requestMode
            guard mode > 0 else { return }
            failed = false
            do {
                try await Task.sleep(for: .milliseconds(150))
                try Task.checkCancellation()
                if poster == nil {
                    let still = try await VideoEffectSampleCache.shared.preview(kind: entry.id, animated: false)
                    try Task.checkCancellation()
                    poster = still.frames.first
                }
                if mode == 2 && loop == nil {
                    let animated = try await VideoEffectSampleCache.shared.preview(kind: entry.id, animated: true)
                    try Task.checkCancellation()
                    loop = animated
                }
            } catch is CancellationError {
                // 카테고리 전환, 스크롤, 메인 영상 재생에 따라 자동 취소됩니다.
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
        }
        .onChange(of: requestMode) { _, mode in
            if mode != 2 && !resizing { loop = nil }
        }
        .onDisappear {
            isVisible = false
            // LazyVStack이 이전 셀을 유지하더라도 프레임은 공유 캐시에서만 소유하도록 합니다.
            poster = nil
            loop = nil
        }
        .accessibilityHidden(true)
    }

    private func updateVisibility(_ frame: CGRect) {
        guard !resizing else { return }
        let overlap = min(frame.maxY, viewportHeight) - max(frame.minY, 0)
        let visible = viewportHeight > 0 && overlap > 8
        if isVisible != visible {
            isVisible = visible
            if !visible && !resizing { loop = nil; poster = nil }
        }
    }

    private func sampleImage(_ image: CGImage) -> some View {
        GeometryReader { geo in
            Image(decorative: image, scale: 1, orientation: .up)
                .resizable().scaledToFill()
                .frame(width: geo.size.width, height: geo.size.height).clipped()
        }
    }
}

struct ColorFilterThumbnail: View {
    let key: String
    let grade: ClipColorGrade
    let lutURL: URL?
    var source: ColorThumbnailSource? = nil
    @Environment(\.editorPanelResizing) private var resizing
    @State private var image: CGImage?
    @State private var renderedKey: String?
    @State private var failed = false

    var body: some View {
        ZStack {
            AppTheme.surface
            if let image {
                GeometryReader { geo in
                    Image(decorative: image, scale: 1, orientation: .up).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                }
            } else {
                Image(systemName: failed ? "photo" : "camera.filters")
                    .font(.system(size: 20)).foregroundStyle(AppTheme.secondaryText)
            }
        }.clipped()
            .task(id: key + "|" + (source?.key ?? "pending") + "|" + String(resizing)) {
                guard !resizing, let source else { return }
                let requestKey = key + "|" + source.key
                guard renderedKey != requestKey else { return }
                image = nil; failed = false
                do {
                    try await Task.sleep(for: .milliseconds(100))
                    try Task.checkCancellation()
                    let value = try await ColorFilterThumbnailCache.shared.thumbnail(key: key, grade: grade, lutURL: lutURL, source: source)
                    try Task.checkCancellation()
                    image = value
                    renderedKey = requestKey
                } catch { if !Task.isCancelled { failed = true } }
            }
            .accessibilityHidden(true)
    }
}

// 그래프의 점을 직접 드래그합니다. X는 입력 톤, Y는 출력 톤입니다.
struct ColorCurveControl: View {
    let values: [Double]
    let color: Color
    let write: (Int, Double) -> Void
    let finish: () -> Void
    @State private var activePoint: Int?

    var body: some View {
        VStack(spacing:8) {
        GeometryReader { geo in
            let w = max(1, geo.size.width - 24), h = max(1, geo.size.height - 24)
            ZStack {
                Path { p in
                    for i in 0...4 {
                        let x = CGFloat(i) * w / 4, y = CGFloat(i) * h / 4
                        p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: h))
                        p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: w, y: y))
                    }
                }.stroke(AppTheme.line, lineWidth: 0.7)
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: w, y: 0))
                }.stroke(AppTheme.secondaryText.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                Path { p in
                    for i in 0..<5 {
                        let point = CGPoint(x: CGFloat(i) * w / 4, y: h * (1 - CGFloat(values[i])))
                        if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
                    }
                }.stroke(color, lineWidth: 2)
                ForEach(0..<5, id: \.self) { i in
                    Circle().fill(color).frame(width: activePoint == i ? 15 : 10, height: activePoint == i ? 15 : 10)
                        .overlay { Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1) }
                        .position(x: CGFloat(i) * w / 4, y: h * (1 - CGFloat(values[i])))
                }
            }.frame(width: w, height: h)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    let index = activePoint ?? min(4, max(0, Int((value.startLocation.x / w * 4).rounded())))
                    activePoint = index
                    write(index, min(1, max(0, 1 - Double(value.location.y / h))))
                }.onEnded { _ in activePoint = nil; finish() })
                .padding(12)
        }.frame(height: 154)
            .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
            DisclosureGroup(AppString.uxPreciseValues.localized) {
                ForEach(0..<5,id:\.self) { index in
                    HStack {
                        Text(verbatim: String(index*25)+"%").font(.caption.monospacedDigit())
                        Spacer()
                        EditorNumericValueButton(label:AppString.uxCurveOutput.rawValue,value:values[index],range:0...1,format:"%.1f%%",multiplier:100,resetValue:Double(index)/4,onChange:{ value in write(index,value); finish() })
                    }
                }
            }.font(.subheadline)
        }
    }
}

struct ColorWheelControl: View {
    @Environment(\.locale) private var frameDisplayLocale
    let title: String
    let value: ColorWheelValue
    let write: (ColorWheelValue) -> Void
    let finish: () -> Void
    var body: some View {
        let _ = frameDisplayLocale
        VStack(spacing: 5) {
            Button { write(ColorWheelValue()); finish() } label: { EditorResetLabel() }.buttonStyle(.plain)
            GeometryReader { geo in
                let d = min(geo.size.width, geo.size.height), r = max(1, d / 2)
                let x = min(1, max(-1, value.x)), y = min(1, max(-1, value.y))
                ZStack {
                    Circle().fill(AngularGradient(colors: [.red, .purple, .blue, .cyan, .green, .yellow, .red], center: .center))
                    Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: r))
                    Circle().strokeBorder(.white.opacity(0.4), lineWidth: 1)
                    Circle().strokeBorder(.white, lineWidth: 2).frame(width: 13, height: 13)
                        .shadow(color: .black.opacity(0.8), radius: 1)
                        .position(x: r + CGFloat(x) * r * 0.9, y: r - CGFloat(y) * r * 0.9)
                }.frame(width: d, height: d)
                    .contentShape(Circle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        let dx = Double((drag.location.x - r) / (r * 0.9))
                        let dy = Double((r - drag.location.y) / (r * 0.9))
                        let length = max(1, hypot(dx, dy))
                        write(ColorWheelValue(x: dx / length, y: dy / length))
                    }.onEnded { _ in finish() })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }.aspectRatio(1, contentMode: .fit).frame(maxWidth: 110)
            Text(FrameLocalization.text(title)).font(.system(size: 11, weight: .medium))
            VStack(spacing: 4) {
                EditorNumericValueButton(label:AppString.horizontalX.rawValue,value:value.x,range:-1...1,format:"%.2f",multiplier:1,resetValue:0,onChange:{ x in
                    let length=max(1,hypot(x,value.y));write(ColorWheelValue(x:x/length,y:value.y/length));finish()
                })
                EditorNumericValueButton(label:AppString.verticalY.rawValue,value:value.y,range:-1...1,format:"%.2f",multiplier:1,resetValue:0,onChange:{ y in
                    let length=max(1,hypot(value.x,y));write(ColorWheelValue(x:value.x/length,y:y/length));finish()
                })
            }.font(.caption)
        }.frame(maxWidth: .infinity)
    }
}
