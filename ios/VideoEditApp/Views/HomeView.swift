import SwiftUI
import PhotosUI
import Photos
import AVFoundation
import AVKit
import UIKit
import UniformTypeIdentifiers
import Combine
import CoreImage
import CryptoKit
import OSLog

// 홈 NavigationStack의 실제 목적지와 편집기 초기화 사이의 런타임 타입 경계.
struct HomeEditorDestination: View {
    @EnvironmentObject private var library: ProjectLibrary
    let project: EditProject
    let onEditingChanged: (Bool) -> Void

    var body: some View {
        let editor = makeEditor()
        return editingLifecycle(editor)
    }

    @inline(never)
    private func makeEditor() -> AnyView {
        AnyView(EditorView(project: project, initialCursor: library.editorCursor(for: project),
            initialTimelineZoom: library.editorTimelineZoom(for: project)))
    }

    @inline(never)
    private func editingLifecycle(_ editor: AnyView) -> AnyView {
        AnyView(editor.onAppear { onEditingChanged(true) }
            .onDisappear { onEditingChanged(false) })
    }
}

// 홈 목록이나 시스템 모달에 의존하지 않는 신규 생성 화면입니다.
enum HomeCreationStep: String, Hashable { case template, source, media }

// Embedded creation routes cannot rely on a navigation bar inherited from HomeView.
// Keep the dismissal action in the actual content, including on Mac Catalyst.
struct HomeCreationBackHeader: View {
    let title: String
    let onBack: () -> Void
    var onFiles: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel(AppString.cancel.localized)
            .accessibilityIdentifier("home.creation.back")
            Text(verbatim: title)
                .font(.headline)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            if let onFiles {
                Button(action: onFiles) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 19, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppString.chooseFromFiles.localized)
            } else {
                Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
            }
        }
        .foregroundStyle(AppTheme.primaryText)
        .padding(.horizontal, 12)
        .background(AppTheme.background)
    }
}

private let homeCreationLog = Logger(subsystem: "com.wonjongseo.frame", category: "HomeCreation")

private enum HomeCreationMedia {
    case files([URL], scoped: [URL])
    case photos([PHAsset])
}

