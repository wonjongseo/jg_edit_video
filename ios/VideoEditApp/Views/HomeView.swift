import SwiftUI
import PhotosUI
import Photos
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
    @State private var showSettings = false
    @State private var showNewTemplate = false
    @State private var openPickerAfterTemplate = false
    @State private var pendingTemplate: ProjectTemplateChoice?
    @State private var pendingIntro = false
    @AppStorage(ProjectTemplateChoice.defaultKey) private var defaultTemplateID = ProjectTemplateChoice.askID
    @AppStorage(ProjectTemplateChoice.titleKey) private var defaultTemplateIntro = false
    @AppStorage(ProjectTemplateChoice.userTemplatesKey) private var userTemplatesData = Data()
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
                            Button { showSettings = true } label: {
                                Image(systemName: "gearshape").font(.title3).foregroundStyle(AppTheme.primaryText)
                                    .frame(width: 46, height: 46).background(AppTheme.surface, in: Circle())
                            }.buttonStyle(.plain).accessibilityLabel("설정").accessibilityIdentifier("home.settings")
                        }
                        if library.indexLoadFailed {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("프로젝트 목록을 불러오지 못했어요").font(.headline)
                                Text("기존 데이터를 보호하기 위해 새 프로젝트 저장을 잠시 중지했습니다. 앱을 삭제하지 말고 다시 시도해 주세요.")
                                    .font(.subheadline).foregroundStyle(AppTheme.secondaryText)
                                Button("다시 불러오기") { library.retryLoadIndex() }.buttonStyle(.bordered)
                            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 14))
                        }
                        if library.indexSaveFailed && !library.indexLoadFailed {
                            Text("프로젝트 변경사항을 저장하지 못했어요. 저장 공간을 확인하고 다시 시도해 주세요.")
                                .font(.subheadline).foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 14))
                        }
                        Button { startNewProject() } label: {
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
                        }.buttonStyle(.plain).disabled(importing || library.indexLoadFailed).accessibilityIdentifier("home.importVideos")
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
                        if library.indexLoadFailed {
                            EmptyView()
                        } else if library.projects.isEmpty {
                            VStack(spacing: 14) {
                                Image(systemName: "film.stack").font(.system(size: 34, weight: .light)).foregroundStyle(AppTheme.accent)
                                    .frame(width: 76, height: 76).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 24))
                                Text("아직 프로젝트가 없어요").font(.system(size: 16, weight: .semibold))
                                Text("첫 영상을 가져와 나만의 이야기를 만들어보세요.").font(.system(size: 13)).foregroundStyle(AppTheme.secondaryText).multilineTextAlignment(.center)
                                Button("영상 선택하기") { showPicker = true }.disabled(library.indexLoadFailed).font(.system(size: 14, weight: .semibold)).foregroundStyle(AppTheme.accent).padding(.top, 3)
                            }.frame(maxWidth: .infinity).padding(.vertical, 44).padding(.horizontal, 20).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 24))
                        } else {
                            if visibleProjects.isEmpty {
                                VStack(spacing: 8) {
                                    Image(systemName: "magnifyingglass").font(.title2)
                                    Text("검색 결과가 없어요")
                                    Button("검색어 지우기") { searchText = "" }.buttonStyle(.bordered)
                                }.foregroundStyle(AppTheme.secondaryText).frame(maxWidth: .infinity).padding(.vertical, 24)
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 14)], spacing: 14) {
                                ForEach(visibleProjects) { project in
                                    ZStack(alignment: .topTrailing) {
                                        Button { activeProject = project } label: {
                                            ProjectCard(project: project, firstClipURL: project.clips.first.map { library.mediaURL(for: $0, projectID: project.id) })
                                        }.buttonStyle(.plain)

                                        Menu {
                                            Button("이름 변경", systemImage: "pencil") {
                                                editingNameProject = project; projectName = project.name
                                            }
                                            Button("복제", systemImage: "plus.square.on.square") {
                                                do { activeProject = try library.duplicate(project) } catch { errorMessage = error.localizedDescription }
                                            }
                                            Divider()
                                            Button("삭제", systemImage: "trash", role: .destructive) {
                                                deletingProject = project
                                            }
                                        } label: {
                                            Image(systemName: "ellipsis")
                                                .font(.system(size: 18, weight: .semibold))
                                                .foregroundStyle(.white)
                                                .frame(width: 32, height: 32)
                                                .background(.black.opacity(0.65), in: Circle())
                                                .frame(width: 44, height: 44)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("프로젝트 메뉴")
                                        .accessibilityHint(project.name)
                                        .accessibilityIdentifier("home.projectActions")
                                        .padding(4)
                                    }
                                }
                            }
                        }
                        if importing { ProgressView("미디어 가져오는 중…").tint(AppTheme.accent).frame(maxWidth: .infinity).padding() }
                    }.padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 30)
                        .frame(maxWidth: 1100).frame(maxWidth: .infinity)
                }
            }.toolbar(.hidden, for: .navigationBar)
                .sheet(isPresented: $showNewTemplate, onDismiss: {
                    if openPickerAfterTemplate {
                        openPickerAfterTemplate = false
                        showPicker = true
                    }
                }) {
                    EditingTemplatesPanel(mode: .create) { selection in
                        pendingTemplate = selection.choice; pendingIntro = selection.addTitle
                        if selection.remember {
                            defaultTemplateID = selection.id; defaultTemplateIntro = selection.addTitle
                        }
                        openPickerAfterTemplate = selection.choice != nil
                        showNewTemplate = false
                    }
                }
                .sheet(isPresented: $showPicker) {
                    MediaSelectionView { assets in Task { await importAssets(assets) } }
                }
                .navigationDestination(isPresented: $showSettings) { FrameSettingsView() }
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

    private func startNewProject() {
        guard !importing, !library.indexLoadFailed else { return }
        pendingTemplate = nil; pendingIntro = false; openPickerAfterTemplate = false
        let users = ProjectTemplateChoice.decodeUsers(userTemplatesData)
        if let choice = ProjectTemplateChoice.resolve(defaultTemplateID, users: users) {
            pendingTemplate = choice; pendingIntro = choice.supportsIntro && defaultTemplateIntro
            showPicker = true
        } else {
            // 매번 선택 또는 삭제된 사용자 템플릿은 선택 화면으로 복구합니다.
            showNewTemplate = true
        }
    }

    private func importAssets(_ assets: [PHAsset]) async {
        guard !assets.isEmpty, !importing else { return }
        importing = true
        defer { importing = false }
        do { activeProject = try await library.createProject(fromAssets: assets, template: pendingTemplate, addTitle: pendingIntro) }
        catch { errorMessage = error.localizedDescription }
    }

    private func importItems(_ items: [PhotosPickerItem]) async {
        importing = true
        defer { importing = false; selectedItems = [] }
        do {
            let project = try await library.createProject(from: items, template: pendingTemplate, addTitle: pendingIntro)
            activeProject = project
        } catch { errorMessage = error.localizedDescription }
    }

    private var visibleProjects: [EditProject] {
        let filtered = library.projects.filter { searchText.isEmpty || $0.name.localizedCaseInsensitiveContains(searchText) }
        return sortNewestFirst ? filtered.sorted { $0.modifiedAt > $1.modifiedAt } : filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

private struct FrameSettingsView: View {
    @AppStorage("appearanceMode") private var appearance = "dark"
    @AppStorage(ProjectTemplateChoice.defaultKey) private var defaultID = ProjectTemplateChoice.askID
    @AppStorage(ProjectTemplateChoice.titleKey) private var defaultIntro = false
    @AppStorage(ProjectTemplateChoice.userTemplatesKey) private var userData = Data()
    @AppStorage("defaultExportQuality") private var exportQuality = ExportQuality.p1080.rawValue
    @State private var showDefaults = false
    @State private var showManage = false

    private var defaultName: String {
        ProjectTemplateChoice.resolve(defaultID, users: ProjectTemplateChoice.decodeUsers(userData))?.name ?? "매번 선택"
    }
    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0" }

    var body: some View {
        Form {
            Section("일반") {
                Picker(selection: $appearance) {
                    Text("시스템 설정").tag("system")
                    Text("라이트").tag("light")
                    Text("다크").tag("dark")
                } label: { Label("화면 테마", systemImage: "circle.lefthalf.filled") }
            }
            Section("편집 환경") {
                Button { showDefaults = true } label: {
                    HStack {
                        Label("기본 템플릿", systemImage: "rectangle.stack")
                        Spacer()
                        Text(defaultName).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(AppTheme.secondaryText)
                    }
                }.buttonStyle(.plain)
                Button { showManage = true } label: {
                    HStack {
                        Label("나만의 템플릿 관리", systemImage: "folder")
                        Spacer()
                        Text("\(ProjectTemplateChoice.decodeUsers(userData).count)개").font(.caption).foregroundStyle(AppTheme.secondaryText)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(AppTheme.secondaryText)
                    }
                }.buttonStyle(.plain)
                Picker(selection: $exportQuality) {
                    ForEach(ExportQuality.allCases) { quality in
                        Text(quality.title).tag(quality.rawValue)
                    }
                } label: { Label("기본 내보내기 품질", systemImage: "arrow.up.right.video") }
            }
            Section("앱 정보") {
                HStack {
                    Label("FRAME", systemImage: "viewfinder")
                    Spacer(); Text(version).foregroundStyle(AppTheme.secondaryText)
                }
            }
        }
        .scrollContentBackground(.hidden).background(AppTheme.background)
        .navigationTitle("설정").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .sheet(isPresented: $showDefaults) {
            EditingTemplatesPanel(mode: .defaults,
                initialID: ProjectTemplateChoice.resolve(defaultID, users: ProjectTemplateChoice.decodeUsers(userData)) == nil ? ProjectTemplateChoice.askID : defaultID,
                initialAddTitle: defaultIntro) { selection in
                    defaultID = selection.id; defaultIntro = selection.addTitle
                    showDefaults = false
                }
        }
        .sheet(isPresented: $showManage) {
            EditingTemplatesPanel(mode: .manage) { _ in showManage = false }
        }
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

// 사진 보관함에서 선택 순서를 유지하며 미디어 종류를 전환합니다.
struct MediaSelectionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let onSelect: ([PHAsset]) -> Void
    @State private var authorization: PHAuthorizationStatus = .notDetermined
    @State private var assets: [PHAsset] = []
    @State private var selected: [PHAsset] = []
    @State private var filter = "동영상"
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 4)

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("미디어 종류", selection: $filter) {
                    Text("동영상").tag("동영상")
                    Text("사진").tag("사진")
                    Text("전체").tag("전체")
                }.pickerStyle(.segmented).padding(12)
                if authorization == .authorized || authorization == .limited {
                    if authorization == .limited {
                        Text("선택한 사진에만 접근할 수 있습니다. 설정에서 접근 범위를 변경할 수 있습니다.")
                            .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
                    }
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 2) {
                            ForEach(assets.filter { filter == "전체" || (filter == "동영상" ? $0.mediaType == .video : $0.mediaType == .image) }, id: \.localIdentifier) { asset in
                                let position = selected.firstIndex { $0.localIdentifier == asset.localIdentifier }
                                Button {
                                    if let position { selected.remove(at: position) }
                                    else { selected.append(asset) }
                                } label: {
                                    MediaAssetThumbnail(asset: asset, position: position)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    HStack {
                        Text("선택 \(selected.count)개").foregroundStyle(.secondary)
                        Spacer()
                        Button("추가") {
                            let result = selected
                            dismiss()
                            onSelect(result)
                        }.buttonStyle(.borderedProminent).disabled(selected.isEmpty)
                    }.padding(14)
                } else if authorization == .notDetermined {
                    Spacer(); ProgressView(); Spacer()
                } else {
                    Spacer()
                    Text("사진과 동영상을 보려면 사진 보관함 접근을 허용해 주세요.").multilineTextAlignment(.center).padding()
                    Button("설정 열기") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                    Spacer()
                }
            }
            .navigationTitle("미디어 선택")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } } }
            .task {
                authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                guard authorization == .authorized || authorization == .limited else { return }
                let options = PHFetchOptions()
                options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
                let result = PHAsset.fetchAssets(with: options)
                var found: [PHAsset] = []
                result.enumerateObjects { asset, _, _ in found.append(asset) }
                assets = found
            }
        }
    }
}

