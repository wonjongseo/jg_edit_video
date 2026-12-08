import SwiftUI

struct ProjectSyncView: View {
    @Environment(\.locale) private var frameDisplayLocale
    @EnvironmentObject private var library: ProjectLibrary
    @EnvironmentObject private var backup: ProjectBackupCoordinator
    @EnvironmentObject private var sync: ProjectSyncCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @State private var consent = false
    @State private var initialSelection = Set<UUID>()
    @State private var connectNew = false
    @State private var operation: Task<Void, Never>?
    @State private var managementSession = UUID()
    @State private var failure: String?
    @State private var selection: ProjectSyncRevision?
    @State private var selectionHeads: [ProjectSyncRevision] = []
    @State private var restoreSelection = false
    @State private var remoteDelete: ProjectSyncRevision?
    @State private var keepCopies = false
    let initialProjectID: UUID?

    init(initialProjectID: UUID? = nil) { self.initialProjectID = initialProjectID }

    private var locked: Bool {
        operation != nil || backup.foregroundOperationActive ||
            (sync.running && !sync.runningAutomatically) || (backup.busy && !backup.automatic)
    }
    private var activity: Bool { locked || sync.running || backup.busy }
    private var transferLocked: Bool { locked || backup.editing }
    private var waitingForAutomaticWork: Bool {
        operation != nil && (sync.runningAutomatically || backup.automaticBackupRunning || backup.automatic)
    }
    private var projects: [EditProject] {
        library.projects.filter { !sync.trashed($0.id) }.sorted { lhs, rhs in
            if lhs.id == initialProjectID { return rhs.id != initialProjectID }
            if rhs.id == initialProjectID { return false }
            return lhs.modifiedAt > rhs.modifiedAt
        }
    }
    private var projectRows: [ProjectSyncRow] {
        projects.map { project in
            let state = sync.stateKey(project)
            return ProjectSyncRow(id: project.id, name: project.name, enabled: sync.linked(project.id),
                state: state, failure: state == .failed ? sync.projectError(project.id) : nil,
                hasRemoteUpdate: sync.hasRemoteUpdate(project))
        }
    }
    private var groups: [ProjectSyncGraph] {
        sync.graphs.values.sorted { ($0.revisions.first?.createdAt ?? .distantPast) > ($1.revisions.first?.createdAt ?? .distantPast) }
    }
    private var conflicts: [ProjectSyncGraph] { groups.filter { $0.complete && $0.heads.count > 1 } }
    private var trash: [ProjectSyncRevision] {
        groups.compactMap { $0.complete && $0.heads.count == 1 && $0.heads.first?.inTrash == true ? $0.heads.first : nil }
    }
    private var pendingTrash: [EditProject] {
        library.projects.filter { project in
            guard let link = sync.ledger.links[project.id], link.trashDate != nil else { return false }
            return link.pendingDelete || link.pendingRevision?.deleted == true || !sync.enabled
        }
    }