struct HomeView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @EnvironmentObject private var backup: ProjectBackupCoordinator
    @EnvironmentObject private var sync: ProjectSyncCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(FrameLocalization.preferenceKey) private var appLanguage = FrameLocalization.system
    @AppStorage(ProjectBackupCoordinator.autoKey) private var autoBackup = false
    @State private var backupRoute: HomeBackupRoute?
    @State private var syncRoute: HomeSyncRoute?
    @State private var syncOpenTask: Task<Void, Never>?
    @State private var fallbackProjectID: UUID?
    @State private var editorSession = UUID()
    @State private var creationStep: HomeCreationStep?
    @State private var creationMedia: HomeCreationMedia?
    @State private var showFileImporter = false
    @State private var creationTask: Task<Void, Never>?
    @State private var creationFileError: String?
    @State private var importing = false
    @State private var errorMessage: String?
    @State private var activeProject: EditProject?
    @State private var renameProjectID: UUID?
    @State private var showProjectNameEditor = false
    @State private var projectName = ""
    @State private var deletingProject: EditProject?
    @State private var removingLocalProject: UUID?
    @State private var deletingRemoteProject: ProjectSyncRevision?
    @State private var showSettings = false
    @AppStorage(TutorialPreferences.autoIntro) private var tutorialAutoIntro = true
    @AppStorage(TutorialPreferences.introSeen) private var tutorialIntroSeen = false
    @AppStorage(TutorialPreferences.home) private var tutorialHomeVisible = true
    @State private var showTutorialIntro = false
    @State private var showTutorialCenter = false
    @State private var pendingTemplate: ProjectTemplateChoice?
    @State private var pendingIntro = false
    @AppStorage(ProjectTemplateChoice.defaultKey) private var defaultTemplateID = ProjectTemplateChoice.askID
    @AppStorage(ProjectTemplateChoice.titleKey) private var defaultTemplateIntro = false
    @AppStorage(ProjectTemplateChoice.userTemplatesKey) private var userTemplatesData = Data()
    @State private var sortNewestFirst = true
    @State private var searchText = ""
    @AppStorage("frame.home.listLayout") private var homeListLayout = false
    @Environment(\.dynamicTypeSize) private var homeDynamicType
    private var usesListLayout: Bool { homeListLayout || homeDynamicType.isAccessibilitySize }
    private let runtimeStartCreation: Bool
    private let runtimeCreationAppearance: ((HomeCreationStep) -> Void)?
    @State private var runtimeStarted = false

    init(runtimeStartCreation: Bool = false, runtimeCreationAppearance: ((HomeCreationStep) -> Void)? = nil) {
        self.runtimeStartCreation = runtimeStartCreation
        self.runtimeCreationAppearance = runtimeCreationAppearance
    }

    var body: some View {
        let _ = appLanguage // 설정 변경 즉시 홈 표시 갱신; 프로젝트/시트 상태는 유지
        NavigationStack {
            ZStack {
                HomeStudioPalette.background.ignoresSafeArea().allowsHitTesting(false)
                VStack(spacing: 0) {
                    // 목록/썸네일/광고 레이아웃과 독립된 상단 버튼 영역.
                    VStack(alignment: .leading, spacing: 18) {
                        homeStudioHeader
                        homeStudioActions
                    }.padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 12)
                        .frame(maxWidth: 1100).frame(maxWidth: .infinity)
                        .background(HomeStudioPalette.background)
                        .zIndex(1)
                    ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if library.indexLoadFailed {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(AppString.couldNotLoadProjects.localized).font(.headline)
                                Text(AppString.toProtectExistingDataNewProjectSavingIsTemporarilyPausedRetr_39ab1f.localized)
                                    .font(.subheadline).foregroundStyle(AppTheme.secondaryText)
                                Button(AppString.reload_9cee01.localized) { library.retryLoadIndex() }.buttonStyle(.bordered)
                            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 14))
                        }
                        if library.indexSaveFailed && !library.indexLoadFailed {
                            Text(AppString.couldNotSaveProjectChangesCheckStorageAndRetry.localized)
                                .font(.subheadline).foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 14))
                        }
                        if sync.enabled {
                            HStack(spacing: 8) {
                                Label(FrameLocalization.text(sync.preferences.mode == .automatic ? AppString.automaticSyncOn.rawValue : AppString.manualSyncOn.rawValue),
                                      systemImage: "icloud").font(.subheadline).foregroundStyle(AppTheme.secondaryText)
                                Spacer(minLength: 0)
                                Button { runHomeSync { try await sync.syncNow(library: library, backup: backup) } } label: {
                                    Image(systemName: "arrow.triangle.2.circlepath").frame(width: 44, height: 44)
                                }.buttonStyle(.plain).accessibilityLabel(AppString.syncNow.localized).disabled(syncManualBusy || syncOpenTask != nil || backup.editing)
                                Button { syncRoute = HomeSyncRoute() } label: {
                                    Image(systemName: "icloud").frame(width: 44, height: 44)
                                }.buttonStyle(.plain).accessibilityLabel(AppString.deviceSync.localized)
                            }.accessibilityIdentifier("home.syncStatusRow")
                        }
                        syncConflictNotice
                        if backup.automatic && (autoBackup || sync.enabled) {
                            HStack(spacing: 10) {
                                Image(systemName: "icloud.and.arrow.up").foregroundStyle(AppTheme.accent)
                                Text(FrameLocalization.text(backup.status)).font(.caption)
                                Spacer()
                                if backup.totalBytes > 0 { ProgressView(value: backup.progress).frame(maxWidth: 100) }
                                else if backup.busy { ProgressView() }
                            }.padding(.vertical, 6)
                        }
                        if syncOpenTask != nil {
                            HStack {
                                Text(AppString.syncInProgress.localized).font(.caption)
                                if backup.totalBytes > 0 { ProgressView(value: backup.progress) }
                                else { ProgressView() }
                                Button(AppString.cancel.localized) { syncOpenTask?.cancel() }
                            }.padding(10)
                        }
                        if importing {
                            HStack {
                                ProgressView(AppString.importingMedia.localized).tint(AppTheme.accent)
                                Spacer()
                                Button(AppString.cancel.localized) { creationTask?.cancel() }
                            }.padding(12).accessibilityIdentifier("home.creationProgress")
                        }
                        if searchText.isEmpty, !library.indexLoadFailed, let recent = recentCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(AppString.continueEditing.localized).font(.headline)
                                Button { openProject(recent.id) } label: {
                                    ProjectCard(card: recent, featured: true)
                                        .frame(maxWidth: 560)
                                        .padding(10)
                                        .background(HomeStudioPalette.surface, in: RoundedRectangle(cornerRadius: 12))
                                }.buttonStyle(.plain)
                                    .disabled(importing || syncOpenTask != nil)
                                    .accessibilityIdentifier("home.continueEditing")
                .editorPointerHelp(AppString.continueEditing.rawValue)
                            }
                        }
                        HStack {
                            Text(AppString.projects.localized).font(.title2.weight(.semibold))
                            Spacer()
                            if !libraryEntries.isEmpty {
                                Button { sortNewestFirst.toggle() } label: {
                                    Image(systemName: "arrow.up.arrow.down").font(.body.weight(.medium))
                                        .frame(width: 44, height: 44).foregroundStyle(AppTheme.secondaryText)
                                }.buttonStyle(.plain).accessibilityLabel(AppString.sort.localized)
                                    .accessibilityValue(sortNewestFirst ? AppString.newestFirst.localized : AppString.name.localized)
                                Button { homeListLayout.toggle() } label: {
                                    Image(systemName: usesListLayout ? "list.bullet" : "square.grid.2x2")
                                        .font(.body.weight(.medium)).frame(width: 44, height: 44)
                                        .foregroundStyle(AppTheme.secondaryText)
                                }.buttonStyle(.plain).disabled(homeDynamicType.isAccessibilitySize)
                                    .accessibilityLabel(AppString.layout.localized)
                                    .accessibilityAddTraits(usesListLayout ? .isSelected : [])
                                    .accessibilityIdentifier("home.projectLayout")
                .editorPointerHelp(AppString.layout.rawValue)
                            }
                        }.accessibilityIdentifier("home.recentProjects")
                        if !libraryEntries.isEmpty {
                            HStack(spacing: 8) { Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.secondaryText); TextField(AppString.searchProjects.localized, text: $searchText).font(.system(size: 14)).autocorrectionDisabled() }.padding(12).background(HomeStudioPalette.surface, in: RoundedRectangle(cornerRadius: 10))
                        }
                        if library.indexLoadFailed {
                            EmptyView()
                        } else if libraryEntries.isEmpty {
                            VStack(spacing: 14) {
                                Image(systemName: "film").font(.system(size: 32, weight: .regular)).foregroundStyle(AppTheme.secondaryText)
                                    .frame(width: 54, height: 54)
                                Text(AppString.noProjectsYet.localized).font(.system(size: 16, weight: .semibold))
                                Text(AppString.importMedia.localized).font(.subheadline).foregroundStyle(AppTheme.secondaryText).multilineTextAlignment(.center)
                            }.frame(maxWidth: .infinity).padding(.vertical, 32).padding(.horizontal, 20)
                        } else {
                            if visibleLibraryEntries.isEmpty {
                                VStack(spacing: 8) {
                                    Image(systemName: "magnifyingglass").font(.title2)
                                    Text(AppString.noResults.localized)
                                    Button(AppString.clearSearch_13121d.localized) { searchText = "" }.buttonStyle(.bordered)
                                }.foregroundStyle(AppTheme.secondaryText).frame(maxWidth: .infinity).padding(.vertical, 24)
                            }
                            homeProjectsWithAdvertisement
                        }
                        if tutorialHomeVisible {
                            Divider()
                            Button { showTutorialCenter = true } label: {
                                HStack {
                                    Label(AppString.tutorialTitle.localized, systemImage: "questionmark.circle")
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption)
                                }.font(.subheadline).foregroundStyle(AppTheme.secondaryText)
                                    .frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(importing || syncOpenTask != nil)
                                .accessibilityIdentifier("home.tutorials")
                        }
                    }.padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 30)
                        .frame(maxWidth: 1100).frame(maxWidth: .infinity)
                    }.clipped()
                }
                .allowsHitTesting(creationStep == nil)
                .accessibilityHidden(creationStep != nil)
                .background(alignment: .bottomTrailing) {
                    if activeProject == nil && !showSettings && !showTutorialIntro && !showTutorialCenter && creationStep == nil && !importing && syncOpenTask == nil {
                        FrameAdHomeBootstrap().allowsHitTesting(false)
                    }
                }
                if let step = creationStep {
                    // 기존 홈은 유지하고 새 화면을 직접 표시합니다. sheet 승인/해제 콜백에 의존하지 않습니다.
                    creationRouteContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(AppTheme.background.ignoresSafeArea())
                        .id(step)
                        .zIndex(2)
                        .onAppear {
                            homeCreationLog.notice("FRAME_HOME_CREATE visible step=\(step.rawValue, privacy: .public)") // l10n-ignore: OSLog diagnostic only, not displayed in UI
                            runtimeCreationAppearance?(step)
                        }
                }
            }.toolbar(.hidden, for: .navigationBar)
                .onAppear {
                    if runtimeStartCreation && !runtimeStarted {
                        runtimeStarted = true
                        startNewProject()
                    }
                }
                .navigationDestination(isPresented: $showSettings) { FrameSettingsView() }
                .sheet(isPresented: $showTutorialIntro, onDismiss: { tutorialIntroSeen = true }) {
                    TutorialWelcomeView { tutorialIntroSeen = true; showTutorialIntro = false }
                }
                .sheet(isPresented: $showTutorialCenter) {
                    NavigationStack {
                        TutorialLessonCenter().toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button(AppString.tutorialClose.localized) { showTutorialCenter = false }
                            }
                        }
                    }
                }
                .task(id: tutorialAutoStart) {
                    guard tutorialAutoStart else { return }
                    // 다른 첫 실행 시트와 충돌하지 않도록 홈이 실제로 준비된 다음 표시한다.
                    await Task.yield()
                    if !Task.isCancelled && tutorialAutoStart { showTutorialIntro = true }
                }
                .navigationDestination(item: $activeProject) { project in
                    HomeEditorDestination(project: project, onEditingChanged: { [backup, editorSession] active in
                        backup.setEditing(editorSession, active: active)
                    })
                }
                .sheet(item: $backupRoute) { route in
                    NavigationStack {
                        ProjectBackupView(initialProjectID: route.projectID, incomingArchive: route.incomingArchive)
                            .toolbar { ToolbarItem(placement: .cancellationAction) {
                                Button(AppString.close.localized) { backupRoute = nil }.disabled(backup.busy || backup.foregroundOperationActive)
                            } }
                    }.interactiveDismissDisabled(backup.busy || backup.foregroundOperationActive)
                }
                .sheet(item: $syncRoute) { route in
                    NavigationStack {
                        ProjectSyncView(initialProjectID: route.projectID)
                            .toolbar { ToolbarItem(placement: .cancellationAction) {
                                Button(AppString.close.localized) { syncRoute = nil }.disabled(syncManualBusy)
                            } }
                    }.interactiveDismissDisabled(syncManualBusy)
                }
                .onOpenURL { url in
                    guard url.pathExtension.lowercased() == "frameproject" else { return }
                    guard activeProject == nil, creationStep == nil, !importing, backupRoute == nil, syncRoute == nil, syncOpenTask == nil, !showSettings, !showTutorialIntro, !showTutorialCenter else {
                        errorMessage = AppString.finishEditingOrOtherTasksBeforeImportingTheProjectFile.localized; return
                    }
                    backup.suspendAutomatic()
                    backupRoute = HomeBackupRoute(incomingArchive: url)
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { syncOpenTask?.cancel() }
                }
                .task(id: autoBackupAllowed) {
                    if autoBackupAllowed { await backup.autoLoop(library: library, excluded: { sync.hiddenIDs }, canStart: { !sync.running }) }
                }
                .alert(AppString.somethingWentWrong.localized, isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) { Button(AppString.ok.localized, role: .cancel) { fallbackProjectID = nil }
                    if let fallbackProjectID { Button(AppString.openThisDeviceSVersion.localized) { self.fallbackProjectID = nil; openLocalProject(fallbackProjectID) } }
                } message: { Text(FrameLocalization.text(errorMessage ?? "")) }
                .alert(AppString.renameProject.localized, isPresented: $showProjectNameEditor, presenting: renameProjectID) { projectID in
                    TextField(AppString.projectName.localized, text: $projectName)
                    Button(AppString.cancel.localized, role: .cancel) {}
                    Button(AppString.save.localized) {
                        if !library.rename(projectID: projectID, to: projectName) {
                            errorMessage = AppString.couldNotSaveProjectChangesCheckStorageAndRetry.localized
                        }
                    }.disabled(projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } message: { _ in
                    Text(AppString.thisNameAppearsInYourProjectList.localized)
                }
                .confirmationDialog(AppString.deleteProject.localized, isPresented: Binding(get: { deletingProject != nil }, set: { if !$0 { deletingProject = nil } }), titleVisibility: .visible) {
                    Button(FrameLocalization.text(deletingProject.map { sync.linked($0.id) } == true ? AppString.deleteFromAllDevices.rawValue : AppString.delete.rawValue), role: .destructive) {
                        if let project = deletingProject {
                            if sync.linked(project.id) {
                                runHomeSync {
                                    guard !backup.editing else { throw ProjectBackupError.busy }
                                    try sync.deleteLocally(project)
                                }
                            } else { library.delete(project) }
                        }
                        deletingProject = nil
                    }
                    Button(AppString.cancel.localized, role: .cancel) { deletingProject = nil }
                } message: {
                    Text(FrameLocalization.text(deletingProject.map { sync.linked($0.id) } == true ?
                        AppString.deletionAlsoAppliesToSyncedDevicesRestoreFromTrashFor30DaysU_4b638f.rawValue :
                        AppString.deleteTheProjectAndCopiedMediaOriginalPhotosAndVideosAreKept.rawValue))
                }
                .confirmationDialog(AppString.removeFilesFromThisDevice.localized, isPresented: Binding(get: { removingLocalProject != nil }, set: { if !$0 { removingLocalProject = nil } }), titleVisibility: .visible) {
                    Button(AppString.removeFilesFromThisDevice.localized, role: .destructive) {
                        if let id = removingLocalProject {
                            runHomeSync { try await sync.removeLocalCopy(id, library: library, backup: backup) }
                        }
                        removingLocalProject = nil
                    }
                    Button(AppString.cancel.localized, role: .cancel) { removingLocalProject = nil }
                } message: {
                    Text(AppString.theLatestProjectStaysInIcloudItsFilesAreRetrievedWhenYouOpen_4fa7ca.localized)
                }
                .confirmationDialog(AppString.deleteFromAllDevices.localized, isPresented: Binding(get: { deletingRemoteProject != nil }, set: { if !$0 { deletingRemoteProject = nil } }), titleVisibility: .visible) {
                    Button(AppString.deleteFromAllDevices.localized, role: .destructive) {
                        if let revision = deletingRemoteProject {
                            runHomeSync { try await sync.deleteRemote(revision, library: library, backup: backup) }
                        }
                        deletingRemoteProject = nil
                    }
                    Button(AppString.cancel.localized, role: .cancel) { deletingRemoteProject = nil }
                } message: {
                    Text(AppString.deletionAlsoAppliesToSyncedDevicesRestoreFromTrashFor30DaysU_4b638f.localized)
                }
        }.tint(AppTheme.accent)
            // 내비게이션 안쪽 목록이 사라져도 동기화 설정 화면에서는 자동 작업을 계속합니다.
            .task(id: autoSyncAllowed) {
                if autoSyncAllowed { await sync.run(library: library, backup: backup) }
            }
            .onReceive(library.$projects.dropFirst()) { _ in
                if autoSyncAllowed { sync.requestAutomaticCheck() }
            }
            .onChange(of: backup.connectedNetwork) { _, connected in
                if connected && autoSyncAllowed { sync.requestAutomaticCheck() }
            }
            .onChange(of: backup.suitableNetwork) { _, suitable in
                if suitable && autoSyncAllowed { sync.requestAutomaticCheck() }
            }
    }

    private var homeStudioHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "viewfinder").font(.title2.weight(.semibold))
                .foregroundStyle(AppTheme.accent).accessibilityHidden(true)
            Text(verbatim: "FRAME").font(.title.weight(.bold))
                .foregroundStyle(AppTheme.primaryText)
            Spacer(minLength: 4)
            Button { showSettings = true } label: {
                Image(systemName: "gearshape").font(.title3)
                    .foregroundStyle(AppTheme.primaryText).frame(width: 44, height: 44)
            }.buttonStyle(.plain).accessibilityLabel(AppString.settings.localized)
                .accessibilityIdentifier("home.settings")
                .editorPointerHelp(AppString.settings.rawValue)
        }
    }

    private var homeStudioActions: some View {
        let layout = homeDynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Button { startNewProject() } label: {
                homeStudioAction(AppString.newProject, icon: "plus", primary: true)
            }.buttonStyle(.plain).accessibilityIdentifier("home.importVideos")
                .editorPointerHelp(AppString.newProject.rawValue)
            Button {
                beginCreation(forceTemplate: true)
            } label: {
                homeStudioAction(AppString.template, icon: "rectangle.split.2x2", primary: false)
            }.buttonStyle(.plain).accessibilityIdentifier("home.templates")
                .editorPointerHelp(AppString.template.rawValue)
        }
    }

    private func homeStudioAction(_ title: AppString, icon: String, primary: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: icon).font(.title.weight(.medium)).accessibilityHidden(true)
            Text(title.localized).font(.headline).fixedSize(horizontal: false, vertical: true)
        }.foregroundStyle(primary ? AppTheme.accentForeground : AppTheme.primaryText)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .padding(14)
            .background(primary ? AppTheme.accent : HomeStudioPalette.surface, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
    }

    private var tutorialAutoStart: Bool { tutorialAutoIntro && !tutorialIntroSeen && idleHome && !syncManualBusy && !library.indexLoadFailed }

    private var idleHome: Bool {
        scenePhase == .active && activeProject == nil && !showSettings && !showTutorialIntro && !showTutorialCenter && backupRoute == nil && syncRoute == nil &&
            syncOpenTask == nil && !importing && creationStep == nil &&
            deletingProject == nil && removingLocalProject == nil && deletingRemoteProject == nil && !showProjectNameEditor
    }
    private var autoBackupAllowed: Bool { autoBackup && idleHome }
    private var autoSyncAllowed: Bool {
        sync.automaticEnabled && scenePhase == .active && activeProject == nil && !showTutorialIntro && !showTutorialCenter && backupRoute == nil &&
            syncOpenTask == nil && !importing && creationStep == nil && deletingProject == nil && removingLocalProject == nil && deletingRemoteProject == nil && !showProjectNameEditor
    }
    private var syncManualBusy: Bool {
        backup.foregroundOperationActive || (sync.running && !sync.runningAutomatically) || (backup.busy && !backup.automatic)
    }
    private var localProjects: [EditProject] { library.projects.filter { !sync.trashed($0.id) } }

    private func projectCardData(_ project: EditProject) -> HomeProjectCardData {
        let request = project.clips.first(where: { $0.duration > 0 }).flatMap { clip in
            ProjectThumbnailRequest(clip: clip, url: library.mediaURL(for: clip, projectID: project.id),
                canvas: project.canvas,
                backgroundURL: clip.backgroundFile.map { library.projectFile($0, projectID: project.id) },
                lutURL: clip.lutFile.map { library.projectFile($0, projectID: project.id) })
        }
        return HomeProjectCardData(project: project, thumbnailRequest: request,
                                   syncStatus: sync.stateKey(project), hasRemoteUpdate: sync.hasRemoteUpdate(project))
    }

    // 네이티브 광고는 검색 결과나 빈 목록, 가져오기/동기화 진행 중 표시하지 않습니다.
    @ViewBuilder private var homeProjectsWithAdvertisement: some View {
        let entries = visibleLibraryEntries
        if FrameAdConfiguration.mode != nil, searchText.isEmpty, let index = FrameAdLayoutPolicy.homeInsertionIndex(count: entries.count) {
            VStack(spacing: 0) {
                homeProjectGrid(Array(entries.prefix(index)))
                FrameHomeNativeSlot(suspended: !idleHome || syncManualBusy || sync.running || sync.cycleRunning || backup.busy)
                if index < entries.count { homeProjectGrid(Array(entries.dropFirst(index))).padding(.top, 14) }
            }
        } else {
            homeProjectGrid(entries)
        }
    }

    private func homeProjectGrid(_ entries: [HomeLibraryEntry]) -> some View {
        LazyVGrid(columns: usesListLayout ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: EditorPlatformUI.sample(145)), spacing: 14)], spacing: 16) {
            ForEach(entries) { entry in
                switch entry {
                case .local(let project): localProjectTile(projectCardData(project))
                case .remote(let revision): remoteProjectTile(revision)
                case .conflict(let revision): conflictProjectTile(revision)
                }
            }
        }
    }

    private var libraryEntries: [HomeLibraryEntry] {
        let locals = localProjects
        let ids = Set(locals.map(\.id))
        let remote = sync.cloudOnly(library: library).filter { !ids.contains($0.projectID) }
        let conflicts = sync.enabled ? sync.graphs.values.compactMap { graph -> HomeLibraryEntry? in
            guard graph.complete, graph.heads.count > 1, let first = graph.heads.first,
                  !ids.contains(first.projectID), !sync.paused(first.projectID),
                  !sync.ledger.detached.contains(first.projectID) else { return nil }
            return .conflict(first)
        } : []
        return locals.map(HomeLibraryEntry.local) + remote.map(HomeLibraryEntry.remote) + conflicts
    }
    private var visibleLibraryEntries: [HomeLibraryEntry] {
        let filtered = libraryEntries.filter { searchText.isEmpty || $0.name.localizedCaseInsensitiveContains(searchText) }
        return filtered.sorted { lhs, rhs in
            if sortNewestFirst { return lhs.modifiedAt == rhs.modifiedAt ? lhs.id.uuidString < rhs.id.uuidString : lhs.modifiedAt > rhs.modifiedAt }
            let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            return order == .orderedSame ? lhs.id.uuidString < rhs.id.uuidString : order == .orderedAscending
        }
    }
    private var recentCard: HomeProjectCardData? {
        localProjects.max(by: { $0.modifiedAt < $1.modifiedAt }).map { projectCardData($0) }
    }

    private func beginProjectRename(_ id: UUID) {
        guard let current = localProjects.first(where: { $0.id == id }) else { return }
        // 다이얼로그가 닫힐 때 대상 ID가 사라져 저장 버튼의 액션이 무효화되지 않도록 표시 상태를 분리합니다.
        projectName = current.name
        renameProjectID = id
        backup.suspendAutomatic()
        showProjectNameEditor = true
    }

    private func localProjectTile(_ card: HomeProjectCardData) -> some View {
        let status = card.syncStatus
        return ZStack(alignment: .topTrailing) {
            Button { openProject(card.id) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    ProjectCard(card: card, list: usesListLayout)
                    Label(status.titleKey.localized, systemImage: syncStatusIcon(status))
                        .font(.caption2).foregroundStyle((status == .conflict || status == .failed) ? .orange : status == .complete ? AppTheme.accent : AppTheme.secondaryText)
                        .lineLimit(1)
                }
            }.buttonStyle(.plain)

            Menu {
                Button(AppString.rename.localized, systemImage: "pencil") {
                    beginProjectRename(card.id)
                }
                Button(AppString.duplicate.localized, systemImage: "plus.square.on.square") {
                    guard let current = localProjects.first(where: { $0.id == card.id }) else { return }
                    backup.suspendAutomatic()
                    do {
                        let copy = try library.duplicate(current)
                        connectCreated(copy)
                        activeProject = copy
                    } catch { errorMessage = error.localizedDescription }
                }
                Button(AppString.backupAndTransfer.localized, systemImage: "externaldrive.badge.icloud") {
                    backup.suspendAutomatic()
                    backupRoute = HomeBackupRoute(projectID: card.id)
                }
                Button(AppString.deviceSync.localized, systemImage: "arrow.triangle.2.circlepath.icloud") {
                    syncRoute = HomeSyncRoute(projectID: card.id)
                }
                if sync.enabled {
                    Button(sync.linked(card.id) ? AppString.syncPaused.localized : AppString.startSyncing.localized, systemImage: sync.linked(card.id) ? "pause.circle" : "icloud") {
                        do { try sync.updateLinked(card.id, value: !sync.linked(card.id), backup: backup) }
                        catch { errorMessage = error.localizedDescription }
                    }.disabled(!sync.canChangeProjectSettings)
                    if sync.linked(card.id) {
                        Button(AppString.syncNow.localized, systemImage: "arrow.triangle.2.circlepath") {
                            runHomeSync { try await sync.syncNow(library: library, backup: backup, projectID: card.id) }
                        }.disabled(syncManualBusy || syncOpenTask != nil || backup.editing)
                        if sync.canRemoveLocalCopy(card.id) {
                            Button(AppString.removeFilesFromThisDevice.localized, systemImage: "internaldrive", role: .destructive) {
                                removingLocalProject = card.id
                            }.disabled(syncManualBusy || syncOpenTask != nil || backup.editing)
                        }
                    }
                    if sync.ledger.links[card.id]?.base != nil {
                        Button(AppString.previousSyncedVersions.localized, systemImage: "clock.arrow.circlepath") { syncRoute = HomeSyncRoute(projectID: card.id) }
                    }
                }
                if card.hasRemoteUpdate {
                    Button(AppString.openThisDeviceSVersion.localized, systemImage: "internaldrive") { openLocalProject(card.id) }
                }
                Divider()
                Button(FrameLocalization.text(sync.linked(card.id) ? AppString.deleteFromAllDevices.rawValue : AppString.delete.rawValue), systemImage: "trash", role: .destructive) {
                    deletingProject = localProjects.first(where: { $0.id == card.id })
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(usesListLayout ? AppTheme.primaryText : .white)
                    .frame(width: 32, height: 32)
                    .background(usesListLayout ? Color.clear : .black.opacity(0.65), in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AppString.projectMenu.localized)
            .accessibilityHint(card.name)
            .accessibilityIdentifier("home.projectActions")
            .padding(4)
        }
    }

    private func syncStatusIcon(_ status: ProjectSyncStatus) -> String {
        switch status {
        case .complete: return "checkmark.icloud"
        case .conflict: return "exclamationmark.icloud"
        case .remoteUpdate: return "icloud.and.arrow.down"
        case .waiting: return "icloud.and.arrow.up"
        case .syncing: return "arrow.triangle.2.circlepath.icloud"
        case .failed: return "exclamationmark.icloud"
        case .paused: return "icloud.slash"
        default: return "internaldrive"
        }
    }

    private func remoteProjectTile(_ revision: ProjectSyncRevision) -> some View {
        let ready = sync.uploaded.contains(revision.id)
        return ZStack(alignment: .topTrailing) {
            Button { openProject(revision.projectID) } label: {
                let layout = usesListLayout ? AnyLayout(HStackLayout(alignment: .center, spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                layout {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8).fill(HomeStudioPalette.surface)
                        Image(systemName: "icloud.and.arrow.down").font(.largeTitle).foregroundStyle(AppTheme.accent)
                    }.aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .frame(width: usesListLayout ? 104 : nil)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: revision.name).font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.primaryText).lineLimit(usesListLayout ? 2 : 1)
                        Text(verbatim: revision.displayDevice).font(.caption).foregroundStyle(AppTheme.secondaryText)
                        Text(FrameLocalization.byteCount(Int64(clamping: revision.bytes), style: .file)).font(.caption).foregroundStyle(AppTheme.secondaryText)
                        Label(FrameLocalization.text(ready ? (sync.preferences.mode == .manual ? AppString.getOnThisDevice.rawValue : AppString.openToEdit.rawValue) : AppString.waitingToSync.rawValue),
                              systemImage: ready ? "icloud" : "clock").font(.caption2).foregroundStyle(AppTheme.secondaryText)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, usesListLayout ? 44 : 0)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain).disabled(!ready || syncOpenTask != nil || syncManualBusy)
            Menu {
                Button(AppString.keepOnThisDevice.localized, systemImage: "internaldrive") {
                    runHomeSync { _ = try await sync.open(revision.projectID, library: library, backup: backup) }
                }.disabled(!ready || syncManualBusy || syncOpenTask != nil)
                Button(AppString.previousSyncedVersions.localized, systemImage: "clock.arrow.circlepath") {
                    syncRoute = HomeSyncRoute(projectID: revision.projectID)
                }
                Button(AppString.deleteFromAllDevices.localized, systemImage: "trash", role: .destructive) {
                    deletingRemoteProject = revision
                }.disabled(!ready || syncManualBusy || syncOpenTask != nil)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(AppTheme.primaryText).frame(width: 44, height: 44)
            }.accessibilityLabel(AppString.projectMenu.localized)
        }
    }

    private func conflictProjectTile(_ revision: ProjectSyncRevision) -> some View {
        Button { syncRoute = HomeSyncRoute(projectID: revision.projectID) } label: {
            let layout = usesListLayout ? AnyLayout(HStackLayout(alignment: .center, spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            layout {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(HomeStudioPalette.surface)
                    Image(systemName: "exclamationmark.icloud").font(.largeTitle).foregroundStyle(.orange)
                }.aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .frame(width: usesListLayout ? 104 : nil)
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: revision.name).font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.primaryText).lineLimit(1)
                    Label(AppString.reviewEditVersions.localized, systemImage: "exclamationmark.triangle").font(.caption2).foregroundStyle(.orange)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var syncConflictNotice: some View {
        if sync.enabled {
            let count = sync.graphs.values.filter { $0.complete && $0.heads.count > 1 }.count
            if count > 0 {
                Button { syncRoute = HomeSyncRoute() } label: {
                    Label(AppString.reviewEditVersions.localized, systemImage: "exclamationmark.icloud")
                        .foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12).background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 13))
                }.buttonStyle(.plain)
            }
        }
    }

    private func runHomeSync(_ operation: @escaping @MainActor () async throws -> Void) {
        guard syncOpenTask == nil, activeProject == nil, !importing, creationStep == nil else { return }
        syncOpenTask = Task { @MainActor in
            defer { syncOpenTask = nil }
            do { try await sync.performForeground(backup: backup, operation: operation) }
            catch is CancellationError {}
            catch { errorMessage = syncErrorDescription(error) }
        }
    }

    private func connectCreated(_ project: EditProject) {
        guard !library.indexSaveFailed else { return }
        do { try sync.connectCreatedProject(project.id) }
        catch { errorMessage = error.localizedDescription }
    }

    private func openLocalProject(_ id: UUID) {
        guard let project = localProjects.first(where: { $0.id == id }), syncOpenTask == nil else { return }
        backup.suspendAutomatic()
        activeProject = project
    }

    private func openProject(_ id: UUID) {
        guard syncOpenTask == nil, activeProject == nil, !importing, creationStep == nil else { return }
        if let local = localProjects.first(where: { $0.id == id }), sync.preferences.mode == .manual ||
            !sync.hasRemoteUpdate(local) {
            openLocalProject(id); return
        }
        syncOpenTask = Task { @MainActor in
            defer { syncOpenTask = nil }
            do {
                let project = try await sync.performForeground(backup: backup) {
                    try await sync.open(id, library: library, backup: backup)
                }
                try Task.checkCancellation()
                activeProject = project
            } catch is CancellationError {}
            catch {
                if localProjects.contains(where: { $0.id == id }) { fallbackProjectID = id }
                errorMessage = syncErrorDescription(error)
            }
        }
    }

    @ViewBuilder private var creationRouteContent: some View {
        switch creationStep {
        case .template:
            EditingTemplatesPanel(mode: .create, onClose: finishCreationRoute) { selection in
                guard let choice = selection.choice, creationStep == .template else { return }
                pendingTemplate = choice; pendingIntro = selection.addTitle
                if selection.remember {
                    defaultTemplateID = selection.id; defaultTemplateIntro = selection.addTitle
                }
                // 같은 화면 경계에서 템플릿 다음 단계로 직접 전환합니다.
                creationStep = EditorPlatformUI.usesFileMediaPicker ? .source : .media
            }
        case .source:
            NavigationStack {
                VStack(spacing: 12) {
                    HomeCreationBackHeader(title: AppString.importMedia.localized, onBack: finishCreationRoute)
                    Button { showFileImporter = true } label: {
                        Label(EditorPlatformUI.isDesktop ? AppString.chooseFromFinder.localized : AppString.chooseFromFiles.localized,
                              systemImage: "folder").frame(maxWidth: .infinity, minHeight: 48)
                    }.buttonStyle(.borderedProminent)
                    Button { creationStep = .media } label: {
                        Label(AppString.photoLibrary.localized, systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }.buttonStyle(.bordered)
                    Spacer(minLength: 0)
                }.padding(20)
                    .toolbar(.hidden, for: .navigationBar)
                    .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.movie, .image], allowsMultipleSelection: true) { result in
                        switch result {
                        case .success(let urls):
                            if !urls.isEmpty { queueCreationFiles(urls); finishCreationRoute() }
                        case .failure(let error):
                            if (error as NSError).code != NSUserCancelledError {
                                creationFileError = ProjectLibrary.importFailureDescription(error)
                            }
                        }
                    }
                    .alert(AppString.somethingWentWrong.localized, isPresented: Binding(
                        get: { creationFileError != nil }, set: { if !$0 { creationFileError = nil } })) {
                        Button(AppString.ok.localized, role: .cancel) { creationFileError = nil }
                    } message: { Text(verbatim: creationFileError ?? "") }
            }
        case .media:
            MediaSelectionView(onFilesSelect: { urls, _, _ in queueCreationFiles(urls) }, onClose: finishCreationRoute) { assets in
                guard creationMedia == nil, !assets.isEmpty else { return }
                creationMedia = .photos(assets)
            }
        case nil:
            EmptyView()
        }
    }

    private func startNewProject() { beginCreation(forceTemplate: false) }

    private func beginCreation(forceTemplate: Bool) {
        homeCreationLog.notice("FRAME_HOME_CREATE tap count=\(library.projects.count, privacy: .public)") // l10n-ignore: OSLog diagnostic only, not displayed in UI
        guard !importing, syncOpenTask == nil, !library.indexLoadFailed, creationStep == nil else {
            homeCreationLog.error("FRAME_HOME_CREATE blocked importing=\(importing, privacy: .public) sync=\(syncOpenTask != nil, privacy: .public) index=\(library.indexLoadFailed, privacy: .public) route=\(creationStep != nil, privacy: .public)") // l10n-ignore: OSLog diagnostic only, not displayed in UI
            if library.indexLoadFailed { errorMessage = AppString.couldNotReadProjectsNewProjectSavingIsDisabledToProtectExist_2f2d9d.localized }
            else if importing { errorMessage = AppString.importingMedia.localized }
            else if syncOpenTask != nil { errorMessage = AppString.syncInProgress.localized }
            return
        }
        // 홈에서 버튼을 실제로 누른 경우 남은 편집 목적지 값이 새 화면을 막지 않도록 정리합니다.
        activeProject = nil
        pendingTemplate = nil; pendingIntro = false; creationMedia = nil; creationFileError = nil
        let users = ProjectTemplateChoice.decodeUsers(userTemplatesData)
        if !forceTemplate, let choice = ProjectTemplateChoice.resolve(defaultTemplateID, users: users) {
            pendingTemplate = choice; pendingIntro = choice.supportsIntro && defaultTemplateIntro
            creationStep = EditorPlatformUI.usesFileMediaPicker ? .source : .media
        } else {
            creationStep = .template
        }
        homeCreationLog.notice("FRAME_HOME_CREATE route=\(creationStep?.rawValue ?? "none", privacy: .public)") // l10n-ignore: OSLog diagnostic only, not displayed in UI
        backup.suspendAutomatic()
    }

    private func queueCreationFiles(_ urls: [URL]) {
        guard creationMedia == nil, !urls.isEmpty else { return }
        // 파일 선택 콜백에서 권한을 확보해 모달이 닫힐 때까지 유지합니다.
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        creationMedia = .files(urls, scoped: scoped)
    }

    private func finishCreationRoute() {
        guard creationStep != nil else { return }
        homeCreationLog.notice("FRAME_HOME_CREATE close selected=\(creationMedia != nil, privacy: .public)") // l10n-ignore: OSLog diagnostic only, not displayed in UI
        let media = creationMedia
        let template = pendingTemplate
        let intro = pendingIntro
        creationMedia = nil; pendingTemplate = nil; pendingIntro = false
        creationFileError = nil; showFileImporter = false
        // 선택 없이 닫으면 작업을 시작하지 않습니다.
        guard let media else { creationStep = nil; return }
        guard !importing else {
            if case .files(_, let scoped) = media { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
            creationStep = nil
            return
        }
        importing = true
        creationStep = nil
        creationTask = Task { @MainActor in
            homeCreationLog.notice("FRAME_HOME_CREATE import start") // l10n-ignore: OSLog diagnostic only, not displayed in UI
            defer {
                if case .files(_, let scoped) = media { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
                importing = false; creationTask = nil
            }
            do {
                let project: EditProject
                switch media {
                case .files(let urls, _):
                    project = try await library.createProject(from: urls, template: template, addTitle: intro)
                case .photos(let assets):
                    project = try await library.createProject(fromAssets: assets, template: template, addTitle: intro)
                }
                // 이미 저장된 프로젝트는 취소가 늦게 도착해도 목록에 보존합니다.
                homeCreationLog.notice("FRAME_HOME_CREATE saved count=\(library.projects.count, privacy: .public)") // l10n-ignore: OSLog diagnostic only, not displayed in UI
                connectCreated(project)
                searchText = ""
                if !Task.isCancelled { activeProject = project }
                if let id = project.recentTemplateID ?? template?.id {
                    EditorRecentUsage.remember(id, scope: .template)
                }
            } catch is CancellationError {
                // 사용자가 취소한 경우 정상 복귀합니다.
            } catch {
                homeCreationLog.error("FRAME_HOME_CREATE import failed code=\((error as NSError).code, privacy: .public)") // l10n-ignore: OSLog diagnostic only, not displayed in UI
                errorMessage = ProjectLibrary.importFailureDescription(error)
            }
        }
    }

}

private enum HomeLibraryEntry: Identifiable {
    case local(EditProject), remote(ProjectSyncRevision), conflict(ProjectSyncRevision)
    var id: UUID { switch self { case .local(let p): return p.id; case .remote(let r), .conflict(let r): return r.projectID } }
    var name: String { switch self { case .local(let p): return p.name; case .remote(let r), .conflict(let r): return r.name } }
    var modifiedAt: Date { switch self { case .local(let p): return p.modifiedAt; case .remote(let r), .conflict(let r): return r.createdAt } }
}

private struct HomeSyncRoute: Identifiable {
    let id = UUID()
    var projectID: UUID? = nil
}

private struct HomeBackupRoute: Identifiable {
    let id = UUID()
    var projectID: UUID? = nil
    var incomingArchive: URL? = nil
}

struct FrameSettingsView: View {
    @AppStorage(FrameLocalization.preferenceKey) private var appLanguage = FrameLocalization.system
    @AppStorage("appearanceMode") private var appearance = "dark"
    @Environment(\.locale) private var locale

    var body: some View {
        let _ = locale
        Form {
            Section(AppString.general.localized) {
                Picker(selection: $appLanguage) {
                    Text(AppString.systemLanguage.localized).tag(FrameLocalization.system)
                    ForEach(FrameLocalization.supportedLanguages, id: \.self) { code in
                        Text(verbatim: FrameLocalization.displayName(for: code)).tag(code)
                    }
                } label: { FrameSettingsLabel(.language, icon: "globe") }
                Picker(selection: $appearance) {
                    Text(AppString.systemSettings.localized).tag("system")
                    Text(AppString.light.localized).tag("light")
                    Text(AppString.dark.localized).tag("dark")
                } label: { FrameSettingsLabel(.appearance, icon: "circle.lefthalf.filled") }
                if appLanguage != FrameLocalization.system || appearance != "dark" {
                    FramePreferenceResetRow {
                        appLanguage = FrameLocalization.system; appearance = "dark"
                    }
                }
            }
            Section(AppString.edit.localized) {
                NavigationLink { FrameEditingPreferencesView() } label: {
                    FrameSettingsLabel(.editingPreferences, icon: "slider.horizontal.3")
                }
                NavigationLink { FrameTemplatePreferencesView() } label: {
                    FrameSettingsLabel(.template, icon: "rectangle.stack")
                }
                NavigationLink { FrameExportPreferencesView() } label: {
                    FrameSettingsLabel(.export, icon: "arrow.up.right.video")
                }
            }
            Section(AppString.settingsDataManagement.localized) {
                NavigationLink { ProjectSyncView() } label: {
                    FrameSettingsLabel(.deviceSync, icon: "arrow.triangle.2.circlepath.icloud")
                }
                NavigationLink { ProjectBackupView() } label: {
                    FrameSettingsLabel(.backupAndRestore, icon: "icloud")
                }
            }
            Section(AppString.settingsSupport.localized) {
                NavigationLink { TutorialSettingsView(includeLessonCenter: true) } label: {
                    FrameSettingsLabel(.tutorialTitle, icon: "graduationcap")
                }
                NavigationLink { FrameAboutPreferencesView() } label: {
                    FrameSettingsLabel(.about, icon: "info.circle")
                }
            }
        }
        .frameSettingsPage(.settings)
        .toolbar(.visible, for: .navigationBar)
    }
}

// 설정 내비게이션과 하위 구성 모두 동일한 아이콘 폭·정렬을 사용하며 글자 크기는 접근성 설정을 따릅니다.
struct FrameSettingsLabel: View {
    let title: AppString
    let icon: String
    init(_ title: AppString, icon: String) { self.title = title; self.icon = icon }
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: EditorPlatformUI.label(17)))
                .frame(width: EditorPlatformUI.control(24, 30))
                .foregroundStyle(AppTheme.accent).accessibilityHidden(true)
            Text(title.localized)
        }
        .frame(minHeight: 32, alignment: .leading)
    }
}

