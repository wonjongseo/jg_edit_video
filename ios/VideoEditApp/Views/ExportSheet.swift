import SwiftUI
import AVKit
import UIKit

struct ExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var exporter = VideoExporter()
    let project: EditProject
    let library: ProjectLibrary
    @State private var outputURL: URL?
    @State private var error: String?
    @State private var showShare = false
    @State private var showFileSave = false
    @State private var saving = false
    @State private var savedToPhotos = false
    @State private var selectedQuality: ExportQuality
    @State private var selectedFrameRate = 30
    @State private var settings = ExportVideoSettings()
    @State private var exportTask: Task<Void, Never>?

    init(project: EditProject, library: ProjectLibrary) {
        self.project = project; self.library = library
        _selectedQuality = State(initialValue: ExportQuality(rawValue: UserDefaults.standard.string(forKey: "defaultExportQuality") ?? "") ?? .p1080)
    }

    var body: some View {
        ZStack {
            AppTheme.background.ignoresSafeArea()
            ScrollView {
            VStack(spacing: 20) {
                Capsule().fill(.white.opacity(0.2)).frame(width: 38, height: 5).padding(.top, 10)
                EditorWorkspaceHeader(title: "영상 내보내기") {
                    EditorHeaderActionButton(.cancel, label: "내보내기 닫기") {
                        if exporter.isExporting || exportTask != nil { cancelExport() }
                        else if !saving { dismiss() }
                    }.disabled(saving || exporter.stage == .cancelling && exporter.isExporting)
                } trailing: {
                    EmptyView()
                }
                HStack(spacing: 16) {
                    Image(systemName: "film.stack").font(.system(size: 26, weight: .light)).foregroundStyle(AppTheme.accent)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(project.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Text("\(project.duration.timeLabel) · MP4 · \(settings.codec.title) · \(selectedFrameRate) FPS").font(.system(size: 11, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
                    }
                    Spacer()
                    Text(project.canvas ?? "원본").font(.system(size: 11, weight: .semibold)).padding(7).background(AppTheme.elevated, in: Capsule())
                }.padding(14).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: 12) {
                    Text("해상도").font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.secondaryText)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(ExportQuality.allCases) { quality in
                                Button { selectedQuality = quality } label: {
                                    qualityCard(quality.title, detail: quality == .p1080 ? "추천" : ((quality == .p480 || quality == .p720) ? "작은 파일" : "기기 지원 시"), selected: selectedQuality == quality).frame(width: 100)
                                }.buttonStyle(.plain).disabled(exporter.isExporting || outputURL != nil)
                                    .accessibilityLabel("\(quality.title), \(quality == .p1080 ? "추천" : "해상도")")
                                    .accessibilityAddTraits(selectedQuality == quality ? .isSelected : [])
                            }
                        }
                    }
                    Text("프레임 속도").font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.secondaryText)
                    Picker("프레임 속도", selection: $selectedFrameRate) {
                        ForEach([24, 25, 30, 50, 60], id: \.self) { fps in Text("\(fps)").tag(fps) }
                    }.pickerStyle(.segmented).disabled(exporter.isExporting || outputURL != nil)
                }
                ExportEncodingControls(settings: $settings, quality: selectedQuality, frameRate: selectedFrameRate,
                    duration: project.duration, canvas: project.canvas).disabled(exporter.isExporting || exportTask != nil || outputURL != nil)
                if exporter.isExporting {
                    if exporter.stage == .encoding {
                        ProgressView(value: exporter.progress).tint(AppTheme.accent)
                        Text(exporter.progressLabel).font(.system(size: 20, weight: .semibold, design: .monospaced))
                    } else {
                        ProgressView().tint(AppTheme.accent)
                    }
                    Text(LocalizedStringKey(exporter.stage.title)).font(.system(size: 13, weight: .semibold))
                    Text("경과 \(elapsedLabel) · 기록 \(ByteCountFormatter.string(fromByteCount: exporter.writtenBytes, countStyle: .file))")
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
                    if exporter.composedRequests > 0 {
                        Text("합성 요청 완료 \(exporter.composedRequests)회 · 위치 \(exporter.composedTime.timeLabel)")
                            .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                    }
                    Text("관측 최대 메모리 \(exporter.benchmark.memoryLabel)")
                        .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                    if let estimate = exporter.estimatedBytes {
                        Text("예상 파일 크기 약 \(ByteCountFormatter.string(fromByteCount: estimate, countStyle: .file))")
                            .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                    }
                    if exporter.waitingForProgress {
                        Text("새 진행 상태를 기다리고 있습니다. 긴 영상이나 복잡한 효과는 준비에 시간이 걸릴 수 있습니다. 취소하고 다시 시도할 수 있습니다.")
                            .font(.system(size: 12)).foregroundStyle(AppTheme.secondaryText).multilineTextAlignment(.center)
                    }
                    ForEach([exporter.storageWarning, exporter.thermalWarning].compactMap { $0 }, id: \.self) { warning in
                        Text(LocalizedStringKey(warning)).font(.system(size: 12)).foregroundStyle(.orange).multilineTextAlignment(.center)
                    }
                    Text("내보내기가 끝날 때까지 앱을 열어 두세요.")
                        .font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText)
                    Button("취소", role: .cancel) { cancelExport() }.foregroundStyle(AppTheme.primaryText)
                        .disabled(exporter.stage == .cancelling)
                } else if let outputURL {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 46)).foregroundStyle(AppTheme.accent)
                    Text("영상이 준비됐어요").font(.system(size: 17, weight: .semibold))
                    VStack(alignment: .leading, spacing: 8) {
                        Text("내보내기 실측 결과").font(.system(size: 13, weight: .semibold))
                        Text(exporter.benchmark.summary).font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(AppTheme.secondaryText).textSelection(.enabled)
                        Button("측정 결과 복사", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = exporter.benchmark.summary
                        }.buttonStyle(.bordered)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    #if targetEnvironment(macCatalyst)
                    Button { showFileSave = true } label: {
                        Label("파일로 저장", systemImage: "folder").frame(maxWidth: .infinity).padding(15)
                            .foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 15))
                    }
                    ShareLink(item: outputURL) { Label("공유하기", systemImage: "square.and.arrow.up") }
                    #else
                    Button { showShare = true } label: { Label("공유하기", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity).padding(15).foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 15)) }
                    #endif
                    Button { Task { await save(outputURL) } } label: { Label(savedToPhotos ? "사진 앱에 저장 완료" : (saving ? "사진 앱에 저장 중…" : "사진 앱에 저장"), systemImage: savedToPhotos ? "checkmark.circle.fill" : "arrow.down.to.line").frame(maxWidth: .infinity).padding(15).foregroundStyle(AppTheme.primaryText).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 15)) }.disabled(saving || savedToPhotos)
                } else {
                    Button { exportTask = Task { await render(); exportTask = nil } } label: { Text("내보내기 시작").font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity).padding(16).foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 16)) }.disabled(exportTask != nil)
                }
                Text("영상은 기기 안에서 처리됩니다. 인터넷 연결이 필요하지 않습니다.").font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).multilineTextAlignment(.center)
            }.padding(.horizontal, 20).padding(.bottom, 24).frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }.scrollIndicators(.visible)
        }
        .interactiveDismissDisabled(exporter.isExporting || exportTask != nil || saving)
        .presentationDetents([.large]).presentationDragIndicator(.hidden)
        #if targetEnvironment(macCatalyst)
        .sheet(isPresented: $showFileSave) {
            if let outputURL { ExportFilePicker(url: outputURL) { showFileSave = false } }
        }
        #else
        .sheet(isPresented: $showShare) { if let outputURL { ShareView(items: [outputURL]) } }
        #endif
        .alert("내보내기 실패", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("확인", role: .cancel) {} } message: { Text(LocalizedStringKey(error ?? "")) }
    }

    private var elapsedLabel: String {
        let seconds = Int(max(0, exporter.elapsed))
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    private func qualityCard(_ title: String, detail: String, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) { Text(LocalizedStringKey(title)).font(.system(size: 14, weight: .semibold)); Text(LocalizedStringKey(detail)).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText) }.foregroundStyle(AppTheme.primaryText).frame(maxWidth: .infinity, alignment: .leading).padding(12).background(selected ? AppTheme.accent.opacity(0.13) : AppTheme.surface, in: RoundedRectangle(cornerRadius: 13)).overlay(RoundedRectangle(cornerRadius: 13).stroke(selected ? AppTheme.accent : .clear, lineWidth: 1.5))
    }

    private func render() async { do { outputURL = try await exporter.export(project: project, library: library, quality: selectedQuality, frameRate: selectedFrameRate, settings: settings) } catch is CancellationError { return } catch { if !Task.isCancelled { self.error = compositionErrorDetails(error) } } }
    private func cancelExport() { if exporter.isExporting { exporter.cancel() } else { exportTask?.cancel() } }
    private func save(_ url: URL) async { saving = true; defer { saving = false }; do { try await exporter.saveToPhotos(url); savedToPhotos = true } catch { self.error = error.localizedDescription } }
}