private struct MediaAssetThumbnail: View {
    let asset: PHAsset
    let position: Int?
    @State private var image: UIImage?
    @State private var requestID: PHImageRequestID?
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topTrailing) {
                Color.gray.opacity(0.25)
                if let image { Image(uiImage: image).resizable().scaledToFill().frame(width: proxy.size.width, height: proxy.size.height).clipped() }
                if asset.mediaType == .video {
                    VStack { Spacer(); HStack { Text(asset.duration.timeLabel).font(.caption2.bold()).padding(4).background(.black.opacity(0.65)); Spacer() } }.foregroundStyle(.white)
                }
                if let position {
                    Text("\(position + 1)").font(.caption.bold()).foregroundStyle(.white).frame(width: 24, height: 24).background(AppTheme.accent, in: Circle()).padding(5)
                }
            }.contentShape(Rectangle()).clipped()
        }
        .aspectRatio(1, contentMode: .fit)
        .onAppear {
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            requestID = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 300, height: 300), contentMode: .aspectFill, options: options) { result, _ in
                if let result { DispatchQueue.main.async { image = result } }
            }
        }
        .onDisappear { if let requestID { PHImageManager.default().cancelImageRequest(requestID) }; requestID = nil }
        .accessibilityLabel(asset.mediaType == .video ? "동영상 \(asset.duration.timeLabel)" : "사진")
        .accessibilityValue(position.map { "선택 순서 \($0 + 1)" } ?? "선택 안 됨")
    }
}