extension View {
    func frameSettingsPage(_ title: AppString) -> some View {
        self.scrollContentBackground(.hidden).background(AppTheme.background)
            .navigationTitle(title.localized).navigationBarTitleDisplayMode(.inline)
    }
}

// 카테고리의 기본 설정만 초기화합니다. 사용자 자료·프로젝트·다른 카테고리에는 접근하지 않습니다.
struct FramePreferenceResetRow: View {
    let action: () -> Void
    @State private var confirming = false
    var body: some View {
        Button(role: .destructive) { confirming = true } label: {
            Text(AppString.settingsResetCategory.localized)
        }
        .confirmationDialog(AppString.settingsResetCategory.localized, isPresented: $confirming, titleVisibility: .visible) {
            Button(AppString.reset.localized, role: .destructive, action: action)
            Button(AppString.cancel.localized, role: .cancel) {}
        } message: { Text(AppString.settingsResetCategoryHint.localized) }
    }
}

struct FrameEditingPreferencesView: View {
    var fromEditor = false
    @AppStorage(CursorClipSelectionPreference.key) private var cursorClipAutoSelection = CursorClipSelectionPreference.defaultEnabled
    @AppStorage("editor.clip.tapOpensTools") private var clipTapOpensTools = false
    @AppStorage(MainClipDeletionPreference.key) private var deletePhotoOriginalByDefault = false
    @AppStorage(TimelineKeyframeSnap.preferenceKey) private var keyframeSnap = TimelineKeyframeSnap.defaultEnabled
    @AppStorage(TimelineKeyframeSnapStrength.preferenceKey) private var keyframeSnapStrength = TimelineKeyframeSnapStrength.defaultValue
    @AppStorage("editor.preview.aspectLocked") private var aspectLocked = true
    @AppStorage("editor.tools.rememberScroll") private var rememberToolScroll = true
    #if targetEnvironment(macCatalyst)
    @AppStorage(MacWorkspaceLayoutPreference.key) private var macWorkspaceLayout = MacWorkspaceLayoutPreference.defaultValue
    @AppStorage(MacPointerTooltipPreferences.enabledKey) private var pointerTooltips = MacPointerTooltipPreferences.defaultEnabled
    @AppStorage(MacPointerTooltipPreferences.delayKey) private var pointerTooltipDelay = MacPointerTooltipPreferences.defaultDelay
    #endif
    @Environment(\.locale) private var locale

