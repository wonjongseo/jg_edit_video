import SwiftUI

struct ProjectSyncView: View {
    @EnvironmentObject private var library: ProjectLibrary
    @EnvironmentObject private var backup: ProjectBackupCoordinator
    @EnvironmentObject private var sync: ProjectSyncCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @State private var consent = false
    @State private var operation: Task<Void, Never>?
    @State private var managementSession = UUID()
    @State private var failure: String?
    @State private var selection: ProjectSyncRevision?
    @State private var restoreSelection = false
    @State private var remoteDelete: ProjectSyncRevision?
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
                state: state, failure: state == ProjectSyncStatus.failed.rawValue ? sync.projectError(project.id) : nil,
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
        Form {
            accountSection
            preferencesSection
            if sync.enabled {
                statusSection
                projectSection
                cloudSection
                conflictSection
                historySection
            } else if operation != nil {
                Section("동기화 상태") {
                    ProgressView(LocalizedStringKey(waitingForAutomaticWork
                        ? "자동 작업 종료를 기다리는 중…" : "동기화 목록 확인 중…"))
                    Button("취소", role: .cancel) { operation?.cancel() }
                }
            }
            trashSection
        }
        .navigationTitle("기기 간 동기화").navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden).background(AppTheme.background)
        .onAppear { backup.setSyncManagementSession(managementSession, active: true) }
        .onDisappear {
            operation?.cancel()
            backup.setSyncManagementSession(managementSession, active: false)
        }
        .onChange(of: scenePhase) { _, value in if value == .background { operation?.cancel() } }
        .alert("문제가 발생했습니다", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("확인", role: .cancel) { failure = nil }
        } message: { Text(failure ?? "") }
    }

    private var accountSection: some View {
        Section("기기 간 동기화") {
            Toggle("프로젝트 동기화 사용", isOn: Binding(get: { sync.enabled }, set: { value in
                if value { consent = true }
                else { start { try await sync.updateEnabled(false, backup: backup) } }
            })).disabled(locked)
            Text("선택한 프로젝트만 같은 Apple 계정의 기기에서 공유합니다. 기존 자동 백업과 별개입니다.")
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
            if backup.editing {
                Text("편집을 종료하고 홈으로 돌아가면 동기화 및 백업 작업을 실행할 수 있습니다.")
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            if !sync.enabled, let error = sync.errorMessage {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
            if sync.ledger.enabled && !sync.enabled {
                Text("Apple 계정을 확인하거나 다시 동기화에 동의하세요. 로컬 데이터는 유지됩니다.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }.confirmationDialog("프로젝트 동기화 사용", isPresented: $consent, titleVisibility: .visible) {
            Button("동기화 켜기") { start { try await sync.updateEnabled(true, backup: backup) } }
            Button("취소", role: .cancel) {}
        } message: {
            Text("동기화에 선택한 프로젝트의 미디어와 편집 정보가 본인의 iCloud에 저장됩니다. 계정 변경 시 기존 로컬 작업은 보존되고 다시 동의해야 합니다.")
        }
    }

    private func preferenceBinding<T>(_ keyPath: WritableKeyPath<ProjectSyncPreferences, T>) -> Binding<T> {
        Binding(get: { sync.preferences[keyPath: keyPath] }, set: { value in
            var preferences = sync.preferences
            preferences[keyPath: keyPath] = value
            do { try sync.updatePreferences(preferences, backup: backup) }
            catch { failure = error.localizedDescription }
        })
    }

    private var preferencesSection: some View {
        Section("동기화 방식") {
            Picker("동기화 방식", selection: preferenceBinding(\.mode)) {
                Text("자동 동기화 (권장)").tag(ProjectSyncMode.automatic)
                Text("수동 동기화").tag(ProjectSyncMode.manual)
            }.pickerStyle(.inline)
            Text(LocalizedStringKey(sync.preferences.mode == .automatic
                 ? "앱 실행 및 편집 종료 후 변경사항을 자동으로 동기화합니다."
                 : "지금 동기화 또는 다운로드를 선택한 경우에만 실행합니다."))
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
            Toggle("Wi-Fi에서만 동기화", isOn: preferenceBinding(\.wifiOnly))
            #if !targetEnvironment(macCatalyst)
            Toggle("충전 중에만 동기화", isOn: preferenceBinding(\.chargingOnly))
            #endif
            if sync.preferences.mode == .automatic {
                Toggle("프로젝트 자동 다운로드", isOn: preferenceBinding(\.autoDownload))
                Text("다른 기기의 프로젝트와 새 원본 미디어를 자동으로 다운로드합니다. 저장 공간을 사용할 수 있습니다.")
                    .font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            Text("백업 설정과 별도로 이 기기에 저장됩니다.")
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }.disabled(locked)
    }

    private var statusSection: some View {
        Section("동기화 상태") {
            if activity {
                Text(LocalizedStringKey(waitingForAutomaticWork ? "자동 작업 종료를 기다리는 중…"
                    : backup.busy ? backup.status : "동기화 확인 중…"))
                if !waitingForAutomaticWork, backup.busy, backup.totalBytes > 0 {
                    ProgressView(value: backup.progress)
                    Text("파일 준비·다운로드 진행률").font(.caption).foregroundStyle(AppTheme.secondaryText)
                }
                else { ProgressView() }
                if operation != nil { Button("취소", role: .cancel) { operation?.cancel() } }
            } else if let reason = sync.automaticWaitReason(backup) {
                Text(LocalizedStringKey(reason)).font(.caption).foregroundStyle(AppTheme.secondaryText)
            }
            if let checked = sync.lastCheckedAt {
                LabeledContent("마지막 확인") { Text(checked.formatted(date: .abbreviated, time: .shortened)) }
            }
            if let completed = sync.lastSyncedAt {
                LabeledContent("마지막 동기화") { Text(completed.formatted(date: .abbreviated, time: .shortened)) }
            }
            if let error = sync.errorMessage { Text(error).font(.caption).foregroundStyle(.orange) }
            if groups.contains(where: { !$0.complete }) {
                Text("일부 버전 관계를 아직 확인하지 못했습니다. 확인될 때까지 자동 적용하지 않습니다.")
                    .font(.caption).foregroundStyle(.orange)
            }
            Button("동기화 목록 새로고침") { perform { try await sync.refresh(backup: backup) } }.disabled(transferLocked)
            Button("지금 동기화") { perform { try await sync.syncNow(library: library, backup: backup) } }.disabled(transferLocked)
            Text("편집 중에는 프로젝트 적용과 전송을 중단합니다. iCloud에 전달한 전송은 앱을 닫아도 계속될 수 있습니다.")
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }
    }

    private var projectSection: some View {
        Section("이 기기의 프로젝트") {
            ForEach(projectRows) { row in
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(row.name, isOn: Binding(get: { sync.linked(row.id) }, set: { value in
                        // 이 설정은 로컬 ledger만 변경합니다. 현재 동기화 중에도 OFF를 받을 수 있어야 합니다.
                        do { try sync.updateLinked(row.id, value: value, backup: backup) }
                        catch { failure = error.localizedDescription }
                    })).disabled(!sync.canChangeProjectSettings)
                    HStack(spacing: 6) {
                        if row.state == ProjectSyncStatus.syncing.rawValue { ProgressView().controlSize(.mini) }
                        Text(LocalizedStringKey(row.state)).font(.caption)
                    }.foregroundStyle(row.failure != nil ? .orange : AppTheme.secondaryText)
                    if let detail = row.failure {
                        Text(detail).font(.caption).foregroundStyle(.orange)
                    }
                    if let last = sync.ledger.links[row.id]?.lastSyncedAt {
                        Text(last.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption2).foregroundStyle(AppTheme.secondaryText)
                    }
                    if row.hasRemoteUpdate {
                        Button("새 버전 다운로드") { perform {
                            _ = try await sync.open(row.id, library: library, backup: backup)
                        } }.disabled(transferLocked)
                    }
                }
            }
            Text("프로젝트별 동기화를 일시 중지하거나 다시 시작할 수 있습니다. 로컬 편집본과 iCloud 버전은 유지되며, 이미 iCloud에 전달된 전송은 계속될 수 있습니다.")
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }
    }

    private var cloudSection: some View {
        Section("다른 기기의 프로젝트") {
            ForEach(sync.cloudOnly(library: library)) { revision in
                VStack(alignment: .leading, spacing: 6) {
                    revisionLabel(revision)
                    HStack {
                        Button("다운로드") { perform { _ = try await sync.open(revision.projectID, library: library, backup: backup) } }
                            .disabled(transferLocked || !sync.uploaded.contains(revision.id))
                        if !library.projects.contains(where: { $0.id == revision.projectID }) {
                            Spacer()
                            Button("삭제", role: .destructive) { remoteDelete = revision }
                                .disabled(transferLocked || !sync.uploaded.contains(revision.id))
                        }
                    }.buttonStyle(.bordered)
                }
            }
        }.confirmationDialog("프로젝트 삭제", isPresented: Binding(get: { remoteDelete != nil }, set: { if !$0 { remoteDelete = nil } }), titleVisibility: .visible) {
            Button("삭제", role: .destructive) {
                if let selected = remoteDelete { perform { try await sync.deleteRemote(selected, library: library, backup: backup) } }
                remoteDelete = nil
            }
            Button("취소", role: .cancel) { remoteDelete = nil }
        } message: {
            Text("동기화된 기기에도 삭제가 반영됩니다. 30일 동안 휴지통에서 복원할 수 있으며 다른 기기의 미동기화 편집은 보존됩니다.")
        }
    }

    private var conflictSection: some View {
        Section("동기화 충돌") {
            ForEach(conflicts) { graph in
                VStack(alignment: .leading, spacing: 10) {
                    Text(graph.heads.first?.name ?? "").font(.headline)
                    ForEach(graph.heads) { revision in
                        VStack(alignment: .leading, spacing: 5) {
                            revisionLabel(revision)
                            Button("이 버전 선택") { selection = revision; restoreSelection = false }
                                .disabled(transferLocked || sync.paused(revision.projectID) || !sync.uploaded.contains(revision.id))
                            Button("복사본으로 가져오기") { perform { _ = try await sync.copyVersion(revision, library: library, backup: backup) } }
                                .disabled(transferLocked || !sync.uploaded.contains(revision.id))
                        }.buttonStyle(.bordered)
                    }
                }
            }
            Text("양쪽 편집본을 보존합니다. 선택하지 않은 버전은 이전 버전에서 복사본으로 가져올 수 있습니다. 미전송 로컬 수정은 먼저 동기화하세요.")
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }.confirmationDialog("동기화 버전 선택", isPresented: Binding(get: { selection != nil && !restoreSelection }, set: { if !$0 { selection = nil } }), titleVisibility: .visible) {
            Button("이 버전으로 확정") {
                if let selected = selection { perform { try await sync.resolve(selected, library: library, backup: backup) } }
                selection = nil
            }
            Button("취소", role: .cancel) { selection = nil }
        } message: {
            Text("선택한 내용을 공유 버전으로 기록합니다. 다른 버전은 삭제하지 않습니다.")
        }
    }

    private var historySection: some View {
        Section("이전 동기화 버전") {
            ForEach(groups.filter { $0.heads.count != 1 || $0.heads.first?.deleted != true || $0.heads.first?.inTrash == true }) { graph in
                if let first = graph.revisions.first {
                    DisclosureGroup(first.name) {
                        ForEach(graph.revisions.filter { !$0.deleted }) { revision in
                            VStack(alignment: .leading, spacing: 5) {
                                revisionLabel(revision)
                                Button("복사본으로 가져오기") { perform { _ = try await sync.copyVersion(revision, library: library, backup: backup) } }
                                    .disabled(transferLocked || !sync.uploaded.contains(revision.id))
                            }
                        }
                    }
                }
            }
        }
    }

    private var trashSection: some View {
        Section("동기화 휴지통 · 30일") {
            ForEach(pendingTrash) { project in
                VStack(alignment: .leading, spacing: 5) {
                    Text(project.name)
                    Button("로컬 삭제 취소") { perform { try sync.undoLocalDelete(project.id) } }.disabled(transferLocked)
                }
            }
            if sync.enabled {
                ForEach(trash) { revision in
                    VStack(alignment: .leading, spacing: 5) {
                        revisionLabel(revision)
                        Button("휴지통에서 복원") { restoreSelection = true; selection = revision }
                            .disabled(transferLocked || sync.paused(revision.projectID) || !sync.uploaded.contains(revision.id))
                    }
                }
            }
            Text("삭제는 동기화 대상 기기에 반영됩니다. 전송하지 않은 편집은 보존하며, 삭제 버전은 30일 동안 복원할 수 있습니다.")
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
            Text("동기화 버전과 공유 미디어는 충돌 및 다른 기기의 안전을 위해 별도로 유지됩니다. 백업과 동기화는 각각 iCloud 저장 공간을 사용합니다.")
                .font(.caption).foregroundStyle(AppTheme.secondaryText)
        }.confirmationDialog("휴지통에서 복원", isPresented: Binding(get: { selection != nil && restoreSelection }, set: { if !$0 { selection = nil; restoreSelection = false } }), titleVisibility: .visible) {
            Button("복원") {
                if let selected = selection { perform { try await sync.resolve(selected, restoring: true, library: library, backup: backup) } }
                selection = nil; restoreSelection = false
            }
            Button("취소", role: .cancel) { selection = nil; restoreSelection = false }
        } message: { Text("선택한 삭제 버전을 다시 공유 프로젝트로 복원합니다.") }
    }

    private func revisionLabel(_ revision: ProjectSyncRevision) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(revision.name).font(.subheadline.weight(.semibold))
            HStack {
                Text(revision.createdAt.formatted(date: .abbreviated, time: .shortened))
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: revision.bytes), countStyle: .file))
            }.font(.caption).foregroundStyle(AppTheme.secondaryText)
            HStack {
                Text(String(revision.deviceID.uuidString.prefix(8))).font(.caption.monospaced())
                if revision.deleted { Text("삭제 버전").font(.caption).foregroundStyle(.orange) }
                if !sync.uploaded.contains(revision.id) { Text("동기화 대기").font(.caption).foregroundStyle(.orange) }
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
            catch let error { failure = error.localizedDescription }
        }
    }
}


// 이름·상태가 바뀌어도 같은 프로젝트 UUID의 행을 즉시 갱신합니다.
private struct ProjectSyncRow: Identifiable, Equatable {
    let id: UUID
    let name: String
    let enabled: Bool
    let state: String
    let failure: String?
    let hasRemoteUpdate: Bool
}
