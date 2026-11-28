import SwiftUI
import AVKit

struct ExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var exporter = VideoExporter()
    let project: EditProject
    let library: ProjectLibrary
    @State private var outputURL: URL?
    @State private var error: String?
    @State private var showShare = false
    @State private var saving = false
    @State private var savedToPhotos = false
    @State private var selectedQuality: ExportQuality = .p1080

    var body: some View {
        ZStack {
            AppTheme.background.ignoresSafeArea()
            VStack(spacing: 22) {
                Capsule().fill(.white.opacity(0.2)).frame(width: 38, height: 5).padding(.top, 10)
                HStack { VStack(alignment: .leading, spacing: 4) { Text("FINAL CUT").font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(2).foregroundStyle(AppTheme.accent); Text("영상 내보내기").font(.system(size: 23, weight: .bold)) }; Spacer(); Button { exporter.cancel(); dismiss() } label: { Image(systemName: "xmark").foregroundStyle(AppTheme.secondaryText) } }
                HStack(spacing: 16) {
                    Image(systemName: "film.stack").font(.system(size: 26, weight: .light)).foregroundStyle(AppTheme.accent)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(project.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Text("\(project.duration.timeLabel) · MP4 · 30 FPS").font(.system(size: 11, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
                    }
                    Spacer()
                    Text(project.canvas ?? "원본").font(.system(size: 11, weight: .semibold)).padding(7).background(AppTheme.elevated, in: Capsule())
                }.padding(14).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: 12) {
                    Text("해상도").font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.secondaryText)
                    HStack(spacing: 10) {
                        ForEach(ExportQuality.allCases) { quality in
                            Button { selectedQuality = quality } label: {
                                qualityCard(quality.title, detail: quality == .p1080 ? "추천" : (quality == .p720 ? "작은 파일" : "기기 지원 시"), selected: selectedQuality == quality)
                            }.buttonStyle(.plain).disabled(exporter.isExporting || outputURL != nil)
                        }
                    }
                }
                if exporter.isExporting {
                    ProgressView(value: exporter.progress).tint(AppTheme.accent)
                    Text("내보내는 중… \(Int(exporter.progress * 100))%").font(.system(size: 13)).foregroundStyle(AppTheme.secondaryText)
                    Button("취소", role: .cancel) { exporter.cancel() }.foregroundStyle(AppTheme.primaryText)
                } else if let outputURL {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 46)).foregroundStyle(AppTheme.accent)
                    Text("영상이 준비됐어요").font(.system(size: 17, weight: .semibold))
                    Button { showShare = true } label: { Label("공유하기", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity).padding(15).foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 15)) }
                    Button { Task { await save(outputURL) } } label: { Label(savedToPhotos ? "사진 앱에 저장 완료" : (saving ? "사진 앱에 저장 중…" : "사진 앱에 저장"), systemImage: savedToPhotos ? "checkmark.circle.fill" : "arrow.down.to.line").frame(maxWidth: .infinity).padding(15).foregroundStyle(AppTheme.primaryText).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 15)) }.disabled(saving || savedToPhotos)
                } else {
                    Button { Task { await render() } } label: { Text("내보내기 시작").font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity).padding(16).foregroundStyle(AppTheme.accentForeground).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 16)) }
                }
                Text("영상은 기기 안에서 처리됩니다. 인터넷 연결이 필요하지 않습니다.").font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).multilineTextAlignment(.center)
                Spacer(minLength: 5)
            }.padding(.horizontal, 20)
        }
        .interactiveDismissDisabled(exporter.isExporting || saving)
        .presentationDetents([.large]).presentationDragIndicator(.hidden)
        .sheet(isPresented: $showShare) { if let outputURL { ShareView(items: [outputURL]) } }
        .alert("내보내기 실패", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("확인", role: .cancel) {} } message: { Text(error ?? "") }
    }

    private func qualityCard(_ title: String, detail: String, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) { Text(title).font(.system(size: 14, weight: .semibold)); Text(detail).font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText) }.foregroundStyle(AppTheme.primaryText).frame(maxWidth: .infinity, alignment: .leading).padding(12).background(selected ? AppTheme.accent.opacity(0.13) : AppTheme.surface, in: RoundedRectangle(cornerRadius: 13)).overlay(RoundedRectangle(cornerRadius: 13).stroke(selected ? AppTheme.accent : .clear, lineWidth: 1.5))
    }

    private func render() async { do { outputURL = try await exporter.export(project: project, library: library, quality: selectedQuality) } catch is CancellationError { return } catch { self.error = error.localizedDescription } }
    private func save(_ url: URL) async { saving = true; defer { saving = false }; do { try await exporter.saveToPhotos(url); savedToPhotos = true } catch { self.error = error.localizedDescription } }
}

private struct ShareView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