    var body: some View {
        let _ = locale
        Form {
            Section {
                Toggle(isOn: $cursorClipAutoSelection) {
                    Text(AppString.settingsCursorSelectClip.localized)
                }.accessibilityIdentifier("settings.cursorClipAutoSelection")
                Toggle(AppString.settingsAutoOpenClipTools.localized, isOn: $clipTapOpensTools)
                Toggle(AppString.keyframeSnapping.localized, isOn: $keyframeSnap)
                Picker(AppString.keyframeSnapStrength.localized, selection: $keyframeSnapStrength) {
                    ForEach(TimelineKeyframeSnapStrength.allCases) { strength in
                        Text(FrameLocalization.text(strength.title)).tag(strength)
                    }
                }.disabled(!keyframeSnap)
            } header: { Text(AppString.timeline.localized) }
            footer: { Text(AppString.settingsCursorSelectHint.localized) }
            Section(AppString.preview.localized) {
                Toggle(AppString.lockAspectRatio.localized, isOn: $aspectLocked)
            }
            Section {
                Toggle(AppString.deletePhotoOriginalAlso.localized, isOn: $deletePhotoOriginalByDefault)
            } header: { Text(AppString.deleteVideo.localized) }
            footer: { Text(AppString.deletePhotoOriginalWarning.localized) }
            Section(AppString.settingsEditingTools.localized) {
                Toggle(AppString.rememberToolScrollPosition.localized, isOn: $rememberToolScroll)
                NavigationLink { EditorToolOrderSettingsView() } label: {
                    FrameSettingsLabel(.toolOrder, icon: "list.bullet")
                }
            }
            #if targetEnvironment(macCatalyst)
            Section {
                Picker(AppString.macWorkspaceLayout.localized, selection: $macWorkspaceLayout) {
                    ForEach(MacWorkspaceLayoutPreference.allCases) { option in
                        Text(option.title.localized).tag(option)
                    }
                }.accessibilityIdentifier("settings.mac.workspaceLayout")
            } footer: {
                Text(AppString.macWorkspaceLayoutHint.localized)
            }
            Section(AppString.macPointerTooltips.localized) {
                Toggle(AppString.macPointerTooltips.localized, isOn: $pointerTooltips)
                Picker(AppString.macTooltipDelay.localized, selection: $pointerTooltipDelay) {
                    ForEach(MacPointerTooltipPreferences.delays, id: \.self) { seconds in
                        Text(AppString.valueS_b61c48.format(seconds.formatted(.number.precision(.fractionLength(0...1))))).tag(seconds)
                    }
                }.disabled(!pointerTooltips)
            }
            #endif
            Section {
                FramePreferenceResetRow {
                    cursorClipAutoSelection = CursorClipSelectionPreference.defaultEnabled
                    clipTapOpensTools = false
                    deletePhotoOriginalByDefault = false
                    keyframeSnap = TimelineKeyframeSnap.defaultEnabled
                    keyframeSnapStrength = TimelineKeyframeSnapStrength.defaultValue
                    aspectLocked = true; rememberToolScroll = true
                    #if targetEnvironment(macCatalyst)
                    macWorkspaceLayout = MacWorkspaceLayoutPreference.defaultValue
                    pointerTooltips = MacPointerTooltipPreferences.defaultEnabled
                    pointerTooltipDelay = MacPointerTooltipPreferences.defaultDelay
                    #endif
                }
            }
            if fromEditor {
                Section {
                    NavigationLink { AnyView(FrameSettingsView()) } label: {
                        FrameSettingsLabel(.settingsAll, icon: "gearshape")
                    }
                }
            }
        }
        .frameSettingsPage(.editingPreferences)
    }
}

private struct FrameTemplatePreferencesView: View {
    @AppStorage(ProjectTemplateChoice.defaultKey) private var defaultID = ProjectTemplateChoice.askID
    @AppStorage(ProjectTemplateChoice.titleKey) private var defaultIntro = false
    @AppStorage(ProjectTemplateChoice.userTemplatesKey) private var userData = Data()
    @Environment(\.locale) private var locale
    @State private var showDefaults = false
    @State private var showManage = false

    private var defaultName: String {
        ProjectTemplateChoice.resolve(defaultID, users: ProjectTemplateChoice.decodeUsers(userData))?.displayName() ?? AppString.askEveryTime.localized
    }

