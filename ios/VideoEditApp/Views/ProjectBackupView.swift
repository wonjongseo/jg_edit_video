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
            statusSection
            automaticSection
            transferSection
            restoreSection
            storageSection
        }
        .navigationTitle(AppString.backupAndRestore.localized).navigationBarTitleDisplayMode(.inline)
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
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: choosingFolder ? [.folder] : [.frameProject, .zip], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                if choosingFolder, let project = selectedProject {
                    start {
                        let output = try await backup.export(project, library: library, directory: url)
                        message = AppString.projectFileSaved.localized + "\n" + output.lastPathComponent
                    }
                } else if !choosingFolder {
                    start {
                        _ = try await backup.restoreArchive(url, library: library)
                        message = AppString.projectRestored.localized
                    }
                }
            case .failure(let failure): error = failure.localizedDescription
            }
        }
        .alert(FrameLocalization.text(error != nil ? AppString.somethingWentWrong.rawValue : AppString.operationComplete.rawValue), isPresented: Binding(
            get: { error != nil || message != nil },
            set: { if !$0 { error = nil; message = nil } }
        )) {
            Button(AppString.ok.localized, role: .cancel) { error = nil; message = nil }
        } message: { Text(FrameLocalization.text(error ?? message ?? "")) }
    }

    private var automaticSection: some View {
        Section(AppString.automaticBackup.localized) {
            Toggle(AppString.automaticBackup.localized, isOn: Binding(get: { enabled }, set: { value in
                if value { showConsent = true }
                else { backup.setAutoEnabled(false) }
            }))
            Toggle(AppString.preferWiFi.localized, isOn: $wifi)
            #if !targetEnvironment(macCatalyst)
            Toggle(AppString.backUpOnlyWhileCharging.localized, isOn: $charging)
            #endif
            LabeledContent(AppString.backupHistoryRetention.localized, value: AppString.latest5PerDevice.localized)
            Text(AppString.onlyChangedDataIsPreparedAfterEditingTheSystemManagesIcloudT_fa53dd.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
            Text(AppString.usesYourIcloudStorageLocalEditingWorksWithoutInternet.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }
        .confirmationDialog(AppString.useAutomaticBackup.localized, isPresented: $showConsent, titleVisibility: .visible) {
            Button(AppString.enableAutomaticBackup.localized) { backup.setAutoEnabled(true) }
            Button(AppString.cancel.localized, role: .cancel) {}
        } message: {
            Text(AppString.projectVideosPhotosAudioAndEditDataAreStoredInYourIcloudBack_66876d.localized)
        }
    }

    private var statusSection: some View {
        Section(AppString.backupStatus.localized) {
            if backup.editing {
                Text(AppString.finishEditingAndReturnHomeToRunSyncAndBackupTasks.localized)
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            Text(FrameLocalization.text(waitingForAutomaticWork ? AppString.waitingForTheAutomaticTaskToFinish.rawValue : backup.status))
            if let date = backup.lastUploaded {
                LabeledContent(AppString.latestVerifiedBackup.localized, value: date.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(FrameLocalization.currentLocale)))
            }
            if backup.busy || operation != nil {
                if !waitingForAutomaticWork, backup.busy, backup.totalBytes > 0 {
                    ProgressView(value: backup.progress)
                    Text("\(formatBytes(backup.processedBytes)) / \(formatBytes(backup.totalBytes))")
                        .font(.caption.monospacedDigit()).foregroundStyle(AppTheme.secondaryText)
                } else { ProgressView() }
                if operation != nil { Button(AppString.cancel.localized, role: .cancel) { operation?.cancel() } }
            }
            if let reason = backup.lastError {
                Text(FrameLocalization.text(reason)).font(.caption).foregroundStyle(.orange)
            }
            Button(AppString.refreshBackupList.localized) { start { try await backup.refresh() } }.disabled(locked)
        }
    }

    private var transferSection: some View {
        Section(AppString.projectBackupAndTransfer.localized) {
            Picker(AppString.projects.localized, selection: $selected) {
                Text(AppString.selectProject.localized).tag(nil as UUID?)
                ForEach(projects) { project in Text(verbatim: project.name).tag(Optional(project.id)) }
            }.disabled(locked)
            Button { if let project = selectedProject {
                start { try await backup.backup(project, library: library); try await backup.refresh() }
            } } label: { Label(AppString.backUpToIcloudNow.localized, systemImage: "icloud.and.arrow.up") }.disabled(locked || selectedProject == nil)
            Button { choosingFolder = true; pickingFile = true } label: { Label(AppString.saveProjectFile.localized, systemImage: "folder") }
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
            } } label: { Label(AppString.createProjectFileForSharing.localized, systemImage: "square.and.arrow.up") }
                .disabled(locked || selectedProject == nil)
            if let shareArchive {
                ShareLink(item: shareArchive) { Label(AppString.shareProjectFile.localized, systemImage: "square.and.arrow.up") }
                Button(AppString.removeTemporarySharingFile.localized, role: .destructive) {
                    try? FileManager.default.removeItem(at: shareArchive.deletingLastPathComponent())
                    self.shareArchive = nil
                }
            }
            Text(AppString.projectFilesAreWrittenDirectlyToTheSelectedFolderAirdropShar_6b4e96.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }
    }

    private var restoreSection: some View {
        Section(AppString.restoreProject.localized) {
            if let incomingArchive {
                Button(AppString.restoreReceivedProject.localized) { start {
                    _ = try await backup.restoreArchive(incomingArchive, library: library)
                    message = AppString.projectRestored.localized
                } }.disabled(locked || library.indexLoadFailed || library.indexSaveFailed)
            }
            Button { choosingFolder = false; pickingFile = true } label: { Label(AppString.importProjectFile.localized, systemImage: "doc.badge.plus") }
                .disabled(locked || library.indexLoadFailed || library.indexSaveFailed)
            if backup.versions.isEmpty {
                Text(AppString.refreshTheIcloudBackupList.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            ForEach(backup.versions) { version in
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: version.manifest.project.name).font(.headline)
                    HStack {
                        Text(verbatim: version.manifest.createdAt.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(FrameLocalization.currentLocale)))
                        Spacer()
                        Text(verbatim: formatBytes(version.manifest.logicalBytes))
                    }.font(.caption).foregroundStyle(AppTheme.secondaryText)
                    Text(FrameLocalization.text(version.uploaded ? AppString.backupComplete.rawValue : AppString.waitingForIcloudUpload.rawValue))
                        .font(.caption).foregroundStyle(version.uploaded ? AppTheme.accent : .orange)
                    HStack {
                        Button(AppString.restore.localized) { start {
                            _ = try await backup.restoreVersion(version, library: library)
                            message = AppString.projectRestored.localized
                        } }.buttonStyle(.bordered).disabled(locked || !version.uploaded || library.indexLoadFailed || library.indexSaveFailed)
                        Spacer()
                        Button(AppString.deleteBackup.localized, role: .destructive) { removing = version }
                            .buttonStyle(.bordered).disabled(locked)
                    }
                }.padding(.vertical, 4)
            }
            Text(AppString.ifTheProjectAlreadyExistsRestoreItAsASeparateCopyExistingPro_15f131.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }
        .confirmationDialog(AppString.deleteBackup.localized, isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button(AppString.deleteBackup.localized, role: .destructive) {
                if let item = removing { start { try await backup.removeVersion(item) } }
                removing = nil
            }
            Button(AppString.cancel.localized, role: .cancel) { removing = nil }
        } message: { Text(AppString.onlyTheSelectedIcloudBackupVersionIsDeletedProjectsOnTheDevi_fa3af5.localized) }
    }

    private var storageSection: some View {
        Section(AppString.manageBackupStorage.localized) {
            LabeledContent(AppString.backupVersions.localized, value: String(backup.versions.count))
            LabeledContent(AppString.referencedMediaSize.localized, value: formatBytes(backup.referencedBytes))
            Button(AppString.deleteAllIcloudBackups.localized, role: .destructive) { confirmRemoveAll = true }.disabled(locked)
            Text(AppString.eachVersionShowsItsLogicalSizeSharedMediaChunksAreStoredOnce_907d34.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }
        .confirmationDialog(AppString.deleteAllIcloudBackups.localized, isPresented: $confirmRemoveAll, titleVisibility: .visible) {
            Button(AppString.deleteAllIcloudBackups.localized, role: .destructive) {
                start { try await backup.removeAllCloudBackups() }
            }
            Button(AppString.cancel.localized, role: .cancel) {}
        } message: {
            Text(AppString.turnOffAutomaticBackupOnAllDevicesFirstThisDeletesAllFrameBa_558fab.localized)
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
