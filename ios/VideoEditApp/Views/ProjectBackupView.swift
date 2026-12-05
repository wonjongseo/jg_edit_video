import SwiftUI
import UniformTypeIdentifiers

struct ProjectBackupView: View {
    @Environment(\.locale) private var frameDisplayLocale
    @EnvironmentObject private var library: ProjectLibrary
    @EnvironmentObject private var sync: ProjectSyncCoordinator
    @EnvironmentObject private var backup: ProjectBackupCoordinator
    @AppStorage(ProjectBackupCoordinator.autoKey) private var enabled = false
    @AppStorage(ProjectBackupCoordinator.wifiKey) private var wifi = true
    @AppStorage(ProjectBackupCoordinator.chargingKey) private var charging = false
    @State private var selected: UUID?
    @State private var showConsent = false
    @State private var confirmRemoveAll = false
    @State private var pickingFile = false
    @State private var choosingFolder = false
    @State private var error: String?
    @State private var message: String?
    @State private var removing: ProjectBackupStatus?
    @State private var shareArchive: URL?
    @State private var operation: Task<Void, Never>?
    @State private var managementSession = UUID()
    let initialProjectID: UUID?
    let incomingArchive: URL?

    init(initialProjectID: UUID? = nil, incomingArchive: URL? = nil) {
        self.initialProjectID = initialProjectID; self.incomingArchive = incomingArchive
    }

    private var projects: [EditProject] { library.projects.filter { !sync.trashed($0.id) } }
    private var selectedProject: EditProject? { projects.first { $0.id == selected } }
    private var locked: Bool { backup.editing || backup.busy || sync.running || backup.foregroundOperationActive || operation != nil }
    private var waitingForAutomaticWork: Bool {
        operation != nil && (sync.runningAutomatically || backup.automaticBackupRunning || backup.automatic)
    }