    var body: some View {
        let _ = locale
        Form {
            Section {
                Button { showDefaults = true } label: {
                    HStack {
                        FrameSettingsLabel(.defaultTemplate, icon: "rectangle.stack")
                        Spacer()
                        Text(verbatim: defaultName).foregroundStyle(AppTheme.secondaryText).lineLimit(1)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(AppTheme.secondaryText)
                    }
                }.buttonStyle(.plain)
                Button { showManage = true } label: {
                    HStack {
                        FrameSettingsLabel(.manageMyTemplates, icon: "folder")
                        Spacer()
                        Text(AppString.valueItems_5d13e9.format(String(describing: ProjectTemplateChoice.decodeUsers(userData).count)))
                            .font(.caption).foregroundStyle(AppTheme.secondaryText)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(AppTheme.secondaryText)
                    }
                }.buttonStyle(.plain)
            }
            Section {
                FramePreferenceResetRow {
                    defaultID = ProjectTemplateChoice.askID; defaultIntro = false
                }
            }
        }
        .frameSettingsPage(.template)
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

private struct FrameExportPreferencesView: View {
    @AppStorage("defaultExportQuality") private var exportQuality = "source"
    @Environment(\.locale) private var locale
    var body: some View {
        let _ = locale
        Form {
            Section {
                Picker(selection: $exportQuality) {
                    Text(AppString.original.localized).tag("source")
                    ForEach(ExportQuality.allCases) { quality in
                        Text(FrameLocalization.text(quality.title)).tag(quality.rawValue)
                    }
                } label: { FrameSettingsLabel(.defaultExportQuality, icon: "arrow.up.right.video") }
            }
            Section { FramePreferenceResetRow { exportQuality = "source" } }
        }
        .frameSettingsPage(.export)
    }
}

private struct FrameAboutPreferencesView: View {
    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0" }
    @Environment(\.locale) private var locale
    var body: some View {
        let _ = locale
        Form {
            Section {
                HStack {
                    Label("FRAME", systemImage: "viewfinder")
                    Spacer(); Text(verbatim: version).foregroundStyle(AppTheme.secondaryText)
                }
                FrameAdPrivacySettings()
            }
        }
        .frameSettingsPage(.about)
    }
}

// 같은 원본이라도 첫 클립의 편집값·캔버스·관련 파일이 바뀌면 새 커버를 렌더링합니다.
struct ProjectThumbnailRequest: Hashable {
    let clip: EditClip
    var clipID: UUID { clip.id }
    let url: URL
    let start: Double
    let end: Double
    let canvas: String?
    let backgroundURL: URL?
    let lutURL: URL?
    let visualKey: String

    init?(clip: EditClip, url: URL, canvas: String? = nil, backgroundURL: URL? = nil, lutURL: URL? = nil) {
        guard clip.start.isFinite, clip.end.isFinite, clip.start >= 0, clip.end > clip.start else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // 음량/연결 음성/다음 클립 전환만 바뀌면 첫 프레임을 다시 디코드하지 않습니다.
        var visual = clip
        visual.volume = nil; visual.originalAudioSettings = nil; visual.originalAudioDetached = nil
        visual.transitionOut = nil; visual.transitionTarget = nil; visual.transitionDuration = nil
        visual.transitionBefore = nil; visual.transitionAfter = nil; visual.derivedEditLabel = nil
        guard let data = try? encoder.encode(visual) else { return nil }
        visualKey = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        self.clip = clip; self.url = url; self.canvas = canvas
        self.backgroundURL = backgroundURL; self.lutURL = lutURL
        start = clip.physicalSampleTime(clip.start)
        end = clip.physicalSampleTime(clip.end)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.visualKey == rhs.visualKey && lhs.url == rhs.url && lhs.canvas == rhs.canvas &&
            lhs.backgroundURL == rhs.backgroundURL && lhs.lutURL == rhs.lutURL
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(visualKey); hasher.combine(url); hasher.combine(canvas)
        hasher.combine(backgroundURL); hasher.combine(lutURL)
    }
}

// 트림 경계가 실제 프레임 사이에 있으면 그 경계를 덮는 직전 프레임도 유효합니다.
struct ProjectThumbnailWindow {
    let start: Double
    let end: Double
    let frameDuration: Double
    private static let epsilon = 1.0 / 60_000

    init?(request: ProjectThumbnailRequest, trackStart: Double, trackEnd: Double, frameDuration: Double) {
        guard trackStart.isFinite, trackEnd.isFinite, trackEnd > trackStart else { return nil }
        let lower = max(0, trackStart, request.start)
        let upper = min(trackEnd, request.start == request.end ? lower + 0.5 : request.end)
        guard lower < upper else { return nil }
        start = lower; end = upper
        self.frameDuration = frameDuration.isFinite && frameDuration > 0 ? min(frameDuration, 1) : 1.0 / 30
    }

    var candidates: [Double] {
        let length = end - start
        return [start, start + min(frameDuration / 2, length / 2),
                start + min(frameDuration * 1.5, length / 2), start + length / 2]
    }

    func accepts(_ actual: Double) -> Bool {
        actual.isFinite && actual >= start - frameDuration - Self.epsilon && actual < end
    }
}

enum ProjectThumbnailRenderPolicy {
    static let displayEdge: CGFloat = 240
    static func workingEdge(for clip: EditClip) -> CGFloat {
        clip.automaticCutout == nil ? displayEdge : AutomaticCutoutRenderer.Quality.cover.analysisLimit
    }

    // 시작 효과로 가려진 경우만, 실제 편집 상태에서 보이는 첫 대표 시각을 선택합니다.
    static func coverLocalTime(for clip: EditClip) -> Double {
        let duration = clip.duration
        guard duration.isFinite, duration > 0 else { return 0 }
        let speed = min(10, max(0.25, clip.speed))
        let end = max(0, duration - min(duration / 2, 1.0 / 600))
        func visibility(_ time: Double) -> Double {
            let pose = clip.visualMotion(at: time)
            let fade = clip.fadeIn == true ? min(1, time / max(0.001, min(0.5, duration))) : 1
            let centerVisible = (0.05...0.95).contains(pose.position.x) && (0.05...0.95).contains(pose.position.y)
            return centerVisible && pose.scale >= 0.2 ? fade * pose.opacity : 0
        }
        let initial = visibility(0)
        guard initial < 0.85, clip.fadeIn == true || clip.mainMotion?.isEmpty == false else { return 0 }
        let keys = (clip.mainMotion?.times(in: clip.start...clip.end) ?? []).map { ($0 - clip.start) / speed }
        let sample = (1...40).map { min(end, Double($0) * min(3, duration) / 40) }
        let candidates = Set(keys + sample + [min(end, 0.5), end]).filter { $0 > 0 && $0 <= end }.sorted()
        if let visible = candidates.first(where: { visibility($0) >= 0.85 }) { return visible }
        if let best = candidates.max(by: { visibility($0) < visibility($1) }), visibility(best) > initial + 0.1 { return best }
        return 0
    }

    static func size(_ source: CGSize, edge: CGFloat) -> CGSize {
        let ratio = min(1, edge / max(source.width, source.height))
        return CGSize(width: max(2, (source.width * ratio).rounded()),
                      height: max(2, (source.height * ratio).rounded()))
    }
}

// Vision/CI 래스터는 홈 UI 액터에서 실행하지 않습니다. 커버 하나씩 렌더링하고 취소된 결과는 폐기합니다.
actor ProjectThumbnailRasterizer {
    struct Raster {
        let image: CGImage
        let cacheable: Bool
    }

    static let shared = ProjectThumbnailRasterizer()
    private let renderContext = CIContext(options: [.cacheIntermediates: false])

    func render(_ source: CGImage, plane: FramePlane, workingSize: CGSize, outputSize: CGSize, localTime: Double = 0,
                cutout: ((CIImage, String, AutomaticCutoutRenderer.Quality) -> AutomaticCutoutRenderer.Outcome)? = nil) throws -> Raster? {
        try Task.checkCancellation()
        let bounds = CGRect(origin: .zero, size: workingSize)
        var cacheable = true
        let rendered = FrameRenderPipeline.coverImage(CIImage(cgImage: source), plane: plane, bounds: bounds, time: plane.start + localTime, cutout: { image, mode, quality in
            let outcome = cutout?(image, mode, quality) ?? AutomaticCutoutRenderer.outcome(image, mode: mode, quality: quality)
            if outcome.status == .failed { cacheable = false }
            return outcome.image
        })
        let output = rendered.transformed(by: CGAffineTransform(scaleX: outputSize.width / workingSize.width,
                                                               y: outputSize.height / workingSize.height))
        try Task.checkCancellation()
        guard let image = renderContext.createCGImage(output, from: CGRect(origin: .zero, size: outputSize)) else { return nil }
        return Raster(image: image, cacheable: cacheable)
    }
}

@MainActor
enum ProjectThumbnailLoader {
    struct Loaded {
        let image: UIImage
        let needsRetry: Bool
    }

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 100
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    private static func generator(_ asset: AVAsset, edge: CGFloat) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = false
        generator.maximumSize = CGSize(width: edge, height: edge)
        return generator
    }

    static func image(for request: ProjectThumbnailRequest) async throws -> UIImage? {
        try await load(for: request)?.image
    }

    static func load(for request: ProjectThumbnailRequest) async throws -> Loaded? {
        try Task.checkCancellation()
        guard let values = try? request.url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, let modified = values.contentModificationDate else { return nil }
        let assets = [request.backgroundURL, request.lutURL].compactMap { $0 }.map { url -> String in
            let stamp = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return "\(url.path)|\(stamp?.fileSize ?? -1)|\(stamp?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0)"
        }.joined(separator: "|")
        let key = "\(request.visualKey)|\(request.canvas ?? "")|\(request.url.path)|\(size)|\(modified.timeIntervalSinceReferenceDate)|\(assets)" as NSString
        if let image = cache.object(forKey: key) { return Loaded(image: image, needsRetry: false) }

        let asset = AVURLAsset(url: request.url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return nil }
        let naturalSize = try await track.load(.naturalSize)
        let preferredTransform = try await track.load(.preferredTransform)
        let range = try await track.load(.timeRange)
        let nominal = Double((try? await track.load(.nominalFrameRate)) ?? 0)
        let minimum = (try? await track.load(.minFrameDuration))?.seconds ?? 0
        let frameDuration = max(minimum.isFinite ? minimum : 0, nominal.isFinite && nominal > 0 ? 1 / nominal : 0)
        guard let window = ProjectThumbnailWindow(request: request, trackStart: range.start.seconds,
                trackEnd: CMTimeRangeGetEnd(range).seconds, frameDuration: frameDuration) else { return nil }

        let workingEdge = ProjectThumbnailRenderPolicy.workingEdge(for: request.clip)
        let decoder = generator(asset, edge: workingEdge)
        var decoded: CGImage?
        let localTime = ProjectThumbnailRenderPolicy.coverLocalTime(for: request.clip)
        let sourceTime = request.clip.physicalSampleTime(request.clip.start + localTime * min(10, max(0.25, request.clip.speed)))
        let preferred = max(window.start, min(window.end - min(window.frameDuration / 2, (window.end - window.start) / 2), sourceTime))
        for target in (localTime > 0 ? [preferred] : []) + window.candidates {
            try Task.checkCancellation()
            // 삭제한 구간의 임의 키프레임은 사용하지 않고, 경계를 덮는 한 프레임만 허용합니다.
            decoder.requestedTimeToleranceBefore = CMTime(seconds: window.frameDuration, preferredTimescale: 60_000)
            decoder.requestedTimeToleranceAfter = CMTime(seconds: max(0, min(window.frameDuration, window.end - target - 1.0 / 60_000)), preferredTimescale: 60_000)
            if let (image, actualTime) = try? await decoder.image(at: CMTime(seconds: target, preferredTimescale: 60_000)),
               window.accepts(actualTime.seconds) {
                decoded = image
                break
            }
        }

        // 일부 VFR/HEVC 또는 짧은 트림의 실제 샘플 시각이 일반 허용 범위를 벗어날 수 있습니다.
        // 남아 있는 소스 구간만 포함하는 가벼운 합성으로 첫 프레임을 다시 요청합니다.
        if decoded == nil {
            try Task.checkCancellation()
            let composition = AVMutableComposition()
            if let retained = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                let sampleStart = CMTime(seconds: preferred, preferredTimescale: 60_000)
                let sampleEnd = CMTime(seconds: min(window.end, preferred + max(0.5, window.frameDuration)), preferredTimescale: 60_000)
                if CMTimeCompare(sampleEnd, sampleStart) > 0 {
                    try retained.insertTimeRange(CMTimeRange(start: sampleStart, end: sampleEnd), of: track, at: .zero)
                    retained.preferredTransform = preferredTransform
                    try Task.checkCancellation()
                    let fallback = generator(composition, edge: workingEdge)
                    let duration = CMTimeSubtract(sampleEnd, sampleStart).seconds
                    let target = min(window.frameDuration / 2, duration / 2)
                    fallback.requestedTimeToleranceBefore = CMTime(seconds: target, preferredTimescale: 60_000)
                    fallback.requestedTimeToleranceAfter = CMTime(seconds: max(0, duration - target - 1.0 / 60_000), preferredTimescale: 60_000)
                    if let (image, actualTime) = try? await fallback.image(at: CMTime(seconds: target, preferredTimescale: 60_000)),
                       actualTime.seconds.isFinite, actualTime.seconds >= 0, actualTime.seconds < duration {
                        decoded = image
                    }
                }
            }
        }

        try Task.checkCancellation()
        guard let decoded else { return nil }
        // 전체 프로젝트를 합성하지 않고 첫 프레임만 실제 편집 파이프라인으로 그립니다.
        let clip = request.clip
        let oriented = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform).standardized.size
        guard let fullSize = ExportGeometry.size(source: oriented, rotation: clip.rotationDegrees ?? 0,
                                                  canvas: request.canvas, quality: nil) else { return nil }
        let outputSize = ProjectThumbnailRenderPolicy.size(fullSize, edge: ProjectThumbnailRenderPolicy.displayEdge)
        let renderSize = ProjectThumbnailRenderPolicy.size(fullSize, edge: workingEdge)
        let (transform, cropPlacement) = try CompositionBuilder.mainFrameGeometry(clip: clip,
            naturalSize: naturalSize, preferredTransform: preferredTransform, renderSize: renderSize)
        var background: CIImage?
        if clip.backdrop == "image", let url = request.backgroundURL {
            background = CIImage(contentsOf: url, options: [.applyOrientationProperty: true])
            guard background != nil else { return nil }
        }
        let lut = try request.lutURL.map { try CubeLUT.parse(Data(contentsOf: $0)) }
        let plane = FramePlane(track: track.trackID, transform: transform, clip: clip, start: 0,
            sourceURL: request.url, sourceRange: range, sourceSize: naturalSize,
            chromaData: clip.advancedChroma?.cube(), maskImage: clip.advancedMask.flatMap { LayerMask.make(settings: $0) },
            cropPlacement: cropPlacement, backgroundImage: background, lut: lut,
            rgbCurveData: clip.rgbCurves?.cube(), hslData: clip.hslAdjustments?.cube())
        guard let result = try await ProjectThumbnailRasterizer.shared.render(decoded, plane: plane,
            workingSize: renderSize, outputSize: outputSize, localTime: localTime) else { return nil }
        try Task.checkCancellation()
        let image = UIImage(cgImage: result.image)
        if result.cacheable {
            cache.setObject(image, forKey: key, cost: result.image.bytesPerRow * result.image.height)
        }
        return Loaded(image: image, needsRetry: !result.cacheable)
    }
}

