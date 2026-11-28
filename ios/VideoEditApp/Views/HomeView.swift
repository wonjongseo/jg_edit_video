import SwiftUI
import PhotosUI
import AVFoundation
import UIKit

struct HomeView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @State private var showPicker = false
    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var errorMessage: String?
    @State private var activeProject: EditProject?
    @State private var editingNameProject: EditProject?
    @State private var projectName = ""
    @State private var deletingProject: EditProject?
    @AppStorage("appearanceMode") private var appearanceMode = "dark"
    @State private var sortNewestFirst = true
    @State private var searchText = ""

    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 7) {
                                    Image(systemName: "viewfinder").font(.system(size: 18, weight: .heavy))
                                    Text("FRAME").font(.system(size: 16, weight: .heavy, design: .rounded)).tracking(2)
                                    Text("STUDIO").font(.system(size: 10, weight: .semibold)).tracking(1)
                                }.foregroundStyle(AppTheme.accent)
                                Text("당신의 순간,\n하나의 작품으로.").font(.system(size: 32, weight: .bold, design: .rounded)).lineSpacing(2)
                            }
                            Spacer()
                            Menu {
                                Picker("화면 모드", selection: $appearanceMode) {
                                    Label("시스템 설정", systemImage: "iphone").tag("system")
                                    Label("라이트", systemImage: "sun.max").tag("light")
                                    Label("다크", systemImage: "moon").tag("dark")
                                }
                            } label: {
                                Image(systemName: "slider.horizontal.3").font(.title3).foregroundStyle(AppTheme.primaryText).frame(width: 46, height: 46).background(AppTheme.surface, in: Circle())
                            }.accessibilityLabel("화면 모드 설정")
                        }
                        Button { showPicker = true } label: {
                            ZStack(alignment: .topLeading) {
                                RoundedRectangle(cornerRadius: 26).fill(
                                    LinearGradient(colors: [Color(red: 0.31, green: 0.19, blue: 0.66), Color(red: 0.51, green: 0.29, blue: 0.92), Color(red: 0.37, green: 0.22, blue: 0.77)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing))
                                GeometryReader { proxy in
                                    let edge = min(140, proxy.size.width * 0.34)
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.22), lineWidth: 1)
                                            .frame(width: edge * 0.83, height: edge).rotationEffect(.degrees(-17)).offset(x: -15, y: 5)
                                        RoundedRectangle(cornerRadius: 18).fill(.white.opacity(0.16))
                                            .frame(width: edge * 0.85, height: edge).rotationEffect(.degrees(13)).offset(x: 14, y: -6)
                                        Image(systemName: "film.stack").font(.system(size: 42, weight: .light)).foregroundStyle(.white.opacity(0.8))
                                    }.position(x: proxy.size.width - edge * 0.69, y: proxy.size.height * 0.51)
                                }.allowsHitTesting(false)
                                VStack(alignment: .leading, spacing: 10) {
                                    Label("CREATE SOMETHING", systemImage: "sparkle").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(0.8)
                                        .foregroundStyle(.white.opacity(0.8))
                                    Text("새 프로젝트").font(.system(size: 25, weight: .bold))
                                    Text("영상·사진을 가져와\n나만의 이야기를 완성하세요.").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                                    Label("편집 시작", systemImage: "plus").font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(Color(red: 0.22, green: 0.12, blue: 0.46))
                                        .padding(.horizontal, 16).padding(.vertical, 11).background(.white, in: Capsule())
                                }.foregroundStyle(.white).padding(20)
                            }.frame(height: 196).clipShape(RoundedRectangle(cornerRadius: 26))
                        }.buttonStyle(.plain).disabled(importing).accessibilityIdentifier("home.importVideos")
                        if let recent = library.projects.max(by: { $0.modifiedAt < $1.modifiedAt }) {
                            Button { activeProject = recent } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "play.fill").font(.system(size: 15, weight: .semibold))
                                        .frame(width: 44, height: 44).background(AppTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 13))
                                        .foregroundStyle(AppTheme.accent)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("이어서 편집").font(.system(size: 11, weight: .semibold)).foregroundStyle(AppTheme.secondaryText)
                                        Text(recent.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(AppTheme.primaryText).lineLimit(1)
                                    }
                                    Spacer(); Text(recent.duration.timeLabel).font(.system(size: 12, design: .monospaced)).foregroundStyle(AppTheme.secondaryText)
                                    Image(systemName: "arrow.right").foregroundStyle(AppTheme.accent)
                                }.padding(12).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 17))
                            }.buttonStyle(.plain)
                        }
                        HStack { Text("최근 프로젝트").font(.system(size: 19, weight: .semibold)); Spacer(); if !library.projects.isEmpty { Button { sortNewestFirst.toggle() } label: { Label(sortNewestFirst ? "최신순" : "이름순", systemImage: "arrow.up.arrow.down").font(.system(size: 12, weight: .medium)).foregroundStyle(AppTheme.secondaryText) } } }.accessibilityIdentifier("home.recentProjects")
                        if !library.projects.isEmpty {
                            HStack(spacing: 8) { Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.secondaryText); TextField("프로젝트 검색", text: $searchText).font(.system(size: 14)).autocorrectionDisabled() }.padding(12).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 13))
                        }
                        if library.projects.isEmpty {
                            VStack(spacing: 14) {
                                Image(systemName: "film.stack").font(.system(size: 34, weight: .light)).foregroundStyle(AppTheme.accent)
                                    .frame(width: 76, height: 76).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 24))
                                Text("아직 프로젝트가 없어요").font(.system(size: 16, weight: .semibold))
                                Text("첫 영상을 가져와 나만의 이야기를 만들어보세요.").font(.system(size: 13)).foregroundStyle(AppTheme.secondaryText).multilineTextAlignment(.center)
                                Button("영상 선택하기") { showPicker = true }.font(.system(size: 14, weight: .semibold)).foregroundStyle(AppTheme.accent).padding(.top, 3)
                            }.frame(maxWidth: .infinity).padding(.vertical, 44).padding(.horizontal, 20).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 24))
                        } else {
                            if visibleProjects.isEmpty {
                                Text("검색 결과가 없어요").foregroundStyle(AppTheme.secondaryText).frame(maxWidth: .infinity).padding(.vertical, 24)
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 14)], spacing: 14) {
                                ForEach(visibleProjects) { project in
                                    Button { activeProject = project } label: {
                                        ProjectCard(project: project, firstClipURL: project.clips.first.map { library.mediaURL(for: $0, projectID: project.id) })
                                    }.buttonStyle(.plain)
                                        .overlay(alignment: .topTrailing) {
                                            Menu {
                                                Button("이름 변경", systemImage: "pencil") { editingNameProject = project; projectName = project.name }
                                                Button("복제", systemImage: "plus.square.on.square") {
                                                    do { activeProject = try library.duplicate(project) } catch { errorMessage = error.localizedDescription }
                                                }
                                                Button("삭제", role: .destructive) { deletingProject = project }
                                            } label: {
                                                Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold))
                                                    .foregroundStyle(.white).frame(width: 38, height: 38).background(.black.opacity(0.52), in: Circle())
                                            }.padding(8).accessibilityLabel("프로젝트 관리")
                                        }
                                        .contextMenu {
                                            Button("이름 변경", systemImage: "pencil") { editingNameProject = project; projectName = project.name }
                                            Button("복제", systemImage: "plus.square.on.square") { do { activeProject = try library.duplicate(project) } catch { errorMessage = error.localizedDescription } }
                                            Button("삭제", role: .destructive) { deletingProject = project }
                                        }
                                }
                            }
                        }
                        if importing { ProgressView("미디어 가져오는 중…").tint(AppTheme.accent).frame(maxWidth: .infinity).padding() }
                    }.padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 30)
                }
            }.toolbar(.hidden, for: .navigationBar)
                .photosPicker(isPresented: $showPicker, selection: $selectedItems, maxSelectionCount: 20, selectionBehavior: .ordered, matching: .any(of: [.videos, .images]))
                .onChange(of: selectedItems) { _, items in guard !items.isEmpty else { return }; Task { await importItems(items) } }
                .navigationDestination(item: $activeProject) { project in EditorView(project: project) }
                .alert("문제가 발생했습니다", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) { Button("확인", role: .cancel) {} } message: { Text(errorMessage ?? "") }
                .alert("프로젝트 이름 변경", isPresented: Binding(get: { editingNameProject != nil }, set: { if !$0 { editingNameProject = nil } })) {
                    TextField("프로젝트 이름", text: $projectName)
                    Button("취소", role: .cancel) { editingNameProject = nil }
                    Button("저장") { if let project = editingNameProject { library.rename(project, to: projectName) }; editingNameProject = nil }
                }
                .confirmationDialog("프로젝트 삭제", isPresented: Binding(get: { deletingProject != nil }, set: { if !$0 { deletingProject = nil } }), titleVisibility: .visible) {
                    Button("삭제", role: .destructive) { if let project = deletingProject { library.delete(project) }; deletingProject = nil }
                    Button("취소", role: .cancel) { deletingProject = nil }
                } message: {
                    Text("프로젝트와 앱에 복사된 미디어를 삭제합니다. 원본 사진과 영상은 유지됩니다.")
                }
        }.tint(AppTheme.accent)
    }

    private func importItems(_ items: [PhotosPickerItem]) async {
        importing = true
        defer { importing = false; selectedItems = [] }
        do {
            let project = try await library.createProject(from: items)
            activeProject = project
        } catch { errorMessage = error.localizedDescription }
    }

    private var visibleProjects: [EditProject] {
        let filtered = library.projects.filter { searchText.isEmpty || $0.name.localizedCaseInsensitiveContains(searchText) }
        return sortNewestFirst ? filtered.sorted { $0.modifiedAt > $1.modifiedAt } : filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

private struct ProjectCard: View {
    let project: EditProject
    let firstClipURL: URL?
    @State private var thumbnail: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { geometry in
                ZStack(alignment: .bottomTrailing) {
                    AppTheme.elevated
                    if let thumbnail {
                        Image(uiImage: thumbnail).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                    } else {
                        Image(systemName: "film").font(.system(size: 28, weight: .light))
                            .foregroundStyle(AppTheme.accent).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    LinearGradient(colors: [.clear, .black.opacity(0.42)], startPoint: .center, endPoint: .bottom)
                    Text(project.duration.timeLabel).font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white).padding(6).background(.black.opacity(0.58), in: Capsule()).padding(7)
                }.clipped()
            }.aspectRatio(1.35, contentMode: .fit)
            VStack(alignment: .leading, spacing: 5) {
                Text(project.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(AppTheme.primaryText).lineLimit(1)
                Text("\(project.clips.count)개 클립 · \(project.modifiedAt.formatted(date: .abbreviated, time: .omitted))")
                    .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(11)
        }.background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 16))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .task(id: firstClipURL) { await loadThumbnail() }
    }

    private func loadThumbnail() async {
        guard let firstClipURL, FileManager.default.fileExists(atPath: firstClipURL.path) else { return }
        let asset = AVURLAsset(url: firstClipURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        do {
            let (image, _) = try await generator.image(at: .zero)
            thumbnail = UIImage(cgImage: image)
        } catch {
            thumbnail = nil
        }
    }
}