private struct ExportEncodingControls: View {
    @Binding var settings: ExportVideoSettings
    let quality: ExportQuality
    let frameRate: Int
    let duration: Double
    let canvas: String?

    private var estimatedSize: CGSize {
        let edge = CGFloat(quality.longEdge)
        let ratio = CGFloat(CanvasAspectRatio.value(canvas) ?? 16.0 / 9.0)
        return ratio >= 1 ? CGSize(width: edge, height: edge / ratio) : CGSize(width: edge * ratio, height: edge)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("코덱").font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.secondaryText)
            Picker("코덱", selection: $settings.codec) {
                ForEach(ExportVideoCodec.allCases) { codec in Text(codec.title).tag(codec) }
            }.pickerStyle(.segmented)
            Text("색상 범위").font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.secondaryText)
            Picker("색상 범위", selection: $settings.color) {
                ForEach(ExportColorMode.allCases) { color in Text(color.title).tag(color) }
            }.pickerStyle(.segmented)
            Text("HDR은 HEVC 10비트 HLG로 출력합니다. 지원하지 않는 기기에서는 오류를 안내하며 품질을 자동으로 낮추지 않습니다.")
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
            Picker("비트레이트", selection: $settings.megabitsPerSecond) {
                Text("자동").tag(nil as Int?)
                ForEach(ExportVideoSettings.bitrates, id: \.self) { value in
                    Text("\(value) Mbps").tag(Optional(value))
                }
            }.pickerStyle(.menu)
            Text("목표 평균 비트레이트입니다. 실제 파일 크기는 영상 내용에 따라 달라집니다.")
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
            if let bytes = settings.estimatedBytes(duration: duration, size: estimatedSize, frameRate: frameRate) {
                Text("예상 파일 크기 약 \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
        }
        .onChange(of: settings.color) { _, color in
            if color == .hdrHLG { settings.codec = .hevc }
        }
        .onChange(of: settings.codec) { _, codec in
            if codec == .h264 { settings.color = .sdr }
        }
    }
}

private struct ShareView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

#if targetEnvironment(macCatalyst)
// 파일 전체를 Data로 적재하지 않고 운영체제 문서 선택기에 URL을 전달합니다.
private struct ExportFilePicker: UIViewControllerRepresentable {
    let url: URL
    let close: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(close: close) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let close: () -> Void
        init(close: @escaping () -> Void) { self.close = close }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { close() }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { close() }
    }
}
#endif