// 프로젝트 모델의 동일성(UUID)은 유지하되, 목록에 표시할 값은 실제 내용으로 비교합니다.
struct HomeProjectCardData: Identifiable, Equatable {
    let id: UUID
    let name: String
    let modifiedAt: Date
    let clipCount: Int
    let duration: Double
    let thumbnailRequest: ProjectThumbnailRequest?
    let syncStatus: ProjectSyncStatus
    let hasRemoteUpdate: Bool

    init(project: EditProject, thumbnailRequest: ProjectThumbnailRequest?, syncStatus: ProjectSyncStatus, hasRemoteUpdate: Bool) {
        id = project.id
        name = project.name
        modifiedAt = project.modifiedAt
        clipCount = project.clips.count
        duration = project.duration
        self.thumbnailRequest = thumbnailRequest
        self.syncStatus = syncStatus
        self.hasRemoteUpdate = hasRemoteUpdate
    }
}

// 홈 화면에만 중립적인 색상을 적용하며 편집기 공통 테마는 변경하지 않습니다.
private enum HomeStudioPalette {
    static let background = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.07, alpha: 1) : UIColor(white: 0.96, alpha: 1)
    })
    static let surface = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.13, alpha: 1) : .white
    })
}

private struct ProjectCard: View {
    @Environment(\.locale) private var frameDisplayLocale
    let card: HomeProjectCardData
    var featured = false
    var list = false
    private var thumbnailRequest: ProjectThumbnailRequest? { card.thumbnailRequest }
    @State private var thumbnail: UIImage?
    @State private var loadedRequest: ProjectThumbnailRequest?
    @State private var thumbnailNeedsRetry = false

    var body: some View {
        let _ = frameDisplayLocale
        let layout = list ? AnyLayout(HStackLayout(alignment: .center, spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        layout {
            GeometryReader { geometry in
                ZStack(alignment: .bottomTrailing) {
                    HomeStudioPalette.surface
                    if let thumbnail, loadedRequest == thumbnailRequest {
                        Image(uiImage: thumbnail).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                    } else {
                        Image(systemName: "film").font(.system(size: 28, weight: .light))
                            .foregroundStyle(AppTheme.accent).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    Text(verbatim: card.duration.timeLabel).font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white).padding(6).background(.black.opacity(0.58), in: Capsule()).padding(7)
                }.clipped()
            }.aspectRatio(featured ? 2.0 : 16.0 / 9.0, contentMode: .fit)
                .frame(width: list ? 104 : nil)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: card.name).font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.primaryText).lineLimit(list ? 2 : 1)
                    Text(AppString.valueClipsValue_1f0dd7.format( String(describing: card.clipCount), String(describing: card.modifiedAt.formatted(.dateTime.year().month(.abbreviated).day().locale(FrameLocalization.currentLocale)))))
                        .font(.caption).foregroundStyle(AppTheme.secondaryText).lineLimit(list ? 2 : 1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if featured {
                    Image(systemName: "arrow.up.right").font(.body.weight(.medium))
                        .foregroundStyle(AppTheme.primaryText)
                        .frame(width: 44, height: 44)
                }
            }.padding(.trailing, list ? 44 : 0)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .task(id: thumbnailRequest) { await loadThumbnail(thumbnailRequest) }
    }

    @MainActor private func loadThumbnail(_ request: ProjectThumbnailRequest?) async {
        guard !Task.isCancelled else { return }
        if loadedRequest == request, thumbnail != nil, !thumbnailNeedsRetry { return }
        if loadedRequest != request {
            thumbnail = nil; loadedRequest = nil; thumbnailNeedsRetry = false
        }
        guard let request else { return }
        do {
            guard let result = try await ProjectThumbnailLoader.load(for: request) else { return }
            try Task.checkCancellation()
            thumbnail = result.image
            loadedRequest = request
            thumbnailNeedsRetry = result.needsRetry
        } catch {
            // 취소된 복호화 결과가 새 요청의 썸네일을 지우지 않습니다.
        }
    }
}

// 사진 보관함에서 선택 순서를 유지하며 미디어 종류를 전환합니다.
// 드래그 동안 선택 순서의 기준을 고정합니다. 역방향, 되돌리기, 선택 해제,
// 다른 앨범/필터의 기존 선택 및 레이아웃 개수 제한을 일관되게 처리합니다.
struct MediaDragSelection {
    let visibleIDs: [String]
    let baseline: [String]
    let anchor: Int
    let selecting: Bool
    let limit: Int?
    private let indices: [String: Int]
    private let baselineSet: Set<String>

    init?(visibleIDs: [String], baseline: [String], anchorID: String, limit: Int?) {
        let indices = Dictionary(uniqueKeysWithValues: visibleIDs.enumerated().map { ($0.element, $0.offset) })
        guard let anchor = indices[anchorID] else { return nil }
        self.visibleIDs = visibleIDs; self.baseline = baseline; self.anchor = anchor
        let base = Set(baseline)
        self.indices = indices; self.baselineSet = base
        self.selecting = !base.contains(anchorID); self.limit = limit
    }

    func selection(through id: String) -> [String]? {
        guard let end = indices[id] else { return nil }
        let crossed = anchor <= end
            ? Array(visibleIDs[anchor...end]) : Array(visibleIDs[end...anchor].reversed())
        if !selecting {
            let removed = Set(crossed)
            return baseline.filter { !removed.contains($0) }
        }
        let additions = crossed.filter { !baselineSet.contains($0) }
        let remaining = limit.map { max(0, $0 - baseline.count) } ?? additions.count
        return baseline + Array(additions.prefix(remaining))
    }
}

private enum MediaLibraryFilter: String {
    case videos, photos, all
}

private struct MediaSelectionDragFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

// 사진 격자와 선택 스트립의 터치 영역/드래그 시 레이아웃 계약을 공통화합니다.
enum MediaPickerInteraction {
    static let controlSize: CGFloat = 44

    static func isSelectionDrag(_ direction: CGPoint) -> Bool {
        abs(direction.x) > abs(direction.y)
    }

    static func selectionRect(in bounds: CGRect) -> CGRect {
        let width = min(controlSize, max(0, bounds.width))
        let height = min(controlSize, max(0, bounds.height))
        return CGRect(x: bounds.maxX - width, y: bounds.minY, width: width, height: height)
    }

    // 미리보기는 우측 상단 버튼의 전체 터치 영역을 제외한 L자 영역만 소유합니다.
    static func previewRects(in bounds: CGRect) -> [CGRect] {
        let control = selectionRect(in: bounds)
        return [
            CGRect(x: bounds.minX, y: bounds.minY,
                   width: max(0, control.minX - bounds.minX), height: control.height),
            CGRect(x: bounds.minX, y: control.maxY,
                   width: bounds.width, height: max(0, bounds.maxY - control.maxY))
        ].filter { !$0.isEmpty }
    }

    static func showsSelectionStrip(baselineCount: Int?, selectedCount: Int) -> Bool {
        (baselineCount ?? selectedCount) > 0
    }
}

private struct MediaPickerPreviewHitShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for part in MediaPickerInteraction.previewRects(in: rect) { path.addRect(part) }
        return path
    }
}

// 가로로 시작하면 격자의 선택 팬에 우선권을 부여하고, 세로 스와이프는
// 네이티브 스크롤, 탭은 서로 겹치지 않는 두 버튼에 전달합니다.
private struct MediaSelectionDragBridge: UIViewRepresentable {
    let canBegin: (CGPoint) -> Bool
    let onBegin: (CGPoint) -> Bool
    let onChange: (CGPoint) -> Void
    let onFinish: (Bool) -> Void