    var body: some View {
        let _ = frameDisplayLocale
        Form {
            accountSection
            if sync.enabled {
                statusSection
                preferencesSection
                targetSection
                conditionsSection
                projectSection
                cloudSection
                conflictSection
                historySection
            } else if operation != nil {
                Section(AppString.syncStatus.localized) {
                    ProgressView(FrameLocalization.text(waitingForAutomaticWork
                        ? AppString.waitingForTheAutomaticTaskToFinish.rawValue : AppString.checkingSyncList.rawValue))
                    Button(AppString.cancel.localized, role: .cancel) { operation?.cancel() }
                }
            }
            trashSection
        }
        .navigationTitle(AppString.deviceSync.localized).navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden).background(AppTheme.background)
        .onAppear { backup.setSyncManagementSession(managementSession, active: true) }
        .onDisappear {
            operation?.cancel()
            backup.setSyncManagementSession(managementSession, active: false)
        }
        .onChange(of: scenePhase) { _, value in if value == .background { operation?.cancel() } }
        .alert(AppString.somethingWentWrong.localized, isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button(AppString.ok.localized, role: .cancel) { failure = nil }
        } message: { Text(FrameLocalization.text(failure ?? "")) }
    }

    private var accountSection: some View {
        Section(AppString.deviceSync.localized) {
            Toggle(AppString.enableProjectSync.localized, isOn: Binding(get: { sync.enabled }, set: { value in
                if value {
                    initialSelection = []; connectNew = sync.usesCurrentAccount && sync.preferences.connectsNewProjects
                    consent = true
                }
                else { start { try await sync.updateEnabled(false, backup: backup) } }
            })).disabled(locked)
            Text(AppString.onlySelectedProjectsAreSharedAcrossDevicesOnTheSameAppleAcco_5ee630.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
            if backup.editing {
                Text(AppString.finishEditingAndReturnHomeToRunSyncAndBackupTasks.localized)
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            if !sync.enabled, let error = sync.errorMessage {
                Text(FrameLocalization.text(error)).font(.caption).foregroundStyle(.orange)
            }
            if sync.ledger.enabled && !sync.enabled {
                Text(AppString.checkYourAppleAccountOrConsentToSyncAgainLocalDataIsPreserved.localized)
                    .font(.caption).foregroundStyle(.orange)
            }
        }.sheet(isPresented: $consent) {
            NavigationStack {
                Form {
                    Section {
                        Text(AppString.selectedProjectMediaAndEditsAreStoredInYourIcloudChangingAcc_7145af.localized)
                    }
                    if sync.needsInitialSelection {
                        Section(AppString.selectExistingProjects.localized) {
                            ForEach(projects.filter { !sync.usesCurrentAccount || sync.ledger.links[$0.id] == nil }) { project in
                                Toggle(project.name, isOn: Binding(get: { initialSelection.contains(project.id) }, set: {
                                    if $0 { initialSelection.insert(project.id) } else { initialSelection.remove(project.id) }
                                }))
                            }
                            Toggle(AppString.automaticallySyncNewProjects.localized, isOn: $connectNew)
                            Text(AppString.unselectedProjectsRemainOnThisDeviceOnly.localized).font(.caption)
                        }
                    }
                }
                .navigationTitle(AppString.enableProjectSync.localized).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(AppString.cancel.localized) { consent = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(AppString.enableSync.localized) {
                            let selected = initialSelection
                            let newValue = sync.needsInitialSelection ? connectNew : nil
                            consent = false
                            start { try await sync.updateEnabled(true, backup: backup, selected: selected, connectNew: newValue) }
                        }
                    }
                }
            }
        }
    }

    private func preferenceBinding<T>(_ keyPath: WritableKeyPath<ProjectSyncPreferences, T>) -> Binding<T> {
        Binding(get: { sync.preferences[keyPath: keyPath] }, set: { value in
            var preferences = sync.preferences
            preferences[keyPath: keyPath] = value
            do { try sync.updatePreferences(preferences, backup: backup) }
            catch { failure = syncErrorDescription(error) }
        })
    }

    private var preferencesSection: some View {
        Section(AppString.syncMode.localized) {
            VStack(alignment: .leading, spacing: 14) {
                modeRow(.automatic, title: AppString.automaticSyncRecommended.rawValue, detail: AppString.automaticallySyncChangesInBothDirectionsAfterEditing.rawValue)
                if sync.preferences.mode == .automatic {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(AppString.projectStorage.localized).font(.subheadline.weight(.semibold))
                        Picker(AppString.projectStorage.localized, selection: preferenceBinding(\.autoDownload)) {
                            Text(AppString.retrieveWhenNeededRecommended.localized).tag(false)
                            Text(AppString.keepAllSharedProjects.localized).tag(true)
                        }.pickerStyle(.inline).labelsHidden()
                        Text(FrameLocalization.text(sync.preferences.autoDownload
                            ? AppString.storeSharedProjectsOnThisDeviceInAdvanceThisUsesLocalStorage.rawValue
                            : AppString.projectsFromOtherDevicesAppearInTheListRequiredFilesAreRetri_6a30d0.rawValue))
                            .font(.caption).foregroundStyle(AppTheme.secondaryText)
                    }.padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
                        .padding(.leading, 28)
                }
                Divider()
                modeRow(.manual, title: AppString.manualSync.rawValue, detail: AppString.checkAndSyncChangesOnlyWhenYouRequestIt.rawValue)
            }
        }.disabled(locked)
    }

    private func modeRow(_ mode: ProjectSyncMode, title: String, detail: String) -> some View {
        let selected = sync.preferences.mode == mode
        return Button {
            preferenceBinding(\.mode).wrappedValue = mode
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                VStack(alignment: .leading, spacing: 4) {
                    Text(FrameLocalization.text(title)).font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.primaryText)
                    Text(FrameLocalization.text(detail)).font(.caption).foregroundStyle(AppTheme.secondaryText)
                }
                Spacer(minLength: 0)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var targetSection: some View {
        Section(AppString.projectsToSync.localized) {
            Toggle(AppString.automaticallySyncNewProjects.localized, isOn: Binding(get: { sync.preferences.connectsNewProjects }, set: {
                preferenceBinding(\.autoConnectNew).wrappedValue = $0
            }))
            Text(AppString.addNewlyCreatedProjectsToSyncExistingProjectSettingsRemainUn_432515.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }.disabled(locked)
    }

    private var conditionsSection: some View {
        Section(AppString.syncConditions.localized) {
            Toggle(AppString.syncOverWiFiOnly.localized, isOn: preferenceBinding(\.wifiOnly))
            #if !targetEnvironment(macCatalyst)
            Toggle(AppString.syncOnlyWhileCharging.localized, isOn: preferenceBinding(\.chargingOnly))
            #endif
            Text(AppString.automaticSyncPausesDuringEditingAndExport.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
            Text(AppString.savedOnThisDeviceSeparatelyFromBackupSettings.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }.disabled(locked)
    }

    private var statusSection: some View {
        Section(AppString.syncStatus.localized) {
            if activity {
                Text(FrameLocalization.text(waitingForAutomaticWork ? AppString.waitingForTheAutomaticTaskToFinish.rawValue
                    : backup.busy ? backup.status : AppString.checkingSync.rawValue))
                if !waitingForAutomaticWork, backup.busy, backup.totalBytes > 0 {
                    ProgressView(value: backup.progress)
                    Text(AppString.filePreparationAndRetrievalProgress.localized).font(.caption).foregroundStyle(AppTheme.secondaryText)
                }
                else { ProgressView() }
                if operation != nil { Button(AppString.cancel.localized, role: .cancel) { operation?.cancel() } }
            } else if let reason = sync.automaticWaitReason(backup) {
                Text(FrameLocalization.text(reason)).font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            if let checked = sync.lastCheckedAt {
                LabeledContent(AppString.lastChecked.localized) { Text(verbatim: checked.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(FrameLocalization.currentLocale))) }
            }
            if let completed = sync.lastSyncedAt {
                LabeledContent(AppString.lastSynced.localized) { Text(verbatim: completed.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(FrameLocalization.currentLocale))) }
            }
            if let error = sync.errorMessage { Text(FrameLocalization.text(error)).font(.caption).foregroundStyle(.orange) }
            if groups.contains(where: { !$0.complete }) {
                Text(AppString.someVersionRelationshipsAreNotConfirmedYetAutomaticApplicati_610251.localized)
                    .font(.caption).foregroundStyle(.orange)
            }
            Button(AppString.checkForChanges.localized) { perform { try await sync.refresh(backup: backup) } }.disabled(transferLocked)
            Button(AppString.syncNow.localized) { perform { try await sync.syncNow(library: library, backup: backup) } }.disabled(transferLocked)
            Text(AppString.projectUpdatesAndTransfersPauseWhileEditingTransfersAlreadyH_db56bd.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }
    }

    private var projectSection: some View {
        Section(AppString.manageSyncedProjects.localized) {
            ForEach(projectRows) { row in
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(row.name, isOn: Binding(get: { sync.linked(row.id) }, set: { value in
                        // 이 설정은 로컬 ledger만 변경합니다. 현재 동기화 중에도 OFF를 받을 수 있어야 합니다.
                        do { try sync.updateLinked(row.id, value: value, backup: backup) }
                        catch { failure = syncErrorDescription(error) }
                    })).disabled(!sync.canChangeProjectSettings)
                    HStack(spacing: 6) {
                        if row.state == .syncing { ProgressView().controlSize(.mini) }
                        Text(row.state.titleKey.localized).font(.caption)
                    }.foregroundStyle(row.failure != nil ? .orange : AppTheme.secondaryText)
                    if let detail = row.failure {
                        Text(FrameLocalization.text(detail)).font(.caption).foregroundStyle(.orange)
                    }
                    if let last = sync.ledger.links[row.id]?.lastSyncedAt {
                        Text(verbatim: last.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(FrameLocalization.currentLocale)))
                            .font(.caption2).foregroundStyle(AppTheme.secondaryText)
                    }
                    if row.hasRemoteUpdate {
                        Button(AppString.syncToLatestVersion.localized) { perform {
                            _ = try await sync.open(row.id, library: library, backup: backup)
                        } }.disabled(transferLocked)
                    }
                }
            }
            Text(AppString.pauseOrResumeSyncForEachProjectLocalEditsAndIcloudVersionsAr_2e30ae.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }
    }

    private var cloudSection: some View {
        Section(AppString.projectsOnOtherDevices.localized) {
            ForEach(sync.cloudOnly(library: library)) { revision in
                VStack(alignment: .leading, spacing: 6) {
                    revisionLabel(revision)
                    HStack {
                        Button(AppString.getOnThisDevice.localized) { perform { _ = try await sync.open(revision.projectID, library: library, backup: backup) } }
                            .disabled(transferLocked || !sync.uploaded.contains(revision.id))
                        if !library.projects.contains(where: { $0.id == revision.projectID }) {
                            Spacer()
                            Button(AppString.delete.localized, role: .destructive) { remoteDelete = revision }
                                .disabled(transferLocked || !sync.uploaded.contains(revision.id))
                        }
                    }.buttonStyle(.bordered)
                }
            }
        }.confirmationDialog(AppString.deleteProject.localized, isPresented: Binding(get: { remoteDelete != nil }, set: { if !$0 { remoteDelete = nil } }), titleVisibility: .visible) {
            Button(AppString.delete.localized, role: .destructive) {
                if let selected = remoteDelete { perform { try await sync.deleteRemote(selected, library: library, backup: backup) } }
                remoteDelete = nil
            }
            Button(AppString.cancel.localized, role: .cancel) { remoteDelete = nil }
        } message: {
            Text(AppString.deletionAlsoAppliesToSyncedDevicesRestoreFromTrashFor30DaysU_4b638f.localized)
        }
    }

    private var conflictSection: some View {
        Section(AppString.reviewEditVersions.localized) {
            ForEach(conflicts) { graph in
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: graph.heads.first?.name ?? "").font(.headline)
                    ForEach(graph.heads) { revision in
                        VStack(alignment: .leading, spacing: 5) {
                            revisionLabel(revision)
                            Button(AppString.chooseThisVersion.localized) { selectionHeads = graph.heads; selection = revision; restoreSelection = false; keepCopies = false }
                                .disabled(transferLocked || sync.paused(revision.projectID) || !sync.uploaded.contains(revision.id))
                            if !revision.deleted {
                                Button(AppString.keepAllEditsRecommended.localized) { selectionHeads = graph.heads; selection = revision; restoreSelection = false; keepCopies = true }
                                    .disabled(transferLocked || sync.paused(revision.projectID) || !graph.heads.allSatisfy { sync.uploaded.contains($0.id) })
                            }
                            Button(AppString.importAsCopy.localized) { perform { _ = try await sync.copyVersion(revision, library: library, backup: backup) } }
                                .disabled(transferLocked || !sync.uploaded.contains(revision.id))
                        }.buttonStyle(.bordered)
                    }
                }
            }
            Text(AppString.bothEditsArePreservedImportUnselectedVersionsAsCopiesFromHis_97af6e.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }.confirmationDialog(AppString.chooseSyncVersion.localized, isPresented: Binding(get: { selection != nil && !restoreSelection }, set: { if !$0 { selection = nil } }), titleVisibility: .visible) {
            Button(AppString.confirmThisVersion.localized) {
                if let selected = selection {
                    let copies = keepCopies
                    let heads = selectionHeads
                    perform {
                        if copies { try await sync.resolveKeepingCopies(selected, library: library, backup: backup, expectedHeads: heads) }
                        else { try await sync.resolve(selected, library: library, backup: backup, expectedHeads: heads) }
                    }
                }
                selection = nil
            }
            Button(AppString.cancel.localized, role: .cancel) { selection = nil }
        } message: {
            Text(FrameLocalization.text(keepCopies
                ? AppString.shareTheSelectedVersionAndKeepTheOtherEditsAsSeparateLocalProjects.rawValue
                : AppString.theSelectedContentBecomesTheSharedVersionOtherVersionsAreNot_3955b0.rawValue))
        }
    }

    private var historySection: some View {
        Section(AppString.previousSyncedVersions.localized) {
            ForEach(groups.filter { $0.heads.count != 1 || $0.heads.first?.deleted != true || $0.heads.first?.inTrash == true }) { graph in
                if let first = graph.revisions.first {
                    DisclosureGroup(first.name) {
                        ForEach(graph.revisions.filter { !$0.deleted }) { revision in
                            VStack(alignment: .leading, spacing: 5) {
                                revisionLabel(revision)
                                Button(AppString.importAsCopy.localized) { perform { _ = try await sync.copyVersion(revision, library: library, backup: backup) } }
                                    .disabled(transferLocked || !sync.uploaded.contains(revision.id))
                            }
                        }
                    }
                }
            }
        }
    }

    private var trashSection: some View {
        Section(AppString.syncTrash30Days.localized) {
            ForEach(pendingTrash) { project in
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: project.name)
                    Button(AppString.undoLocalDeletion.localized) { perform { try sync.undoLocalDelete(project.id) } }.disabled(transferLocked)
                }
            }
            if sync.enabled {
                ForEach(trash) { revision in
                    VStack(alignment: .leading, spacing: 5) {
                        revisionLabel(revision)
                        Button(AppString.restoreFromTrash.localized) { restoreSelection = true; selection = revision }
                            .disabled(transferLocked || sync.paused(revision.projectID) || !sync.uploaded.contains(revision.id))
                    }
                }
            }
            Text(AppString.deletionAppliesToSyncedDevicesUnsentEditsArePreservedAndDele_ec97b4.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
            Text(AppString.syncHistoryAndSharedMediaAreRetainedSeparatelyForConflictAnd_37a631.localized)
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }.confirmationDialog(AppString.restoreFromTrash.localized, isPresented: Binding(get: { selection != nil && restoreSelection }, set: { if !$0 { selection = nil; restoreSelection = false } }), titleVisibility: .visible) {
            Button(AppString.restore.localized) {
                if let selected = selection { perform { try await sync.resolve(selected, restoring: true, library: library, backup: backup) } }
                selection = nil; restoreSelection = false
            }
            Button(AppString.cancel.localized, role: .cancel) { selection = nil; restoreSelection = false }
        } message: { Text(AppString.restoreTheSelectedDeletedVersionAsASharedProject.localized) }
    }

    private func revisionLabel(_ revision: ProjectSyncRevision) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: revision.name).font(.subheadline.weight(.semibold))
            HStack {
                Text(verbatim: revision.createdAt.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(FrameLocalization.currentLocale)))
                Spacer()
                Text(FrameLocalization.byteCount(Int64(clamping: revision.bytes), style: .file))
            }.font(.caption).foregroundStyle(AppTheme.secondaryText)
            HStack {
                Text(verbatim: revision.displayDevice).font(.caption.monospaced())
                if revision.deleted { Text(AppString.deletedVersion.localized).font(.caption).foregroundStyle(.orange) }
                if !sync.uploaded.contains(revision.id) { Text(AppString.waitingToSync.localized).font(.caption).foregroundStyle(.orange) }
            }
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        start { try await sync.performForeground(backup: backup, operation: action) }
    }

    private func start(_ action: @escaping @MainActor () async throws -> Void) {
        // 확인창을 열고 기다리는 사이 자동 작업이 시작되었더라도 확인 요청을 버리지 않습니다.
        guard operation == nil else { return }
        failure = nil
        operation = Task { @MainActor in
            defer { operation = nil }
            do { try await action() }
            catch is CancellationError {}
            catch let error { failure = syncErrorDescription(error) }
        }
    }
}


// 이름·상태가 바뀌어도 같은 프로젝트 UUID의 행을 즉시 갱신합니다.
private struct ProjectSyncRow: Identifiable, Equatable {
    let id: UUID
    let name: String
    let enabled: Bool
    let state: ProjectSyncStatus
    let failure: String?
    let hasRemoteUpdate: Bool
}