    var body: some View {
        let _ = frameDisplayLocale
        Form {
            automaticSection
            statusSection
            transferSection
            restoreSection
            storageSection
        }
        .navigationTitle(FrameLocalization.text("백업 및 복원")).navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden).background(AppTheme.background)
        .onAppear {
            backup.setManagementSession(managementSession, active: true)
            if selected == nil { selected = initialProjectID ?? projects.first?.id }
        }
        .onDisappear {
            operation?.cancel()
            backup.setManagementSession(managementSession, active: false)
            if let shareArchive { try? FileManager.default.removeItem(at: shareArchive.deletingLastPathComponent()) }
            shareArchive = nil
        }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: choosingFolder ? [.folder] : [.frameProject], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                if choosingFolder, let project = selectedProject {
                    start {
                        let output = try await backup.export(project, library: library, directory: url)
                        message = FrameLocalization.text("프로젝트 파일을 저장했습니다.") + "\n" + output.lastPathComponent
                    }
                } else if !choosingFolder {
                    start {
                        _ = try await backup.restoreArchive(url, library: library)
                        message = FrameLocalization.text("프로젝트를 복원했습니다.")
                    }
                }
            case .failure(let failure): error = failure.localizedDescription
            }
        }
        .alert(FrameLocalization.text(error != nil ? "문제가 발생했습니다" : "작업 완료"), isPresented: Binding(
            get: { error != nil || message != nil },
            set: { if !$0 { error = nil; message = nil } }
        )) {
            Button(FrameLocalization.text("확인"), role: .cancel) { error = nil; message = nil }
        } message: { Text(FrameLocalization.text(error ?? message ?? "")) }
    }

    private var automaticSection: some View {
        Section(FrameLocalization.text("자동 백업")) {
            Toggle(FrameLocalization.text("자동 백업"), isOn: Binding(get: { enabled }, set: { value in
                if value { showConsent = true }
                else { backup.setAutoEnabled(false) }
            }))
            Toggle(FrameLocalization.text("Wi-Fi 우선"), isOn: $wifi)
            #if !targetEnvironment(macCatalyst)
            Toggle(FrameLocalization.text("충전 중에만 백업"), isOn: $charging)
            #endif
            LabeledContent(FrameLocalization.text("백업 이력 보관"), value: FrameLocalization.text("기기별 최근 5개"))
            Text(FrameLocalization.text("편집이 끝난 뒤 변경된 데이터만 준비합니다. iCloud의 전송 시간과 네트워크는 시스템이 관리합니다."))
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
            Text(FrameLocalization.text("iCloud 저장 공간을 사용합니다. 인터넷이 없어도 로컬 편집은 계속할 수 있습니다."))
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }
        .confirmationDialog(FrameLocalization.text("자동 백업 사용"), isPresented: $showConsent, titleVisibility: .visible) {
            Button(FrameLocalization.text("자동 백업 켜기")) { backup.setAutoEnabled(true) }
            Button(FrameLocalization.text("취소"), role: .cancel) {}
        } message: {
            Text(FrameLocalization.text("프로젝트의 영상, 사진, 오디오, 편집 정보가 본인의 iCloud에 저장됩니다. iCloud 용량 및 네트워크 상태에 따라 백업이 지연될 수 있습니다."))
        }
    }

    private var statusSection: some View {
        Section(FrameLocalization.text("백업 상태")) {
            if backup.editing {
                Text(FrameLocalization.text("편집을 종료하고 홈으로 돌아가면 동기화 및 백업 작업을 실행할 수 있습니다."))
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            Text(FrameLocalization.text(waitingForAutomaticWork ? "자동 작업 종료를 기다리는 중…" : backup.status))
            if let date = backup.lastUploaded {
                LabeledContent(FrameLocalization.text("최근 확인된 백업"), value: date.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(FrameLocalization.currentLocale)))
            }
            if backup.busy || operation != nil {
                if !waitingForAutomaticWork, backup.busy, backup.totalBytes > 0 {
                    ProgressView(value: backup.progress)
                    Text("\(formatBytes(backup.processedBytes)) / \(formatBytes(backup.totalBytes))")
                        .font(.caption.monospacedDigit()).foregroundStyle(AppTheme.secondaryText)
                } else { ProgressView() }
                if operation != nil { Button(FrameLocalization.text("취소"), role: .cancel) { operation?.cancel() } }
            }
            if let reason = backup.lastError {
                Text(FrameLocalization.text(reason)).font(.caption).foregroundStyle(.orange)
            }
            Button(FrameLocalization.text("백업 목록 새로고침")) { start { try await backup.refresh() } }.disabled(locked)
        }
    }

    private var transferSection: some View {
        Section(FrameLocalization.text("프로젝트 백업 및 이동")) {
            Picker(FrameLocalization.text("프로젝트"), selection: $selected) {
                Text(FrameLocalization.text("프로젝트 선택")).tag(nil as UUID?)
                ForEach(projects) { project in Text(verbatim: project.name).tag(Optional(project.id)) }
            }.disabled(locked)
            Button { if let project = selectedProject {
                start { try await backup.backup(project, library: library); try await backup.refresh() }
            } } label: { Label(FrameLocalization.text("지금 iCloud 백업하기"), systemImage: "icloud.and.arrow.up") }.disabled(locked || selectedProject == nil)
            Button { choosingFolder = true; pickingFile = true } label: { Label(FrameLocalization.text("프로젝트 파일 저장"), systemImage: "folder") }
                .disabled(locked || selectedProject == nil)
            Button { if let project = selectedProject {
                start {
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    do {
                        let url = try await backup.export(project, library: library, directory: folder)
                        if let prior = shareArchive { try? FileManager.default.removeItem(at: prior.deletingLastPathComponent()) }
                        shareArchive = url
                    } catch {
                        try? FileManager.default.removeItem(at: folder)
                        throw error
                    }
                }
            } } label: { Label(FrameLocalization.text("공유용 프로젝트 파일 만들기"), systemImage: "square.and.arrow.up") }
                .disabled(locked || selectedProject == nil)
            if let shareArchive {
                ShareLink(item: shareArchive) { Label(FrameLocalization.text("프로젝트 파일 공유"), systemImage: "square.and.arrow.up") }
                Button(FrameLocalization.text("임시 공유 파일 제거"), role: .destructive) {
                    try? FileManager.default.removeItem(at: shareArchive.deletingLastPathComponent())
                    self.shareArchive = nil
                }
            }
            Text(FrameLocalization.text("프로젝트 파일 저장은 선택한 폴더에 직접 기록합니다. AirDrop 공유용 파일은 기기에 임시 저장 공간이 필요합니다."))
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }
    }

    private var restoreSection: some View {
        Section(FrameLocalization.text("프로젝트 복원")) {
            if let incomingArchive {
                Button(FrameLocalization.text("받은 프로젝트 복원")) { start {
                    _ = try await backup.restoreArchive(incomingArchive, library: library)
                    message = FrameLocalization.text("프로젝트를 복원했습니다.")
                } }.disabled(locked || library.indexLoadFailed || library.indexSaveFailed)
            }
            Button { choosingFolder = false; pickingFile = true } label: { Label(FrameLocalization.text("프로젝트 파일 가져오기"), systemImage: "doc.badge.plus") }
                .disabled(locked || library.indexLoadFailed || library.indexSaveFailed)
            if backup.versions.isEmpty {
                Text(FrameLocalization.text("iCloud 백업 목록을 새로고침하세요.")).font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            ForEach(backup.versions) { version in
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: version.manifest.project.name).font(.headline)
                    HStack {
                        Text(verbatim: version.manifest.createdAt.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(FrameLocalization.currentLocale)))
                        Spacer()
                        Text(verbatim: formatBytes(version.manifest.logicalBytes))
                    }.font(.caption).foregroundStyle(AppTheme.secondaryText)
                    Text(FrameLocalization.text(version.uploaded ? "백업 완료" : "iCloud 업로드 대기"))
                        .font(.caption).foregroundStyle(version.uploaded ? AppTheme.accent : .orange)
                    HStack {
                        Button(FrameLocalization.text("복원")) { start {
                            _ = try await backup.restoreVersion(version, library: library)
                            message = FrameLocalization.text("프로젝트를 복원했습니다.")
                        } }.buttonStyle(.bordered).disabled(locked || !version.uploaded || library.indexLoadFailed || library.indexSaveFailed)
                        Spacer()
                        Button(FrameLocalization.text("백업 삭제"), role: .destructive) { removing = version }
                            .buttonStyle(.bordered).disabled(locked)
                    }
                }.padding(.vertical, 4)
            }
            Text(FrameLocalization.text("동일한 프로젝트가 있으면 별도 복사본으로 복원합니다. 기존 프로젝트는 변경하지 않습니다."))
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }
        .confirmationDialog(FrameLocalization.text("백업 삭제"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button(FrameLocalization.text("백업 삭제"), role: .destructive) {
                if let item = removing { start { try await backup.removeVersion(item) } }
                removing = nil
            }
            Button(FrameLocalization.text("취소"), role: .cancel) { removing = nil }
        } message: { Text(FrameLocalization.text("선택한 iCloud 백업 버전만 삭제합니다. 기기에 저장된 프로젝트는 유지됩니다.")) }
    }

    private var storageSection: some View {
        Section(FrameLocalization.text("백업 저장 공간 관리")) {
            LabeledContent(FrameLocalization.text("백업 버전"), value: String(backup.versions.count))
            LabeledContent(FrameLocalization.text("참조 중인 미디어 용량"), value: formatBytes(backup.referencedBytes))
            Button(FrameLocalization.text("모든 iCloud 백업 삭제"), role: .destructive) { confirmRemoveAll = true }.disabled(locked)
            Text(FrameLocalization.text("각 버전의 크기는 논리 용량입니다. 공유된 미디어 조각은 중복 저장하지 않습니다. 버전 삭제는 다른 기기의 백업을 보호하기 위해 공유 조각을 자동 삭제하지 않습니다."))
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }
        .confirmationDialog(FrameLocalization.text("모든 iCloud 백업 삭제"), isPresented: $confirmRemoveAll, titleVisibility: .visible) {
            Button(FrameLocalization.text("모든 iCloud 백업 삭제"), role: .destructive) {
                start { try await backup.removeAllCloudBackups() }
            }
            Button(FrameLocalization.text("취소"), role: .cancel) {}
        } message: {
            Text(FrameLocalization.text("모든 기기의 자동 백업을 먼저 끄세요. 이 Apple 계정의 FRAME 백업과 공유 미디어 조각을 모두 삭제합니다. 로컬 프로젝트는 유지됩니다."))
        }
    }

    private func start(_ run: @escaping @MainActor () async throws -> Void) {
        guard operation == nil else { return }
        error = nil
        operation = Task { @MainActor in
            defer { operation = nil }
            do { try await sync.performForeground(backup: backup, operation: run) }
            catch is CancellationError {}
            catch let failure { self.error = failure.localizedDescription }
        }
    }
    private func formatBytes(_ value: UInt64) -> String {
        FrameLocalization.byteCount(Int64(clamping: value), style: .file)
    }
}