    final class Probe: UIView {
        var onAttach: ((Probe) -> Void)?
        override func didMoveToSuperview() { super.didMoveToSuperview(); onAttach?(self) }
        override func didMoveToWindow() { super.didMoveToWindow(); onAttach?(self) }
        override func layoutSubviews() { super.layoutSubviews(); onAttach?(self) }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var configuration: MediaSelectionDragBridge
        weak var probe: Probe?
        weak var scroll: UIScrollView?
        private var start = CGPoint.zero
        private var active = false
        private var panWasEnabled = true
        private lazy var pan: UIPanGestureRecognizer = {
            let gesture = UIPanGestureRecognizer(target: self, action: #selector(moved(_:)))
            gesture.minimumNumberOfTouches = 1; gesture.maximumNumberOfTouches = 1
            gesture.cancelsTouchesInView = true
            gesture.delegate = self
            return gesture
        }()

        init(_ configuration: MediaSelectionDragBridge) { self.configuration = configuration }

        func attach(_ probe: Probe) {
            guard probe.window != nil else { detach(); return }
            var view = probe.superview
            while let ancestor = view {
                if let scrollView = ancestor as? UIScrollView {
                    if scroll === scrollView { self.probe = probe; return }
                    detach()
                    self.probe = probe; scroll = scrollView
                    scrollView.addGestureRecognizer(pan)
                    return
                }
                view = ancestor.superview
            }
        }

        func detach() {
            finish(cancelled: true)
            scroll?.removeGestureRecognizer(pan)
            scroll = nil; probe = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let probe, let scroll, scroll.bounds.contains(touch.location(in: scroll)) else { return false }
            start = touch.location(in: probe)
            return configuration.canBegin(start)
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let scroll, probe != nil, configuration.canBegin(start) else { return false }
            let velocity = pan.velocity(in: scroll)
            let direction = velocity == .zero ? pan.translation(in: scroll) : velocity
            return MediaPickerInteraction.isSelectionDrag(direction)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // 네이티브 팬이 먼저 시작되어 오프셋이 이동하는 경쟁을 막습니다.
            // 세로 팬이면 위 방향 판정에서 실패하므로 즉시 네이티브 스크롤로 넘어갑니다.
            gestureRecognizer === pan && otherGestureRecognizer === scroll?.panGestureRecognizer
        }

        private func updateSelection(_ recognizer: UIPanGestureRecognizer, scroll: UIScrollView, probe: Probe) {
            // 선택 중 화면 가장자리에서도 자동 스크롤하지 않고, 화면 밖 항목은 건드리지 않습니다.
            guard scroll.bounds.contains(recognizer.location(in: scroll)) else { return }
            configuration.onChange(recognizer.location(in: probe))
        }

        @objc private func moved(_ recognizer: UIPanGestureRecognizer) {
            guard let scroll, let probe else { return }
            switch recognizer.state {
            case .began:
                guard configuration.canBegin(start) else { return }
                panWasEnabled = scroll.panGestureRecognizer.isEnabled
                scroll.panGestureRecognizer.isEnabled = false
                scroll.setContentOffset(scroll.contentOffset, animated: false)
                guard configuration.onBegin(start) else {
                    scroll.panGestureRecognizer.isEnabled = panWasEnabled
                    return
                }
                active = true
                updateSelection(recognizer, scroll: scroll, probe: probe)
            case .changed:
                guard active else { return }
                updateSelection(recognizer, scroll: scroll, probe: probe)
            case .ended:
                if active { updateSelection(recognizer, scroll: scroll, probe: probe) }
                finish(cancelled: false)
            case .cancelled, .failed:
                finish(cancelled: true)
            default: break
            }
        }

        private func finish(cancelled: Bool) {
            guard active else { return }
            active = false
            scroll?.panGestureRecognizer.isEnabled = panWasEnabled
            configuration.onFinish(cancelled)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> Probe {
        let view = Probe(); view.isUserInteractionEnabled = false
        let coordinator = context.coordinator
        view.onAttach = { [weak coordinator] probe in coordinator?.attach(probe) }
        return view
    }
    func updateUIView(_ uiView: Probe, context: Context) {
        context.coordinator.configuration = self
        let coordinator = context.coordinator
        DispatchQueue.main.async { [weak coordinator, weak uiView] in
            if let uiView, uiView.onAttach != nil { coordinator?.attach(uiView) }
        }
    }
    static func dismantleUIView(_ uiView: Probe, coordinator: Coordinator) {
        uiView.onAttach = nil; coordinator.detach()
    }
}

struct MediaSelectionView: View {
    @Environment(\.locale) private var frameDisplayLocale
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    var selectionCount: Int? = nil
    var layoutPreset: VideoLayoutPreset? = nil
    var layoutAspect: Double = 1
    var onLayoutSelect: (([PHAsset], VideoLayoutPreset, Double) -> Void)? = nil
    var onFilesSelect: (([URL], VideoLayoutPreset?, Double) -> Void)? = nil
    var onClose: (() -> Void)? = nil
    let onSelect: ([PHAsset]) -> Void
    @State private var chosenLayout: VideoLayoutPreset?
    @State private var splitRatio = 0.5
    private var activeLayout: VideoLayoutPreset? { chosenLayout ?? layoutPreset }
    private var requiredCount: Int? { activeLayout?.requiredMediaCount ?? selectionCount }
    @State private var authorization: PHAuthorizationStatus = .notDetermined
    @State private var assets: [PHAsset] = []
    @State private var selected: [PHAsset] = []
    @State private var filter: MediaLibraryFilter = .videos
    @State private var filePicker = false
    @State private var confirmFileSource = false
    @State private var fileError: String?
    @State private var gridFrames: [String: CGRect] = [:]
    @State private var dragSelection: MediaDragSelection?
    @State private var selectedReorderID: String?
    @State private var dragAssets: [String: PHAsset] = [:]
    @State private var dragFrames: [String: CGRect] = [:]
    @State private var lastDragID: String?
    @State private var albums: [PHAssetCollection] = []
    @State private var albumID: String? = nil
    @State private var previewAsset: MediaPreviewSelection?
    @Environment(\.scenePhase) private var scenePhase

    private var visibleAssets: [PHAsset] {
        assets.filter { filter == .all || (filter == .videos ? $0.mediaType == .video : $0.mediaType == .image) }
    }

    private func hitMedia(_ point: CGPoint) -> String? {
        let frames = dragSelection == nil ? gridFrames : dragFrames
        return frames.first(where: { $0.value.contains(point) })?.key
    }

    private func beginDragSelection(_ point: CGPoint) -> Bool {
        guard let anchor = hitMedia(point) else { return false }
        let visible = visibleAssets
        guard let session = MediaDragSelection(visibleIDs: visible.map(\.localIdentifier),
            baseline: selected.map(\.localIdentifier), anchorID: anchor, limit: requiredCount) else { return false }
        dragAssets = Dictionary((selected + visible).map { ($0.localIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        dragFrames = gridFrames
        dragSelection = session; lastDragID = nil
        updateDragSelection(point)
        return true
    }

    private func updateDragSelection(_ point: CGPoint) {
        guard let session = dragSelection, let id = hitMedia(point), id != lastDragID,
              let order = session.selection(through: id) else { return }
        lastDragID = id
        selected = order.compactMap { dragAssets[$0] }
    }

    private func finishDragSelection(cancelled: Bool) {
        if cancelled, let session = dragSelection {
            selected = session.baseline.compactMap { dragAssets[$0] }
        }
        dragSelection = nil; dragAssets = [:]; dragFrames = [:]; lastDragID = nil
    }

    private func closeSelection() {
        if let onClose { onClose() } else { dismiss() }
    }

    private func chooseFiles() {
        guard onFilesSelect != nil else { return }
        if selected.isEmpty { filePicker = true }
        else { confirmFileSource = true }
    }

    private func acceptFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty, let onFilesSelect else { return }
            if let requiredCount, urls.count != requiredCount {
                fileError = AppString.checkTheMediaCountRequiredForTheLayout.localized
                return
            }
            onFilesSelect(urls, activeLayout, splitRatio)
            closeSelection()
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError { fileError = error.localizedDescription }
        }
    }

    private func toggleSelection(_ asset: PHAsset) {
        guard dragSelection == nil else { return }
        if let index = selected.firstIndex(where: { $0.localIdentifier == asset.localIdentifier }) {
            selected.remove(at: index)
        } else if requiredCount.map({ selected.count < $0 }) ?? true { selected.append(asset) }
    }

    private func loadAssets() {
        finishDragSelection(cancelled: true)
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue) // l10n-ignore: 사진 라이브러리 조회 조건식
        let result: PHFetchResult<PHAsset>
        if let albumID, let album = albums.first(where: { $0.localIdentifier == albumID }) {
            result = PHAsset.fetchAssets(in: album, options: options)
        } else { result = PHAsset.fetchAssets(with: options) }
        var found: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in found.append(asset) }
        assets = found
    }

    private func reloadLibrary() {
        finishDragSelection(cancelled: true)
        authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard authorization == .authorized || authorization == .limited else {
            assets = []; albums = []; selected = []; return
        }
        var found: [PHAssetCollection] = []
        for type in [PHAssetCollectionType.smartAlbum, .album] {
            PHAssetCollection.fetchAssetCollections(with: type, subtype: .any, options: nil).enumerateObjects { collection, _, _ in
                if PHAsset.fetchAssets(in: collection, options: nil).count > 0 { found.append(collection) }
            }
        }
        albums = found.sorted { ($0.localizedTitle ?? "").localizedStandardCompare($1.localizedTitle ?? "") == .orderedAscending }
        if let albumID, !albums.contains(where: { $0.localIdentifier == albumID }) { self.albumID = nil }
        let valid = PHAsset.fetchAssets(withLocalIdentifiers: selected.map(\.localIdentifier), options: nil)
        var allowed = Set<String>()
        valid.enumerateObjects { asset, _, _ in allowed.insert(asset.localIdentifier) }
        selected = selected.filter { allowed.contains($0.localIdentifier) }
        loadAssets()
    }

    private var albumMenu: some View {
        Menu {
            Button { albumID = nil; loadAssets() } label: {
                Label(AppString.allMedia.localized, systemImage: albumID == nil ? "checkmark" : "photo.on.rectangle")
            }
            ForEach(albums, id: \.localIdentifier) { album in
                Button { albumID = album.localIdentifier; loadAssets() } label: {
                    Label(album.localizedTitle ?? AppString.album.localized, systemImage: albumID == album.localIdentifier ? "checkmark" : "folder")
                }
            }
        } label: {
            HStack {
                Text(verbatim: albums.first(where: { $0.localIdentifier == albumID })?.localizedTitle ?? AppString.allMedia.localized)
                    .font(.subheadline.weight(.semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption)
                Spacer()
            }.padding(.horizontal, 14).frame(minHeight: 40)
        }
    }

    private var selectedCardSide: CGFloat {
        max(92, EditorPlatformUI.sample(92))
    }

    private var showsSelectedStrip: Bool {
        MediaPickerInteraction.showsSelectionStrip(baselineCount: dragSelection?.baseline.count,
                                                   selectedCount: selected.count)
    }

    // 파일 썸네일은 표시만 하고 미리보기와 해제는 완전히 분리된 버튼으로 처리합니다.
    private func mediaPreviewTarget(_ asset: PHAsset, position: Int?) -> some View {
        Button {
            if dragSelection == nil { previewAsset = MediaPreviewSelection(asset: asset) }
        } label: {
            Color.clear
                .contentShape(MediaPickerPreviewHitShape())
        }
        .buttonStyle(.plain)
        .contentShape(MediaPickerPreviewHitShape())
        .accessibilityLabel(asset.mediaType == .video
            ? AppString.videoValue_2c2bbc.format(String(describing: asset.duration.timeLabel))
            : AppString.photos.localized)
        .accessibilityValue(position.map { AppString.selectionOrderValue.format(String(describing: $0 + 1)) }
                            ?? AppString.notSelected.localized)
        .accessibilityHint(AppString.openPreview.localized)
    }

    private func selectedStripTile(_ asset: PHAsset, index: Int) -> some View {
        MediaAssetThumbnail(asset: asset, position: nil)
            .allowsHitTesting(false).accessibilityHidden(true)
            .overlay(alignment: .topLeading) {
                Text("\(index + 1)").font(.caption.bold()).foregroundStyle(.white)
                    .frame(width: 24, height: 24).background(AppTheme.accent, in: Circle())
                    .padding(6).allowsHitTesting(false).accessibilityHidden(true)
            }
            .overlay {
                mediaPreviewTarget(asset, position: index)
            }
            .overlay(alignment: .topTrailing) {
                Button { toggleSelection(asset) } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white).frame(width: 30, height: 30)
                        .background(.black.opacity(0.8), in: Circle())
                        .frame(width: MediaPickerInteraction.controlSize, height: MediaPickerInteraction.controlSize)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(AppString.deselect.localized)
            }
            .frame(width: selectedCardSide, height: selectedCardSide)
    }

    private func selectedStripMoveButton(_ asset: PHAsset, offset: Int, icon: String, label: String, enabled: Bool) -> some View {
        Button {
            guard dragSelection == nil,
                  let index = selected.firstIndex(where: { $0.localIdentifier == asset.localIdentifier }),
                  selected.indices.contains(index + offset) else { return }
            selected.swapAt(index, index + offset)
        } label: {
            Image(systemName: icon)
                .frame(width: MediaPickerInteraction.controlSize, height: MediaPickerInteraction.controlSize)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!enabled).accessibilityLabel(label)
    }

    private var selectedStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 10) {
                ForEach(Array(selected.enumerated()), id: \.element.localIdentifier) { index, asset in
                    VStack(spacing: 4) {
                        selectedStripTile(asset, index: index)
                            .dropDestination(for: String.self) { items, _ in
                                guard dragSelection == nil, let source = items.first, source == selectedReorderID,
                                      let from = selected.firstIndex(where:{$0.localIdentifier == source}),
                                      let to = selected.firstIndex(where:{$0.localIdentifier == asset.localIdentifier}), from != to else { return false }
                                let moved = selected.remove(at:from); selected.insert(moved,at:min(to,selected.count)); selectedReorderID = nil
                                return true
                            }
                        HStack(spacing: 4) {
                            selectedStripMoveButton(asset, offset: -1, icon: "chevron.left",
                                label: AppString.moveForward.localized, enabled: index > 0)
                            Image(systemName: "line.3.horizontal").frame(width: 44,height:44).contentShape(Rectangle())
                                .onDrag { selectedReorderID = asset.localIdentifier; return NSItemProvider(object: asset.localIdentifier as NSString) }
                                .accessibilityLabel(AppString.uxReorderMedia.localized)
                            selectedStripMoveButton(asset, offset: 1, icon: "chevron.right",
                                label: AppString.moveBackward.localized, enabled: index + 1 < selected.count)
                        }.font(.caption)
                    }.frame(minWidth: 140)
                }
            }.padding(.horizontal, 12).padding(.top, 8)
        }
        // 선택 중 마지막 항목을 지워도 이 높이를 보존하여 격자가 움직이지 않게 합니다.
        .frame(height: selectedCardSide + 4 + MediaPickerInteraction.controlSize + 8)
        .allowsHitTesting(dragSelection == nil)
    }

    private var layoutChooser: some View {
        VStack(alignment:.leading,spacing:8) {
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:8) {
                    ForEach(VideoLayoutPreset.allCases.filter { $0 != .free }) { preset in
                        Button {
                            finishDragSelection(cancelled: true)
                            chosenLayout = preset; splitRatio = 0.5
                            if let count = preset.requiredMediaCount, selected.count > count {
                                selected = Array(selected.prefix(count))
                            }
                        } label: {
                            VStack(spacing:4) {
                                Image(systemName:preset.icon).font(.title3)
                                Text(FrameLocalization.text(preset.title)).font(.caption2)
                            }.frame(width:76,height:52)
                                .background(activeLayout == preset ? AppTheme.accent.opacity(0.2) : AppTheme.elevated,in:RoundedRectangle(cornerRadius:8))
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal,12)
            }
            if let preset = activeLayout {
                HStack(alignment:.center,spacing:12) {
                    GeometryReader { geo in
                        let aspect = layoutAspect.isFinite ? min(4,max(0.25,layoutAspect)) : 1
                        let w = min(geo.size.width,geo.size.height*aspect)
                        let h = w/aspect
                        ZStack(alignment:.topLeading) {
                            Rectangle().fill(Color.black)
                            if !preset.supportsSplitRatio && preset != .grid {
                                Text(AppString.mainVideo.localized).font(.caption2).foregroundStyle(.white.opacity(0.8))
                                    .frame(width:w,height:h)
                            }
                            ForEach(Array(preset.cells(splitRatio:splitRatio).enumerated()),id:\.offset) { index, cell in
                                ZStack {
                                    Rectangle().fill(AppTheme.elevated)
                                    if selected.indices.contains(index) {
                                        MediaAssetThumbnail(asset:selected[index],position:nil)
                                            .frame(width:w*cell.safeWidth,height:h*cell.safeHeight)
                                            .clipped()
                                    } else {
                                        Text("\(index+1)").font(.caption.bold()).foregroundStyle(AppTheme.secondaryText)
                                    }
                                    Rectangle().strokeBorder(AppTheme.line,lineWidth:1)
                                }.frame(width:w*cell.safeWidth,height:h*cell.safeHeight)
                                    .position(x:w*cell.center.x,y:h*cell.center.y)
                            }
                        }.frame(width:w,height:h).clipped().position(x:geo.size.width/2,y:geo.size.height/2)
                    }.frame(width:140,height:104)
                    VStack(alignment:.leading,spacing:6) {
                        Text(FrameLocalization.text(preset.title)).font(.subheadline.weight(.semibold))
                        Text(AppString.arrangeInSelectionOrderKeepMainVideoAndAudio.localized).font(.caption2).foregroundStyle(AppTheme.secondaryText)
                        if preset.supportsSplitRatio {
                            Text(AppString.splitValueValue_9d1023.format( String(describing: Int(splitRatio*100)), String(describing: 100-Int(splitRatio*100)))).font(.caption)
                            Slider(value:$splitRatio,in:0.2...0.8,step:0.05)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.padding(.horizontal,12)
            }
        }.padding(.bottom,8)
    }

    @Environment(\.horizontalSizeClass) private var mediaSizeClass
    private var columns: [GridItem] {
        if EditorPlatformUI.isDesktop {
            return [GridItem(.adaptive(minimum: 140, maximum: 210), spacing: 4)]
        }
        if mediaSizeClass == .regular {
            return [GridItem(.adaptive(minimum: 96, maximum: 154), spacing: 4)]
        }
        return Array(repeating: GridItem(.flexible(), spacing: 4), count: 4)
    }

    private func mediaSelectionBadge(_ asset: PHAsset, position: Int?) -> some View {
        Button { toggleSelection(asset) } label: {
            ZStack {
                Circle().fill(position == nil ? Color.black.opacity(0.7) : AppTheme.accent)
                if let position { Text("\(position + 1)").font(.subheadline.bold()).foregroundStyle(.white) }
                else { Circle().strokeBorder(.white, lineWidth: 2) }
            }
            .frame(width: 32, height: 32)
            .frame(width: MediaPickerInteraction.controlSize, height: MediaPickerInteraction.controlSize)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(position == nil ? AppString.select.localized : AppString.deselect.localized)
    }

    private func mediaTile(_ asset: PHAsset, position: Int?) -> some View {
        MediaAssetThumbnail(asset: asset, position: nil)
            .allowsHitTesting(false).accessibilityHidden(true)
            .overlay { mediaPreviewTarget(asset, position: position) }
            .overlay(alignment: .topTrailing) { mediaSelectionBadge(asset, position: position) }
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: MediaSelectionDragFramesKey.self,
                        value: [asset.localIdentifier: geometry.frame(in: .named("media.selection.grid"))])
                }
            }
    }

    private var mediaGrid: some View {
        let positions = Dictionary(uniqueKeysWithValues: selected.enumerated().map { ($0.element.localIdentifier, $0.offset) })
        return ScrollView {
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(visibleAssets, id: \.localIdentifier) { asset in
                    mediaTile(asset, position: positions[asset.localIdentifier])
                }
            }
            .overlay(alignment: .topLeading) {
                if !EditorPlatformUI.isDesktop {
                    MediaSelectionDragBridge(canBegin: { hitMedia($0) != nil },
                        onBegin: beginDragSelection, onChange: updateDragSelection,
                        onFinish: { cancelled in finishDragSelection(cancelled: cancelled) })
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: "media.selection.grid")
            .onPreferenceChange(MediaSelectionDragFramesKey.self) { gridFrames = $0 }
        }
    }

    private var selectionFooter: some View {
        HStack {
            Text(verbatim: requiredCount.map { AppString.selectedValueValue.format(String(describing: selected.count), String(describing: $0)) }
                 ?? AppString.valueSelected_09a3da.format(String(describing: selected.count)))
                .foregroundStyle(.secondary)
            Spacer()
            Button(AppString.addValue.format(String(describing: selected.count))) {
                let result = selected
                if let preset = activeLayout, let onLayoutSelect {
                    onLayoutSelect(result, preset, splitRatio)
                } else { onSelect(result) }
                closeSelection()
            }.buttonStyle(.borderedProminent)
                .disabled(selected.isEmpty || (requiredCount.map { selected.count != $0 } ?? false))
        }.padding(14)
    }

    @ViewBuilder
    private var photoLibraryContent: some View {
        if authorization == .authorized || authorization == .limited {
            if activeLayout != nil { layoutChooser }
            if authorization == .limited {
                Text(AppString.onlySelectedPhotosAreAccessibleChangeAccessInSettings.localized)
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
            }
            albumMenu
            if !EditorPlatformUI.isDesktop && !visibleAssets.isEmpty {
                Text(AppString.dragSelectMedia.localized)
                    .font(.caption2).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.bottom, 7)
            }
            if visibleAssets.isEmpty {
                Spacer()
                Text(AppString.noMediaToDisplay.localized).foregroundStyle(.secondary)
                Spacer()
            } else { mediaGrid }
            if showsSelectedStrip { Divider(); selectedStrip }
            selectionFooter
        } else if authorization == .notDetermined {
            Spacer(); ProgressView(); Spacer()
        } else {
            Spacer()
            Text(AppString.allowPhotoLibraryAccessToViewPhotosAndVideos.localized).multilineTextAlignment(.center).padding()
            Button(AppString.openSettings.localized) {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Spacer()
        }
    }

    private var pickerContent: some View {
        VStack(spacing: 0) {
            if onClose != nil {
                HomeCreationBackHeader(
                    title: activeLayout == nil ? AppString.selectMedia.localized : AppString.videoLayout.localized,
                    onBack: closeSelection,
                    onFiles: !EditorPlatformUI.isDesktop && onFilesSelect != nil ? { chooseFiles() } : nil)
            }
            Picker(AppString.mediaType.localized, selection: $filter) {
                Text(AppString.videos.localized).tag(MediaLibraryFilter.videos)
                Text(AppString.photos.localized).tag(MediaLibraryFilter.photos)
                Text(AppString.all.localized).tag(MediaLibraryFilter.all)
            }.pickerStyle(.segmented).padding(12)
            photoLibraryContent
        }
    }

    var body: some View {
        let _ = frameDisplayLocale
        NavigationStack {
            pickerContent
            .navigationTitle(activeLayout == nil ? AppString.selectMedia.localized : AppString.videoLayout.localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(onClose == nil ? .automatic : .hidden, for: .navigationBar)
            .toolbar {
                if onClose == nil {
                    ToolbarItem(placement: .cancellationAction) { Button(AppString.cancel.localized) { closeSelection() } }
                }
                if onClose == nil && !EditorPlatformUI.isDesktop && onFilesSelect != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button { chooseFiles() } label: {
                            Image(systemName: "ellipsis").font(.system(size: 19, weight: .semibold))
                                .frame(minWidth: 44, minHeight: 44)
                        }.accessibilityLabel(AppString.chooseFromFiles.localized)
                    }
                }
            }
            .fileImporter(isPresented: $filePicker, allowedContentTypes: [.movie, .image],
                          allowsMultipleSelection: true, onCompletion: acceptFiles)
            .confirmationDialog(AppString.replacePhotoSelectionWithFiles.localized, isPresented: $confirmFileSource, titleVisibility: .visible) {
                Button(AppString.chooseFromFiles.localized) { filePicker = true }
                Button(AppString.cancel.localized, role: .cancel) {}
            }
            .alert(AppString.somethingWentWrong.localized, isPresented: Binding(get: { fileError != nil }, set: { if !$0 { fileError = nil } })) {
                Button(AppString.ok.localized) { fileError = nil }
            } message: { Text(verbatim: fileError ?? "") }
            .onChange(of: filter) { _, _ in
                finishDragSelection(cancelled: true)
            }
            .task {
                _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                reloadLibrary()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { reloadLibrary() }
            }
            .sheet(item: $previewAsset) { request in
                MediaAssetPreviewView(asset: request.asset,
                    selected: selected.contains { $0.localIdentifier == request.asset.localIdentifier },
                    onToggle: { toggleSelection(request.asset) })
            }
        }
    }
}

private struct MediaAssetThumbnail: View {
    @Environment(\.locale) private var frameDisplayLocale
    let asset: PHAsset
    let position: Int?
    @State private var image: UIImage?
    @State private var requestID: PHImageRequestID?
    var body: some View {
        let _ = frameDisplayLocale
        GeometryReader { proxy in
            ZStack(alignment: .topTrailing) {
                Color.gray.opacity(0.25)
                if let image { Image(uiImage: image).resizable().scaledToFill().frame(width: proxy.size.width, height: proxy.size.height).clipped() }
                if asset.mediaType == .video {
                    VStack { Spacer(); HStack { Text(verbatim: asset.duration.timeLabel).font(.caption2.bold()).padding(4).background(.black.opacity(0.65)); Spacer() } }.foregroundStyle(.white)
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
        .accessibilityLabel(asset.mediaType == .video ? AppString.videoValue_2c2bbc.format( String(describing: asset.duration.timeLabel)) : AppString.photos.localized)
        .accessibilityValue(position.map { AppString.selectionOrderValue.format( String(describing: $0 + 1)) } ?? AppString.notSelected.localized)
    }
}


private struct MediaPreviewSelection: Identifiable {
    let asset: PHAsset
    var id: String { asset.localIdentifier }
}

private struct MediaAssetPreviewView: View {
    @Environment(\.locale) private var frameDisplayLocale
    @Environment(\.dismiss) private var dismiss
    let asset: PHAsset
    let onToggle: () -> Void
    let selected: Bool
    @State private var closing = false
    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var requestID: PHImageRequestID?
    @State private var generation = UUID()
    @State private var loading = true
    @State private var error: String?

    init(asset: PHAsset, selected: Bool, onToggle: @escaping () -> Void) {
        self.asset = asset; self.onToggle = onToggle
        self.selected = selected
    }

    var body: some View {
        let _ = frameDisplayLocale
        NavigationStack {
            VStack(spacing: 0) {
                EditorWorkspaceHeader(title: AppString.mediaPreview.rawValue, subtitle: asset.mediaType == .video ? asset.duration.timeLabel : AppString.photos.rawValue) {
                    EditorHeaderActionButton(.cancel, label: AppString.closePreview.rawValue) { close(select: false) }
                } trailing: {
                    Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
                }
                ZStack {
                    Color.black
                    if let player { VideoPlayer(player: player) }
                    else if let image { Image(uiImage: image).resizable().scaledToFit() }
                    if loading { ProgressView(AppString.loadingMedia.localized).tint(.white).foregroundStyle(.white) }
                    if let error {
                        VStack(spacing: 12) {
                            Text(FrameLocalization.text(error)).multilineTextAlignment(.center)
                            Button(AppString.retry.localized) { load() }.buttonStyle(.borderedProminent)
                        }.padding().foregroundStyle(.white)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                Button {
                    close(select: true)
                } label: {
                    Label(selected ? AppString.deselect.localized : AppString.select.localized, systemImage: selected ? "checkmark.circle.fill" : "circle")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.borderedProminent).padding().disabled(closing)
            }.navigationBarHidden(true)
        }
        .onAppear { if !closing { load() } }
        .onDisappear { cancel() }
    }

    private func close(select: Bool) {
        guard !closing else { return }
        closing = true
        cancel()
        if select { onToggle() }
        dismiss()
    }

    private func cancel() {
        generation = UUID()
        if let requestID { PHImageManager.default().cancelImageRequest(requestID) }
        requestID = nil; player?.pause(); player = nil
    }

    private func load() {
        cancel(); loading = true; error = nil; image = nil
        let token = generation
        if asset.mediaType == .video {
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true; options.deliveryMode = .automatic
            requestID = PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, info in
                DispatchQueue.main.async {
                    guard token == generation else { return }
                    loading = false
                    if let item {
                        let previewPlayer = AVPlayer(playerItem: item)
                        player = previewPlayer
                        previewPlayer.play()
                    }
                    else { error = (info?[PHImageErrorKey] as? Error)?.localizedDescription ?? AppString.couldNotLoadTheVideoCheckYourIcloudConnection.rawValue }
                }
            }
        } else {
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat; options.resizeMode = .exact
            requestID = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 1800, height: 1800),
                contentMode: .aspectFit, options: options) { result, info in
                DispatchQueue.main.async {
                    guard token == generation else { return }
                    if let result { image = result }
                    if info?[PHImageResultIsDegradedKey] as? Bool == true { return }
                    loading = false
                    if result == nil { error = (info?[PHImageErrorKey] as? Error)?.localizedDescription ?? AppString.couldNotLoadThePhotoCheckYourIcloudConnection.rawValue }
                }
            }
        }
    }
}
