import XCTest
import Combine
import UIKit
import ImageIO
import AVFoundation
import CoreImage
@testable import VideoEditApp

final class ProjectModelTests: XCTestCase {
    func testOriginalDeletionSplitMiddleAndBoundary() throws {
        let a = EditClip(fileName: "a.mp4", sourceDuration: 3.0004, end: 3.0004)
        var b = EditClip(fileName: "b.mp4", sourceDuration: 10, end: 10)
        b.photoLibrarySource = PhotoLibraryVideoSource(localIdentifier: "asset-b", deviceIdentifier: "device")
        let c = EditClip(fileName: "c.mp4", sourceDuration: 5, end: 5)
        let left = DerivedClipEdit.slice(b, from: 0, to: 4, id: b.id)
        let right = DerivedClipEdit.slice(b, from: 4, to: 10, id: UUID())
        XCTAssertFalse(b.suppressOriginalDeletionForFragment)
        XCTAssertTrue(left.suppressOriginalDeletionForFragment)
        XCTAssertTrue(right.suppressOriginalDeletionForFragment)
        var expanded = right; expanded.start = 0; expanded.end = 10
        XCTAssertTrue(expanded.suppressOriginalDeletionForFragment)
        let decoded = try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(expanded))
        XCTAssertTrue(decoded.suppressOriginalDeletionForFragment)
        var legacy = right; legacy.splitFragment = nil
        XCTAssertTrue(legacy.suppressOriginalDeletionForFragment)
        let edited = EditProject(name: "split", clips: [a, right, c])
        let index = MainClipTimeIndex(clips: edited.clips)
        let boundary = try XCTUnwrap(index.start(of: right.id))
        XCTAssertEqual(boundary, a.duration, accuracy: 0.000001)
        XCTAssertEqual(index.clip(at: boundary)?.id, right.id)
        XCTAssertEqual(index.clip(at: boundary)?.start, 4)
        XCTAssertEqual(index.decodeBoundary(boundary, frameDuration: 1.0 / 30), boundary + 1.0 / 60, accuracy: 0.000001)
        XCTAssertEqual(index.duration, 14.0004, accuracy: 0.000001)
        let split = EditProject(name: "originals", clips: [a, left, right, c])
        XCTAssertEqual(PhotoOriginalExportPolicy.identifiers(project: split, library: [split], device: "device"), ["asset-b"])
        XCTAssertEqual(PhotoOriginalExportPolicy.identifiers(project: split, library: [split, EditProject(name: "other", clips: [b])], device: "device"), [])
        XCTAssertEqual(PhotoOriginalExportPolicy.identifiers(project: split, library: [split], device: "another-device"), [])
    }

    func testDrawingFollowsLeadingTrimAndSpeed() throws {
        let clip = EditClip(fileName: "original.mov", sourceDuration: 20, end: 20)
        let item = CanvasOverlay(text: nil, x: 0.5, y: 0.5,
            motion: [MotionPoint(time: 10, x: 0.5, y: 0.5), MotionPoint(time: 15, x: 0.7, y: 0.5)],
            visibleFrom: 10, visibleUntil: 15, drawing: DrawingDocument())
        let original = EditProject(name: "drawing", clips: [clip], overlays: [item])
        var trimmed = original
        trimmed.clips[0].start = 5
        trimmed.followDrawingFrames(from: original.clips, oldOverlays: original.overlays)
        let moved = try XCTUnwrap(trimmed.overlays?.first)
        XCTAssertEqual(moved.id, item.id)
        XCTAssertEqual(moved.visibleFrom, 5); XCTAssertEqual(moved.visibleUntil, 10)
        XCTAssertEqual(moved.motion?.map(\.time), [5,10])
        var speed = original
        speed.clips[0].speed = 2
        speed.followDrawingFrames(from: original.clips, oldOverlays: original.overlays)
        XCTAssertEqual(speed.overlays?.first?.visibleFrom, 5)
        XCTAssertEqual(speed.overlays?.first?.visibleUntil, 7.5)
    }

    func testDrawingFollowsSplitDeleteAndReorder() throws {
        let clip = EditClip(fileName: "original.mov", sourceDuration: 20, end: 20)
        let item = CanvasOverlay(text: nil, x: 0.5, y: 0.5, visibleFrom: 10, visibleUntil: 15, drawing: DrawingDocument())
        let original = EditProject(name: "drawing", clips: [clip], overlays: [item])
        var split = original
        var left = clip; left.end = 5
        var right = clip; right.id = UUID(); right.start = 5
        split.clips = [left,right]
        split.followDrawingFrames(from: original.clips, oldOverlays: original.overlays)
        XCTAssertEqual(split.overlays, original.overlays)
        var deleted = split; deleted.clips = [right]
        deleted.followDrawingFrames(from: split.clips, oldOverlays: split.overlays)
        XCTAssertEqual(deleted.overlays?.first?.visibleFrom, 5)
        var reordered = split; reordered.clips = [right,left]
        reordered.followDrawingFrames(from: split.clips, oldOverlays: split.overlays)
        XCTAssertEqual(reordered.overlays?.first?.visibleFrom, 5)
        var removed = split; removed.clips = [left]
        removed.followDrawingFrames(from: split.clips, oldOverlays: split.overlays)
        XCTAssertEqual(removed.overlays?.count, 0)
    }

    func testTranslationLineLayoutPreservesExplicitEmptyLines() {
        XCTAssertEqual(SubtitleLineLayout.lines("\n첫 줄\r\n\n둘째 줄\n"), ["", "첫 줄", "", "둘째 줄", ""])
        XCTAssertEqual(SubtitleLineLayout.singleLine("one\n\n two\r\n"), "one two")
        XCTAssertEqual(SubtitleLineLayout.lines("안녕~ ～ 〜！"), ["안녕~ ～ 〜！"])
        XCTAssertEqual(SubtitleLineLayout.singleLine("こんにちは\u{2028}〜\u{2029}！"), "こんにちは 〜 ！")
        XCTAssertEqual(SubtitleLineLayout.lines("A\u{0085}\u{000B}B"), ["A", "", "B"])
    }

    @MainActor
    func testTranslatedPunctuationFitsExplicitLines() throws {
        let source = CanvasOverlay(text: "안녕~", x: 0.5, y: 0.5, visibleFrom: 0, visibleUntil: 2)
        let translated = String(repeating: "こんにちは〜！", count: 10)
        let items = try XCTUnwrap(SubtitleTranslationPolicy.applying(original: [source], translated: [translated],
            to: [source], options: SubtitleTranslationOptions(language: "ja")))
        XCTAssertEqual(items.first, source)
        let item = try XCTUnwrap(items.last)
        XCTAssertEqual(item.text, translated)
        XCTAssertEqual(item.effectiveTextDesign.wrapping, "none")
        XCTAssertEqual(item.effectiveTextDesign.fitExplicitLines, true)
        let canvas = CGSize(width: 360, height: 640)
        let layout = OverlayArtwork.layout(for: item, in: canvas)
        XCTAssertLessThanOrEqual(layout.size.width, canvas.width)
        XCTAssertLessThan(try XCTUnwrap(layout.fontSize), 360 * 0.0688)
        var two = item; two.text = translated + "\n" + translated
        let twoLayout = OverlayArtwork.layout(for: two, in: canvas)
        XCTAssertEqual(try XCTUnwrap(twoLayout.fontSize), try XCTUnwrap(layout.fontSize), accuracy: 0.05)
        XCTAssertGreaterThan(twoLayout.size.height, layout.size.height)
        XCTAssertNotNil(OverlayArtwork.image(for: item, size: layout.size, fontSize: layout.fontSize).cgImage)
    }

    func testWorkflowOverwriteOverlayRowPreservesBothSides() throws {
        let clip = EditClip(fileName: "a.mov", sourceDuration: 20, end: 20)
        var original = CanvasOverlay(text: "A", x: 0.3, y: 0.8, visibleFrom: 10, visibleUntil: 15)
        original.motion = [MotionPoint(time: 11, x: 0.3, y: 0.8), MotionPoint(time: 14, x: 0.5, y: 0.8)]
        let incoming = CanvasOverlay(text: "B", x: 0.5, y: 0.8, visibleFrom: 12, visibleUntil: 14)
        var project = EditProject(name: "Overwrite", clips: [clip], overlays: [original, incoming])
        XCTAssertTrue(project.overwriteOverlayRow(id: incoming.id, toRow: original.id))
        let pieces = project.canvasOverlays.filter { $0.text == "A" }
        XCTAssertEqual(pieces.map { $0.interval(duration: 20) }, [10...12, 14...15])
        XCTAssertEqual(pieces.first?.id, original.id)
        XCTAssertEqual(pieces.last?.motion, original.motion)
        XCTAssertEqual(Set(project.overlayTimelineRows.values), Set([original.id]))
        XCTAssertEqual(project.canvasOverlays.last?.id, incoming.id)
    }

    func testWorkflowOverwriteStickerAndProtectedRow() throws {
        let clip = EditClip(fileName: "a.mov", sourceDuration: 20, end: 20)
        var original = CanvasOverlay(x: 0.5, y: 0.5, visibleFrom: 10, visibleUntil: 15)
        let incoming = CanvasOverlay(x: 0.5, y: 0.5, visibleFrom: 12, visibleUntil: 15)
        original.locked = true
        var project = EditProject(name: "Sticker", clips: [clip], overlays: [original, incoming])
        XCTAssertFalse(project.overwriteOverlayRow(id: incoming.id, toRow: original.id))
        XCTAssertEqual(project.canvasOverlays, [original, incoming])
        original.locked = false
        project.overlays = [original, incoming]
        XCTAssertTrue(project.overwriteOverlayRow(id: incoming.id, toRow: original.id))
        XCTAssertEqual(project.canvasOverlays.first?.visibleUntil, 12)
        XCTAssertEqual(project.overlayTimelineRows[incoming.id], original.id)
    }

    func testWorkflowOverwriteAudioRowPreservesSourceOffsets() throws {
        let clip = EditClip(fileName: "a.mov", sourceDuration: 20, end: 20)
        let original = AudioCue(file: "audioA", label: "A", start: 10, sourceStart: 2, length: 10, speed: 2, kind: "music")
        let incoming = AudioCue(file: "audioB", label: "B", start: 12, length: 2, kind: "effect")
        var project = EditProject(name: "Audio", clips: [clip], cues: [original, incoming])
        XCTAssertTrue(project.overwriteAudioRow(id: incoming.id, toRow: original.id, sourceStarts: [:], sourceEnds: ["audioA": 12, "audioB": 2]))
        let pieces = (project.cues ?? []).filter { $0.file == "audioA" }
        XCTAssertEqual(pieces.map { $0.start }, [10, 14])
        XCTAssertEqual(pieces.map { $0.sourceStart }, [2, 10])
        XCTAssertEqual(pieces.map { $0.length }, [4, 2])
        XCTAssertEqual(Set((project.cues ?? []).map { $0.laneID }), Set([original.id]))
    }

    func testWorkflowOverwritePIPRowPreservesTimelineAndPlacement() throws {
        let clip = EditClip(fileName: "a.mov", sourceDuration: 20, end: 20)
        let original = VideoLayer(clip: EditClip(fileName: "b.mov", sourceDuration: 5, end: 5), start: 10)
        let incoming = VideoLayer(clip: EditClip(fileName: "c.mov", sourceDuration: 2, end: 2), start: 12)
        var project = EditProject(name: "PIP", clips: [clip], videoLayers: [original, incoming])
        XCTAssertTrue(project.overwritePIPRow(id: incoming.id, toRow: original.id))
        let pieces = (project.videoLayers ?? []).filter { $0.clip.fileName == "b.mov" }
        XCTAssertEqual(pieces.map { $0.start }, [10, 14])
        XCTAssertEqual(pieces.map { $0.clip.duration }, [2, 1])
        XCTAssertEqual(pieces.map { $0.layoutIndex }, [0, 0])
        XCTAssertEqual(Set(project.pipTimelineRows.values), Set([original.id]))
    }

    func testWorkflowDefaultTextPositionRoundTrip() throws {
        var project = EditProject(name: "Position", clips: [])
        XCTAssertEqual(project.textPosition().y, 0.5)
        XCTAssertEqual(project.textPosition(caption: true).y, 0.85)
        project.defaultTextPosition = ProjectTextPosition(x: 0.25, y: 0.75)
        let restored = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(restored.textPosition(), project.defaultTextPosition)
        XCTAssertEqual(restored.textPosition(caption: true), restored.textPosition())
    }

    func testWorkflowStickerRowReuseAndSplit() throws {
        let clip = EditClip(fileName: "video.mov", sourceDuration: 12, end: 12)
        var project = EditProject(name: "Rows", clips: [clip])
        let first = CanvasOverlay(x: 0.5, y: 0.5, visibleFrom: 0, visibleUntil: 3)
        project.overlays = [first]
        let second = project.placingNewOverlay(CanvasOverlay(x: 0.5, y: 0.5, visibleFrom: 3, visibleUntil: 6))
        let overlapping = project.placingNewOverlay(CanvasOverlay(x: 0.5, y: 0.5, visibleFrom: 2, visibleUntil: 4))
        project.overlays = [first, second, overlapping]
        XCTAssertEqual(project.overlayTimelineRows[first.id], project.overlayTimelineRows[second.id])
        XCTAssertNotEqual(project.overlayTimelineRows[first.id], project.overlayTimelineRows[overlapping.id])
        let right = try XCTUnwrap(project.splitNonTextOverlay(id: second.id, at: 4))
        XCTAssertEqual(project.overlayTimelineRows[first.id], project.overlayTimelineRows[right.id])
        XCTAssertEqual(right.visibleFrom, 4)
        XCTAssertEqual(right.visibleUntil, 6)
    }

    func testAudioSpeechSourceOrderAndRatePolicy() {
        XCTAssertEqual(AudioEditorTab.sources.map(\.rawValue), ["music", "effects", "speech", "record", "importFile", "favorites"])
        XCTAssertEqual(AudioEditorTab.extract.addDestination, .importFile)
        XCTAssertEqual(AudioEditorTab.speech.addDestination, .speech)
        XCTAssertEqual(SpeechRatePolicy.utteranceRate(1), AVSpeechUtteranceDefaultSpeechRate, accuracy: 0.0001)
        XCTAssertEqual(SpeechRatePolicy.utteranceRate(.nan), SpeechRatePolicy.utteranceRate(1))
        XCTAssertEqual(SpeechRatePolicy.utteranceRate(0), SpeechRatePolicy.utteranceRate(0.5))
        XCTAssertEqual(SpeechRatePolicy.utteranceRate(9), SpeechRatePolicy.utteranceRate(1.5))
        XCTAssertLessThan(SpeechRatePolicy.utteranceRate(0.5), SpeechRatePolicy.utteranceRate(1.5))
    }


    func testSyncStoragePolicyPreservesLegacyPreferencesAndExplicitExclusion() throws {
        let previous = Data(#"{"mode":"automatic","wifiOnly":true,"chargingOnly":false,"autoDownload":true}"#.utf8)
        let prefs = try JSONDecoder.projectDecoder.decode(ProjectSyncPreferences.self, from: previous)
        XCTAssertTrue(prefs.autoDownload)
        XCTAssertFalse(prefs.connectsNewProjects)
        var ledger = ProjectSyncLedger()
        ledger.enabled = true; ledger.preferences = prefs
        let a = UUID(), b = UUID(), c = UUID()
        XCTAssertTrue(ledger.shouldKeepRemote(a))
        ledger.setStorageException(a, true)
        XCTAssertFalse(ledger.shouldKeepRemote(a))
        XCTAssertTrue(ledger.shouldKeepRemote(b))
        ledger.setProjectEnabled(b, value: true)
        ledger.setProjectEnabled(b, value: false)
        XCTAssertFalse(ledger.shouldKeepRemote(b))
        ledger.connectNewProject(c)
        XCTAssertFalse(ledger.projectEnabled(c))
        ledger.preferences?.autoConnectNew = true
        ledger.connectNewProject(c)
        ledger.connectNewProject(b)
        XCTAssertTrue(ledger.projectEnabled(c))
        XCTAssertFalse(ledger.projectEnabled(b))
        ledger.preferences?.mode = .manual
        XCTAssertFalse(ledger.shouldKeepRemote(c))
        let decoded = try JSONDecoder.projectDecoder.decode(ProjectSyncLedger.self, from: JSONEncoder.projectEncoder.encode(ledger))
        XCTAssertEqual(decoded.localStorageExceptions, Set([a]))
        XCTAssertTrue(decoded.syncPreferences.connectsNewProjects)
        ledger.preferences?.mode = .automatic
        ledger.setStorageException(a, false)
        XCTAssertTrue(ledger.shouldKeepRemote(a))
    }

    @MainActor
    func testSyncRemovesOnlyLocalCopyAndRestoresSameIdentity() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        let project = EditProject(name: "Shared", clips: [EditClip(fileName: "clip.mov", sourceDuration: 2, end: 2)])
        let media = library.projectFile("clip.mov", projectID: project.id)
        try FileManager.default.createDirectory(at: media.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = Data([1, 2, 3, 4])
        try bytes.write(to: media)
        XCTAssertTrue(library.save(project))
        let input = try library.backupInput(for: project.id)
        let cloud = folder.appendingPathComponent("cloud", isDirectory: true)
        let manifest = try ProjectSyncIO.stage(input, device: UUID(), previous: nil, root: cloud, progress: { _, _ in })
        try library.removeSyncedLocalCopy(input.project)
        XCTAssertTrue(library.projects.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: media.path))
        XCTAssertTrue(ProjectLibrary(documentsDirectory: folder).projects.isEmpty)
        let staging = library.backupStagingURL()
        let restored = try XCTUnwrap(ProjectSyncIO.prepare(manifest, base: nil, sources: [:],
            root: cloud, staging: staging, allowDownload: true, progress: { _, _ in }))
        XCTAssertEqual(try library.installBackup(restored).id, project.id)
        XCTAssertEqual(try Data(contentsOf: media), bytes)
    }

    func testSyncManualUploadWaitHasDeadlineAndResetsOnProgress() {
        let start = Date(timeIntervalSince1970: 1_000)
        var watch = ProjectSyncStallWatch(now: start, timeout: 120)
        XCTAssertFalse(watch.expired(now: start.addingTimeInterval(119)))
        XCTAssertTrue(watch.expired(now: start.addingTimeInterval(120)))
        watch.progress(now: start.addingTimeInterval(119))
        XCTAssertFalse(watch.expired(now: start.addingTimeInterval(120)))
        XCTAssertTrue(watch.expired(now: start.addingTimeInterval(239)))
    }

    func testSyncRevisionDiscoveryMatchesDirectoryPathAndRejectsOtherFolders() {
        let folder = URL(fileURLWithPath: "/tmp/FrameSyncV1/Revisions", isDirectory: true)
        let alternate = URL(fileURLWithPath: folder.path, isDirectory: false)
        let name = UUID().uuidString + ProjectSyncIO.suffix
        let file = folder.appendingPathComponent(name)
        XCTAssertTrue(ProjectSyncIO.isRevisionURL(file, in: folder))
        XCTAssertTrue(ProjectSyncIO.isRevisionURL(file, in: alternate))
        XCTAssertFalse(ProjectSyncIO.isRevisionURL(folder.appendingPathComponent("other.json"), in: folder))
        XCTAssertFalse(ProjectSyncIO.isRevisionURL(folder.deletingLastPathComponent().appendingPathComponent(name), in: folder))
    }

    func testSyncModeDefaultsLegacyLedgerAndPersistence() throws {
        var ledger = ProjectSyncLedger()
        ledger.enabled = true
        let id = UUID(), time = Date(timeIntervalSince1970: 1000)
        ledger.links[id] = ProjectSyncLink(lastSyncedAt: time)
        let old = try JSONEncoder.projectEncoder.encode(ledger)
        let legacy = try JSONDecoder.projectDecoder.decode(ProjectSyncLedger.self, from: old)
        XCTAssertNil(legacy.preferences)
        XCTAssertTrue(legacy.automaticEnabled)
        XCTAssertEqual(legacy.syncPreferences, ProjectSyncPreferences())
        XCTAssertTrue(legacy.syncPreferences.wifiOnly)
        XCTAssertFalse(legacy.syncPreferences.chargingOnly)
        XCTAssertFalse(legacy.syncPreferences.autoDownload)
        ledger.preferences = ProjectSyncPreferences(mode: .manual, wifiOnly: false, chargingOnly: true, autoDownload: true)
        let restored = try JSONDecoder.projectDecoder.decode(ProjectSyncLedger.self, from: JSONEncoder.projectEncoder.encode(ledger))
        XCTAssertFalse(restored.automaticEnabled)
        XCTAssertEqual(restored.syncPreferences, ledger.syncPreferences)
        XCTAssertTrue(restored.projectEnabled(id))
        XCTAssertEqual(restored.links[id]?.lastSyncedAt, time)
        ledger.enabled = false
        XCTAssertFalse(ledger.automaticEnabled)
    }

    func testSyncManagementScreenAllowsAutomaticSyncButBlocksBackupAndManualOverlap() {
        var gate = ProjectCloudForegroundGate()
        let syncScreen = UUID(), backupScreen = UUID()
        gate.setSession(syncScreen, active: true, sync: true)
        XCTAssertTrue(gate.hasPriority)
        XCTAssertFalse(gate.blocksAutomaticSync)
        gate.setSession(backupScreen, active: true)
        XCTAssertTrue(gate.blocksAutomaticSync)
        gate.setSession(backupScreen, active: false)
        XCTAssertFalse(gate.blocksAutomaticSync)
        XCTAssertTrue(gate.acquire())
        XCTAssertTrue(gate.blocksAutomaticSync)
        gate.setSession(syncScreen, active: false, sync: true)
        XCTAssertTrue(gate.blocksAutomaticSync)
        gate.release()
        XCTAssertFalse(gate.hasPriority)
    }

    func testSyncIndependentNetworkPowerPolicyAndManualMode() {
        var preferences = ProjectSyncPreferences()
        func reason(automatic: Bool = true, editing: Bool = false, connected: Bool = true, unmetered: Bool = true,
                    lowPower: Bool = false, hot: Bool = false, charging: Bool = false, supportsCharging: Bool = true) -> String? {
            preferences.waitReason(editing: editing, connected: connected, unmetered: unmetered,
                                   lowPower: lowPower, hot: hot, charging: charging,
                                   supportsCharging: supportsCharging, automatic: automatic)
        }
        XCTAssertNil(reason())
        XCTAssertEqual(reason(editing: true), AppString.waitingForEditingToFinish.rawValue)
        XCTAssertEqual(reason(connected: false), AppString.waitingForANetworkConnection.rawValue)
        XCTAssertEqual(reason(unmetered: false), AppString.waitingForWiFi.rawValue)
        XCTAssertEqual(reason(automatic: false, unmetered: false), AppString.waitingForWiFi.rawValue)
        XCTAssertEqual(reason(lowPower: true), AppString.waitingForLowPowerModeToEnd.rawValue)
        XCTAssertEqual(reason(hot: true), AppString.waitingForDeviceToCoolDown.rawValue)
        XCTAssertNil(reason(automatic: false, lowPower: true, hot: true))
        preferences.wifiOnly = false
        XCTAssertNil(reason(unmetered: false))
        preferences.chargingOnly = true
        XCTAssertEqual(reason(), AppString.waitingForCharging.rawValue)
        XCTAssertNil(reason(charging: true))
        XCTAssertNil(reason(supportsCharging: false))
    }

    func testCloudForegroundGatePreservesPriorityAcrossWindowsAndRequest() {
        var gate = ProjectCloudForegroundGate()
        let first = UUID(), second = UUID()
        XCTAssertFalse(gate.hasPriority)
        gate.setSession(first, active: true)
        gate.setSession(second, active: true)
        gate.setSession(first, active: false)
        XCTAssertTrue(gate.hasPriority)
        XCTAssertTrue(gate.acquire())
        XCTAssertFalse(gate.acquire())
        gate.setSession(second, active: false)
        XCTAssertTrue(gate.hasPriority)
        XCTAssertTrue(gate.operationActive)
        gate.release()
        XCTAssertFalse(gate.hasPriority)
        XCTAssertTrue(gate.acquire())
        gate.release()
    }

    @MainActor
    func testCloudHandoffWaitsForAutomaticSyncAndBackupToFinish() async throws {
        let states: [ProjectCloudHandoff] = [
            .decision(editing: false, syncRunning: true, syncAutomatic: true,
                      backupRunning: false, transferBusy: false, transferAutomatic: false),
            .decision(editing: false, syncRunning: false, syncAutomatic: false,
                      backupRunning: true, transferBusy: true, transferAutomatic: true),
            .decision(editing: false, syncRunning: false, syncAutomatic: false,
                      backupRunning: true, transferBusy: false, transferAutomatic: false),
            .decision(editing: false, syncRunning: false, syncAutomatic: false,
                      backupRunning: false, transferBusy: false, transferAutomatic: false)
        ]
        XCTAssertEqual(states, [.waiting, .waiting, .waiting, .ready])
        var reads = 0
        try await ProjectCloudHandoff.waitUntilReady(timeout: .seconds(5)) {
            let state = states[min(reads, states.count - 1)]
            reads += 1
            return state
        }
        XCTAssertEqual(reads, 4)
    }

    @MainActor
    func testCloudHandoffNeverInterruptsManualWorkAndCanCancelOrTimeout() async {
        XCTAssertEqual(ProjectCloudHandoff.decision(editing: true, syncRunning: false, syncAutomatic: false,
            backupRunning: false, transferBusy: false, transferAutomatic: false), .editingActive)
        XCTAssertEqual(ProjectCloudHandoff.decision(editing: false, syncRunning: true, syncAutomatic: false,
            backupRunning: false, transferBusy: false, transferAutomatic: false), .blocked)
        XCTAssertEqual(ProjectCloudHandoff.decision(editing: false, syncRunning: false, syncAutomatic: false,
            backupRunning: false, transferBusy: true, transferAutomatic: false), .blocked)
        do {
            try await ProjectCloudHandoff.waitUntilReady { .blocked }
            XCTFail("A manual operation must not be interrupted")
        } catch ProjectBackupError.busy {} catch { XCTFail(String(describing: error)) }
        do {
            try await ProjectCloudHandoff.waitUntilReady(timeout: .zero) { .waiting }
            XCTFail("A stalled handoff must time out")
        } catch ProjectBackupError.busy {} catch { XCTFail(String(describing: error)) }
        let task = Task { @MainActor in try await ProjectCloudHandoff.waitUntilReady { .waiting } }
        task.cancel()
        do {
            try await task.value
            XCTFail("A cancelled request must not start")
        } catch is CancellationError {} catch { XCTFail(String(describing: error)) }
    }

    @MainActor
    func testCloudSettingsCanChangeDuringEditingWithoutUnlockingTransfers() async throws {
        XCTAssertEqual(ProjectCloudHandoff.decision(editing: true, syncRunning: false, syncAutomatic: false,
            backupRunning: false, transferBusy: false, transferAutomatic: false, allowsEditing: true), .ready)
        XCTAssertEqual(ProjectCloudHandoff.decision(editing: true, syncRunning: true, syncAutomatic: true,
            backupRunning: false, transferBusy: false, transferAutomatic: false, allowsEditing: true), .waiting)
        XCTAssertEqual(ProjectCloudHandoff.decision(editing: true, syncRunning: false, syncAutomatic: false,
            backupRunning: false, transferBusy: true, transferAutomatic: false, allowsEditing: true), .blocked)
        do {
            try await ProjectCloudHandoff.waitUntilReady { .editingActive }
            XCTFail("Media transfer must not start during editing")
        } catch ProjectBackupError.editingActive {}
    }

    func testSyncPausePreservesPendingRevisionAndOnlyExcludesTarget() throws {
        let a = UUID(), b = UUID(), detached = UUID()
        let baseID = UUID(), contentID = UUID()
        let pending = ProjectSyncRevision(projectID: a, deviceID: UUID(), parents: [baseID],
            name: "55-minute video", bytes: 2_000_000_000, manifestID: UUID())
        let original = ProjectSyncLink(base: baseID, fingerprint: "prior", contentRevision: contentID,
            pendingRevision: pending, pendingFingerprint: "next")
        var ledger = ProjectSyncLedger()
        ledger.enabled = true
        ledger.links[a] = original
        ledger.links[b] = ProjectSyncLink(base: UUID(), fingerprint: "other")
        ledger.detached.insert(detached)
        let other = ledger.links[b]
        // 기존 형식은 paused 키가 없어도 활성 상태로 읽습니다.
        let legacy = try JSONEncoder.projectEncoder.encode(ledger)
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("\"paused\""))
        ledger = try JSONDecoder.projectDecoder.decode(ProjectSyncLedger.self, from: legacy)
        XCTAssertTrue(ledger.projectEnabled(a))
        ledger.setProjectEnabled(a, value: false)
        XCTAssertFalse(ledger.projectEnabled(a))
        XCTAssertTrue(ledger.links[a]?.isPaused == true)
        XCTAssertEqual(ledger.activeProjectIDs, [b])
        XCTAssertEqual(ledger.links[a]?.base, baseID)
        XCTAssertEqual(ledger.links[a]?.contentRevision, contentID)
        XCTAssertEqual(ledger.links[a]?.pendingRevision, pending)
        XCTAssertEqual(ledger.links[a]?.pendingFingerprint, "next")
        XCTAssertEqual(ledger.links[b], other)
        XCTAssertEqual(ledger.detached, [detached])
        // 앱 재실행 이후에도 중지/미전송 버전이 보존되어야 합니다.
        ledger = try JSONDecoder.projectDecoder.decode(ProjectSyncLedger.self, from: JSONEncoder.projectEncoder.encode(ledger))
        XCTAssertFalse(ledger.projectEnabled(a))
        XCTAssertEqual(ledger.links[a]?.pendingRevision?.id, pending.id)
        ledger.setProjectEnabled(a, value: true)
        XCTAssertTrue(ledger.projectEnabled(a))
        XCTAssertEqual(ledger.links[a], original)
        XCTAssertEqual(ledger.links[b], other)
        XCTAssertEqual(Set(ledger.activeProjectIDs), [a, b])
        ledger.setProjectEnabled(detached, value: true)
        XCTAssertTrue(ledger.projectEnabled(detached))
        XCTAssertFalse(ledger.detached.contains(detached))
    }

    func testSyncPauseInterruptsOnlyOwnedWorkAndRejectsLateCompletionAfterResume() {
        var gate = ProjectSyncWorkGate()
        let a = UUID(), b = UUID()
        gate.begin(a)
        XCTAssertTrue(gate.permits(a))
        XCTAssertFalse(gate.interrupt(b)) // B를 중지해도 A의 전송에는 영향 없음
        XCTAssertTrue(gate.permits(a))
        XCTAssertTrue(gate.interrupt(a))
        XCTAssertFalse(gate.permits(a))
        // ledger의 OFF→ON 이후에도 이전 작업의 확정 권한은 되살아나지 않습니다.
        var ledger = ProjectSyncLedger()
        ledger.setProjectEnabled(a, value: true)
        ledger.setProjectEnabled(a, value: false)
        ledger.setProjectEnabled(a, value: true)
        XCTAssertTrue(ledger.projectEnabled(a))
        XCTAssertFalse(gate.permits(a))
        gate.finish()
        gate.begin(b)
        XCTAssertTrue(gate.permits(b))
        XCTAssertFalse(gate.interrupt(a))
        XCTAssertTrue(gate.permits(b))
        gate.finish()
        gate.begin(a)
        XCTAssertTrue(gate.permits(a))
        gate.finish()
        XCTAssertNil(gate.projectID)
    }

    func testSyncStatusReflectsOnlyVerifiedWorkAndUploadObservations() {
        let project = UUID()
        var link = ProjectSyncLink()
        XCTAssertEqual(ProjectSyncStatus.preliminary(link: nil, enabled: true, working: false, upload: nil, failed: false), .notLinked)
        XCTAssertEqual(ProjectSyncStatus.preliminary(link: link, enabled: false, working: true, upload: .uploading, failed: true), .paused)
        XCTAssertEqual(ProjectSyncStatus.preliminary(link: link, enabled: true, working: true, upload: nil, failed: false), .syncing)
        XCTAssertEqual(ProjectSyncStatus.preliminary(link: link, enabled: true, working: false, upload: nil, failed: true), .failed)
        link.pendingRevision = ProjectSyncRevision(projectID: project, deviceID: UUID(), parents: [], name: "Pending", bytes: 1, manifestID: UUID())
        XCTAssertEqual(ProjectSyncStatus.preliminary(link: link, enabled: true, working: false, upload: .uploading, failed: false), .syncing)
        XCTAssertNil(ProjectSyncStatus.preliminary(link: link, enabled: true, working: false, upload: .waiting, failed: false))
        XCTAssertNil(ProjectSyncStatus.preliminary(link: link, enabled: true, working: false, upload: .uploaded, failed: false))
        link.paused = true
        XCTAssertEqual(ProjectSyncStatus.preliminary(link: link, enabled: true, working: false, upload: .uploading, failed: true), .paused)
        XCTAssertEqual(ProjectSyncUploadState.combined(.uploaded, .waiting), .waiting)
        XCTAssertEqual(ProjectSyncUploadState.combined(.waiting, .uploading), .uploading)
        XCTAssertEqual(ProjectSyncUploadState.combined(.uploaded, .uploading), .uploading)
        XCTAssertEqual(ProjectSyncUploadState.combined(.uploaded, .uploaded), .uploaded)
    }

    func testSyncResumeReusesAlreadyStagedChunksAfterInterruptedPreparation() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = folder.appendingPathComponent("a.mov"), b = folder.appendingPathComponent("b.mov")
        let firstBytes = Data([1, 2, 3]), secondBytes = Data([4, 5, 6])
        try firstBytes.write(to: a); try secondBytes.write(to: b)
        let project = EditProject(name: "Interrupted", clips: [
            EditClip(fileName: "a.mov", sourceDuration: 1, end: 1),
            EditClip(fileName: "b.mov", sourceDuration: 1, end: 1)])
        let input = ProjectBackupInput(project: project, history: EditorHistory(), cursor: 0, sources: ["a.mov": a, "b.mov": b])
        let device = UUID()
        let first = ProjectBackupChunk(hash: ProjectBackupIO.digest(firstBytes), length: firstBytes.count)
        let firstURL = ProjectBackupCloud.chunkURL(first, root: folder)
        XCTAssertThrowsError(try ProjectBackupIO.build(input, deviceID: device, consume: { chunk, data in
            try ProjectBackupCloud.write(data, to: ProjectBackupCloud.chunkURL(chunk, root: folder))
            throw CancellationError()
        })) { error in
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(try Data(contentsOf: firstURL), firstBytes)
        let stamp = Date(timeIntervalSince1970: 100_000)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: firstURL.path)
        let resumed = try ProjectSyncIO.stage(input, device: device, previous: nil, root: folder, progress: { _, _ in })
        XCTAssertEqual(resumed.files.count, 2)
        XCTAssertEqual(try Data(contentsOf: firstURL), firstBytes)
        let attributes = try FileManager.default.attributesOfItem(atPath: firstURL.path)
        XCTAssertEqual(attributes[.modificationDate] as? Date, stamp)
        let second = try XCTUnwrap(resumed.files.first { $0.name == "b.mov" }?.chunks.first)
        XCTAssertEqual(try Data(contentsOf: ProjectBackupCloud.chunkURL(second, root: folder)), secondBytes)
    }

    func testSyncConcurrentEditAndDeleteUseAncestryNotClock() throws {
        let project = UUID(), manifest = UUID(), a = UUID(), b = UUID()
        let root = ProjectSyncRevision(projectID: project, deviceID: a, parents: [], name: "Original", bytes: 1, manifestID: manifest)
        let edit = ProjectSyncRevision(projectID: project, deviceID: b, parents: [root.id], name: "Edited", bytes: 1, manifestID: UUID(),
            createdAt: Date(timeIntervalSince1970: 100))
        let deletion = ProjectSyncRevision(projectID: project, deviceID: a, parents: [root.id], name: root.name, bytes: 1,
            manifestID: manifest, deleted: true, createdAt: .now)
        let conflict = ProjectSyncGraph([deletion, edit, root])
        XCTAssertTrue(conflict.complete)
        XCTAssertEqual(Set(conflict.heads.map(\.id)), Set([edit.id, deletion.id]))
        XCTAssertTrue(conflict.descends(edit.id, from: root.id))
        XCTAssertFalse(conflict.descends(deletion.id, from: edit.id))
        let merge = ProjectSyncRevision(projectID: project, deviceID: a, parents: [edit.id, deletion.id],
            name: edit.name, bytes: edit.bytes, manifestID: edit.manifestID)
        let resolved = ProjectSyncGraph([root, edit, deletion, merge])
        XCTAssertEqual(resolved.heads.map(\.id), [merge.id])
        XCTAssertEqual(resolved.revisions.count, 4)
        XCTAssertTrue(resolved.descends(merge.id, from: deletion.id))
        XCTAssertTrue(resolved.descends(merge.id, from: edit.id))
    }

    func testSyncInvalidGraphNeverSelectsAHead() {
        let project = UUID(), other = UUID(), a = UUID(), b = UUID(), device = UUID(), manifest = UUID()
        func record(_ id: UUID, _ parents: [UUID], projectID: UUID? = nil) -> ProjectSyncRevision {
            ProjectSyncRevision(id: id, projectID: projectID ?? project, deviceID: device, parents: parents, name: "Revision", bytes: 10, manifestID: manifest)
        }
        XCTAssertFalse(ProjectSyncGraph([record(a, [b])]).complete)
        XCTAssertTrue(ProjectSyncGraph([record(a, [b])]).heads.isEmpty)
        XCTAssertFalse(ProjectSyncGraph([record(a, [b]), record(b, [a])]).complete)
        XCTAssertFalse(ProjectSyncGraph([record(a, []), record(b, [a], projectID: other)]).complete)
        XCTAssertFalse(ProjectSyncGraph([record(a, []), record(a, [])]).complete)
        XCTAssertEqual(ProjectSyncGraph([record(a, []), record(b, [a])]).heads.map(\.id), [b])
    }

    func testSyncHeaderReplayAndTrashExpiry() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = ProjectSyncRevision(projectID: UUID(), deviceID: UUID(), parents: [], name: "Name", bytes: 1, manifestID: UUID())
        try ProjectSyncIO.writeRevision(root, root: folder)
        try ProjectSyncIO.writeRevision(root, root: folder)
        XCTAssertEqual(try ProjectSyncIO.readRevision(ProjectSyncIO.recordURL(root.id, root: folder)), root)
        let different = ProjectSyncRevision(id: root.id, projectID: root.projectID, deviceID: root.deviceID,
            parents: [], name: "Other", bytes: 1, manifestID: root.manifestID)
        XCTAssertThrowsError(try ProjectSyncIO.writeRevision(different, root: folder))
        let old = ProjectSyncRevision(projectID: root.projectID, deviceID: root.deviceID, parents: [root.id],
            name: root.name, bytes: root.bytes, manifestID: root.manifestID, deleted: true,
            createdAt: .now.addingTimeInterval(-31 * 86_400))
        XCTAssertFalse(old.inTrash)
        let recent = ProjectSyncRevision(projectID: root.projectID, deviceID: root.deviceID, parents: [root.id],
            name: root.name, bytes: root.bytes, manifestID: root.manifestID, deleted: true)
        XCTAssertTrue(recent.inTrash)
    }

    @MainActor
    func testSyncMetadataUpdateReusesLocalFilesAndPreservesProjectIdentity() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        let project = EditProject(name: "Before", clips: [EditClip(fileName: "clip.mov", sourceDuration: 2, end: 2)])
        let media = library.projectFile("clip.mov", projectID: project.id)
        try FileManager.default.createDirectory(at: media.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = Data(repeating: 32, count: 1024)
        try bytes.write(to: media)
        XCTAssertTrue(library.save(project))
        let original = try library.backupInput(for: project.id)
        let originalFingerprint = try ProjectSyncIO.fingerprint(original)
        let base = try ProjectBackupIO.build(original, deviceID: UUID(), consume: { _, _ in })
        var updated = original.project; updated.name = "Remote title"
        let next = ProjectBackupInput(project: updated, history: original.history, cursor: 1, sources: original.sources)
        XCTAssertNotEqual(originalFingerprint, try ProjectSyncIO.fingerprint(next))
        let manifest = try ProjectBackupIO.build(next, deviceID: UUID(), consume: { _, _ in })
        let staged = library.backupStagingURL()
        let prepared = try XCTUnwrap(ProjectSyncIO.prepare(manifest, base: base, sources: original.sources,
            root: folder, staging: staged, allowDownload: false, progress: { _, _ in }))
        let installed = try library.installSyncUpdate(prepared)
        XCTAssertEqual(installed.id, project.id)
        XCTAssertEqual(library.projects.count, 1)
        XCTAssertEqual(library.projects.first?.name, "Remote title")
        XCTAssertEqual(try Data(contentsOf: media), bytes)
        XCTAssertEqual(library.editorCursor(for: installed), 1)
        XCTAssertEqual(ProjectLibrary(documentsDirectory: folder).projects.first?.name, "Remote title")
    }

    @MainActor
    func testSyncDownloadsOnlyChangedMediaAndRejectsCorruption() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = folder.appendingPathComponent("a.mov"), b = folder.appendingPathComponent("b.mov")
        try Data([1, 2, 3]).write(to: a); try Data([4, 5, 6]).write(to: b)
        let project = EditProject(name: "Original", clips: [EditClip(fileName: "a.mov", sourceDuration: 1, end: 1)])
        let device = UUID()
        let base = try ProjectBackupCloud.stage(ProjectBackupInput(project: project, history: EditorHistory(), cursor: 0, sources: ["a.mov": a]),
            deviceID: device, previous: nil, root: folder, progress: { _, _ in })
        var updated = project
        updated.clips.append(EditClip(fileName: "b.mov", sourceDuration: 1, end: 1))
        let manifest = try ProjectBackupCloud.stage(ProjectBackupInput(project: updated, history: EditorHistory(), cursor: 0, sources: ["a.mov": a, "b.mov": b]),
            deviceID: device, previous: base, root: folder, progress: { _, _ in })
        let staging = folder.appendingPathComponent("staging")
        XCTAssertNil(try ProjectSyncIO.prepare(manifest, base: base, sources: ["a.mov": a], root: folder,
            staging: staging, allowDownload: false, progress: { _, _ in }))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path))
        var downloaded: UInt64 = 0
        _ = try XCTUnwrap(ProjectSyncIO.prepare(manifest, base: base, sources: ["a.mov": a], root: folder,
            staging: staging, allowDownload: true, progress: { done, _ in downloaded = done }))
        XCTAssertEqual(downloaded, 3)
        XCTAssertEqual(try Data(contentsOf: staging.appendingPathComponent("a.mov")), Data([1, 2, 3]))
        XCTAssertEqual(try Data(contentsOf: staging.appendingPathComponent("b.mov")), Data([4, 5, 6]))
        try FileManager.default.removeItem(at: staging)
        let bad = try XCTUnwrap(manifest.files.first { $0.name == "b.mov" }?.chunks.first)
        try Data([9, 9, 9]).write(to: ProjectBackupCloud.chunkURL(bad, root: folder))
        XCTAssertThrowsError(try ProjectSyncIO.prepare(manifest, base: base, sources: ["a.mov": a], root: folder,
            staging: staging, allowDownload: true, progress: { _, _ in }))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path))
        XCTAssertEqual(try Data(contentsOf: a), Data([1, 2, 3]))
    }

    @MainActor
    func testSyncInterruptedReplacementJournalRecoversOriginal() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        let project = EditProject(name: "Prior", clips: [EditClip(fileName: "clip.mov", sourceDuration: 2, end: 2)])
        let media = library.projectFile("clip.mov", projectID: project.id)
        let projectFolder = media.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: projectFolder, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: media)
        XCTAssertTrue(library.save(project))
        let source = try XCTUnwrap(library.projects.first)
        let journal = projectFolder.deletingLastPathComponent().appendingPathComponent(".sync-journal-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: false)
        try JSONEncoder.projectEncoder.encode(source).write(to: journal.appendingPathComponent("project.json"))
        try FileManager.default.moveItem(at: projectFolder, to: journal.appendingPathComponent("media"))
        try FileManager.default.createDirectory(at: projectFolder, withIntermediateDirectories: true)
        try Data([9, 9, 9]).write(to: media)
        let reopened = ProjectLibrary(documentsDirectory: folder)
        XCTAssertEqual(reopened.projects.first?.name, "Prior")
        XCTAssertEqual(try Data(contentsOf: media), Data([1, 2, 3]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
    }

    @MainActor
    func testAndroidZIPRestoresVideoHistoryAndRejectsUnsupportedEdits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = root.appendingPathComponent("Android.zip")
        let staging = root.appendingPathComponent(".restore-android")
        // Android ZIP v2 스키마와 압축된 두 엔트리를 사용하는 검증 파일입니다.
        let supported = try XCTUnwrap(Data(base64Encoded: """
            UEsDBBQACAAIANEOm10AAAAAAAAAAAAAAAAMAAAAcHJvamVjdC5qc29uxVHJTgMxDP2Vas5M1VYtlN4qcUFCIHHg
            UvVgEk8bmCxykhFV1X8n9iyfAD5YeV7ei+1r1XiykKrdrGoILNaB/BeqVH+C+s6huptVHVI03pWSVUFDvqBrZTT3
            rQarxa3ZbUc4GvNEdUYLHxPbssRckWSOvdPkjZ6hNolrVWtCLInDKLIcrBa3Zrcd4Wjc2JgWXwfS6DMpnFvfiXwC
            SoMsOiZdczQg6mG0vv4pE6T+h5sShBAQCJxCGTn42D/Ip7FsceMt+TaLLPNbQ+SpgAbaiJw28dnCCafQkYcE10F8
            ZxoZ8X73yB9NVFYfRQRiNCdn0SXBt36MhBPypJF1DkdGCX/SWzlXCxdZHotA1kIvoDMa/Qtcyg2mprOJydNF9LLT
            vt/6nxxg858HkBMQ9gPLJlSmKE2L+cPm9gtQSwcIQMNIlToBAAAbAwAAUEsDBBQACAAIANEOm10AAAAAAAAAAAAA
            AAAQAAAAbWVkaWEvc291cmNlLm1vdmNkYmYBAFBLBwjN+zy2BgAAAAQAAABQSwECFAMUAAgACADRDptdQMNIlToB
            AAAbAwAADAAAAAAAAAAAAAAAgAEAAAAAcHJvamVjdC5qc29uUEsBAhQDFAAIAAgA0Q6bXc37PLYGAAAABAAAABAA
            AAAAAAAAAAAAAIABdAEAAG1lZGlhL3NvdXJjZS5tb3ZQSwUGAAAAAAIAAgB4AAAAuAEAAAAA
            """, options: .ignoreUnknownCharacters))
        let unsupported = try XCTUnwrap(Data(base64Encoded: """
            UEsDBBQACAAIANEOm10AAAAAAAAAAAAAAAAMAAAAcHJvamVjdC5qc29uxVFNT8MwDP0rVc902qYOxm5IXBAIJA5c
            ph1M4m6B5kNOUjFN++/EadqfAD5YeY79nj8udWdJQ6h3Vd0RaGwc2S8UofkE8R1dfVPVA5JX1qSUdULlP6FLrSTX
            rYs12bXsthOcjHm8OKGGj5ltlWImSTLHg5FklaxQqsC5olfOp4/9JLIq1mTXsttOcDIu7FSPr4XU20gCF9oOWT4A
            hSKLhklbjjpEWUYb8x8jQRg73KQgOIdAYATmkZ3144NsmNKWV96S7WOWZX6tiCwl0EHvkb+Vf9JwxDl04CHBDODf
            mSaPeLu750YDpdX7LALeq6PRaELG13GMgDOyJJF19gdGAX/CWzpXD+eyPI4w9zOiq1J7WReizIp7BoOSaF/gnM4y
            85yUD5bOuYVopB25/uQmm/+8Sd4O4Thw3oSI5HPRcnG3uf4CUEsHCKRUy5lEAQAALgMAAFBLAwQUAAgACADRDptd
            AAAAAAAAAAAAAAAAEAAAAG1lZGlhL3NvdXJjZS5tb3ZjZGJmAQBQSwcIzfs8tgYAAAAEAAAAUEsBAhQDFAAIAAgA
            0Q6bXaRUy5lEAQAALgMAAAwAAAAAAAAAAAAAAIABAAAAAHByb2plY3QuanNvblBLAQIUAxQACAAIANEOm13N+zy2
            BgAAAAQAAAAQAAAAAAAAAAAAAACAAX4BAABtZWRpYS9zb3VyY2UubW92UEsFBgAAAAACAAIAeAAAAMIBAAAAAA==
            """, options: .ignoreUnknownCharacters))
        try supported.write(to: archive)
        let restored = try ProjectBackupIO.restoreArchive(archive, staging: staging) { _, _ in }
        XCTAssertEqual(restored.manifest.project.name, "Android edit")
        XCTAssertEqual(restored.manifest.project.duration, 1.5)
        XCTAssertEqual(restored.manifest.history.undo.first?.clips.first?.end, 5)
        XCTAssertEqual(restored.manifest.cursor, 0.75)
        XCTAssertEqual(try Data(contentsOf: staging.appendingPathComponent("source.mov")), Data([1, 2, 3, 4]))

        let input = ProjectBackupInput(project: restored.manifest.project, history: restored.manifest.history,
            cursor: restored.manifest.cursor, sources: ["source.mov": staging.appendingPathComponent("source.mov")])
        let native = try ProjectBackupIO.export(input, to: root, deviceID: UUID()) { _, _ in }
        let reopened = try ProjectBackupIO.restoreArchive(native, staging: root.appendingPathComponent(".restore-native")) { _, _ in }
        XCTAssertEqual(reopened.manifest.project, restored.manifest.project)
        XCTAssertEqual(reopened.manifest.history, restored.manifest.history)

        let rejected = root.appendingPathComponent(".restore-rejected")
        try unsupported.write(to: archive)
        XCTAssertThrowsError(try ProjectBackupIO.restoreArchive(archive, staging: rejected) { _, _ in })
        XCTAssertFalse(FileManager.default.fileExists(atPath: rejected.path))
        var damaged = supported
        damaged[45] ^= 0xff
        try damaged.write(to: archive)
        XCTAssertThrowsError(try ProjectBackupIO.restoreArchive(archive, staging: rejected) { _, _ in })
        XCTAssertFalse(FileManager.default.fileExists(atPath: rejected.path))
    }

    func testAndroidZIP64RestoresIndependentAudio() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        // 작은 파일에 ZIP64 디렉터리와 64비트 엔트리를 강제한 검증 파일입니다.
        let data = try XCTUnwrap(Data(base64Encoded: """
            UEsDBC0ACAAIAHkQm10AAAAA//////////8MABQAcHJvamVjdC5qc29uAQAQAAAAAAAAAAAAAAAAAAAAAACNUsFO
            wzAM/ZUpZ1pto2XTbkhwmJAACWkH0A6hcbdAm1ROUjRN/XfiNCkT4oAPVp5jPz87ObNaY8st28xYjbyFrEP9AZXN
            3nn16Tp2NWM9oJFa+ZSlR/HeozOTguqW0bLgCnLrBJMRj6mO0PLdxLbwMeVbEsetEqilmL1un28KSq4a2Rl/85a6
            LKJlwRXk1gkmo8JaNvAYWY12WEHe6j70txxJ99yfQRFpQdEOQEQ1Y/6dQ25HiaUPSrNt+YH4at4YGPY+xp2Q+lLd
            dbQsuILcOsFkv9X1WnpxXzyIS4vYUZD9peVH4EsaJF8syyl6H0aa5+tVeTlsPqZcTNnrxoVmPpckcQFbNdJF+OTs
            hINKjyw68PDApXqAU3waKyNRGa8CKIZ92JJF/4dM+CncGHlQLSg74n/taxMXvZmzYRzJQignpFEAkoopZz9Q/CiN
            1XgKXZwS4ZVIDEI8U1Ll0GgMYlfl8A1QSwcIHEk6WGUBAAAAAAAABQMAAAAAAABQSwMEFAAIAAgAeRCbXQAAAAAA
            AAAAAAAAABAAAABtZWRpYS9zb3VyY2UubW92Y2RiZgEAUEsHCM37PLYGAAAABAAAAFBLAwQtAAgACAB5EJtdAAAA
            AP//////////DwAUAG1lZGlhL3ZvaWNlLndhdgEAEAAAAAAAAAAAAAAAAAAAAAAA7cixDUAAAETRYwIbMIlQkGgV
            1BLR6QxgGINij/d+c7l5GsenTdZ+GY7zaqokxVdXJ/f3l6myb9f2bwAAAAAAAAAAAAAAAAAAAPi9UEsHCFV4+XNL
            AAAAAAAAAKw+AAAAAAAAUEsBAi0DLQAIAAgAeRCbXRxJOlj//////////wwAFAAAAAAAAAAAAIABAAAAAHByb2pl
            Y3QuanNvbgEAEAAFAwAAAAAAAGUBAAAAAAAAUEsBAi0DLQAIAAgAeRCbXc37PLYGAAAABAAAABAADAAAAAAAAAAA
            AIAB/////21lZGlhL3NvdXJjZS5tb3YBAAgAuwEAAAAAAABQSwECLQMtAAgACAB5EJtdVXj5c///////////DwAc
            AAAAAAAAAAAAgAH/////bWVkaWEvdm9pY2Uud2F2AQAYAKw+AAAAAAAASwAAAAAAAAD/AQAAAAAAAFBLBgYsAAAA
            AAAAAC0ALQAAAAAAAAAAAAMAAAAAAAAAAwAAAAAAAADxAAAAAAAAAKMCAAAAAAAAUEsGBwAAAACUAwAAAAAAAAEA
            AABQSwUGAAAAAAMAAwDxAAAAowIAAAAA
            """, options: .ignoreUnknownCharacters))
        let archive = root.appendingPathComponent("Android.zip")
        try data.write(to: archive)
        let restored = try ProjectBackupIO.restoreArchive(archive, staging: root.appendingPathComponent("staging")) { _, _ in }
        let audio = try XCTUnwrap(restored.manifest.project.cues?.first)
        XCTAssertEqual(audio.file, "voice.wav")
        XCTAssertEqual(audio.sourceStart, 0.125)
        XCTAssertEqual(audio.length, 0.75)
        XCTAssertEqual(audio.fadeInDuration, 0.1)
        XCTAssertEqual(audio.kind, "voice")
        XCTAssertEqual(audio.volumeMultiplier(at: 0.5), 0.5)
        XCTAssertEqual(restored.manifest.project.timelineTrackOrder, ["cue:" + audio.laneID.uuidString])
        XCTAssertEqual(restored.manifest.files.count, 2)
        let changed = root.appendingPathComponent("bad.zip")
        var invalid = data
        invalid[invalid.count - 34] = 0xff
        try invalid.write(to: changed)
        XCTAssertThrowsError(try ProjectBackupIO.restoreArchive(changed, staging: root.appendingPathComponent("bad-stage")) { _, _ in })
    }

    @MainActor
    func testBackupArchiveRoundTripPreservesHistoryMediaAndCollision() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ProjectLibrary(documentsDirectory: folder)
        var project = EditProject(name: "Portable", clips: [EditClip(fileName: "clip.mp4", sourceDuration: 5, end: 5)], canvas: "9:16")
        project.clips[0].rotationDegrees = 90
        project.overlays = [CanvasOverlay(text: "Caption", x: 0.5, y: 0.5)]
        let media = Data(repeating: 23, count: ProjectBackupIO.chunkSize + 41)
        let oldData = Data([1, 2, 3, 4])
        let clips = [EditClip(fileName: "old.mov", sourceDuration: 3, end: 3)]
        let history = EditorHistory(undo: [EditorSnapshot(clips: clips, name: "Before")])
        let original = library.projectFile("clip.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
        try media.write(to: original)
        try oldData.write(to: library.projectFile("old.mov", projectID: project.id))
        XCTAssertTrue(library.save(project, history: history))
        library.saveEditorCursor(2.5, for: project)
        let input = try library.backupInput(for: project.id)
        let archive = try ProjectBackupIO.export(input, to: folder, deviceID: UUID(), progress: { _, _ in })
        let staged = library.backupStagingURL()
        let restored = try ProjectBackupIO.restoreArchive(archive, staging: staged, progress: { _, _ in })
        XCTAssertEqual(restored.manifest.project.clips[0].rotationDegrees, 90)
        XCTAssertEqual(restored.manifest.history.undo, history.undo)
        XCTAssertEqual(restored.manifest.files.first { $0.name == "clip.mp4" }?.chunks.count, 2)
        let copy = try library.installBackup(restored)
        XCTAssertNotEqual(copy.id, project.id)
        XCTAssertEqual(library.projects.count, 2)
        XCTAssertEqual(library.editorCursor(for: copy), 2.5)
        XCTAssertEqual(library.loadHistory(projectID: copy.id).undo, history.undo)
        XCTAssertEqual(try Data(contentsOf: library.projectFile("clip.mp4", projectID: copy.id)), media)
        XCTAssertEqual(try Data(contentsOf: library.projectFile("old.mov", projectID: copy.id)), oldData)
        XCTAssertEqual(try Data(contentsOf: original), media)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
    }

    func testBackupIncrementalReuseAndChunkDeduplication() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("a.mov"), second = folder.appendingPathComponent("b.mov")
        try Data([1, 2, 3]).write(to: first)
        try Data([1, 2, 3]).write(to: second)
        let project = EditProject(name: "Incremental", clips: [
            EditClip(fileName: "a.mov", sourceDuration: 1, end: 1), EditClip(fileName: "b.mov", sourceDuration: 1, end: 1)
        ])
        let input = ProjectBackupInput(project: project, history: EditorHistory(), cursor: 0, sources: ["a.mov": first, "b.mov": second])
        let device = UUID()
        var stored = Set<ProjectBackupChunk>()
        let initial = try ProjectBackupIO.build(input, deviceID: device, consume: { chunk, _ in _ = stored.insert(chunk) })
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(initial.uniqueChunks.count, 1)
        var written = 0
        let reused = try ProjectBackupIO.build(input, deviceID: device, previous: initial,
            canReuse: { stored.contains($0) }, consume: { _, _ in written += 1 })
        XCTAssertEqual(reused.files, initial.files)
        XCTAssertEqual(written, 0)
        try Data([5, 6, 7, 8]).write(to: second)
        let changed = try ProjectBackupIO.build(input, deviceID: device, previous: reused,
            canReuse: { stored.contains($0) }, consume: { _, _ in written += 1 })
        XCTAssertEqual(written, 1)
        XCTAssertEqual(changed.uniqueChunks.count, 2)
    }

    func testBackupArchiveRejectsDamagedMediaAndManifest() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.mp4")
        try Data([1, 2, 3, 4]).write(to: file)
        let input = ProjectBackupInput(project: EditProject(name: "Integrity", clips: [EditClip(fileName: "a.mp4", sourceDuration: 1, end: 1)]),
                                       history: EditorHistory(), cursor: 0, sources: ["a.mp4": file])
        for offset in [UInt64(ProjectBackupIO.magic.count), UInt64(ProjectBackupIO.magic.count + 4)] {
            let archive = try ProjectBackupIO.export(input, to: folder, deviceID: UUID(), progress: { _, _ in })
            let handle = try FileHandle(forWritingTo: archive)
            try handle.seek(toOffset: offset)
            try handle.write(contentsOf: Data([255]))
            try handle.close()
            let staged = folder.appendingPathComponent(UUID().uuidString)
            XCTAssertThrowsError(try ProjectBackupIO.restoreArchive(archive, staging: staged, progress: { _, _ in }))
            XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        }
        XCTAssertEqual(try Data(contentsOf: file), Data([1, 2, 3, 4]))
    }

    func testBackupRejectsTraversalAndMissingReferencedFiles() throws {
        XCTAssertFalse(ProjectBackupIO.safeName("../outside.mov"))
        XCTAssertFalse(ProjectBackupIO.safeName("a/b.mov"))
        XCTAssertFalse(ProjectBackupIO.safeName("a\\b.mov"))
        XCTAssertTrue(ProjectBackupIO.safeName("영상.mov"))
        let project = EditProject(name: "Unsafe", clips: [EditClip(fileName: "missing.mov", sourceDuration: 1, end: 1)])
        let manifest = ProjectBackupManifest(formatVersion: 1, id: UUID(), deviceID: UUID(), createdAt: .now,
            project: project, history: EditorHistory(), cursor: 0, files: [])
        XCTAssertThrowsError(try manifest.validate())
        let input = ProjectBackupInput(project: project, history: EditorHistory(), cursor: 0, sources: [:])
        XCTAssertThrowsError(try ProjectBackupIO.build(input, deviceID: UUID(), consume: { _, _ in }))
    }

    func testLocalCloudChunkStoreDeduplicatesAndRestoresWithoutReportingUpload() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.mov")
        let bytes = Data([4, 5, 6, 7])
        try bytes.write(to: file)
        let project = EditProject(name: "Cloud fixture", clips: [EditClip(fileName: "a.mov", sourceDuration: 1, end: 1)])
        let input = ProjectBackupInput(project: project, history: EditorHistory(), cursor: 0, sources: ["a.mov": file])
        let id = UUID()
        let first = try ProjectBackupCloud.stage(input, deviceID: id, previous: nil, root: folder, progress: { _, _ in })
        let second = try ProjectBackupCloud.stage(input, deviceID: id, previous: first, root: folder, progress: { _, _ in })
        XCTAssertEqual(first.uniqueChunks, second.uniqueChunks)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertFalse(try ProjectBackupCloud.complete(first, root: folder), "로컬 staging은 업로드 완료가 아닙니다.")
        let staged = folder.appendingPathComponent("restored")
        _ = try ProjectBackupCloud.restore(second, root: folder, staging: staged, progress: { _, _ in })
        XCTAssertEqual(try Data(contentsOf: staged.appendingPathComponent("a.mov")), bytes)
    }

    func testPhotoDurationExtendsWithoutChangingFileAndSurvivesJSON() throws {
        var photo = EditClip.photo(fileName: "photo.mp4", duration: 3)
        photo.setTrimEnd(120)
        XCTAssertTrue(photo.isStillImage)
        XCTAssertEqual(photo.duration, 120)
        XCTAssertEqual(photo.sourceDuration, 120)
        XCTAssertEqual(photo.physicalSampleTime(90), 0)
        XCTAssertEqual(photo.fileName, "photo.mp4")
        XCTAssertNil(photo.linkedOriginalCue(at: 0, laneID: UUID()))
        photo.setTrimEnd(10)
        XCTAssertEqual(photo.duration, 10)
        XCTAssertEqual(photo.sourceDuration, 120)
        photo.setTrimEnd(180)
        XCTAssertEqual(photo.duration, 180)
        let data = try JSONEncoder().encode(photo)
        XCTAssertEqual(try JSONDecoder().decode(EditClip.self, from: data), photo)
        let legacy = Data(#"{"id":"00000000-0000-0000-0000-000000000001","fileName":"old.mp4","start":0,"end":3,"speed":1,"sourceDuration":3}"#.utf8)
        var video = try JSONDecoder().decode(EditClip.self, from: legacy)
        XCTAssertFalse(video.isStillImage)
        video.setTrimEnd(120)
        XCTAssertEqual(video.duration, 3)
        XCTAssertEqual(video.physicalSampleTime(2), 2)
    }

    func testPhotoDurationMainAndPIPHaveIndependentLogicalLengths() throws {
        let photo = EditClip.photo(fileName: "photo.mp4", duration: 3)
        let movie = EditClip(fileName: "movie.mp4", sourceDuration: 3, end: 3, stillImage: false)
        var layer = VideoLayer(clip: EditClip.photo(fileName: "layer.mp4", duration: 3), start: 3)
        var project = EditProject(name: "Photo", clips: [photo, movie], videoLayers: [layer])
        XCTAssertTrue(project.setPhotoDuration(id: photo.id, seconds: 177 * 60))
        XCTAssertEqual(project.clips[0].duration, 177 * 60, accuracy: 0.000001)
        XCTAssertEqual(project.videoLayers?.first?.start, 177 * 60)
        XCTAssertFalse(project.setPhotoDuration(id: movie.id, seconds: 60, confirmedLegacyPhoto: true))
        XCTAssertFalse(project.setPhotoDuration(id: photo.id, seconds: .infinity))
        XCTAssertTrue(project.setPhotoDuration(id: photo.id, seconds: 120))
        layer.start = 10
        project.videoLayers = [layer]
        XCTAssertTrue(project.setPhotoDuration(id: layer.id, seconds: 90))
        XCTAssertEqual(project.videoLayers?.first?.clip.duration, 90)
        XCTAssertEqual(project.duration, 123)
        XCTAssertFalse(project.setPhotoDuration(id: layer.id, seconds: 114))
        project.videoLayers?[0].locked = true
        XCTAssertFalse(project.setPhotoDuration(id: layer.id, seconds: 40))
        let legacy = EditClip(fileName: "legacy.mp4", sourceDuration: 3, end: 3)
        project.clips = [legacy]
        XCTAssertFalse(project.setPhotoDuration(id: legacy.id, seconds: 60))
        XCTAssertTrue(project.setPhotoDuration(id: legacy.id, seconds: 60, confirmedLegacyPhoto: true))
        XCTAssertTrue(project.clips[0].isStillImage)
    }

    @MainActor
    func testImportedPhotoExtendedCompositionAndReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.png")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 36)).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
        }
        try XCTUnwrap(image.pngData()).write(to: source)
        let library = ProjectLibrary(documentsDirectory: directory)
        var project = try await library.createProject(from: [source])
        let clip = try XCTUnwrap(project.clips.first)
        XCTAssertTrue(clip.isStillImage)
        XCTAssertEqual(clip.duration, 3, accuracy: 0.05)
        let carrier = library.mediaURL(for: clip, projectID: project.id)
        let bytes = try Data(contentsOf: carrier)
        XCTAssertTrue(project.setPhotoDuration(id: clip.id, seconds: 90))
        var pip = clip; pip.id = UUID()
        project.videoLayers = [VideoLayer(clip: pip, start: 4)]
        XCTAssertTrue(project.setPhotoDuration(id: pip.id, seconds: 64))
        XCTAssertTrue(library.save(project))
        let reopened = try XCTUnwrap(ProjectLibrary(documentsDirectory: directory).projects.first(where: { $0.id == project.id }))
        XCTAssertEqual(reopened.clips.first?.duration, 90)
        XCTAssertEqual(reopened.videoLayers?.first?.clip.duration, 64)
        let result = try await CompositionBuilder.make(project: reopened, library: library, quality: .p480, forceCustomVideoComposition: true)
        let duration = try await result.composition.load(.duration)
        XCTAssertEqual(duration.seconds, 90, accuracy: 0.05)
        let frame = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition, videoComposition: result.videoComposition, time: 60)
        XCTAssertGreaterThan(frame.width, 0)
        XCTAssertEqual(try Data(contentsOf: carrier), bytes)
    }

    func testDesktopControlsAndPhysicalKeyboardPolicy() {
        XCTAssertEqual(EditorPlatformUI.control(64, 80, isDesktop: false), 64)
        XCTAssertEqual(EditorPlatformUI.control(64, 80, isDesktop: true), 80)
        XCTAssertEqual(EditorPlatformUI.sample(112, isDesktop: true), 140)
        XCTAssertEqual(EditorPlatformUI.sample(112, isDesktop: false), 112)
        XCTAssertTrue(EditorPlatformUI.usesSoftwareKeyboardLayout(focused: true, keyboardVisible: true, isDesktop: false))
        XCTAssertFalse(EditorPlatformUI.usesSoftwareKeyboardLayout(focused: true, keyboardVisible: true, isDesktop: true))
        XCTAssertFalse(EditorPlatformUI.usesSoftwareKeyboardLayout(focused: true, keyboardVisible: false, isDesktop: false))
        XCTAssertFalse(EditorPlatformUI.usesSoftwareKeyboardLayout(focused: false, keyboardVisible: true, isDesktop: false))
    }

    func testExportSettingsCodecHDRAndAverageBitrate() throws {
        let original = ExportVideoSettings()
        XCTAssertTrue(original.isValid)
        XCTAssertEqual(original.mode, .balanced)
        let hdr = ExportVideoSettings(codec: .hevc, color: .hdrHLG, megabitsPerSecond: 80)
        XCTAssertTrue(hdr.isValid)
        let plan = try ExportPlan.make(analysis: adaptiveExportFixture(), canvas: nil, quality: .p4K, frameRate: 60,
                                       settings: hdr, actualDuration: 60)
        XCTAssertEqual(plan.videoBitrate, 80_000_000)
        XCTAssertEqual(plan.audioBitrate, 128_000)
        XCTAssertEqual(Double(plan.estimatedBytes), 612_979_200, accuracy: 1)
        XCTAssertFalse(ExportVideoSettings(codec: .h264, color: .hdrHLG).isValid)
        XCTAssertTrue(ExportVideoSettings(megabitsPerSecond: 3).isValid)
        XCTAssertFalse(ExportVideoSettings(megabitsPerSecond: 0.01).isValid)
        XCTAssertFalse(ExportVideoSettings(megabitsPerSecond: 161).isValid)
        XCTAssertThrowsError(try ExportPlan.make(analysis: adaptiveExportFixture(), canvas: nil, quality: .p4K, frameRate: 60, settings: hdr, actualDuration: .infinity))
    }

    func testSourceAwareExportPlanForCompressed60FPSOriginal() throws {
        // 합성 테스트 데이터: 실제 사용자 원본의 길이나 측정 결과로 주장하지 않는다.
        let seconds = 3864.0
        let bytes: Int64 = 699_500_000
        let size = CGSize(width: 1528, height: 860)
        let sample = ExportSourceSample(size: size, fps: 60,
            videoBitrate: Double(bytes) * 8 / seconds - 128_000, audioBitrate: 128_000,
            codec: .h264, color: .sdr, duration: seconds, still: false, pip: false)
        let source = ExportSourceAnalysis(projectID: UUID(), firstSize: size, firstRotation: 0,
            sourceFPS: 60, sourceCodec: .h264, sourceColor: .sdr, samples: [sample],
            hasAudio: true, audioReference: 128_000, sourceBytes: bytes, sourceCount: 1,
            duration: seconds, originalURL: URL(fileURLWithPath: "/fixture.mp4"), originalTransfer: .copyMP4,
            originalDuration: seconds, originalFileBytes: bytes, incompleteBitrate: false)
        let original = try ExportPlan.make(analysis: source, canvas: nil, quality: nil, frameRate: 0, settings: .init())
        XCTAssertEqual(original.transfer, .copyMP4)
        XCTAssertEqual(original.estimatedBytes, bytes)
        XCTAssertEqual(original.size, size)
        let balanced = try ExportPlan.make(analysis: source, canvas: nil, quality: .p1080, frameRate: 30, settings: .init())
        XCTAssertEqual(balanced.transfer, .none)
        XCTAssertTrue(balanced.expandsResolution)
        XCTAssertLessThan(balanced.estimatedBytes, bytes)
        XCTAssertLessThan(balanced.videoBitrate, 1_200_000)
        let economy = try ExportPlan.make(analysis: source, canvas: nil, quality: .p1080, frameRate: 30, settings: .init(mode: .economy))
        XCTAssertLessThan(economy.estimatedBytes, balanced.estimatedBytes)
        let target = try ExportPlan.make(analysis: source, canvas: nil, quality: .p1080, frameRate: 30,
            settings: .init(mode: .targetSize, targetMegabytes: 350))
        XCTAssertLessThanOrEqual(target.estimatedBytes, 350_000_000)
        XCTAssertGreaterThan(target.estimatedBytes, 349_000_000)
        XCTAssertThrowsError(try ExportPlan.make(analysis: source, canvas: nil, quality: .p1080, frameRate: 30,
            settings: .init(mode: .targetSize, targetMegabytes: 1)))
        let manual = try ExportPlan.make(analysis: source, canvas: nil, quality: nil, frameRate: 0,
            settings: .init(megabitsPerSecond: 0.25, mode: .manual))
        XCTAssertEqual(manual.videoBitrate, 250_000)
        XCTAssertEqual(manual.transfer, .none)
        XCTAssertEqual(ExportPlan.frameTime(fps: 59.94), CMTime(value: 1001, timescale: 60_000))
    }

    // 사용자가 보고한 비트레이트·해상도를 사용하되 길이/오디오/색상은 합성 테스트 조건이다.
    private func adaptiveExportFixture(codec: ExportVideoCodec? = .hevc, color: ExportColorMode? = .sdr,
                                       rate: Double? = 1_431_000, fps: Double? = 60,
                                       audio: Bool = true, still: Bool = false,
                                       mixed: Bool = false) -> ExportSourceAnalysis {
        let size = CGSize(width: 1528, height: 860)
        let seconds = 3520.0
        let first = ExportSourceSample(size: size, fps: fps, videoBitrate: rate,
            audioBitrate: audio ? 128_000 : nil, codec: codec, color: color,
            duration: mixed ? seconds / 2 : seconds, still: still, pip: false)
        var samples = [first]
        if mixed {
            samples.append(ExportSourceSample(size: CGSize(width: 1920, height: 1080), fps: 30,
                videoBitrate: 2_000_000, audioBitrate: nil, codec: .h264, color: .sdr,
                duration: seconds / 2, still: false, pip: false))
            samples.append(ExportSourceSample(size: CGSize(width: 640, height: 360), fps: 24,
                videoBitrate: 500_000, audioBitrate: nil, codec: .hevc, color: .sdr,
                duration: seconds / 3, still: false, pip: true))
        }
        return ExportSourceAnalysis(projectID: UUID(), firstSize: size, firstRotation: 0,
            sourceFPS: fps, sourceCodec: codec, sourceColor: color, samples: samples,
            hasAudio: audio, audioReference: audio ? 128_000 : nil, sourceBytes: 699_500_000,
            sourceCount: mixed ? 3 : 1, duration: seconds,
            originalURL: mixed || still ? nil : URL(fileURLWithPath: "/fixture.mp4"),
            originalTransfer: mixed || still ? .none : .copyMP4,
            originalDuration: mixed || still ? nil : seconds,
            originalFileBytes: mixed || still ? nil : 699_500_000, incompleteBitrate: rate == nil)
    }

    func testAdaptiveExportResolutionFPSColorAndCodecMatrix() throws {
        let inputs: [ExportSourceAnalysis] = [
            adaptiveExportFixture(), adaptiveExportFixture(codec: .h264),
            adaptiveExportFixture(color: .hdrHLG), adaptiveExportFixture(mixed: true),
            adaptiveExportFixture(codec: nil, color: nil, rate: nil, fps: nil),
            adaptiveExportFixture(codec: nil, color: nil, rate: nil, fps: 30, audio: false, still: true)
        ]
        let modes: [ExportCompressionMode] = [.economy, .balanced, .original, .high]
        let qualities = ExportQuality.allCases
        let frameRates = [24, 25, 30, 50, 60]
        for (index, source) in inputs.enumerated() {
            for mode in modes {
                for (codec, color) in [(ExportVideoCodec.h264, ExportColorMode.sdr), (.hevc, .sdr), (.hevc, .hdrHLG)] {
                    let settings = ExportVideoSettings(codec: codec, color: color, mode: mode)
                    for fps in frameRates {
                        var previous: ExportPlan?
                        for quality in qualities {
                            let plan = try ExportPlan.make(analysis: source, canvas: nil, quality: quality, frameRate: fps, settings: settings)
                            XCTAssertEqual(plan.transfer, .none)
                            XCTAssertGreaterThan(plan.estimatedBytes, 0)
                            XCTAssertEqual(plan.estimatedBytes, try XCTUnwrap(ExportPlan.bytes(duration: source.duration, videoBitrate: plan.videoBitrate, audioBitrate: plan.audioBitrate)))
                            if let previous {
                                XCTAssertGreaterThanOrEqual(plan.videoBitrate, previous.videoBitrate)
                                if plan.bitrateLimit == nil && previous.bitrateLimit == nil {
                                    XCTAssertGreaterThan(plan.videoBitrate, previous.videoBitrate, "source=\(index), mode=\(mode), quality=\(quality), fps=\(fps)")
                                    XCTAssertGreaterThan(plan.estimatedBytes, previous.estimatedBytes)
                                }
                            }
                            previous = plan
                        }
                    }
                    for quality in qualities {
                        var previous: ExportPlan?
                        for fps in frameRates {
                            let plan = try ExportPlan.make(analysis: source, canvas: nil, quality: quality, frameRate: fps, settings: settings)
                            if let previous {
                                XCTAssertGreaterThanOrEqual(plan.videoBitrate, previous.videoBitrate)
                                if plan.bitrateLimit == nil && previous.bitrateLimit == nil {
                                    XCTAssertGreaterThan(plan.videoBitrate, previous.videoBitrate)
                                    XCTAssertGreaterThan(plan.estimatedBytes, previous.estimatedBytes)
                                }
                            }
                            previous = plan
                        }
                    }
                }
            }
        }
        let source = inputs[0]
        func make(_ mode: ExportCompressionMode, _ quality: ExportQuality, _ fps: Int, _ codec: ExportVideoCodec, _ color: ExportColorMode) throws -> ExportPlan {
            try ExportPlan.make(analysis: source, canvas: nil, quality: quality, frameRate: fps,
                                settings: .init(codec: codec, color: color, mode: mode))
        }
        let twoK = try make(.balanced, .p2K, 60, .hevc, .hdrHLG)
        let fourK = try make(.balanced, .p4K, 60, .hevc, .hdrHLG)
        XCTAssertGreaterThan(fourK.videoBitrate, twoK.videoBitrate)
        XCTAssertGreaterThan(fourK.estimatedBytes, twoK.estimatedBytes)
        XCTAssertGreaterThan(fourK.estimatedBytes, 699_500_000)
        let sdr = try make(.balanced, .p4K, 60, .hevc, .sdr)
        XCTAssertEqual(Double(fourK.videoBitrate) / Double(sdr.videoBitrate), 1.25, accuracy: 0.00001)
        let h264 = try make(.balanced, .p4K, 60, .h264, .sdr)
        XCTAssertEqual(Double(sdr.videoBitrate) / Double(h264.videoBitrate), 0.72, accuracy: 0.00001)
        let economy = try make(.economy, .p4K, 60, .hevc, .hdrHLG)
        let high = try make(.high, .p4K, 60, .hevc, .hdrHLG)
        XCTAssertEqual(Double(economy.videoBitrate) / Double(fourK.videoBitrate), 0.65, accuracy: 0.00001)
        XCTAssertEqual(Double(high.videoBitrate) / Double(fourK.videoBitrate), 1.5, accuracy: 0.00001)
        let original = try ExportPlan.make(analysis: source, canvas: nil, quality: nil, frameRate: 0, settings: .init(codec: .hevc))
        XCTAssertEqual(original.transfer, .copyMP4)
        XCTAssertEqual(original.estimatedBytes, 699_500_000)
        // 명시 CFR는 원본 명목 FPS와 같아도 VFR을 그대로 복사하지 않는다.
        let fixedFPS = try ExportPlan.make(analysis: source, canvas: nil, quality: nil, frameRate: 60, settings: .init(codec: .hevc))
        XCTAssertEqual(fixedFPS.transfer, .none)
        XCTAssertEqual(Double(fixedFPS.videoBitrate), 1_431_000, accuracy: 1)
    }

    func testAdaptiveExportFixedPoliciesAndBitrateBounds() throws {
        let source = adaptiveExportFixture(audio: false)
        let manual = ExportVideoSettings(codec: .hevc, color: .hdrHLG, megabitsPerSecond: 1.5, mode: .manual)
        let small = try ExportPlan.make(analysis: source, canvas: nil, quality: .p2K, frameRate: 30, settings: manual)
        let large = try ExportPlan.make(analysis: source, canvas: nil, quality: .p4K, frameRate: 60, settings: manual)
        XCTAssertEqual(large.videoBitrate, 1_500_000)
        XCTAssertEqual(small.videoBitrate, large.videoBitrate)
        XCTAssertEqual(small.estimatedBytes, large.estimatedBytes)
        XCTAssertEqual(large.audioBitrate, 0)
        XCTAssertGreaterThan(try XCTUnwrap(large.recommendedVideoBitrate), try XCTUnwrap(small.recommendedVideoBitrate))
        XCTAssertGreaterThan(try XCTUnwrap(large.recommendedVideoBitrate), large.videoBitrate)
        let target = ExportVideoSettings(codec: .hevc, color: .hdrHLG, mode: .targetSize, targetMegabytes: 500)
        let targetSmall = try ExportPlan.make(analysis: source, canvas: nil, quality: .p2K, frameRate: 30, settings: target)
        let targetLarge = try ExportPlan.make(analysis: source, canvas: nil, quality: .p4K, frameRate: 60, settings: target)
        XCTAssertEqual(targetSmall.videoBitrate, targetLarge.videoBitrate)
        XCTAssertLessThanOrEqual(targetLarge.estimatedBytes, 500_000_000)
        XCTAssertGreaterThan(targetLarge.estimatedBytes, 499_000_000)
        XCTAssertEqual(targetLarge.estimatedBytes, targetSmall.estimatedBytes)
        let low = try ExportPlan.make(analysis: adaptiveExportFixture(rate: 1_000), canvas: nil, quality: .p480, frameRate: 24, settings: .init(codec: .hevc, mode: .economy))
        XCTAssertEqual(low.videoBitrate, ExportVideoSettings.minimumBitrate)
        XCTAssertEqual(low.bitrateLimit, .minimum)
        let max = try ExportPlan.make(analysis: adaptiveExportFixture(rate: 150_000_000), canvas: nil, quality: .p4K, frameRate: 60, settings: .init(codec: .hevc, color: .hdrHLG, mode: .high))
        XCTAssertEqual(max.videoBitrate, ExportVideoSettings.maximumBitrate)
        XCTAssertEqual(max.bitrateLimit, .maximum)
    }

    func testOriginalTransferExcludesEditedClips() {
        var project = EditProject(name: "Original", clips: [.init(fileName: "original.mp4", sourceDuration: 10, end: 10)])
        XCTAssertTrue(ExportSourceAnalyzer.isUnedited(project))
        project.clips[0].volume = 0.5
        XCTAssertFalse(ExportSourceAnalyzer.isUnedited(project))
        project.clips[0].volume = nil
        project.clips[0].rotationDegrees = 90
        XCTAssertFalse(ExportSourceAnalyzer.isUnedited(project))
        project.clips[0].rotationDegrees = nil
        project.clips[0].end = 9
        XCTAssertFalse(ExportSourceAnalyzer.isUnedited(project))
    }

    func testLocalizationResolutionAndResourceKeys() {
        let available = ["ko", "en", "ja", "zh-Hans", "es", "fr", "de"]
        XCTAssertEqual(FrameLocalization.resolvedLanguage("ja-JP", available: available), "ja")
        XCTAssertEqual(FrameLocalization.resolvedLanguage("system", available: available, preferred: ["fr-CA"]), "fr")
        XCTAssertEqual(FrameLocalization.resolvedLanguage("ru", available: available), "en")
        for locale in available {
            XCTAssertTrue(FrameLocalization.supportedLanguages.contains(locale), locale)
            let translated = FrameLocalization.text("사진 길이", language: locale)
            XCTAssertFalse(translated.isEmpty)
            if locale != "ko" { XCTAssertNotEqual(translated, "사진 길이", locale) }
        }
    }

    func testTypedLocalizationRoundTripsLegacyAndNewIDs() throws {
        let legacyLabels = ["속도 곡선", "역재생", "정지 프레임"]
        for (action, legacy) in zip(AdvancedTimeAction.allCases, legacyLabels) {
            var clip = EditClip(fileName: "원본.mov", sourceDuration: 4, end: 4)
            clip.derivedEditLabel = legacy
            let decoded = try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(clip))
            XCTAssertEqual(decoded.derivedEditType, action)
            XCTAssertEqual(decoded.derivedEditLabel, legacy)
            clip.derivedEditType = action
            XCTAssertEqual(clip.derivedEditLabel, action.rawValue)
            let saved = try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(clip))
            XCTAssertEqual(saved.derivedEditType, action)
            for language in FrameLocalization.supportedLanguages {
                XCTAssertEqual(saved.displayDerivedEditLabel(language: language), action.titleKey.localized(language: language))
                XCTAssertEqual(action.titleKey.localized(language: language), FrameLocalization.text(legacy, language: language))
            }
        }
        XCTAssertEqual(AppString.speedCurve.rawValue, "editor.time.speed_curve")
        XCTAssertEqual(AppString.speedCurve.localized(language: "ko"), "속도 곡선")
        XCTAssertEqual(AppString.speedCurve.localized(language: "en"), "Speed Curve")
    }

    func testTypedAudioAndAnimationPreferencesPreserveLegacyIDs() throws {
        XCTAssertEqual(AudioCatalog.canonicalID("sfx-팝"), "sfx-0")
        XCTAssertEqual(AudioCatalog.removingRetiredAudioIDs(from: "sfx-팝|sfx-0|music-0"), "")
        let data = try JSONEncoder().encode(["clipAnimation": ["페이드 인", "fade", "줌 인"]])
        XCTAssertEqual(EditorRecentUsage.ids(.clipAnimation, in: data), ["fade", "zoomIn"])
        let label = AudioCue.detachedLabel(AudioCue.originalLabel(index: 2))
        let cue = AudioCue(file: "original.m4a", label: label, start: 0, kind: "originalDetached")
        XCTAssertEqual(label, "original_audio:2:detached")
        for language in FrameLocalization.supportedLanguages {
            XCTAssertEqual(cue.displayLabel(language: language),
                AppString.originalVideoAudio.format("2", language: language)
                + AppString.detachedSuffix.localized(language: language))
        }
    }

    func testLocalizedDerivedLabelsAndLanguageSwitchingPreserveStorage() {
        var clip = EditClip(fileName: "원본.mov", sourceDuration: 4, end: 4)
        for key in ["속도 곡선", "역재생", "정지 프레임"] {
            clip.derivedEditLabel = key
            for language in ["en", "ja", "fr", "de", "es", "zh-Hans", "ko", "en"] {
                let displayed = clip.displayDerivedEditLabel(language: language)
                XCTAssertEqual(displayed, FrameLocalization.text(key, language: language))
                if language != "ko" { XCTAssertNotEqual(displayed, key) }
                XCTAssertEqual(clip.derivedEditLabel, key)
                XCTAssertEqual(clip.fileName, "원본.mov")
            }
        }
        let formatted = FrameLocalization.format("현재 %@ / 전체 %@", "00:01", "00:04", language: "en")
        XCTAssertTrue(formatted.contains("00:01"))
        XCTAssertTrue(formatted.contains("00:04"))
        XCTAssertFalse(formatted.contains("%@"))
        XCTAssertFalse(formatted.contains("현재"))
    }

    func testDetachedAudioLegacyLocalizedSuffixDisplaysInCurrentLanguage() {
        let label = "영상 2 · 원본 소리"
        for savedLanguage in FrameLocalization.supportedLanguages {
            let previouslySaved = label + FrameLocalization.text(" · 분리됨", language: savedLanguage)
            let cue = AudioCue(file: "audio.m4a", label: previouslySaved, start: 0, kind: "originalDetached")
            for currentLanguage in FrameLocalization.supportedLanguages {
                XCTAssertEqual(cue.displayLabel(language: currentLanguage),
                    FrameLocalization.format("영상 %@ · 원본 소리", "2", language: currentLanguage)
                    + FrameLocalization.text(" · 분리됨", language: currentLanguage))
                XCTAssertEqual(cue.label, previouslySaved)
            }
        }
    }

    func testLocalizationPreservesUserContentAndLocalizesGeneratedLabels() throws {
        let text = "오디오 추가"
        let overlay = CanvasOverlay(text: text, x: 0.5, y: 0.5)
        let imported = AudioCue(file: "my_日本語%25.m4a", label: "음악", start: 0, kind: "import")
        let original = AudioCue(file: "original.m4a", label: "영상 2 · 원본 소리", start: 0, kind: "original")
        let fileName = "자료_日本語%25.mov"
        for language in FrameLocalization.supportedLanguages {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in ["오디오 확인 중… %@/%@", "영상 %@ · 원본 소리", "%@ 복사본"] {
                let missing = "__MISSING_TEST_KEY__"
                let value = bundle.localizedString(forKey: FrameLocalization.canonicalKey(for: key), value: missing, table: "Localizable")
                XCTAssertNotEqual(value, missing, "\(language): \(key)")
                if language != "ko" { XCTAssertNotEqual(value, key) }
            }
            let formatted = FrameLocalization.format("%@ 복사본", fileName, language: language)
            XCTAssertTrue(formatted.contains(fileName))
            XCTAssertFalse(formatted.contains("%@"))
            XCTAssertEqual(overlay.displayLabel(language: language), text)
            XCTAssertEqual(imported.displayLabel(language: language), imported.label)
            XCTAssertEqual(original.displayLabel(language: language),
                           FrameLocalization.format("영상 %@ · 원본 소리", "2", language: language))
            XCTAssertEqual(original.label, "영상 2 · 원본 소리")
        }
    }

    @MainActor
    func testProjectSaveFailureKeepsOriginalIndexAndMediaAndAllowsRetry() throws {
        let manager = FileManager.default
        let documents = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: documents) }
        let library = ProjectLibrary(documentsDirectory: documents)
        let project = EditProject(name: "Original", clips: [EditClip(fileName: "clip.mov", sourceDuration: 2, end: 2)])
        let media = library.projectFile("clip.mov", projectID: project.id)
        try manager.createDirectory(at: media.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = Data([1, 2, 3, 4])
        try bytes.write(to: media)
        XCTAssertTrue(library.save(project))
        let index = documents.appendingPathComponent("projects.json")
        let previous = try Data(contentsOf: index)
        let projectsFolder = documents.appendingPathComponent("Projects")
        let folders = try manager.contentsOfDirectory(atPath: projectsFolder.path).sorted()
        try manager.removeItem(at: index)
        try manager.createDirectory(at: index, withIntermediateDirectories: false)
        var draft = project
        draft.name = "Unsaved draft"
        XCTAssertFalse(library.save(draft))
        XCTAssertTrue(library.indexSaveFailed)
        XCTAssertEqual(library.projects.first?.name, project.name)
        library.delete(project)
        XCTAssertEqual(library.projects.first?.id, project.id)
        XCTAssertEqual(try Data(contentsOf: media), bytes)
        XCTAssertThrowsError(try library.duplicate(project))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: projectsFolder.path).sorted(), folders)
        try manager.removeItem(at: index)
        try previous.write(to: index)
        XCTAssertTrue(library.save(draft))
        XCTAssertFalse(library.indexSaveFailed)
        XCTAssertEqual(ProjectLibrary(documentsDirectory: documents).projects.first?.name, draft.name)
        XCTAssertEqual(try Data(contentsOf: media), bytes)
    }

    @MainActor
    func testNewProjectImportFailureDoesNotLeaveOrphanedMedia() async throws {
        let manager = FileManager.default
        let documents = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: documents) }
        let library = ProjectLibrary(documentsDirectory: documents)
        let source = try XCTUnwrap(Bundle.main.url(forResource: "EffectSample", withExtension: "mp4"))
        let originalBytes = try Data(contentsOf: source)
        let index = documents.appendingPathComponent("projects.json")
        let projectsFolder = documents.appendingPathComponent("Projects")
        let previousFolders = try manager.contentsOfDirectory(atPath: projectsFolder.path).sorted()
        try manager.createDirectory(at: index, withIntermediateDirectories: false)
        do {
            _ = try await library.createProject(from: [source])
            XCTFail("Import must fail when the project index cannot be saved.")
        } catch {
            XCTAssertTrue(library.indexSaveFailed, error.localizedDescription)
        }
        XCTAssertTrue(library.projects.isEmpty)
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: projectsFolder.path).sorted(), previousFolders)
        XCTAssertEqual(try Data(contentsOf: source), originalBytes)
        try manager.removeItem(at: index)
        let imported = try await library.createProject(from: [source])
        XCTAssertEqual(library.projects.first?.id, imported.id)
        XCTAssertFalse(library.indexSaveFailed)
        XCTAssertEqual(try Data(contentsOf: source), originalBytes)
    }

    // 긴 프로젝트 1개와 짧은 프로젝트 2개가 존재해도 새 프로젝트 저장이 가능해야 합니다.
    @MainActor
    func testFourthProjectCreationPreservesExistingProjectsAndRetriesFailedSave() async throws {
        let manager = FileManager.default
        let documents = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: documents) }
        let library = ProjectLibrary(documentsDirectory: documents)
        let source = try XCTUnwrap(Bundle.main.url(forResource: "EffectSample", withExtension: "mp4"))
        let bytes = try Data(contentsOf: source)
        var originals: [EditProject] = []
        for length in [882.0, 19.0, 118.0] {
            let project = EditProject(name: "QA existing", clips: [EditClip(fileName: "existing.mp4", sourceDuration: length, end: length)])
            let media = library.projectFile("existing.mp4", projectID: project.id)
            try manager.createDirectory(at: media.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: media)
            XCTAssertTrue(library.save(project))
            originals.append(project)
        }
        let index = documents.appendingPathComponent("projects.json")
        let savedIndex = try Data(contentsOf: index)
        let folder = documents.appendingPathComponent("Projects")
        let before = try manager.contentsOfDirectory(atPath: folder.path).sorted()
        try manager.removeItem(at: index)
        try manager.createDirectory(at: index, withIntermediateDirectories: false)
        do {
            _ = try await library.createProject(from: [source])
            XCTFail("Saving must not succeed when the index is unavailable")
        } catch {
            XCTAssertTrue(library.indexSaveFailed)
        }
        XCTAssertEqual(library.projects.count, 3)
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path).sorted(), before)
        try manager.removeItem(at: index)
        try savedIndex.write(to: index)
        let fourth = try await library.createProject(from: [source])
        XCTAssertEqual(library.projects.count, 4)
        XCTAssertTrue(library.projects.contains { $0.id == fourth.id })
        XCTAssertFalse(library.indexSaveFailed)
        for original in originals {
            XCTAssertEqual(library.projects.first { $0.id == original.id }?.clips, original.clips)
            XCTAssertEqual(try Data(contentsOf: library.projectFile("existing.mp4", projectID: original.id)), bytes)
        }
        XCTAssertEqual(ProjectLibrary(documentsDirectory: documents).projects.count, 4)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    @MainActor
    func testProjectImportStorageErrorUsesAppLanguage() {
        let underlying = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        let wrapped = NSError(domain: "FRAME.Test", code: 1, userInfo: [NSUnderlyingErrorKey: underlying])
        XCTAssertEqual(ProjectLibrary.importFailureDescription(wrapped), AppString.insufficientStorage.localized)
        XCTAssertEqual(ProjectLibrary.importFailureDescription(ProjectError.noPlayableMedia), ProjectError.noPlayableMedia.localizedDescription)
    }

    func testLocalizedFormattingAndCatalogSearch() {
        XCTAssertEqual(FrameLocalization.format("영상 %lld · %lld 사이", 1, 2, language: "en"),
                       "Between videos 1 and 2")
        let fileName = "my_日本語_영상.mov"
        let error = FrameLocalization.format("원본 영상 파일을 찾을 수 없습니다: %@", fileName, language: "ja")
        XCTAssertTrue(error.contains(fileName))
        XCTAssertFalse(error.hasPrefix("원본 영상"))
        XCTAssertEqual(FrameLocalization.text("미소", language: "en"), "Smile")
        XCTAssertEqual(FrameLocalization.catalogText("미소 · 파스텔", language: "ja"),
                       FrameLocalization.text("미소", language: "ja") + " · " +
                       FrameLocalization.text("파스텔", language: "ja"))
        XCTAssertTrue(FrameLocalization.catalogMatches("Smile", fields: ["미소"], language: "en"))
        XCTAssertTrue(FrameLocalization.catalogMatches("笑顔", fields: ["미소"], language: "ja"))
        XCTAssertTrue(FrameLocalization.catalogMatches("미소", fields: ["미소"], language: "en"))
        XCTAssertFalse(FrameLocalization.catalogMatches("not-a-match", fields: ["미소"], language: "en"))
        XCTAssertEqual(FrameLocalization.text("미소", language: "unsupported"), "Smile")
    }

    func testEveryBuiltInCatalogDisplayKeyExistsInEveryLanguage() throws {
        var keys = AudioCatalog.byFileName.values.filter { $0.kind == .effect && $0.localizedTitles.isEmpty }.flatMap { [$0.title, $0.category] }
        keys += ColorFilterCatalog.entries.flatMap { [$0.title, $0.category.displayKey] }
        keys += TransitionCatalog.entries.flatMap { [$0.title, $0.detail, $0.category] }
        keys += VideoEffectCatalog.entries.flatMap { [$0.title, $0.detail, $0.category.displayKey] }
        let stickerKeys = StickerCatalog.entries.flatMap { [$0.title, $0.category] }
        for language in FrameLocalization.supportedLanguages {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            let missing = "__MISSING_TEST_KEY__"
            func hasKey(_ key: String) -> Bool {
                bundle.localizedString(forKey: FrameLocalization.canonicalKey(for: key), value: missing, table: "Localizable") != missing
            }
            for key in Set(keys) {
                XCTAssertTrue(hasKey(key), "\(language): \(key)")
            }
            for key in Set(stickerKeys) {
                XCTAssertTrue(hasKey(key) || key.components(separatedBy: " · ").allSatisfy(hasKey),
                              "\(language): \(key)")
            }
        }
    }

    func testVideoToolAppliedIndicatorsFollowSavedValuesAndReset() {
        let original = EditClip(fileName: "video.mov", sourceDuration: 10, end: 10)
        XCTAssertFalse(SharedVideoTool.allCases.contains { $0.isApplied(to: original) })
        var clip = original
        clip.speed = 2
        clip.crop = ClipCrop(width: 0.8)
        clip.mirrored = true
        clip.volume = 0.5
        clip.advancedMask = AdvancedMask()
        for tool in [SharedVideoTool.speed, .crop, .rotation, .volume, .mask] {
            XCTAssertTrue(tool.isApplied(to: clip), tool.rawValue)
        }
        XCTAssertFalse(SharedVideoTool.animation.isApplied(to: clip))
        XCTAssertTrue(EditorVideoMenuCatalog.isApplied(.trim, clip: clip, canvas: nil))
        clip = original
        clip.crop = .full
        clip.volume = 1
        clip.rotationDegrees = 360
        clip.advancedMask = AdvancedMask(shape: "none")
        XCTAssertFalse(SharedVideoTool.allCases.contains { $0.isApplied(to: clip) })
        clip.derivedEditLabel = "속도 곡선"
        XCTAssertTrue(SharedVideoTool.speed.isApplied(to: clip))
        XCTAssertTrue(SharedVideoTool.more.isApplied(to: clip))
    }

    func testVideoToolIndicatorsDistinguishStaticMotionAndAnimatedTracks() {
        var clip = EditClip(fileName: "video.mov", sourceDuration: 10, end: 10)
        var tracks = VisualMotionTracks()
        tracks[.scale] = [MotionPoint(time: 0, x: 1.5, y: 0)]
        clip.mainMotion = tracks
        XCTAssertTrue(SharedVideoTool.scale.isApplied(to: clip))
        XCTAssertFalse(SharedVideoTool.animation.isApplied(to: clip))
        tracks[.positionX] = [MotionPoint(time: 0, x: 0.5, y: 0), MotionPoint(time: 3, x: 0.9, y: 0)]
        clip.mainMotion = tracks
        XCTAssertTrue(SharedVideoTool.position.isApplied(to: clip))
        XCTAssertTrue(SharedVideoTool.animation.isApplied(to: clip))
        tracks[.scale] = [MotionPoint(time: 0, x: 1, y: 0)]
        tracks[.positionX] = nil
        clip.mainMotion = tracks
        XCTAssertFalse(SharedVideoTool.scale.isApplied(to: clip))
        XCTAssertFalse(SharedVideoTool.animation.isApplied(to: clip))
    }

    func testPIPIndicatorDefaultsAndGlobalFilterIndicators() {
        var clip = EditClip(fileName: "video.mov", sourceDuration: 10, end: 10)
        var layer = VideoLayer(clip: clip, start: 0)
        XCTAssertFalse(SharedVideoTool.allCases.contains { $0.isApplied(to: layer.clip, layer: layer) })
        layer.clip.volume = 0.75
        layer.x = 0.8
        layer.axisScaleX = 2
        XCTAssertTrue(SharedVideoTool.volume.isApplied(to: layer.clip, layer: layer))
        XCTAssertTrue(SharedVideoTool.position.isApplied(to: layer.clip, layer: layer))
        XCTAssertTrue(SharedVideoTool.scale.isApplied(to: layer.clip, layer: layer))
        layer.clip.volume = 0
        layer.x = nil
        layer.axisScaleX = 1
        XCTAssertFalse(SharedVideoTool.allCases.contains { $0.isApplied(to: layer.clip, layer: layer) })
        clip.tintFilter = "warm"
        XCTAssertTrue(EditorVideoMenuCatalog.isApplied(.filters, clip: clip, canvas: nil))
        clip.filterIntensity = 0
        XCTAssertFalse(EditorVideoMenuCatalog.isApplied(.filters, clip: clip, canvas: nil))
        XCTAssertTrue(EditorVideoMenuCatalog.isApplied(.canvas, clip: clip, canvas: "16:9"))
    }

    func testDraftHistoryGroupsContinuousChangesAndClearsRedoOnNewEdit() {
        var history = DraftEditHistory<Int>()
        history.record(0, next: 1, group: "scale", time: 1)
        history.record(1, next: 2, group: "scale", time: 1.2)
        history.record(2, next: 3, time: 1.3)
        XCTAssertEqual(history.undo(3), 2)
        XCTAssertEqual(history.undo(2), 0)
        XCTAssertEqual(history.redo(0), 2)
        history.record(2, next: 4, time: 2)
        XCTAssertNil(history.redo(4))
        XCTAssertEqual(history.undo(4), 2)
    }

    func testDefaultTextPaddingIncreasesWithoutChangingLegacyOrCustomStyles() {
        XCTAssertEqual(TextDesign().paddingLeft, 0.75)
        XCTAssertEqual(TextDesign().paddingRight, 0.75)
        var overlay = CanvasOverlay(text: "Title", x: 0.5, y: 0.5)
        XCTAssertEqual(overlay.effectiveTextDesign.paddingLeft, 0.5)
        overlay.textDesign = TextDesign()
        overlay.textDesign?.paddingLeft = 1.1
        XCTAssertEqual(overlay.effectiveTextDesign.paddingLeft, 1.1)
    }

    func testAnimationSamplesStopWithoutChangingTimelineLoop() {
        var item = CanvasOverlay(text: "Title", x: 0.5, y: 0.5, visibleFrom: 1, visibleUntil: 6)
        item.animationIn = "zoom"; item.animationInDuration = 0.5
        item.animationOut = "fade"; item.animationOutDuration = 0.5
        XCTAssertLessThan(OverlayAnimationState.preview(for: item, elapsed: 0.2, duration: 8, part: .entrance).scale, 1)
        XCTAssertEqual(OverlayAnimationState.preview(for: item, elapsed: 3, duration: 8, part: .entrance).scale, 1)
        XCTAssertLessThan(OverlayAnimationState.preview(for: item, elapsed: 0.6, duration: 8, part: .exit).opacity, 0.01)
        XCTAssertEqual(OverlayAnimationState.preview(for: item, elapsed: 3, duration: 8, part: .exit).opacity, 1)
        item.animationLoop = "pulse"
        XCTAssertEqual(OverlayAnimationState.previewDuration(for: item, duration: 8, part: .loop), 1)
        XCTAssertEqual(OverlayAnimationState.preview(for: item, elapsed: 1.5, duration: 8, part: .loop).scale, 1)
        XCTAssertGreaterThan(OverlayAnimationState.value(for: item, time: 2.5, duration: 8).scale, 1)
    }

    func testTextHoldHorizontalDirectionAndIntentionalVerticalMove() {
        XCTAssertNil(TimelineHeldClip.movementAxis(CGPoint(x: 2, y: 7), allowsVertical: true))
        XCTAssertEqual(TimelineHeldClip.movementAxis(CGPoint(x: 12, y: 11), allowsVertical: true), false)
        XCTAssertEqual(TimelineHeldClip.movementAxis(CGPoint(x: 2, y: 13), allowsVertical: true), true)
        XCTAssertNil(TimelineHeldClip.movementAxis(CGPoint(x: 2, y: 13), allowsVertical: false))
    }

    func testFullWidthTimelineFollowsAvailableWindowNotDeviceName() {
        XCTAssertTrue(EditorAdaptiveLayout.usesFullWidthTimeline(CGSize(width:1194,height:834)))
        XCTAssertTrue(EditorAdaptiveLayout.usesFullWidthTimeline(CGSize(width:1024,height:768)))
        XCTAssertFalse(EditorAdaptiveLayout.usesFullWidthTimeline(CGSize(width:844,height:390)))
        XCTAssertFalse(EditorAdaptiveLayout.usesFullWidthTimeline(CGSize(width:500,height:1000)))
        XCTAssertFalse(EditorAdaptiveLayout.usesFullWidthTimeline(CGSize(width:1100,height:430)))
        XCTAssertTrue(EditorAdaptiveLayout.usesFullWidthTimeline(CGSize(width:768,height:1024)))
        XCTAssertTrue(EditorAdaptiveLayout.usesFullWidthTimeline(CGSize(width:820,height:740)))
        XCTAssertFalse(EditorAdaptiveLayout.usesFullWidthTimeline(CGSize(width:820,height:600)))
        XCTAssertFalse(EditorAdaptiveLayout.usesFullWidthTimeline(CGSize(width:700,height:1200)))
    }

    func testVideoLayoutPresetsKeepOriginalClipsAndUseOneCommonRange() throws {
        let original = [EditClip(fileName:"a.mov",sourceDuration:8,end:8),
                        EditClip(fileName:"b.mov",sourceDuration:3,end:3)]
        let result = try XCTUnwrap(VideoLayoutPreset.sideBySide.layers(from:original,start:4,projectDuration:20))
        XCTAssertEqual(result.map(\.start),[4,4])
        XCTAssertEqual(result.map { $0.clip.duration },[3,3])
        XCTAssertEqual(result.map { $0.clip.volume },[0,0])
        XCTAssertEqual(result.map { $0.x },[0.25,0.75])
        XCTAssertEqual(original[0].end,8)
        XCTAssertNil(VideoLayoutPreset.grid.layers(from:original,start:0,projectDuration:10))
        XCTAssertNil(VideoLayoutPreset.sideBySide.layers(from:original,start:20,projectDuration:20))
        let restored = try JSONDecoder().decode([VideoLayer].self,from:JSONEncoder().encode(result))
        XCTAssertEqual(restored,result)
    }

    func testLayoutCellFillsPortraitAndLandscapeWithoutDistortion() throws {
        let sources = [CGSize(width:1920,height:1080),CGSize(width:1080,height:1920)]
        for canvas in [CGSize(width:1920,height:1080),CGSize(width:1080,height:1920)] {
            let inputs = (0..<4).map { EditClip(fileName:"\($0).mov",sourceDuration:5,end:5) }
            let layers = try XCTUnwrap(VideoLayoutPreset.grid.layers(from:inputs,start:0,projectDuration:5))
            for (index,layer) in layers.enumerated() {
                let source = sources[index%2]
                let box = layer.fittedSize(in:canvas,source:source)
                XCTAssertEqual(box.width,canvas.width/2,accuracy:0.001)
                XCTAssertEqual(box.height,canvas.height/2,accuracy:0.001)
                let crop = try XCTUnwrap(layer.resolvedCrop(in:canvas,source:source))
                XCTAssertEqual(crop.rect(in:source).width/crop.rect(in:source).height,canvas.width/canvas.height,accuracy:0.001)
            }
        }
    }

    func testFreePIPLayoutHasNoNewCellAndNoCountLimit() throws {
        let clips = (0..<5).map { EditClip(fileName:"\($0).mov",sourceDuration:4,end:4) }
        let layers = try XCTUnwrap(VideoLayoutPreset.free.layers(from:clips,start:1,projectDuration:6))
        XCTAssertEqual(layers.count,5)
        XCTAssertTrue(layers.allSatisfy { $0.layoutCell == nil })
        let corner = try XCTUnwrap(VideoLayoutPreset.bottomRight.layers(from:[clips[0]],start:1,projectDuration:6)?.first)
        XCTAssertEqual(corner.x,0.815)
        XCTAssertEqual(corner.y,0.83)
        XCTAssertNil(corner.resolvedCrop(in:CGSize(width:1920,height:1080),source:CGSize(width:1920,height:1080)))
    }

    func testPanZoomPresetSelectionMatchesFramingAndRoundTrip() throws {
        let draft = VisualMotionDraft(target:.main(UUID()),label:"영상",timelineStart:6,duration:5,
            origin:10,rate:2,fallback:VisualMotionValue(),tracks:VisualMotionTracks())
        var settings = PanZoomSettings(draft:draft)
        XCTAssertEqual(settings.selectedPreset,.zoomIn)
        XCTAssertFalse(draft.hasChanges)

        for preset in VisualMotionPreset.allCases {
            settings.choose(preset)
            XCTAssertEqual(settings.selectedPreset,preset)
            settings.setFraction(0.2,end:false,duration:5)
            settings.setFraction(0.8,end:true,duration:5)
            XCTAssertEqual(settings.selectedPreset,preset)

            let saved = settings.applying(to:draft)
            let tracks = try JSONDecoder().decode(VisualMotionTracks.self,from:JSONEncoder().encode(saved.tracks))
            let pan = try JSONDecoder().decode(VisualPanRange.self,from:JSONEncoder().encode(XCTUnwrap(saved.panRange)))
            let reopened = VisualMotionDraft(target:draft.target,label:draft.label,timelineStart:6,duration:5,
                origin:10,rate:2,fallback:draft.fallback,tracks:tracks,panRange:pan)
            var restored = PanZoomSettings(draft:reopened)
            XCTAssertEqual(restored.selectedPreset,preset)
            XCTAssertFalse(reopened.hasChanges)

            // A/B 교환은 반대 방향 프리셋과 정확히 일치합니다.
            restored.exchangeEndpoints()
            let opposite = preset.reversed
            XCTAssertEqual(restored.selectedPreset,opposite)

            // 각 조절 채널의 수동 변경은 강조를 해제하고, 원래 값으로 복원하면 다시 강조합니다.
            let original = restored
            for change in [CGPoint(x:0.01,y:0), CGPoint(x:0,y:0.01)] {
                restored.first.position.x += change.x
                restored.first.position.y += change.y
                XCTAssertNil(restored.selectedPreset)
                restored = original
            }
            restored.last.scale += 0.01
            XCTAssertNil(restored.selectedPreset)
            restored = original
            restored.first.position.x += 0.00000001
            restored.last.rotation = 20
            restored.first.opacity = 0.8
            XCTAssertEqual(restored.selectedPreset,opposite)
        }
        // 기존 수동 키의 임의 구도를 프리셋으로 오인하지 않습니다.
        var customTracks = VisualMotionTracks()
        customTracks[.position] = [MotionPoint(time:10,x:0.42,y:0.51),MotionPoint(time:20,x:0.64,y:0.59)]
        let custom = VisualMotionDraft(target:draft.target,label:draft.label,timelineStart:6,duration:5,
            origin:10,rate:2,fallback:draft.fallback,tracks:customTracks)
        XCTAssertNil(PanZoomSettings(draft:custom).selectedPreset)
        XCTAssertFalse(custom.hasChanges)
    }

    func testQA78PanZoomExpandedPresetsCurvesIntensityAndCoverage() throws {
        let draft = VisualMotionDraft(target:.main(UUID()),label:"Pan Zoom",timelineStart:6,duration:5,
            origin:10,rate:2,fallback:VisualMotionValue(),tracks:VisualMotionTracks())
        XCTAssertEqual(VisualMotionPreset.allCases.count,18)
        XCTAssertEqual(VisualMotionPreset.allCases.filter{$0.category == .basic}.count,6)
        XCTAssertEqual(VisualMotionPreset.allCases.filter{$0.category == .diagonal}.count,4)
        XCTAssertEqual(VisualMotionPreset.allCases.filter{$0.category == .compound}.count,8)
        XCTAssertEqual(VisualMotionPreset.panLeft.endpoints.0.position,CGPoint(x:0.75,y:0.5))
        XCTAssertEqual(VisualMotionPreset.zoomIn.endpoints.1.scale,1.8,accuracy:0.000001)
        for preset in VisualMotionPreset.allCases {
            for intensity in PanZoomIntensity.allCases {
                for curve in PanZoomCurve.allCases {
                    var settings = PanZoomSettings(draft:draft)
                    settings.choose(preset,intensity:intensity); settings.curve = curve
                    settings.setFraction(0.2,end:false,duration:5)
                    settings.setFraction(0.8,end:true,duration:5)
                    let saved = settings.applying(to:draft)
                    XCTAssertEqual(saved.panRange,VisualPanRange(start:12,end:18))
                    XCTAssertEqual(saved.tracks.position?.first?.easing,curve.rawValue)
                    XCTAssertEqual(saved.tracks.scale?.first?.easing,curve.rawValue)
                    XCTAssertEqual(saved.tracks.position?.count,2)
                    XCTAssertEqual(saved.tracks.scale?.count,2)
                    let restored = VisualMotionDraft(target:draft.target,label:draft.label,timelineStart:6,duration:5,
                        origin:10,rate:2,fallback:draft.fallback,tracks:saved.tracks,panRange:saved.panRange)
                    var reopened = PanZoomSettings(draft:restored)
                    XCTAssertEqual(reopened.selectedPreset,preset)
                    XCTAssertEqual(reopened.selectedIntensity,intensity)
                    XCTAssertEqual(reopened.curve,curve)
                    // 각 보간 구간에서 기본 정규화 구도를 벗어나는 추가 여백이 없어야 합니다.
                    for j in 0...20 {
                        let value = saved.value(at:7+3*Double(j)/20)
                        let edge = max(abs(Double(value.position.x)-0.5),abs(Double(value.position.y)-0.5))
                        XCTAssertGreaterThanOrEqual(value.scale+0.000001,1+2*edge)
                        XCTAssertLessThanOrEqual(value.scale,4)
                    }
                    reopened.exchangeEndpoints()
                    XCTAssertEqual(reopened.selectedPreset,preset.reversed)
                    XCTAssertEqual(reopened.selectedIntensity,intensity)
                    XCTAssertEqual(reopened.curve,curve.reversed)
                    XCTAssertEqual(preset.reversed.reversed,preset)
                }
            }
        }
    }

    func testQA82PanZoomExchangeDoesNotRecordRecentPreset() throws {
        let original = VisualMotionDraft(target:.main(UUID()),label:"Pan Zoom",timelineStart:0,duration:5,
            origin:0,rate:1,fallback:VisualMotionValue(),tracks:VisualMotionTracks())
        var settings = PanZoomSettings(draft:original)
        settings.choose(.zoomIn); settings.curve = .easeIn
        var draft = settings.applying(to:original)
        var pending: [MotionRecentApplication] = []
        var history = Data()
        for id in ["zoomIn","zoomOut","panLeft"] {
            history = EditorRecentUsage.recording(id,scope:.panZoom,in:history)
        }
        let initialOrder = EditorRecentUsage.ids(.panZoom,in:history)

        func perform(_ action: PanZoomBrowserAction) throws {
            settings = try XCTUnwrap(action.applying(to:settings,in:draft))
            draft = settings.applying(to:draft)
            pending = action.recentApplications(pending,draft:draft)
        }
        func confirmedOrder() -> [String] {
            let data = pending.reduce(history) { data, entry in
                EditorRecentUsage.recording(entry.id,scope:entry.scope,in:data)
            }
            return EditorRecentUsage.ids(.panZoom,in:data)
        }
        // 기존 적용에서 교환만 수행해도 실제 체크와 곡선은 바뀌지만 최근 순서는 그대로입니다.
        try perform(.exchange)
        XCTAssertEqual(settings.selectedPreset,.zoomOut)
        XCTAssertEqual(settings.curve,.easeOut)
        XCTAssertEqual(confirmedOrder(),initialOrder)
        try perform(.intensity(.strong))
        XCTAssertEqual(settings.selectedPreset,.zoomOut)
        XCTAssertEqual(settings.selectedIntensity,.strong)
        XCTAssertEqual(confirmedOrder(),initialOrder)
        try perform(.exchange)
        XCTAssertEqual(settings.selectedPreset,.zoomIn)
        XCTAssertEqual(settings.curve,.easeIn)
        XCTAssertEqual(confirmedOrder(),initialOrder)
        // 직접 누른 프리셋만 확정 후보가 되며 자동으로 일치한 반대 프리셋은 등록하지 않습니다.
        try perform(.select(.panUp,.normal))
        try perform(.exchange)
        try perform(.curve(.linear))
        XCTAssertEqual(settings.selectedPreset,.panDown)
        XCTAssertEqual(pending.map(\.id),["panUp"])
        XCTAssertEqual(confirmedOrder(),["panUp"] + initialOrder)
        let userPreset = PanZoomUserPreset(name:"qa",settings:settings)
        try perform(.custom(userPreset))
        try perform(.exchange)
        XCTAssertEqual(pending.map(\.id),[userPreset.id.uuidString])
        // 초기화로 취소한 프리셋은 확정 기록에 추가되지 않습니다.
        try perform(.reset)
        XCTAssertTrue(settings.removed)
        XCTAssertNil(settings.selectedPreset)
        XCTAssertNil(PanZoomBrowserAction.exchange.applying(to:settings,in:draft))
        XCTAssertTrue(pending.isEmpty)
        XCTAssertEqual(confirmedOrder(),initialOrder)
        XCTAssertNil(draft.panRange)
        XCTAssertEqual(draft.tracks,original.tracks)
        try perform(.select(.zoomOut,.normal))
        XCTAssertEqual(pending.map(\.id),["zoomOut"])
        XCTAssertEqual(confirmedOrder(),["zoomOut","panLeft","zoomIn"])
        XCTAssertEqual(AppString.panZoomExchangeEndpoints.localized(language:"ko"),"시작·종료점 교환")
        XCTAssertEqual(AppString.reset.localized(language:"ko"),"초기화")
    }

    func testQA78PanZoomCustomPresetAndRemovalPreserveOtherKeys() throws {
        var tracks = VisualMotionTracks()
        let before = MotionPoint(time:9,x:0.43,y:0.41)
        let after = MotionPoint(time:21,x:0.64,y:0.58)
        tracks.position = [before,after]
        tracks.rotation = [MotionPoint(time:14,x:22,y:0)]
        let draft = VisualMotionDraft(target:.main(UUID()),label:"Pan Zoom",timelineStart:6,duration:5,
            origin:10,rate:2,fallback:VisualMotionValue(),tracks:tracks)
        var settings = PanZoomSettings(draft:draft)
        settings.choose(.panUpRight,intensity:.strong)
        settings.first.position.x += 0.01; settings.curve = .easeOut
        settings.setFraction(0.2,end:false,duration:5)
        settings.setFraction(0.8,end:true,duration:5)
        let custom = PanZoomUserPreset(name:"  QA custom  ",settings:settings)
        XCTAssertTrue(custom.isValid)
        XCTAssertEqual(custom.name,"QA custom")
        let decoded = try JSONDecoder().decode(PanZoomUserPreset.self,from:JSONEncoder().encode(custom))
        XCTAssertEqual(decoded,custom)
        var reused = PanZoomSettings(draft:draft); reused.choose(decoded)
        XCTAssertTrue(decoded.matches(reused))
        XCTAssertEqual(reused.startFraction,0); XCTAssertEqual(reused.endFraction,1)
        XCTAssertEqual(reused.curve,.easeOut)
        XCTAssertNil(reused.selectedPreset)
        let saved = settings.applying(to:draft)
        XCTAssertEqual(saved.tracks.position?.filter{$0.panZoomSupport == true}.count,2)
        let reopened = VisualMotionDraft(target:draft.target,label:draft.label,timelineStart:6,duration:5,
            origin:10,rate:2,fallback:draft.fallback,tracks:saved.tracks,panRange:saved.panRange)
        var removal = PanZoomSettings(draft:reopened)
        removal.remove(in:reopened)
        XCTAssertTrue(removal.removed)
        XCTAssertNil(removal.selectedPreset)
        XCTAssertFalse(decoded.matches(removal))
        XCTAssertEqual(removal.endpointTimelineTimes(in:reopened),[])
        let reset = removal.applying(to:reopened)
        XCTAssertNil(reset.panRange)
        XCTAssertEqual(reset.tracks,tracks)
        XCTAssertFalse(reopened.hasChanges)
        removal.choose(.zoomOutDown)
        XCTAssertFalse(removal.removed)
        XCTAssertEqual(removal.selectedPreset,.zoomOutDown)
        var resetUnsaved = PanZoomSettings(draft:draft)
        resetUnsaved.choose(.zoomIn); resetUnsaved.remove(in:draft)
        XCTAssertFalse(resetUnsaved.applying(to:draft).hasChanges)
    }

    func testPanZoomDraftStoresSourceTimesAndKeepsOtherKeys() {
        var tracks = VisualMotionTracks()
        tracks[.rotation] = [MotionPoint(time:11,x:22,y:0)]
        tracks[.position] = [MotionPoint(time:5,x:0.3,y:0.3),MotionPoint(time:10,x:0.5,y:0.5)]
        let original = VisualMotionDraft(target:.main(UUID()),label:"영상",timelineStart:4,duration:5,
            origin:10,rate:2,fallback:VisualMotionValue(),tracks:tracks)
        var settings = PanZoomSettings(draft:original)
        settings.choose(.zoomIn)
        settings.setFraction(0.2,end:false,duration:5)
        settings.setFraction(0.8,end:true,duration:5)
        let updated = settings.applying(to:original)
        XCTAssertEqual(updated.panRange,VisualPanRange(start:12,end:18))
        XCTAssertEqual(updated.tracks[.rotation],tracks[.rotation])
        XCTAssertTrue(updated.tracks[.position]?.contains(where:{$0.time == 5}) == true)
        XCTAssertEqual(updated.value(at:4).scale,1,accuracy:0.00001)
        XCTAssertEqual(updated.value(at:9).scale,1.8,accuracy:0.00001)
        XCTAssertFalse(original.hasChanges)
        let reopened = PanZoomSettings(draft:updated)
        XCTAssertEqual(reopened.startFraction,0.2,accuracy:0.00001)
        XCTAssertEqual(reopened.endFraction,0.8,accuracy:0.00001)
    }

    func testPanZoomSlidersMoveOnlyTwoEndpoints() {
        let draft = VisualMotionDraft(target:.main(UUID()),label:"영상",timelineStart:4,duration:10,
            origin:0,rate:1,fallback:VisualMotionValue(),tracks:VisualMotionTracks())
        var settings = PanZoomSettings(draft:draft)
        XCTAssertEqual(settings.endpointTimelineTimes(in:draft),[4,14])
        var updated = settings.applying(to:draft)
        XCTAssertEqual(updated.times,[0,10])
        settings.setFraction(0.2,end:false,duration:10)
        updated = settings.applying(to:updated)
        XCTAssertEqual(updated.times,[2,10])
        XCTAssertEqual(settings.endpointTimelineTimes(in:updated),[6,14])
        settings.setFraction(0.7,end:true,duration:10)
        updated = settings.applying(to:updated)
        XCTAssertEqual(updated.times,[2,7])
        XCTAssertEqual(settings.endpointTimelineTimes(in:updated),[6,11])
        XCTAssertEqual(updated.tracks[.position]?.count,2)
        XCTAssertEqual(updated.tracks[.scale]?.count,2)
        XCTAssertEqual(updated.value(at:4).scale,1,accuracy:0.000001)
        XCTAssertEqual(updated.value(at:8.5).scale,1.4,accuracy:0.000001)
        XCTAssertEqual(updated.value(at:14).scale,1.8,accuracy:0.000001)
        settings.setFraction(0.3,end:false,duration:10)
        settings.setFraction(0.6,end:true,duration:10)
        updated = settings.applying(to:updated)
        XCTAssertEqual(updated.times,[3,6])
        XCTAssertEqual(settings.endpointTimelineTimes(in:updated),[7,10])
        XCTAssertFalse(draft.hasChanges)
    }

    func testPanZoomReopenedRemovesOldEndpointsButKeepsOtherKeys() {
        var tracks = VisualMotionTracks()
        let manual = MotionPoint(time:1,x:0.3,y:0.4,easing:"linear")
        tracks[.position] = [manual]
        tracks[.rotation] = [MotionPoint(time:5,x:22,y:0)]
        let draft = VisualMotionDraft(target:.main(UUID()),label:"영상",timelineStart:4,duration:10,
            origin:0,rate:1,fallback:VisualMotionValue(),tracks:tracks)
        var settings = PanZoomSettings(draft:draft)
        XCTAssertEqual(settings.endpointTimelineTimes(in:draft),[4,14])
        XCTAssertFalse(draft.hasChanges)
        settings.setFraction(0.2,end:false,duration:10)
        settings.setFraction(0.7,end:true,duration:10)
        let saved = settings.applying(to:draft)
        XCTAssertEqual(saved.tracks[.position]?.map(\.time),[1,2,7])
        let reopened = VisualMotionDraft(target:draft.target,label:draft.label,timelineStart:4,duration:10,
            origin:0,rate:1,fallback:draft.fallback,tracks:saved.tracks,panRange:saved.panRange)
        settings = PanZoomSettings(draft:reopened)
        XCTAssertEqual(settings.endpointTimelineTimes(in:reopened),[6,11])
        settings.setFraction(0.4,end:false,duration:10)
        settings.setFraction(0.9,end:true,duration:10)
        let updated = settings.applying(to:reopened)
        XCTAssertEqual(updated.tracks[.position]?.map(\.time),[1,4,9])
        XCTAssertEqual(updated.tracks[.position]?.first,manual)
        XCTAssertEqual(updated.tracks[.scale]?.map(\.time),[4,9])
        XCTAssertEqual(updated.tracks[.rotation],tracks[.rotation])
        XCTAssertEqual(settings.endpointTimelineTimes(in:updated),[8,13])
    }

    func testPanZoomTrimmedSourceNeedsOnlyInternalBoundaryProtection() throws {
        var tracks = VisualMotionTracks()
        let before = MotionPoint(time:5,x:0.1,y:0.2)
        let after = MotionPoint(time:25,x:0.9,y:0.8)
        tracks[.position] = [before,after]
        let draft = VisualMotionDraft(target:.main(UUID()),label:"영상",timelineStart:0,duration:5,
            origin:10,rate:2,fallback:VisualMotionValue(),tracks:tracks)
        var settings = PanZoomSettings(draft:draft)
        settings.choose(.panRight)
        settings.setFraction(0.2,end:false,duration:5)
        settings.setFraction(0.8,end:true,duration:5)
        let saved = settings.applying(to:draft)
        XCTAssertEqual(saved.tracks[.position]?.map(\.time),[5,10,12,18,20,25])
        XCTAssertEqual(saved.tracks[.position]?.filter { $0.panZoomSupport == true }.map(\.time),[10,20])
        XCTAssertEqual(saved.tracks[.scale]?.map(\.time),[12,18])
        XCTAssertEqual(settings.endpointTimelineTimes(in:saved),[1,4])
        let roundTrip = try JSONDecoder().decode(VisualMotionTracks.self,from:JSONEncoder().encode(saved.tracks))
        XCTAssertEqual(roundTrip,saved.tracks)
        let reopened = VisualMotionDraft(target:draft.target,label:draft.label,timelineStart:0,duration:5,
            origin:10,rate:2,fallback:draft.fallback,tracks:roundTrip,panRange:saved.panRange)
        settings = PanZoomSettings(draft:reopened)
        settings.choose(.panLeft)
        settings.setFraction(0.3,end:false,duration:5)
        settings.setFraction(0.7,end:true,duration:5)
        let updated = settings.applying(to:reopened)
        XCTAssertEqual(updated.tracks[.position]?.map(\.time),[5,10,13,17,20,25])
        XCTAssertEqual(updated.tracks[.position]?.filter { $0.panZoomSupport == true }.map(\.time),[10,20])
        XCTAssertEqual(updated.tracks[.position]?.first,before)
        XCTAssertEqual(updated.tracks[.position]?.last,after)
        XCTAssertEqual(updated.value(at:0.5).position.x,0.75,accuracy:0.000001)
        XCTAssertEqual(updated.value(at:4.5).position.x,0.25,accuracy:0.000001)
        XCTAssertEqual(settings.endpointTimelineTimes(in:updated),[1.5,3.5])
        let legacy = try JSONDecoder().decode(MotionPoint.self,from:Data(#"{"time":1,"x":0.5,"y":0.5}"#.utf8))
        XCTAssertNil(legacy.panZoomSupport)
    }

    func testPanZoomEndpointsUseExactTrimAndSpeedBounds() {
        let start = 0.1, end = 3.1, rate = 0.7
        let draft = VisualMotionDraft(target:.main(UUID()),label:"영상",timelineStart:6,duration:(end-start)/rate,
            origin:start,rate:rate,fallback:VisualMotionValue(),tracks:VisualMotionTracks(),storageEnd:end)
        let settings = PanZoomSettings(draft:draft)
        let updated = settings.applying(to:draft)
        XCTAssertEqual(settings.storageTime(end:false,draft:draft),start)
        XCTAssertEqual(settings.storageTime(end:true,draft:draft),end)
        XCTAssertEqual(settings.endpointTimelineTimes(in:draft),[draft.timelineRange.lowerBound,draft.timelineRange.upperBound])
        XCTAssertEqual(updated.times,[start,end])
        XCTAssertEqual(updated.panRange,VisualPanRange(start:start,end:end))
    }

    @MainActor
    func testPanZoomAppliedRangeDoesNotConstrainOriginalProjectCursor() {
        let first = EditClip(fileName:"first.mov",sourceDuration:6,end:6)
        let selected = EditClip(fileName:"second.mov",sourceDuration:18,end:18)
        let project = EditProject(name:"Pan Zoom",clips:[first,selected])
        let entryCursor = 5.0 // 선택된 영상의 범위 밖에서도 프로젝트 시각은 유효합니다.
        let draft = VisualMotionDraft(target:.main(selected.id),label:"영상",timelineStart:6,duration:18,
            origin:0,rate:1,fallback:VisualMotionValue(),tracks:VisualMotionTracks())
        var settings = PanZoomSettings(draft:draft)
        settings.setFraction(2.0/18,end:false,duration:18)
        settings.setFraction(10.0/18,end:true,duration:18)
        let updated = settings.applying(to:draft)
        let saved = updated.applying(to:project)
        XCTAssertEqual(settings.endpointTimelineTimes(in:updated),[8,16])
        XCTAssertEqual(saved.clips[1].mainPanRange,VisualPanRange(start:2,end:10))
        XCTAssertEqual(saved.duration,project.duration)
        for duration in [saved.duration,project.duration] {
            XCTAssertEqual(ProjectLibrary.boundedEditorCursor(entryCursor,duration:duration),5)
        }
        XCTAssertNil(project.clips[1].mainPanRange)
    }

    func testToolScrollMemoryIsScopedToSelectedClip() {
        let memory = EditorBrowseMemory()
        let first = EditorBrowseMemory.trackToolScope("main",id:UUID())
        let second = EditorBrowseMemory.trackToolScope("main",id:UUID())
        memory.rememberToolOffset(500,for:first)
        XCTAssertEqual(memory.toolOffset(for:second),0)
        XCTAssertEqual(memory.toolOffset(for:first),500)
        memory.rememberToolOffset(20,for:second)
        XCTAssertEqual(memory.toolOffset(for:first),500)
        XCTAssertEqual(memory.toolOffset(for:second),20)
        memory.forgetToolOffset(for:first)
        XCTAssertEqual(memory.toolOffset(for:first),0)
        XCTAssertEqual(memory.toolOffset(for:second),20)
    }

    func testPreviewResizeGeometryUsesRotatedLocalEdges() {
        let geometry = PreviewObjectGeometry(center:CGPoint(x:100,y:100),size:CGSize(width:80,height:40),
            anchor:CGPoint(x:0.5,y:0.5),scaleX:1,scaleY:1,degrees:90)
        XCTAssertEqual(geometry.point(.trailing).x,100,accuracy:0.0001)
        XCTAssertEqual(geometry.point(.trailing).y,140,accuracy:0.0001)
        XCTAssertEqual(geometry.factor(.trailing,translation:CGSize(width:0,height:20)),1.5,accuracy:0.0001)
        XCTAssertEqual(geometry.factor(.top,translation:CGSize(width:10,height:0)),1.5,accuracy:0.0001)
        XCTAssertEqual(geometry.factor(.trailing,translation:CGSize(width:20,height:0)),1,accuracy:0.0001)
    }

    func testPreviewCornerPositionsAndUniformDragForAllFourRotatedCorners() {
        let geometry = PreviewObjectGeometry(center:CGPoint(x:100,y:100),size:CGSize(width:80,height:40),
            anchor:CGPoint(x:0.5,y:0.5),scaleX:1,scaleY:1,degrees:90)
        XCTAssertEqual(geometry.point(.topLeading).x,120,accuracy:0.0001)
        XCTAssertEqual(geometry.point(.topLeading).y,60,accuracy:0.0001)
        XCTAssertEqual(geometry.point(.bottomTrailing).x,80,accuracy:0.0001)
        XCTAssertEqual(geometry.point(.bottomTrailing).y,140,accuracy:0.0001)
        XCTAssertEqual(geometry.guidePoint(.topLeading).x,118.25,accuracy:0.0001)
        XCTAssertEqual(geometry.guidePoint(.topLeading).y,61.75,accuracy:0.0001)
        for corner in PreviewResizeEdge.corners {
            let point = geometry.point(corner)
            let outward = CGSize(width:(point.x-100)/2,height:(point.y-100)/2)
            XCTAssertEqual(geometry.factor(corner,translation:outward),1.5,accuracy:0.0001)
            XCTAssertEqual(geometry.factor(corner,translation:CGSize(width:-outward.width,height:-outward.height)),0.5,accuracy:0.0001)
            XCTAssertEqual(geometry.factor(corner,translation:.zero),1,accuracy:0.0001)
        }
        XCTAssertEqual(PreviewResizeEdge.sides.count,4)
        XCTAssertTrue(PreviewResizeEdge.sides.allSatisfy { !$0.isCorner })
    }

    func testPreviewCornerHitAreaLeavesInteriorForMove() {
        let small = PreviewObjectGeometry(center:.zero,size:CGSize(width:12,height:10),
            anchor:CGPoint(x:0.5,y:0.5),scaleX:1,scaleY:1,degrees:0)
        XCTAssertGreaterThan(small.cornerTouchSize,2)
        XCTAssertLessThan(small.cornerTouchSize,10)
        XCTAssertEqual(small.guidePoint(.topLeading).x,-4.75,accuracy:0.0001)
        XCTAssertEqual(small.guidePoint(.topLeading).y,-3.75,accuracy:0.0001)
        let large = PreviewObjectGeometry(center:.zero,size:CGSize(width:300,height:200),
            anchor:CGPoint(x:0.5,y:0.5),scaleX:1,scaleY:1,degrees:0)
        XCTAssertEqual(large.cornerTouchSize,44)
    }

    func testPreviewTextCornerResizesOverallScaleNotTextBox() throws {
        var item = CanvasOverlay(text:"FRAME",x:0.5,y:0.5)
        item.textBoxWidth = 0.4; item.textBoxHeight = 0.2
        item.scaleMotion = [MotionPoint(time:0,x:1,y:0),MotionPoint(time:2,x:1.2,y:0,easing:"easeIn")]
        let pose = item.motionValue(at:0)
        let geometry = PreviewObjectGeometry(center:CGPoint(x:100,y:100),size:CGSize(width:80,height:40),
            anchor:pose.anchor,scaleX:1,scaleY:1,degrees:0)
        var draft = PreviewObjectDraft(target:.overlay(item.id),operation:.resize(.bottomTrailing),time:0,
            canvas:CGSize(width:200,height:200),geometry:geometry,pose:pose,aspectLocked:false,overlay:item)
        draft.resize(edge:.bottomTrailing,translation:CGSize(width:20,height:10))
        let updated = try XCTUnwrap(draft.overlay)
        XCTAssertEqual(updated.scale(at:0),1.5,accuracy:0.0001)
        XCTAssertEqual(updated.textBoxWidth,item.textBoxWidth)
        XCTAssertEqual(updated.textBoxHeight,item.textBoxHeight)
        XCTAssertEqual(updated.motionValue(at:0).axisScale,pose.axisScale)
        XCTAssertEqual(updated.motionValue(at:0).position,pose.position)
        XCTAssertEqual(updated.scaleMotion?.map(\.time),item.scaleMotion?.map(\.time))
        XCTAssertEqual(updated.scaleMotion?.map(\.easing),item.scaleMotion?.map(\.easing))
        draft.resize(edge:.bottomTrailing,translation:.zero)
        XCTAssertFalse(draft.changed)
    }

    func testPreviewStickerCornerHonorsAspectLockAndExistingAxes() throws {
        let item = CanvasOverlay(text:nil,x:0.5,y:0.5)
        let pose = item.motionValue(at:0)
        let geometry = PreviewObjectGeometry(center:CGPoint(x:100,y:100),size:CGSize(width:80,height:40),
            anchor:pose.anchor,scaleX:1,scaleY:1,degrees:90)
        var locked = PreviewObjectDraft(target:.overlay(item.id),operation:.resize(.bottomTrailing),time:0,
            canvas:CGSize(width:200,height:200),geometry:geometry,pose:pose,aspectLocked:true,overlay:item)
        locked.resize(edge:.bottomTrailing,translation:CGSize(width:-10,height:20))
        XCTAssertEqual(try XCTUnwrap(locked.overlay).safeScale,1.5,accuracy:0.0001)
        XCTAssertEqual(locked.overlay?.motionValue(at:0).axisScale,pose.axisScale)
        var unlocked = PreviewObjectDraft(target:.overlay(item.id),operation:.resize(.bottomTrailing),time:0,
            canvas:CGSize(width:200,height:200),geometry:geometry,pose:pose,aspectLocked:false,overlay:item)
        unlocked.resize(edge:.bottomTrailing,translation:CGSize(width:-5,height:20))
        let result = try XCTUnwrap(unlocked.overlay)
        XCTAssertEqual(result.motionValue(at:0).axisScale.width,1.5,accuracy:0.0001)
        XCTAssertEqual(result.motionValue(at:0).axisScale.height,1.25,accuracy:0.0001)
        XCTAssertEqual(result.safeScale,item.safeScale)
        XCTAssertTrue(result.visualTracks.isEmpty)
        unlocked.resize(edge:.bottomTrailing,translation:.zero)
        XCTAssertFalse(unlocked.changed)
    }

    func testPreviewUniformScalePreservesKeysAndPIPPosition() throws {
        let clip = EditClip(fileName:"video.mov",sourceDuration:4,end:4)
        var layer = VideoLayer(clip:clip,start:1)
        layer.scaleMotion = [MotionPoint(time:0,x:0.8,y:0),MotionPoint(time:2,x:1.2,y:0,easing:"easeIn")]
        let pose = layer.motionValue(at:2,position:CGPoint(x:0.4,y:0.7))
        let geometry = PreviewObjectGeometry(center:CGPoint(x:40,y:70),size:CGSize(width:80,height:40),
            anchor:pose.anchor,scaleX:1,scaleY:1,degrees:0)
        var draft = PreviewObjectDraft(target:.pip(layer.id),operation:.resize(.trailing),time:2,
            canvas:CGSize(width:100,height:100),geometry:geometry,pose:pose,aspectLocked:true,pip:layer)
        draft.resize(edge:.trailing,translation:CGSize(width:20,height:0))
        let updated = try XCTUnwrap(draft.pip)
        XCTAssertEqual(updated.scale(at:2),pose.scale*1.5,accuracy:0.0001)
        XCTAssertEqual(updated.scaleMotion?.map(\.time),layer.scaleMotion?.map(\.time))
        XCTAssertEqual(updated.scaleMotion?.map(\.easing),layer.scaleMotion?.map(\.easing))
        XCTAssertEqual(updated.x,0.4)
        XCTAssertEqual(updated.y,0.7)
        XCTAssertEqual(draft.originalPIP,layer)
        draft.resize(edge:.trailing,translation:.zero)
        XCTAssertFalse(draft.changed)
    }

    func testPreviewUnlockedAxisPersistsWithoutCreatingKeys() throws {
        let sticker = CanvasOverlay(text:nil,x:0.5,y:0.5)
        let pose = sticker.motionValue(at:0)
        let geometry = PreviewObjectGeometry(center:CGPoint(x:100,y:100),size:CGSize(width:80,height:40),
            anchor:pose.anchor,scaleX:1,scaleY:1,degrees:0)
        var draft = PreviewObjectDraft(target:.overlay(sticker.id),operation:.resize(.trailing),time:0,
            canvas:CGSize(width:200,height:200),geometry:geometry,pose:pose,aspectLocked:false,overlay:sticker)
        draft.resize(edge:.trailing,translation:CGSize(width:20,height:0))
        let updated = try XCTUnwrap(draft.overlay)
        XCTAssertTrue(updated.visualTracks.isEmpty)
        XCTAssertEqual(updated.motionValue(at:3).axisScale.width,1.5,accuracy:0.0001)
        XCTAssertEqual(updated.motionValue(at:3).axisScale.height,1,accuracy:0.0001)
        let roundTrip = try JSONDecoder().decode(CanvasOverlay.self,from:JSONEncoder().encode(updated))
        XCTAssertEqual(roundTrip,updated)
    }

    func testPreviewTextEdgeResizesBoxWithoutStretchingGlyphs() throws {
        let item = CanvasOverlay(text:"FRAME",x:0.5,y:0.5)
        let pose = item.motionValue(at:0)
        let geometry = PreviewObjectGeometry(center:CGPoint(x:100,y:100),size:CGSize(width:80,height:40),
            anchor:pose.anchor,scaleX:1,scaleY:1,degrees:0)
        var draft = PreviewObjectDraft(target:.overlay(item.id),operation:.resize(.bottom),time:0,
            canvas:CGSize(width:200,height:200),geometry:geometry,pose:pose,aspectLocked:true,overlay:item)
        draft.resize(edge:.bottom,translation:CGSize(width:0,height:10))
        let updated = try XCTUnwrap(draft.overlay)
        XCTAssertEqual(try XCTUnwrap(updated.textBoxHeight),0.3,accuracy:0.0001)
        XCTAssertNil(updated.textBoxWidth)
        XCTAssertEqual(updated.safeScale,item.safeScale)
        XCTAssertEqual(updated.motionValue(at:0).axisScale,CGSize(width:1,height:1))
    }

    func testPreviewSelectionPolicyHidesDesignGuidesAndKeepsResize() {
        func mode(_ tab: EditorPanelTab?, selected: Bool = true, playing: Bool = false,
                  fullScreen: Bool = false, animating: Bool = false, moving: Bool = false,
                  canResize: Bool = true) -> PreviewSelectionPolicy.Mode {
            PreviewSelectionPolicy.mode(selected: selected, playing: playing, fullScreen: fullScreen,
                animating: animating, tab: tab, moving: moving, canResize: canResize)
        }
        for tab in [EditorPanelTab.style, .font, .color, .background, .spacing, .outline, .shadow, .advanced, .animation] {
            XCTAssertEqual(mode(tab), .hidden)
        }
        XCTAssertEqual(mode(.input), .corners)
        XCTAssertEqual(mode(.textBox), .resize)
        XCTAssertEqual(mode(nil), .resize)
        XCTAssertEqual(mode(nil, canResize: false), .corners)
        XCTAssertEqual(mode(.stickerAdjust, canResize: false), .corners)
        XCTAssertEqual(mode(.stickerAdjust), .resize)
        XCTAssertEqual(mode(.background, moving: true), .corners)
        XCTAssertEqual(mode(nil, moving: true), .resize)
        XCTAssertEqual(mode(.textBox, playing: true), .hidden)
        XCTAssertEqual(mode(.textBox, fullScreen: true), .hidden)
        XCTAssertEqual(mode(.input, animating: true), .hidden)
        XCTAssertEqual(mode(.textBox, selected: false), .hidden)
    }

    func testCanvasPrecisionPositionPreservesOtherAxis() {
        var clip = EditClip(fileName: "main.mp4", sourceDuration: 5, start: 0, end: 5)
        clip.canvasX = 0; clip.canvasY = 1
        let source = CGSize(width: 1920, height: 1080)
        let canvas = CGSize(width: 720, height: 1280)
        let before = CanvasPlacement.center(source: source, canvas: canvas, clip: clip)
        CanvasPlacement.setCenter(&clip, x: 0.25, y: nil, current: before)
        let after = CanvasPlacement.center(source: source, canvas: canvas, clip: clip)
        XCTAssertEqual(after.x, 0.25, accuracy: 0.001)
        XCTAssertEqual(after.y, before.y, accuracy: 0.001)
        XCTAssertNil(clip.canvasX); XCTAssertNil(clip.canvasY)
        CanvasPlacement.setCenter(&clip, x: nil, y: 0.75, current: after)
        XCTAssertEqual(clip.canvasCenterX, 0.25)
        XCTAssertEqual(clip.canvasCenterY, 0.75)
    }

    @MainActor
    func testTrackHeaderEdgeScrollDirections() {
        XCTAssertLessThan(TimelineTrackHeaderHoldBridge.edgeStep(y: 0, height: 200), 0)
        XCTAssertEqual(TimelineTrackHeaderHoldBridge.edgeStep(y: 100, height: 200), 0)
        XCTAssertGreaterThan(TimelineTrackHeaderHoldBridge.edgeStep(y: 200, height: 200), 0)
        XCTAssertEqual(TimelineTrackHeaderHoldBridge.edgeStep(y: 0, height: 0), 0)
    }

    func testSharedTextToolOrder() {
        XCTAssertEqual(SharedTextTool.allCases,
                       [.input, .style, .font, .color, .background, .spacing, .outline, .shadow, .placement, .advanced, .animation])
    }

    func testAdvancedTextDesignRoundTripAndLegacyCompatibility() throws {
        var source = CanvasOverlay(text: "테스트", x: 0.5, y: 0.7)
        let legacy = try JSONEncoder().encode(source)
        XCTAssertNil(try JSONDecoder().decode(CanvasOverlay.self, from: legacy).textDesign)
        var design = TextDesign()
        design.paddingLeft = 0.9; design.paddingRight = 0.2
        design.backgroundRegion = "lines"; design.curvature = -0.7; design.textGradient = true
        source.textDesign = design
        let decoded = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(source))
        XCTAssertEqual(decoded, source)
        XCTAssertEqual(TextDesign.bound(.infinity, 0...1, fallback: 0.5), 0.5)
    }

    func testTextStyleBatchPreservesTargetIdentityAndMotion() throws {
        var source = CanvasOverlay(text: "source", x: 0.5, y: 0.5)
        source.textDesign = TextDesign()
        source.textDesign?.paddingLeft = 1.3
        source.textBoxWidth = 0.4; source.textBoxHeight = 0.2
        var caption = CanvasOverlay(text: "caption", x: 0.3, y: 0.8, visibleFrom: 1, visibleUntil: 3, subtitleRole: "caption")
        caption.motion = [MotionPoint(time: 1, x: 0.3, y: 0.8)]
        var locked = CanvasOverlay(text: "locked", x: 0.5, y: 0.5, locked: true, subtitleRole: "caption")
        locked.textDesign = nil
        let ordinary = CanvasOverlay(text: "ordinary", x: 0.5, y: 0.5)
        let all = [source, caption, locked, ordinary]
        let result = TextStyleBatchPolicy.applying(source: source, selected: Set(all.map(\.id)), to: all)
        XCTAssertEqual(result[1].textDesign, source.textDesign)
        XCTAssertEqual(result[1].textBoxWidth, 0.4)
        XCTAssertEqual(result[1].id, caption.id); XCTAssertEqual(result[1].text, caption.text)
        XCTAssertEqual(result[1].motion, caption.motion); XCTAssertEqual(result[1].visibleFrom, 1)
        XCTAssertEqual(result[1].x, 0.3); XCTAssertEqual(result[1].y, 0.8)
        XCTAssertEqual(result[2], locked); XCTAssertEqual(result[3], ordinary)
        XCTAssertEqual(TextStyleBatchPolicy.captions(in: all, excluding: source.id).map(\.id), [caption.id])
    }

    func testUserTextPresetExcludesContentAndForeignFontFile() throws {
        let projectID = UUID()
        var source = CanvasOverlay(text: "private content", x: 0.2, y: 0.7, visibleFrom: 5)
        source.fontFile = "imported.ttf"; source.fontName = "Imported"; source.textDesign = TextDesign()
        let preset = UserTextStylePreset(name: "test", source: source, projectID: projectID)
        XCTAssertEqual(preset.source.text, "Aa")
        XCTAssertNil(preset.source.visibleFrom)
        XCTAssertEqual(preset.style(for: projectID).fontFile, "imported.ttf")
        XCTAssertNil(preset.style(for: UUID()).fontFile)
        XCTAssertNil(preset.style(for: UUID()).fontName)
        XCTAssertEqual(try JSONDecoder().decode(UserTextStylePreset.self, from: JSONEncoder().encode(preset)), preset)
    }

    @MainActor
    func testAdvancedTextArtworkMeasuresAndRenders() throws {
        var item = CanvasOverlay(text: "FRAME 한국어\n日本語 🎬", x: 0.5, y: 0.5)
        var design = TextDesign()
        design.autoWidth = true; design.backgroundRegion = "lines"; design.backgroundGradient = true
        design.textGradient = true; design.curvature = 0.6; design.borderWidth = 0.04
        item.textDesign = design
        let canvas = CGSize(width: 360, height: 640)
        let small = OverlayArtwork.layout(for: item, in: canvas)
        let large = OverlayArtwork.layout(for: item, in: CGSize(width: 720, height: 1280))
        XCTAssertGreaterThan(small.size.width, 0); XCTAssertGreaterThan(small.size.height, 0)
        XCTAssertEqual(large.size.width / small.size.width, 2, accuracy: 0.15)
        let image = OverlayArtwork.image(for: item, size: small.size, fontSize: small.fontSize)
        XCTAssertNotNil(image.cgImage)
        let previous = small.size
        item.textDesign?.paddingLeft = 2
        let adjusted = OverlayArtwork.layout(for: item, in: canvas)
        XCTAssertGreaterThan(adjusted.size.width, previous.width)
        item.textDesign?.curveMode = "circle"
        item.textDesign?.circleRadius = 1.2
        item.textDesign?.glyphTilt = 10
        let circular = OverlayArtwork.layout(for: item, in: canvas)
        XCTAssertGreaterThan(circular.size.height, 0)
        XCTAssertNotNil(OverlayArtwork.image(for: item, size: circular.size, fontSize: circular.fontSize).cgImage)
    }

    func testSharedVideoToolOrder() {
        XCTAssertEqual(SharedVideoTool.allCases.map(\.rawValue),
                       ["분할", "속도", "회전", "크롭", "크기", "위치", "음량", "불투명도", "애니메이션", "마스크", "복제", "삭제", "더보기"])
    }

    func testPIPSplitPreservesPlacementAndSourceTiming() throws {
        let clip = EditClip(fileName: "pip.mp4", sourceDuration: 10, start: 2, end: 8, speed: 2)
        var layer = VideoLayer(clip: clip, start: 1)
        layer.scaleMotion = [MotionPoint(time: 0, x: 1, y: 0), MotionPoint(time: 3, x: 2, y: 0)]
        let parts = try XCTUnwrap(layer.split(at: 2, projectDuration: 10, layoutIndex: 2))
        XCTAssertEqual(parts.0.id, layer.id)
        XCTAssertNotEqual(parts.1.id, layer.id)
        XCTAssertEqual(parts.0.clip.end, 4, accuracy: 0.001)
        XCTAssertEqual(parts.1.clip.start, 4, accuracy: 0.001)
        XCTAssertEqual(parts.1.start, 2, accuracy: 0.001)
        XCTAssertEqual(parts.0.layoutIndex, parts.1.layoutIndex)
        XCTAssertEqual(parts.0.scale(at: 2), parts.1.scale(at: 2), accuracy: 0.001)
    }

    func testMainVideoAdjustmentDraftPreservesMotionChannels() {
        var clip = EditClip(fileName: "main.mp4", sourceDuration: 8, start: 2, end: 6, speed: 2)
        clip.mainMotion = VisualMotionTracks(scale: [MotionPoint(time: 2, x: 1, y: 0), MotionPoint(time: 6, x: 2, y: 0)])
        var draft = AdvancedVisualDraft(clip: clip)
        draft.setAdjustmentScale(2, at: 0.5)
        draft.setAdjustmentPosition(CGPoint(x: 0.7, y: 0.3), at: 0.5)
        draft.setAdjustmentOpacity(0.5, at: 0.5)
        XCTAssertEqual(draft.adjustmentScale(at: 0.5), 2, accuracy: 0.001)
        XCTAssertEqual(Double(draft.adjustmentPosition(at: 0.5).x), 0.7, accuracy: 0.001)
        XCTAssertEqual(draft.adjustmentOpacity(at: 0.5), 0.5, accuracy: 0.001)
        XCTAssertEqual(draft.clip.mainMotion?.scale?.map(\.time), [2, 6])
        XCTAssertEqual(clip.visualMotion(at: 0.5).opacity, 1)
        XCTAssertEqual(AdvancedVisualDraft(clip: clip).adjustmentVolume, 1)
        XCTAssertEqual(AdvancedVisualDraft(clip: clip, layer: VideoLayer(clip: clip, start: 0)).adjustmentVolume, 0)
    }

    func testCompactLandscapePrioritizesActualTrackArea() {
        for height: CGFloat in [0, 100, 180, 220, 260, 400, 768] {
            for lane: CGFloat in [42, 56, 82] {
                for transitions in [false, true] {
                    for fraction in [0.0, 0.25, 0.36, 1.0] {
                        let base = EditorWorkspaceHeights.landscape(available: height, workFraction: fraction,
                            mainLaneHeight: lane, hasTransitions: transitions)
                        for delta: CGFloat in [-10000, 0, 10000] {
                            let layout = base.movingLower(by: delta)
                            XCTAssertEqual(layout.timeline + layout.work, layout.total, accuracy: 0.001)
                            XCTAssertGreaterThanOrEqual(layout.timeline + 0.001, layout.minTimeline)
                            XCTAssertGreaterThanOrEqual(layout.work + 0.001, layout.minWork)
                            let required = EditorAdaptiveLayout.compactTimelineHeaderHeight +
                                EditorAdaptiveLayout.compactTimelineRulerHeight + EditorAdaptiveLayout.compactTimelineTopPadding + lane
                            if layout.total >= required {
                                XCTAssertGreaterThanOrEqual(layout.timeline + 0.001, required)
                            }
                            if layout.total >= required + 58 {
                                XCTAssertGreaterThanOrEqual(layout.work + 0.001, 58)
                            }
                        }
                    }
                }
            }
        }
    }

    func testWorkspaceUpperAndLowerResizeIndependently() {
        let base = EditorWorkspaceHeights.portrait(available: 720, previewFraction: 0.40, workFraction: 0.28)
        let upper = base.movingUpper(by: 40)
        XCTAssertEqual(upper.work, base.work, accuracy: 0.001)
        XCTAssertEqual(upper.preview, base.preview + 40, accuracy: 0.001)
        XCTAssertEqual(upper.timeline, base.timeline - 40, accuracy: 0.001)
        let lower = base.movingLower(by: -40)
        XCTAssertEqual(lower.preview, base.preview, accuracy: 0.001)
        XCTAssertEqual(lower.work, base.work + 40, accuracy: 0.001)
        XCTAssertEqual(lower.timeline, base.timeline - 40, accuracy: 0.001)
    }

    func testWorkspaceResizeClampsAndRestoresStoredFractions() {
        for height: CGFloat in [100, 320, 480, 720, 1024] {
            let base = EditorWorkspaceHeights.portrait(available: height, previewFraction: 0.40, workFraction: 0.28)
            for delta: CGFloat in [-10000, -40, 0, 40, 10000] {
                for layout in [base.movingUpper(by: delta), base.movingLower(by: delta)] {
                    XCTAssertGreaterThanOrEqual(layout.preview + 0.001, layout.minPreview)
                    XCTAssertGreaterThanOrEqual(layout.timeline + 0.001, layout.minTimeline)
                    XCTAssertGreaterThanOrEqual(layout.work + 0.001, layout.minWork)
                    XCTAssertEqual(layout.preview + layout.timeline + layout.work, layout.total, accuracy: 0.001)
                    if layout.total > 0 {
                        let restored = EditorWorkspaceHeights.portrait(available: height,
                            previewFraction: Double(layout.preview / layout.total), workFraction: Double(layout.work / layout.total))
                        XCTAssertEqual(restored.preview, layout.preview, accuracy: 0.001)
                        XCTAssertEqual(restored.work, layout.work, accuracy: 0.001)
                    }
                }
            }
        }
        let landscape = EditorWorkspaceHeights.landscape(available: 400, workFraction: 0.36)
        let moved = landscape.movingLower(by: -25)
        XCTAssertEqual(moved.preview, 0)
        XCTAssertEqual(moved.work, landscape.work + 25, accuracy: 0.001)
        XCTAssertEqual(moved.timeline, landscape.timeline - 25, accuracy: 0.001)
    }

    // The same decoded PIP frame must visibly grow with a draft override, before commit.
    @MainActor
    func testPIPScaleOverrideMatchesRebuiltCompositionPixels() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        var project = EditProject(name: "PIP live scale", clips: [], canvas: "1:1")

        func writeClip(_ file: String, color: UIColor) async throws -> EditClip {
            let url = library.projectFile(file, projectID: project.id)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let image = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48)).image { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
            }
            _ = try await StillImageMovieWriter.write(imageData: try XCTUnwrap(image.pngData()), to: url, duration: 1)
            return EditClip(fileName: file, sourceDuration: 1, end: 1)
        }

        let main = try await writeClip("main.mp4", color: .blue)
        let pipClip = try await writeClip("pip.mp4", color: .red)
        project.clips = [main]
        var layer = VideoLayer(clip: pipClip, start: 0)
        layer.x = 0.5; layer.y = 0.5; layer.scale = 1
        project.videoLayers = [layer]
        let original = try await CompositionBuilder.make(project: project, library: library, quality: .p480, forceCustomVideoComposition: true)
        let initial = try await EditorPausedFrameRenderer.shared.frame(asset: original.composition,
            videoComposition: original.videoComposition, time: 0.5)
        var draft = AdvancedVisualDraft(clip: pipClip, layer: layer)
        draft.layer?.setScale(2, at: 0.5)
        let updated = try XCTUnwrap(draft.layer)
        let live = try await EditorPausedFrameRenderer.shared.frame(asset: original.composition,
            videoComposition: original.videoComposition, time: 0.5, pipOverrides: [layer.id: updated], motionPreviewTime: 0.5)
        let committed = draft.applying(to: project)
        let rebuilt = try await CompositionBuilder.make(project: committed, library: library, quality: .p480, forceCustomVideoComposition: true)
        let final = try await EditorPausedFrameRenderer.shared.frame(asset: rebuilt.composition,
            videoComposition: rebuilt.videoComposition, time: 0.5)
        func pixel(_ image: CGImage) throws -> [UInt8] {
            let crop = try XCTUnwrap(image.cropping(to: CGRect(x: Int(Double(image.width) * 0.69), y: image.height / 2, width: 1, height: 1)))
            var rgba = [UInt8](repeating: 0, count: 4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            XCTAssertTrue(ok)
            return rgba
        }
        let before = try pixel(initial), during = try pixel(live), after = try pixel(final)
        XCTAssertGreaterThan(before[2], before[0])
        XCTAssertGreaterThan(during[0], during[2])
        XCTAssertGreaterThan(after[0], after[2])
        XCTAssertEqual(project.videoLayers?.first?.scale, 1)
        XCTAssertEqual(committed.videoLayers?.first?.scale, 2)
    }

    func testProjectTranslationLanguagesRoundTripAndLegacyCompatibility() throws {
        let legacy = EditProject(name: "legacy", clips: [])
        let legacyDecoded = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(legacy))
        XCTAssertNil(legacyDecoded.subtitleTranslationLanguages)
        var project = legacy
        project.subtitleTranslationLanguages = SubtitleTranslationLanguageSettings(sourceLanguage: "ja", targetLanguage: "ko")
        let decoded = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(decoded.subtitleTranslationLanguages, project.subtitleTranslationLanguages)
        XCTAssertNil(EditProject(name: "other", clips: []).subtitleTranslationLanguages)
    }

    func testTranslationLanguagesRestoreSelectionAndFallback() {
        let supported = ["ja", "ko", "en"]
        XCTAssertEqual(SubtitleTranslationLanguageSettings.restored(nil, supportedIdentifiers: supported),
                       SubtitleTranslationLanguageSettings(sourceLanguage: "", targetLanguage: "en"))
        let saved = SubtitleTranslationLanguageSettings(sourceLanguage: "ja", targetLanguage: "ko")
        XCTAssertEqual(SubtitleTranslationLanguageSettings.restored(saved, supportedIdentifiers: supported), saved)
        let autoDetect = SubtitleTranslationLanguageSettings(sourceLanguage: "", targetLanguage: "ja")
        XCTAssertEqual(SubtitleTranslationLanguageSettings.restored(autoDetect, supportedIdentifiers: supported), autoDetect)
        let cleared = SubtitleTranslationLanguageSettings(sourceLanguage: "ja", targetLanguage: "")
        XCTAssertEqual(SubtitleTranslationLanguageSettings.restored(cleared, supportedIdentifiers: supported), cleared)
        XCTAssertEqual(SubtitleTranslationLanguageSettings.restored(saved, supportedIdentifiers: ["en"]),
                       SubtitleTranslationLanguageSettings(sourceLanguage: "", targetLanguage: "en"))
        XCTAssertEqual(SubtitleTranslationLanguageSettings.restored(saved, supportedIdentifiers: []),
                       SubtitleTranslationLanguageSettings(sourceLanguage: "", targetLanguage: ""))
    }

    @MainActor
    func testSharedTextAndSubtitlePaletteHasUniqueValidColors() {
        let palette = SharedTextColorSwatches.palette
        XCTAssertEqual(palette.count, 40)
        XCTAssertEqual(Set(palette).count, palette.count)
        XCTAssertTrue(palette.allSatisfy { OverlayArtwork.normalizedHex($0) == $0 })
        XCTAssertEqual(palette.first, "FFFFFF")
        XCTAssertTrue(palette.contains("000000"))
    }

    func testTimelinePanDirectionPrioritizesVerticalScrolling() {
        XCTAssertTrue(TimelineWorkspaceMath.prefersHorizontalPan(dx: 80, dy: 8))
        XCTAssertTrue(TimelineWorkspaceMath.prefersHorizontalPan(dx: -80, dy: 8))
        XCTAssertFalse(TimelineWorkspaceMath.prefersHorizontalPan(dx: 8, dy: 80))
        XCTAssertFalse(TimelineWorkspaceMath.prefersHorizontalPan(dx: 8, dy: -80))
        XCTAssertFalse(TimelineWorkspaceMath.prefersHorizontalPan(dx: 30, dy: 30))
        XCTAssertFalse(TimelineWorkspaceMath.prefersHorizontalPan(dx: 33, dy: 30))
        XCTAssertFalse(TimelineWorkspaceMath.prefersHorizontalPan(dx: 0, dy: 0))
        XCTAssertFalse(TimelineWorkspaceMath.prefersHorizontalPan(dx: .infinity, dy: 1))
    }

    func testLandscapeTextHoldUsesTheRenderedTimelineCenterAndWidth() {
        let duration = 18.0
        let playhead = 13.0
        for width: CGFloat in [300, 540, 1200] {
            for fit in [false, true] {
                let zoom = TimelineZoomLayout.resolvedZoom(duration: duration, width: width, requested: 1, fitActive: fit)
                let pps = 60 * zoom
                let center = TimelineZoomLayout.center(playhead: playhead, offset: 0,
                    duration: duration, width: width, zoom: zoom)
                let startX = TimelineWorkspaceMath.clipStartX(time: 12, center: center, width: width, pps: pps)
                let tileWidth = TimelineWorkspaceMath.standardClipWidth(duration: 2, pps: pps, grouped: true)
                let x = startX + tileWidth / 2
                XCTAssertEqual(TimelineWorkspaceMath.clipHitDistance(x: x, start: startX, width: tileWidth, minimumHitWidth: 16), 0)
                let time = center + Double((x - width / 2) / pps)
                XCTAssertGreaterThan(time, 12)
                XCTAssertLessThan(time, 14)
            }
        }
    }

    func testGroupedShortTextClipHasAnIndependentHoldTarget() {
        let tile = TimelineWorkspaceMath.standardClipWidth(duration: 0.1, pps: 20, grouped: true)
        XCTAssertEqual(tile, 1, accuracy: 0.001)
        XCTAssertEqual(TimelineWorkspaceMath.clipHitDistance(x: 100.5, start: 100, width: tile, minimumHitWidth: 16), 0)
        XCTAssertEqual(TimelineWorkspaceMath.clipHitDistance(x: 96, start: 100, width: tile, minimumHitWidth: 16), 4)
        XCTAssertNil(TimelineWorkspaceMath.clipHitDistance(x: 80, start: 100, width: tile, minimumHitWidth: 16))
        let neighbor = TimelineWorkspaceMath.clipHitDistance(x: 106.5, start: 106, width: 1, minimumHitWidth: 16)
        let expanded = TimelineWorkspaceMath.clipHitDistance(x: 106.5, start: 100, width: tile, minimumHitWidth: 16)
        XCTAssertEqual(neighbor, 0)
        XCTAssertEqual(expanded, 5.5)
    }

    func testHorizontalHoldAxisDoesNotIncludeVerticalScrollOffset() {
        let movement = TimelineHoldMovement(finger: CGPoint(x: 35, y: 2), scrollDelta: 80)
        XCTAssertEqual(movement.content, CGPoint(x: 35, y: 82))
        XCTAssertEqual(TimelineHeldClip.movementAxis(movement.finger, allowsVertical: true), false)
        XCTAssertEqual(TimelineHeldClip.movementAxis(movement.content, allowsVertical: true), true)
        let vertical = TimelineHoldMovement(finger: CGPoint(x: 2, y: 16), scrollDelta: 40)
        XCTAssertEqual(TimelineHeldClip.movementAxis(vertical.finger, allowsVertical: true), true)
        XCTAssertEqual(vertical.content.y, 56)
    }

    func testHorizontalTextHoldMovesTimeWithoutChangingDurationOrKeysRelativePosition() {
        let item = CanvasOverlay(text: "텍스트", x: 0.5, y: 0.5,
            motion: [MotionPoint(time: 3, x: 0.5, y: 0.5)],
            visibleFrom: 2, visibleUntil: 5)
        var drag = TrackDrag(id: .overlay(item.id), start: 2, end: 5)
        drag.delta = 4
        let range = drag.displayRange(duration: 18)
        XCTAssertEqual(range, 6...9)
        let moved = item.applyingTimelineRange(range, movingFrom: 2)
        XCTAssertEqual(moved.interval(duration: 18), 6...9)
        XCTAssertEqual(moved.motion?.first?.time, 7)
        XCTAssertEqual(item.interval(duration: 18), 2...5)
        drag.delta = -100
        XCTAssertEqual(drag.displayRange(duration: 18), 0...3)
        drag.delta = 100
        XCTAssertEqual(drag.displayRange(duration: 18), 15...18)
    }

    func testTextHoldCorrectsInitialVerticalIntentAndIgnoresScrollOffset() {
        XCTAssertNil(TimelineHeldClip.textMovementAxis(CGPoint(x: 2, y: 7), previous: nil))
        let first = TimelineHeldClip.textMovementAxis(CGPoint(x: 1, y: 12), previous: nil)
        XCTAssertEqual(first, true)
        XCTAssertEqual(TimelineHeldClip.textMovementAxis(CGPoint(x: 2, y: 40), previous: first), true)
        let sideways = TimelineHoldMovement(finger: CGPoint(x: 38, y: 13), scrollDelta: 80,
                                            viewportPosition: CGPoint(x: 170, y: 90))
        let corrected = TimelineHeldClip.textMovementAxis(sideways.finger, previous: first)
        XCTAssertEqual(corrected, false)
        XCTAssertEqual(TimelineHeldClip.textMovementAxis(CGPoint(x: -30, y: 4), previous: corrected), false)
    }

    func testTextTimeMoveUsesActualViewportCenterAndFinalFingerPosition() throws {
        let item = CanvasOverlay(text: "텍스트", x: 0.5, y: 0.5,
            motion: [MotionPoint(time: 3, x: 0.5, y: 0.5)],
            visibleFrom: 2, visibleUntil: 5)
        let layouts: [(CGFloat, CGFloat)] = [(280, 30), (740, 60)]
        for (width, pps) in layouts {
            var move = TimelineTextTimeMove(id: item.id, original: item.interval(duration: 18),
                duration: 18, pps: pps, viewportWidth: width, initialCenter: 6)
            move.fingerX = 2 * pps
            XCTAssertEqual(move.previewDrag(center: 6).displayRange(duration: 18), 4...7)
            XCTAssertEqual(move.previewDrag(center: 8).displayRange(duration: 18), 6...9)
            XCTAssertEqual(move.range(fingerX: -pps, center: 6), 1...4)
            // 최종 저장은 마지막 미리보기 drag가 아니라 실제 드롭 좌표를 사용합니다.
            let updated = try XCTUnwrap(move.applying(to: item, fingerX: 3 * pps, center: 8, duration: 18))
            XCTAssertEqual(updated.interval(duration: 18), 7...10)
            XCTAssertEqual(updated.motion?.first?.time, 8)
            XCTAssertEqual(updated.id, item.id)
            XCTAssertEqual(item.interval(duration: 18), 2...5)
            XCTAssertEqual(move.range(fingerX: -10000, center: 6), 0...3)
            XCTAssertEqual(move.range(fingerX: 10000, center: 6), 15...18)
            XCTAssertNil(move.applying(to: item, fingerX: 0, center: 6, duration: 18))
            var locked = item
            locked.locked = true
            XCTAssertNil(move.applying(to: locked, fingerX: pps, center: 6, duration: 18))
            XCTAssertNil(move.applying(to: item, fingerX: pps, center: 6, duration: 17))
        }
    }

    func testFullDurationTextMoveCannotShrinkOrProduceAChange() {
        let item = CanvasOverlay(text: "전체", x: 0.5, y: 0.5, visibleFrom: 0, visibleUntil: 18)
        let move = TimelineTextTimeMove(id: item.id, original: 0...18, duration: 18,
            pps: 30, viewportWidth: 600, initialCenter: 9)
        XCTAssertFalse(move.hasRoom)
        XCTAssertEqual(move.range(fingerX: 120, center: 9), 0...18)
        XCTAssertNil(move.applying(to: item, fingerX: 120, center: 9, duration: 18))
        XCTAssertNil(move.applying(to: item, fingerX: -120, center: 9, duration: 18))
    }

    func testTimelineWorkspaceVisibilityAndEdgeScroll() {
        XCTAssertTrue(TimelineWorkspaceMath.isVisible(4...6, center: 5, width: 200, pps: 60))
        XCTAssertFalse(TimelineWorkspaceMath.isVisible(15...16, center: 5, width: 200, pps: 60))
        XCTAssertTrue(TimelineWorkspaceMath.isVisible(8...9, center: 5, width: 200, pps: 60))
        let frame = CGRect(x: 76, y: 0, width: 300, height: 200)
        XCTAssertEqual(TimelineWorkspaceMath.edgeDirection(x: 76, frame: frame), -1)
        XCTAssertEqual(TimelineWorkspaceMath.edgeDirection(x: 226, frame: frame), 0)
        XCTAssertEqual(TimelineWorkspaceMath.edgeDirection(x: 376, frame: frame), 1)
        XCTAssertEqual(TimelineWorkspaceMath.edgeDirection(x: 98, frame: frame), -0.5, accuracy: 0.001)
        XCTAssertEqual(TimelineWorkspaceMath.edgeDirection(x: 0, frame: .zero), 0)
    }

    func testTrimMagneticSourceAndLayerBoundaries() {
        let keys = TimelineTrimSnapPolicy.anchors([0, 5, 5, 10, 15, .nan], lower: 0, upper: 12)
        XCTAssertEqual(keys, [0, 5, 10])
        for scale in [25.0, 100.0, 400.0] {
            var snap = TimelineKeyframeSnap(keys: keys, strength: .weak)
            let approaching = 5 - 3 / scale
            XCTAssertEqual(snap.resolve(approaching, pixelsPerSecond: scale, enabled: true, velocity: 20), 5, accuracy: 1e-8)
            XCTAssertEqual(snap.resolve(5 + 6 / scale, pixelsPerSecond: scale, enabled: true, velocity: 20), 5, accuracy: 1e-8)
            let away = 5 + 12 / scale
            XCTAssertEqual(snap.resolve(away, pixelsPerSecond: scale, enabled: true, velocity: 20), away, accuracy: 1e-8)
            let fast = 10 - 2 / scale
            XCTAssertEqual(snap.resolve(fast, pixelsPerSecond: scale, enabled: true, velocity: 900), fast, accuracy: 1e-8)
            XCTAssertEqual(snap.resolve(fast, pixelsPerSecond: scale, enabled: false), fast, accuracy: 1e-8)
        }
        // Source rate maps the physical gesture to displayed seconds.
        var slow = TimelineKeyframeSnap(keys: [20], strength: .weak)
        XCTAssertEqual(slow.resolve(19.97, pixelsPerSecond: 100, enabled: true), 20, accuracy: 1e-8)
        XCTAssertEqual(TimelineTrimSnapPolicy.anchors([0, 5, 10], lower: 2, upper: 8), [5])
    }

    func testTimelineTrimEdgeScrollUsesSamePixelSpeedAtEveryZoom() throws {
        for pps in [CGFloat(15), 60, 240] {
            var session = TimelineTrimScrollSession(width: 300, pps: pps)
            XCTAssertNil(session.nextStep(elapsed: 0.016))
            session.recordFinger(translation: 12, x: 300)
            let right = try XCTUnwrap(session.nextStep(elapsed: 0.016))
            XCTAssertEqual(right, 19.2, accuracy: 0.001)
            let move = TimelineWorkspaceMath.edgeScrollSeconds(direction: 1, pps: pps, elapsed: 0.016)
            XCTAssertEqual(right / pps, CGFloat(move), accuracy: 0.000001)
            session.accept(step: right, actual: right)
            XCTAssertEqual(session.effectiveTranslation, 31.2, accuracy: 0.001)
            session.recordFinger(translation: 15, x: 150)
            XCTAssertNil(session.nextStep(elapsed: 0.016))
            XCTAssertEqual(session.effectiveTranslation, 34.2, accuracy: 0.001)
            session.recordFinger(translation: -10, x: 0)
            let left = try XCTUnwrap(session.nextStep(elapsed: 0.016))
            XCTAssertEqual(left, -19.2, accuracy: 0.001)
        }
    }

    func testTimelineTrimEdgeScrollStopsAtLimitsWithoutAccumulatingOvershoot() throws {
        var session = TimelineTrimScrollSession(width: 300, pps: 60)
        session.recordFinger(translation: 22, x: 299)
        let step = try XCTUnwrap(session.nextStep(elapsed: 0.016))
        session.accept(step: step, actual: 3)
        XCTAssertEqual(session.scrollTranslation, 3, accuracy: 0.001)
        XCTAssertEqual(session.effectiveTranslation, 25, accuracy: 0.001)
        XCTAssertNil(session.nextStep(elapsed: 0.016))
        session.recordFinger(translation: 22, x: 299)
        XCTAssertNil(session.nextStep(elapsed: 0.016))
        session.recordFinger(translation: 18, x: 295)
        let resumed = try XCTUnwrap(session.nextStep(elapsed: 0.016))
        session.accept(step: resumed, actual: 0)
        XCTAssertEqual(session.scrollTranslation, 3, accuracy: 0.001)
        XCTAssertNil(session.nextStep(elapsed: 0.016))
        session.recordFinger(translation: -20, x: 0)
        let reverse = try XCTUnwrap(session.nextStep(elapsed: 0.016))
        session.accept(step: reverse, actual: -2)
        XCTAssertEqual(session.scrollTranslation, 1, accuracy: 0.001)
        XCTAssertNil(session.nextStep(elapsed: 0.016))
    }

    func testTimelineTrimEdgeScrollChangesOnlySelectedBoundary() throws {
        let id = TrackKind.overlay(UUID())
        for leading in [true, false] {
            var session = TimelineTrimScrollSession(width: 300, pps: 60)
            session.recordFinger(translation: 0, x: leading ? 0 : 300)
            var drag = TrackDrag(id: id, start: 3, end: 5, leading: leading)
            for _ in 0..<100 {
                guard let step = session.nextStep(elapsed: 0.016) else { break }
                let before = drag.displayRange(duration: 12)
                drag.delta = Double((session.effectiveTranslation + step) / session.pps)
                let after = drag.displayRange(duration: 12)
                let delta = leading ? after.lowerBound - before.lowerBound : after.upperBound - before.upperBound
                session.accept(step: step, actual: CGFloat(delta) * session.pps)
            }
            drag.delta = Double(session.effectiveTranslation / session.pps)
            let result = drag.displayRange(duration: 12)
            XCTAssertEqual(result.lowerBound, leading ? 0 : 3, accuracy: 0.000001)
            XCTAssertEqual(result.upperBound, leading ? 5 : 12, accuracy: 0.000001)
            XCTAssertNil(session.nextStep(elapsed: 0.016))
        }
    }

    func testShortTimelineTrimHandlesHaveSeparateHitTargetsWithoutChangingTimeWidth() {
        let width = TimelineWorkspaceMath.standardClipWidth(duration: 0.1, pps: 20, grouped: true)
        XCTAssertEqual(width, 1)
        XCTAssertEqual(TimelineWorkspaceMath.trimHandleOffset(width: width, leading: true), -14)
        XCTAssertEqual(TimelineWorkspaceMath.trimHandleOffset(width: width, leading: false), 14)
        XCTAssertEqual(TimelineWorkspaceMath.trimHandleHit(x: 95, start: 100, width: width), true)
        XCTAssertEqual(TimelineWorkspaceMath.trimHandleHit(x: 106, start: 100, width: width), false)
        XCTAssertEqual(TimelineWorkspaceMath.trimHandleHit(x: 100.25, start: 100, width: width), true)
        XCTAssertEqual(TimelineWorkspaceMath.trimHandleHit(x: 100.75, start: 100, width: width), false)
        XCTAssertNil(TimelineWorkspaceMath.trimHandleHit(x: 80, start: 100, width: width))
        XCTAssertNil(TimelineWorkspaceMath.trimHandleHit(x: 120, start: 100, width: 40))
        XCTAssertNil(TimelineWorkspaceMath.trimHandleHit(x: 150, start: 100, width: 100))
        XCTAssertEqual(TimelineWorkspaceMath.trimHandleHit(x: 110, start: 100, width: 100), true)
        XCTAssertEqual(TimelineWorkspaceMath.trimHandleHit(x: 192, start: 100, width: 100), false)
    }

    func testTimelineTrackNamesRoundTripAndHistory() throws {
        var project = EditProject(name: "timeline", clips: [])
        let legacy = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertNil(legacy.timelineTrackNames)
        project.timelineTrackNames = ["main": "메인", "music": "BGM"]
        let restored = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(restored.timelineTrackNames, project.timelineTrackNames)
        let before = EditorSnapshot(clips: [], name: "timeline")
        var after = before
        after.timelineTrackNames = project.timelineTrackNames
        XCTAssertEqual(EditorOperationFeedback.action(before: before, after: after), "트랙 이름 변경")
        let history = try JSONDecoder().decode(EditorSnapshot.self, from: JSONEncoder().encode(after))
        XCTAssertEqual(history.timelineTrackNames, after.timelineTrackNames)
    }

    func testTranslationAvailabilityMatchesPlatformOSAndSDK() {
        #if targetEnvironment(macCatalyst) && !compiler(>=6.2)
        XCTAssertFalse(SubtitleTranslationSupport.isAvailable)
        #else
        if #available(iOS 18.0, macCatalyst 26.0, *) {
            XCTAssertTrue(SubtitleTranslationSupport.isAvailable)
        } else {
            XCTAssertFalse(SubtitleTranslationSupport.isAvailable)
        }
        #endif
        #if targetEnvironment(macCatalyst)
        XCTAssertTrue(SubtitleTranslationSupport.unavailableReason.contains("macOS 26"))
        #else
        XCTAssertTrue(SubtitleTranslationSupport.unavailableReason.contains("iOS 18"))
        #endif
    }

    func testCompositorPixelBufferAttributesPreserveBGRAAndMetal() throws {
        let compositor = FrameCompositor()
        let source = try XCTUnwrap(compositor.sourcePixelBufferAttributes)
        let output = compositor.requiredPixelBufferAttributesForRenderContext
        let format = kCVPixelBufferPixelFormatTypeKey as String
        let metal = kCVPixelBufferMetalCompatibilityKey as String
        let surface = kCVPixelBufferIOSurfacePropertiesKey as String
        XCTAssertEqual(source[format] as? [UInt32], [kCVPixelFormatType_32BGRA])
        XCTAssertEqual(output[format] as? UInt32, kCVPixelFormatType_32BGRA)
        XCTAssertEqual(source[metal] as? Bool, true)
        XCTAssertEqual(output[metal] as? Bool, true)
        XCTAssertEqual(source[surface] as? [String: Bool], [:])
        XCTAssertEqual(output[surface] as? [String: Bool], [:])
    }

    func testTranslationStyleArbitraryScaleAndColorPreservesOriginal() throws {
        var caption = CanvasOverlay(text: "원본", x: 0.5, y: 0.8, visibleFrom: 0, visibleUntil: 2)
        caption.scale = 1
        caption.textColor = "FFFFFF"
        let options = SubtitleTranslationOptions(keepOriginal: true, verticalOffset: -0.12,
            scaleMultiplier: 1.35, color: "12ABEF", language: "en")
        let result = try XCTUnwrap(SubtitleTranslationPolicy.applying(original: [caption],
            translated: ["Original"], to: [caption], options: options))
        XCTAssertEqual(result.first, caption)
        XCTAssertEqual(try XCTUnwrap(result.last).safeScale, 1.35, accuracy: 0.001)
        XCTAssertEqual(result.last?.textColor, "12ABEF")
        let unchanged = try XCTUnwrap(SubtitleTranslationPolicy.applying(original: [caption],
            translated: ["Original"], to: [caption], options: SubtitleTranslationOptions(language: "en")))
        XCTAssertEqual(unchanged.last?.scale, caption.scale)
        XCTAssertEqual(unchanged.last?.textColor, caption.textColor)
    }

    func testContextWindowsKeepTrackLanguageTimeAndScopeBoundaries() {
        let row = UUID(), otherRow = UUID()
        func caption(_ text: String, _ start: Double, _ language: String?, _ track: UUID? = nil) -> CanvasOverlay {
            CanvasOverlay(text: text, x: 0.5, y: 0.8, textTrackID: track ?? row,
                          visibleFrom: start, visibleUntil: start + 1,
                          subtitleRole: "caption", subtitleLanguage: language)
        }
        let first = caption("We went", 0, "en")
        let second = caption("to the park.", 1, "en")
        let overlappingTrack = caption("Other track", 1, "en", otherRow)
        let distant = caption("Later", 7, "en")
        let japanese = caption("こんにちは", 8, "ja")
        let unknown = caption("Unknown", 9, nil)
        let items = [unknown, overlappingTrack, japanese, second, distant, first]
        let plan = SubtitleContextWindow.plan(items, rows: [:], duration: 20, sourceLanguage: "", enabled: true)
        XCTAssertEqual(plan.filter { $0.items.count > 1 }.map { $0.items.map(\.id) }, [[first.id, second.id]])
        XCTAssertEqual(Set(plan.flatMap { $0.items.map(\.id) }), Set(items.map(\.id)))
        XCTAssertEqual(plan.flatMap(\.items).count, items.count)
        XCTAssertEqual(SubtitleContextWindow.plan(items, rows: [:], duration: 20, sourceLanguage: "", enabled: false).count, items.count)
        let noMetadata = [caption("Good", 0, nil), caption("morning", 1, nil)]
        XCTAssertEqual(SubtitleContextWindow.plan(noMetadata, rows: [:], duration: 20, sourceLanguage: "", enabled: true).count, 2)
        XCTAssertEqual(SubtitleContextWindow.plan(noMetadata, rows: [:], duration: 20, sourceLanguage: "en", enabled: true).count, 1)
        let separatedRows = [first.id: UUID(), second.id: UUID()]
        XCTAssertEqual(SubtitleContextWindow.plan([first, second], rows: separatedRows, duration: 20, sourceLanguage: "en", enabled: true).count, 2)
        var interposed = second; interposed.id = UUID(); interposed.visibleFrom = 0.5
        XCTAssertEqual(SubtitleContextWindow.plan([first, interposed], rows: [:], duration: 20, sourceLanguage: "en", enabled: true).count, 2)
    }

    func testContextWindowBoundedAndRejectsChangedOrAmbiguousMarkers() throws {
        let row = UUID()
        let items = (0..<15).map { index in
            CanvasOverlay(text: "Caption " + String(index), x: 0.5, y: 0.8, textTrackID: row,
                          visibleFrom: Double(index), visibleUntil: Double(index + 1),
                          subtitleRole: "caption", subtitleLanguage: "en")
        }
        let plan = SubtitleContextWindow.plan(items, rows: [:], duration: 20, sourceLanguage: "en", enabled: true)
        XCTAssertEqual(plan.map { $0.items.count }, [6, 6, 3])
        let window = SubtitleContextWindow(items: Array(items.prefix(2)))
        XCTAssertEqual(window.markedText, "⟦1⟧ Caption 0\n⟦2⟧ Caption 1")
        XCTAssertEqual(window.decode("⟦1⟧ 最初\n⟦2⟧ 次"), [items[0].id: "最初", items[1].id: "次"])
        for invalid in ["first", "⟦1⟧ one", "⟦2⟧ two ⟦1⟧ one", "prefix ⟦1⟧ one ⟦2⟧ two",
                        "⟦1⟧ one ⟦1⟧ duplicate ⟦2⟧ two", "⟦1⟧ one ⟦2⟧ ", "⟦1⟧ one ⟦2⟧ two ⟦3⟧ extra"] {
            XCTAssertNil(window.decode(invalid), invalid)
        }
        var reserved = items[0]; reserved.text = "⟦1⟧ user text"
        XCTAssertNil(SubtitleContextWindow(items: [reserved, items[1]]).markedText)
        var long = items[0]; long.text = String(repeating: "あ", count: 1600)
        XCTAssertNil(SubtitleContextWindow(items: [long, items[1]]).markedText)
    }

    func testTranslationGroupsTrackSourceIDsAndKeepOriginalRowsSeparate() throws {
        let row = UUID()
        let a = CanvasOverlay(text: "First", x: 0.5, y: 0.8, textTrackID: row, visibleFrom: 0, visibleUntil: 2, subtitleRole: "caption")
        let b = CanvasOverlay(text: "Second", x: 0.5, y: 0.8, textTrackID: row, visibleFrom: 2, visibleUntil: 4, subtitleRole: "caption")
        let title = CanvasOverlay(text: "Title", x: 0.5, y: 0.2, visibleFrom: 0, visibleUntil: 4)
        let original = [a, b, title]
        let next = try XCTUnwrap(SubtitleTranslationPolicy.applying(original: original,
            translated: ["一", "二", "タイトル"], to: original, options: SubtitleTranslationOptions(language: "ja")))
        XCTAssertEqual(Array(next.prefix(3)), original)
        let group = try XCTUnwrap(SubtitleTranslationGroup.groups(next, duration: 4).first)
        XCTAssertEqual(group.members.count, 3)
        XCTAssertEqual(group.languages, ["ja"])
        XCTAssertEqual(Set(group.members.compactMap(\.subtitleTranslationSourceID)), Set(original.map(\.id)))
        XCTAssertTrue(group.members.allSatisfy { $0.subtitleRole == "translation" })
        let translatedA = try XCTUnwrap(group.members.first { $0.subtitleTranslationSourceID == a.id })
        let translatedB = try XCTUnwrap(group.members.first { $0.subtitleTranslationSourceID == b.id })
        XCTAssertEqual(translatedA.textTrackID, translatedB.textTrackID)
        XCTAssertNotEqual(translatedA.textTrackID, row)
        let encoded = try JSONEncoder.projectEncoder.encode(next)
        XCTAssertEqual(try JSONDecoder.projectDecoder.decode([CanvasOverlay].self, from: encoded), next)
        let second = try XCTUnwrap(SubtitleTranslationPolicy.applying(original: [a], translated: ["Uno"],
            to: next, options: SubtitleTranslationOptions(language: "es")))
        XCTAssertEqual(SubtitleTranslationGroup.groups(second, duration: 4).count, 2)
    }

    func testGroupActionsAreAtomicAndProtectOriginalsAndOtherGroups() throws {
        let source = CanvasOverlay(text: "source", x: 0.5, y: 0.8, visibleFrom: 0, visibleUntil: 2)
        let first = try XCTUnwrap(SubtitleTranslationPolicy.applying(original: [source], translated: ["One"],
            to: [source], options: SubtitleTranslationOptions(language: "en")))
        let all = try XCTUnwrap(SubtitleTranslationPolicy.applying(original: [source], translated: ["Eins"],
            to: first, options: SubtitleTranslationOptions(language: "de")))
        let group = try XCTUnwrap(SubtitleTranslationGroup.groups(all, duration: 2).first { $0.languages == ["en"] })
        let hidden = try XCTUnwrap(SubtitleGroupPolicy.applying(.visibility(hidden: true), group: group, to: all, duration: 2))
        let current = try XCTUnwrap(SubtitleTranslationGroup.groups(hidden, duration: 2).first { $0.id == group.id })
        XCTAssertTrue(current.allHidden)
        XCTAssertEqual(current.exportCues(duration: 2), [SubtitleCue(start: 0, end: 2, text: "One")])
        XCTAssertEqual(hidden.first, source)
        XCTAssertEqual(hidden.last, all.last)
        XCTAssertNil(SubtitleGroupPolicy.applying(.delete, group: group, to: hidden, duration: 2))
        let locked = try XCTUnwrap(SubtitleGroupPolicy.applying(.lock(locked: true), group: current, to: hidden, duration: 2))
        let lockedGroup = try XCTUnwrap(SubtitleTranslationGroup.groups(locked, duration: 2).first { $0.id == group.id })
        XCTAssertTrue(lockedGroup.allLocked)
        let protectedActions: [SubtitleGroupAction] = [.delete, .ungroup, .visibility(hidden: false)]
        for action in protectedActions {
            XCTAssertNil(SubtitleGroupPolicy.applying(action, group: lockedGroup, to: locked, duration: 2))
        }
        let unlocked = try XCTUnwrap(SubtitleGroupPolicy.applying(.lock(locked: false), group: lockedGroup, to: locked, duration: 2))
        let unlockedGroup = try XCTUnwrap(SubtitleTranslationGroup.groups(unlocked, duration: 2).first { $0.id == group.id })
        let ungrouped = try XCTUnwrap(SubtitleGroupPolicy.applying(.ungroup, group: unlockedGroup, to: unlocked, duration: 2))
        XCTAssertEqual(ungrouped.count, all.count)
        XCTAssertNil(ungrouped[1].subtitleTranslationGroup)
        XCTAssertEqual(ungrouped[1].subtitleTranslationSourceID, source.id)
        XCTAssertEqual(try XCTUnwrap(SubtitleGroupPolicy.applying(.delete, group: unlockedGroup, to: unlocked, duration: 2)), [source, all[2]])
    }

    func testGroupRetranslationReplacesOnlyTextsAndRejectsStaleOrAmbiguousSources() throws {
        let source = CanvasOverlay(text: "Original", x: 0.5, y: 0.8, visibleFrom: 0, visibleUntil: 2, subtitleRole: "caption")
        let current = try XCTUnwrap(SubtitleTranslationPolicy.applying(original: [source], translated: ["原文"],
            to: [source], options: SubtitleTranslationOptions(language: "ja")))
        let group = try XCTUnwrap(SubtitleTranslationGroup.groups(current, duration: 3).first)
        XCTAssertEqual(group.retranslationSources(in: current, duration: 3), [source])
        let next = try XCTUnwrap(SubtitleGroupPolicy.replacing(group: group, original: [source], translated: ["Translated"],
            language: "en", in: current, duration: 3))
        XCTAssertEqual(next.first, source)
        var expected = current[1]; expected.text = "Translated"; expected.subtitleLanguage = "en"
        XCTAssertEqual(next[1], expected)
        var stale = source; stale.text = "changed"
        XCTAssertNil(SubtitleGroupPolicy.replacing(group: group, original: [source], translated: ["Translated"],
            language: "en", in: [stale, current[1]], duration: 3))
        var changedTime = source; changedTime.visibleUntil = 1
        XCTAssertNil(group.retranslationSources(in: [changedTime, current[1]], duration: 3))
        XCTAssertNil(group.retranslationSources(in: [current[1]], duration: 3))
        var repeated = current[1]; repeated.id = UUID()
        let repeatedGroup = try XCTUnwrap(SubtitleTranslationGroup.groups(current + [repeated], duration: 3).first)
        XCTAssertNil(repeatedGroup.retranslationSources(in: current + [repeated], duration: 3))
    }

    func testGroupRetranslationUsesIdentityRatherThanResultOrder() throws {
        let sources = [
            CanvasOverlay(text: "First", x: 0.5, y: 0.8, visibleFrom: 0, visibleUntil: 2),
            CanvasOverlay(text: "Second", x: 0.5, y: 0.8, visibleFrom: 2, visibleUntil: 4)
        ]
        let current = try XCTUnwrap(SubtitleTranslationPolicy.applying(original: sources, translated: ["一", "二"],
            to: sources, options: SubtitleTranslationOptions(language: "ja")))
        let group = try XCTUnwrap(SubtitleTranslationGroup.groups(current, duration: 4).first)
        let reversed = Array(sources.reversed())
        let result = try XCTUnwrap(SubtitleGroupPolicy.replacing(group: group, original: reversed, translated: ["Deux", "Un"],
            language: "fr", in: current, duration: 4))
        XCTAssertEqual(Array(result.prefix(2)), sources)
        XCTAssertEqual(result[2].text, "Un")
        XCTAssertEqual(result[3].text, "Deux")
        XCTAssertEqual(result.map(\.id), current.map(\.id))
        let before = EditorSnapshot(clips: [], overlays: current, name: "Before")
        let after = EditorSnapshot(clips: [], overlays: result, name: "After")
        let data = try JSONEncoder.projectEncoder.encode(EditorHistory(undo: [before], redo: [after]))
        let reopened = try JSONDecoder.projectDecoder.decode(EditorHistory.self, from: data)
        XCTAssertEqual(reopened.undo.first?.overlays, current)
        XCTAssertEqual(reopened.redo.first?.overlays, result)
    }

    func testLegacyTranslationGroupsDoNotGuessOriginalLinksAndCanBeManaged() throws {
        let source = CanvasOverlay(text: "Original", x: 0.5, y: 0.8, visibleFrom: 0, visibleUntil: 2)
        var legacy = CanvasOverlay(text: "Legacy", x: 0.5, y: 0.5, visibleFrom: 0, visibleUntil: 2)
        legacy.subtitleLanguage = "en"; legacy.subtitleTranslationGroup = UUID()
        let data = try JSONEncoder.projectEncoder.encode(legacy)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "subtitleTranslationSourceID")
        let decoded = try JSONDecoder.projectDecoder.decode(CanvasOverlay.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.subtitleTranslationSourceID)
        let items = [source, decoded]
        let group = try XCTUnwrap(SubtitleTranslationGroup.groups(items, duration: 3).first)
        XCTAssertNil(group.retranslationSources(in: items, duration: 3))
        XCTAssertEqual(try XCTUnwrap(SubtitleGroupPolicy.applying(.delete, group: group, to: items, duration: 3)), [source])
    }

    func testRepeatedTranslationAttemptsHaveIndependentIdentities() {
        let settings = SubtitleTranslationLanguageSettings(sourceLanguage: "ko", targetLanguage: "ja")
        let first = SubtitleTranslationAttempt(languages: settings)
        let second = SubtitleTranslationAttempt(languages: settings)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first.languages, second.languages)
    }

    func testTranslationTargetsExcludeGeneralTextAndRespectSelectionAndRange() {
        let caption = CanvasOverlay(text: "hello", x: 0.5, y: 0.85, visibleFrom: 1, visibleUntil: 3, subtitleRole: "caption")
        let title = CanvasOverlay(text: "Title", x: 0.5, y: 0.2, visibleFrom: 0, visibleUntil: 6)
        var locked = caption; locked.id = UUID(); locked.locked = true
        let all = [caption, title, locked]
        XCTAssertEqual(SubtitleTranslationPolicy.targets(all, scope: .all, selected: [], includeGeneralText: false, start: 0, end: 6, duration: 6), [caption])
        XCTAssertEqual(SubtitleTranslationPolicy.targets(all, scope: .selected, selected: [title.id, locked.id], includeGeneralText: false, start: 0, end: 6, duration: 6), [title])
        XCTAssertTrue(SubtitleTranslationPolicy.targets(all, scope: .range, selected: [], includeGeneralText: false, start: 3, end: 6, duration: 6).isEmpty)
        XCTAssertEqual(SubtitleTranslationPolicy.targets(all, scope: .range, selected: [], includeGeneralText: false, start: 2, end: 4, duration: 6), [caption])
    }

    func testTranslationDraftPreservesTimingOriginalAndRejectsStaleSource() throws {
        let caption = CanvasOverlay(text: "hello", x: 0.5, y: 0.85, visibleFrom: 1, visibleUntil: 3, subtitleRole: "caption")
        let options = SubtitleTranslationOptions(keepOriginal: true, verticalOffset: -0.12, scaleMultiplier: 0.8, color: "FFFFFF", language: "ko")
        let result = try XCTUnwrap(SubtitleTranslationPolicy.applying(original: [caption], translated: ["안녕"], to: [caption], options: options))
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[0], caption)
        XCTAssertNotEqual(result[1].id, caption.id)
        XCTAssertEqual(result[1].visibleFrom, caption.visibleFrom)
        XCTAssertEqual(result[1].visibleUntil, caption.visibleUntil)
        XCTAssertEqual(result[1].subtitleRole, "translation")
        XCTAssertEqual(result[1].y, 0.73, accuracy: 0.001)
        XCTAssertEqual(result[1].safeScale, 0.8, accuracy: 0.001)
        var changed = caption; changed.text = "changed"
        XCTAssertNil(SubtitleTranslationPolicy.applying(original: [caption], translated: ["안녕"], to: [changed], options: options))
        XCTAssertNil(SubtitleTranslationPolicy.applying(original: [caption], translated: [""], to: [caption], options: options))
        let replaced = try XCTUnwrap(SubtitleTranslationPolicy.applying(original: [caption], translated: ["안녕"], to: [caption], options: SubtitleTranslationOptions(keepOriginal: false, language: "ko")))
        XCTAssertEqual(replaced.first?.id, caption.id)
        XCTAssertEqual(replaced.first?.text, "안녕")
    }


    private func assertDictationPCMBufferCopy<T: Equatable>(
        format commonFormat: AVAudioCommonFormat, values: [T],
        data: (AVAudioPCMBuffer) -> UnsafePointer<UnsafeMutablePointer<T>>?
    ) throws {
        for channelCount in [AVAudioChannelCount(1), AVAudioChannelCount(2)] {
            for interleaved in [false, true] {
                let format = try XCTUnwrap(AVAudioFormat(commonFormat: commonFormat, sampleRate: 48_000,
                                                        channels: channelCount, interleaved: interleaved))
                let source = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8))
                let destination = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 6))
                source.frameLength = 3
                let sourceData = try XCTUnwrap(data(source))
                for channel in 0..<Int(channelCount) {
                    for frame in 0..<3 {
                        sourceData[channel][frame * source.stride] = values[channel * 3 + frame]
                    }
                }
                XCTAssertTrue(TextDictationPCMBufferCopy.copy(source, to: destination))
                XCTAssertEqual(destination.frameLength, 3)
                let destinationData = try XCTUnwrap(data(destination))
                // 입력 탭의 메모리를 재사용해도 복사한 샘플은 바뀌지 않아야 합니다.
                sourceData[0][0] = values[5]
                for channel in 0..<Int(channelCount) {
                    for frame in 0..<3 {
                        XCTAssertEqual(destinationData[channel][frame * destination.stride], values[channel * 3 + frame])
                    }
                }
                source.frameLength = 0
                XCTAssertTrue(TextDictationPCMBufferCopy.copy(source, to: destination))
                XCTAssertEqual(destination.frameLength, 0)
            }
        }
    }

    func testDictationPCMBufferCopyFloat32() throws {
        try assertDictationPCMBufferCopy(format: .pcmFormatFloat32,
                                         values: [Float(0.1), -0.2, 0.3, -0.4, 0.5, -0.6]) { $0.floatChannelData }
    }

    func testDictationPCMBufferCopyInt16() throws {
        try assertDictationPCMBufferCopy(format: .pcmFormatInt16,
                                         values: [Int16(100), -200, 300, -400, 500, -600]) { $0.int16ChannelData }
    }

    func testDictationPCMBufferCopyInt32() throws {
        try assertDictationPCMBufferCopy(format: .pcmFormatInt32,
                                         values: [Int32(100_000), -200_000, 300_000, -400_000, 500_000, -600_000]) { $0.int32ChannelData }
    }

    func testDictationPCMBufferCopyRejectsIncompatibleDestination() throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                                                channels: 2, interleaved: false))
        let source = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4))
        let small = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2))
        let differentFormat = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100,
                                                         channels: 2, interleaved: false))
        let different = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: differentFormat, frameCapacity: 4))
        source.frameLength = 4
        small.frameLength = 1
        different.frameLength = 1
        XCTAssertFalse(TextDictationPCMBufferCopy.copy(source, to: small))
        XCTAssertFalse(TextDictationPCMBufferCopy.copy(source, to: different))
        XCTAssertFalse(TextDictationPCMBufferCopy.copy(source, to: source))
        XCTAssertEqual(small.frameLength, 1)
        XCTAssertEqual(different.frameLength, 1)
        XCTAssertEqual(source.frameLength, 4)
    }

    func testDictationPartialResultsReplaceHypothesisAndPreserveTypedText() {
        XCTAssertEqual(TextDictationPolicy.appending("오늘", to: "제목"), "제목 오늘")
        XCTAssertEqual(TextDictationPolicy.appending("오늘 날씨", to: "제목"), "제목 오늘 날씨")
        XCTAssertEqual(TextDictationPolicy.appending("旅行", to: "東京\n"), "東京\n旅行")
        XCTAssertEqual(TextDictationPolicy.appending("  ", to: "기존"), "기존")
        XCTAssertEqual(TextDictationPolicy.appending("  Hello  ", to: ""), "Hello")
    }

    func testModernDictationReplacesVolatileSegmentsAndPreservesFinalizedText() {
        var transcript = TextDictationTranscript(locale: Locale(identifier: "ko-KR"))
        XCTAssertEqual(transcript.apply("안", start: 0, end: 1, final: false), "안")
        XCTAssertEqual(transcript.apply("안녕하세요", start: 0, end: 1.5, final: false), "안녕하세요")
        XCTAssertEqual(transcript.apply("안녕하세요", start: 0, end: 1.5, final: true), "안녕하세요")
        XCTAssertEqual(transcript.apply("여러", start: 1.5, end: 2, final: false), "안녕하세요 여러")
        XCTAssertEqual(transcript.apply("여러분", start: 1.5, end: 2.5, final: false), "안녕하세요 여러분")
        XCTAssertEqual(transcript.apply("", start: 1.5, end: 2.5, final: false), "안녕하세요")
        XCTAssertEqual(transcript.apply("여러분", start: 1.5, end: 2.5, final: true), "안녕하세요 여러분")
        XCTAssertEqual(transcript.apply("틀린 가설", start: 0, end: 1.5, final: false), "안녕하세요 여러분")
    }

    func testLiveDictationDisplaysPartialBeforeFinalizationEvenWithoutTimeRange() {
        var transcript = TextDictationTranscript(locale: Locale(identifier: "ko-KR"))
        let original = "기존 문구"
        XCTAssertEqual(TextDictationPolicy.appending(
            transcript.apply("오", start: 0, end: 0, final: false), to: original), "기존 문구 오")
        XCTAssertEqual(TextDictationPolicy.appending(
            transcript.apply("오늘", start: .nan, end: .nan, final: false), to: original), "기존 문구 오늘")
        XCTAssertEqual(TextDictationPolicy.appending(
            transcript.apply("오늘 날씨", start: 0, end: 2, final: false), to: original), "기존 문구 오늘 날씨")
        XCTAssertEqual(TextDictationPolicy.appending(
            transcript.apply("오늘 날씨", start: 0, end: 2, final: true), to: original), "기존 문구 오늘 날씨")
    }

    func testLiveDictationKeepsConfirmedTextAndDoesNotDuplicateFinalResults() {
        var transcript = TextDictationTranscript(locale: Locale(identifier: "en-US"))
        XCTAssertEqual(transcript.apply("Hello", start: 0, end: 1, final: true), "Hello")
        XCTAssertEqual(transcript.apply("Hello", start: 0, end: 1, final: true), "Hello")
        XCTAssertEqual(transcript.apply("wor", start: 1, end: 1, final: false), "Hello wor")
        XCTAssertEqual(transcript.apply("world", start: 1, end: 2, final: false), "Hello world")
        XCTAssertEqual(transcript.apply("", start: 1, end: 2, final: false), "Hello")
        XCTAssertEqual(transcript.apply("world", start: 1, end: 2, final: true), "Hello world")
        XCTAssertEqual(transcript.apply("late hypothesis", start: 0, end: 1, final: false), "Hello world")
        XCTAssertEqual(transcript.apply("", start: 0, end: 1, final: true), "Hello world")
    }

    func testLiveDictationUntimedFinalAndFollowingSegmentArePreserved() {
        var transcript = TextDictationTranscript(locale: Locale(identifier: "ja-JP"))
        XCTAssertEqual(transcript.apply("こん", start: .nan, end: .nan, final: false), "こん")
        XCTAssertEqual(transcript.apply("こんにちは", start: .nan, end: .nan, final: true), "こんにちは")
        XCTAssertEqual(transcript.apply("世界", start: 1, end: 2, final: false), "こんにちは世界")
        XCTAssertEqual(transcript.apply("世界", start: 1, end: 2, final: true), "こんにちは世界")
    }

    func testModernDictationJapaneseSegmentsDoNotInsertSpaces() {
        var transcript = TextDictationTranscript(locale: Locale(identifier: "ja-JP"))
        XCTAssertEqual(transcript.apply("こんにちは", start: 0, end: 1, final: true), "こんにちは")
        XCTAssertEqual(transcript.apply("世界", start: 1, end: 2, final: true), "こんにちは世界")
    }

    func testSiriDisabledErrorHasActionableDeviceSettingsMessage() {
        let error = NSError(domain: "kLSRErrorDomain", code: 201, userInfo: nil)
        let message = FrameLocalization.text(TextDictationPolicy.errorMessage(error), language: "ko")
        XCTAssertTrue(message.contains("Siri"))
        XCTAssertTrue(message.contains("받아쓰기"))
        XCTAssertTrue(message.contains("MDM"))
    }

    func testCaptionRecognitionCancellationBeforeContinuation() async {
        let gate = CaptionRecognitionGate()
        gate.cancel()
        do {
            let _: CaptionRecognitionGate.Segments = try await withCheckedThrowingContinuation { continuation in
                XCTAssertFalse(gate.install(continuation))
            }
            XCTFail("취소된 요청은 결과를 반환하지 않아야 합니다.")
        } catch is CancellationError {
            // 지연된 인식 콜백은 이 결과를 변경할 수 없습니다.
            gate.finish(.success([("late", 0, 1)]))
        } catch { XCTFail("예상하지 않은 오류: \(error)") }
    }

    func testCaptionRevisionRejectsChangesWithinSameProject() {
        var project = EditProject(name: "captions", clips: [])
        let before = EditorProjectState(project: project)
        project.name = "edited"
        let after = EditorProjectState(project: project, previous: before)
        XCTAssertEqual(before.project.id, after.project.id)
        XCTAssertEqual(before.project, after.project)
        XCTAssertNotEqual(before, after)
    }

    func testCaptionConditionerDoesNotAmplifySilence() {
        let silent = CaptionAudioConditioner.profile(levels: [0, 0.000001], peak: 0.000002)
        XCTAssertFalse(silent.usable)
        XCTAssertEqual(silent.gain, 1)
        XCTAssertEqual(silent.gateFloor, 0)
    }

    func testCaptionConditionerLimitsGainAndPreservesQuietSpeech() {
        let quiet = CaptionAudioConditioner.profile(levels: [0.001, 0.001, 0.02, 0.03, 0.04], peak: 0.10)
        XCTAssertTrue(quiet.usable)
        XCTAssertGreaterThan(quiet.gain, 1)
        XCTAssertLessThanOrEqual(quiet.gain, 6)
        XCTAssertLessThanOrEqual(quiet.gain * 0.10, 0.92)
        XCTAssertGreaterThan(quiet.gateFloor, 0)
        XCTAssertEqual(CaptionAudioConditioner.gateGain(level: 0, floor: quiet.gateFloor), 0.5, accuracy: 0.001)
        XCTAssertEqual(CaptionAudioConditioner.gateGain(level: 0.04, floor: quiet.gateFloor), 1, accuracy: 0.001)
        let steady = CaptionAudioConditioner.profile(levels: [0.04, 0.05, 0.05, 0.06], peak: 0.8)
        XCTAssertEqual(steady.gateFloor, 0)
        XCTAssertLessThanOrEqual(steady.gain * 0.8, 0.920001)
    }

    func testCaptionLanguageCatalogDeduplicatesEngineIdentifiers() throws {
        let rows = CaptionLanguageCatalog.entries(
            legacy: ["ko_KR", "ja_JP", "en_US", "en_GB", "zh_Hant_TW", "zh_Hans_CN", "fr_FR"],
            legacyOffline: ["ko_KR", "en_US", "en_GB", "zh_Hant_TW", "zh_Hans_CN"],
            modern: ["ko-KR", "ja-JP", "en-US"])
        XCTAssertEqual(rows.count, 7)
        let korean = try XCTUnwrap(rows.first { $0.id.lowercased() == "ko-kr" })
        XCTAssertTrue(korean.offline)
        XCTAssertEqual(korean.recognitionIdentifier, "ko-KR")
        let japanese = try XCTUnwrap(rows.first { $0.id.lowercased() == "ja-jp" })
        XCTAssertTrue(japanese.offline)
        XCTAssertTrue(rows.contains { $0.id.lowercased() == "en-gb" && $0.offline })
        XCTAssertTrue(rows.contains { $0.id.lowercased() == "en-us" && $0.offline })
        XCTAssertTrue(rows.contains { $0.id.lowercased() == "zh-hant-tw" })
        XCTAssertTrue(rows.contains { $0.id.lowercased() == "zh-hans-cn" })
        XCTAssertTrue(rows.contains { $0.id.lowercased() == "fr-fr" && !$0.offline })
    }

    func testCaptionLanguageCatalogKeepsLegacyOfflineAndModernOnlyLocales() {
        let rows = CaptionLanguageCatalog.entries(legacy: ["ja_JP", "en_US", "en-GB"],
            legacyOffline: ["ja-JP"], modern: ["it-IT"])
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows.filter(\.offline).count, 2)
        XCTAssertEqual(CaptionLanguageCatalog.canonicalIdentifier("ko_KR").lowercased(),
                       CaptionLanguageCatalog.canonicalIdentifier("ko-KR").lowercased())
    }

    func testTrackHeaderReorderRequiresVerticalMovementAfterHold() {
        XCTAssertFalse(TimelineTrackHeaderHoldBridge.canStartReorder(.zero))
        XCTAssertFalse(TimelineTrackHeaderHoldBridge.canStartReorder(CGPoint(x: 0, y: 5)))
        XCTAssertFalse(TimelineTrackHeaderHoldBridge.canStartReorder(CGPoint(x: 30, y: 10)))
        XCTAssertTrue(TimelineTrackHeaderHoldBridge.canStartReorder(CGPoint(x: 2, y: 12)))
        XCTAssertTrue(TimelineTrackHeaderHoldBridge.canStartReorder(CGPoint(x: -2, y: -12)))
    }

    func testCaptionNoSpeechIsNotARecognitionServiceFailure() {
        XCTAssertTrue(CaptionRecognitionPolicy.isNoSpeech(NSError(domain: "kAFAssistantErrorDomain", code: 1110)))
        XCTAssertFalse(CaptionRecognitionPolicy.isNoSpeech(NSError(domain: "kAFAssistantErrorDomain", code: 1101)))
        XCTAssertFalse(CaptionRecognitionPolicy.isNoSpeech(NSError(domain: "other", code: 1110)))
    }

    func testCaptionChunksPreserveSourceOffsets() {
        let chunks = CaptionRecognitionPolicy.chunks(from: 12, to: 110)
        XCTAssertEqual(chunks, [12.0..<57.0, 57.0..<102.0, 102.0..<110.0])
        XCTAssertTrue(CaptionRecognitionPolicy.chunks(from: 1, to: 1).isEmpty)
        XCTAssertTrue(CaptionRecognitionPolicy.chunks(from: .nan, to: 10).isEmpty)
    }

    func testCaptionTimingAfterSilentChunkAndSpeedChange() {
        let silent = CaptionRecognitionPolicy.cues(segments: [], sourceStart: 10, sourceEnd: 55,
            clipStart: 10, clipDuration: 30, speed: 2, cursor: 4, locale: "ko-KR")
        XCTAssertTrue(silent.isEmpty)
        let spoken = CaptionRecognitionPolicy.cues(segments: [("안녕하세요", 2, 1), ("반갑습니다", 3.1, 1)],
            sourceStart: 55, sourceEnd: 70, clipStart: 10, clipDuration: 30, speed: 2, cursor: 4, locale: "ko-KR")
        XCTAssertEqual(spoken.count, 1)
        XCTAssertEqual(spoken.first?.text, "안녕하세요 반갑습니다")
        XCTAssertEqual(spoken.first?.start ?? -1, 27.5, accuracy: 0.001)
        XCTAssertEqual(spoken.first?.end ?? -1, 28.55, accuracy: 0.001)
        let end = CaptionRecognitionPolicy.cues(segments: [("끝", 1.8, 5)], sourceStart: 68, sourceEnd: 70,
            clipStart: 10, clipDuration: 30, speed: 2, cursor: 4, locale: "ko-KR")
        XCTAssertEqual(end.first?.end ?? -1, 34, accuracy: 0.001)
    }

    func testCaptionPunctuationCJKAndOverlappingRecognition() {
        let chinese = CaptionRecognitionPolicy.cues(segments: [("你好",0,0.4),("世界",0.5,0.5),("。",1,0.1)],
            sourceStart: 0, sourceEnd: 3, clipStart: 0, clipDuration: 3, speed: 1, cursor: 0, locale: "zh-Hans")
        XCTAssertEqual(chinese.map(\.text), ["你好世界。"])
        let english = CaptionRecognitionPolicy.cues(segments: [("Hello",0,0.4),(",",0.4,0.1),("world",0.5,0.5)],
            sourceStart: 0, sourceEnd: 3, clipStart: 0, clipDuration: 3, speed: 1, cursor: 0, locale: "en-US")
        XCTAssertEqual(english.map(\.text), ["Hello, world"])
        let result = CaptionRecognitionPolicy.nonOverlapping([
            SubtitleCue(start: 0,end: 1,text: "first"), SubtitleCue(start: 0.8,end: 1.2,text: "first"),
            SubtitleCue(start: 1,end: 2,text: "second")
        ])
        XCTAssertEqual(result.map(\.text), ["first","second"])
        XCTAssertEqual(result[0].end,result[1].start,accuracy:0.001)
    }

    func testMotionGraphShowsBothAxesAndTimelineRate() {
        let a = MotionPoint(time: 2,x: 0.5,y: 0.25)
        let b = MotionPoint(time: 4,x: 0.75,y: 0.75)
        let values = MotionGraphSeries.samples(channel: .position,from:a,to:b,rate:2,speed:false)
        XCTAssertEqual(values.count,2)
        XCTAssertEqual(values[0].values.first ?? -1,0,accuracy:0.001)
        XCTAssertEqual(values[0].values.last ?? -1,25,accuracy:0.001)
        XCTAssertEqual(values[1].values.first ?? -1,-25,accuracy:0.001)
        XCTAssertEqual(values[1].values.last ?? -1,25,accuracy:0.001)
        let speed = MotionGraphSeries.samples(channel:.position,from:a,to:b,rate:2,speed:true)
        XCTAssertEqual(speed[0].values.first ?? -1,25,accuracy:0.001)
        XCTAssertEqual(speed[1].values.first ?? -1,50,accuracy:0.001)
    }

    func testMotionPathIncludesIndependentAxesAndTrimBoundaries() {
        var tracks = VisualMotionTracks()
        tracks[.positionX] = [MotionPoint(time:0,x:0,y:0), MotionPoint(time:4,x:1,y:0)]
        tracks[.positionY] = [MotionPoint(time:1,x:0.25,y:0), MotionPoint(time:3,x:0.75,y:0)]
        let draft = VisualMotionDraft(target:.main(UUID()),label:"test",timelineStart:0,duration:2,
            origin:1,rate:1,fallback:VisualMotionValue(),tracks:tracks)
        let samples = MotionPathSamples(draft:draft)
        XCTAssertEqual(samples.points.first,CGPoint(x:0.25,y:0.25))
        XCTAssertEqual(samples.points.last,CGPoint(x:0.75,y:0.75))
        XCTAssertEqual(samples.markers.count,2)
    }

    func testAllClipsScopeToggleAloneDoesNotEraseTransitions() throws {
        let first = EditClip(fileName: "first.mov", sourceDuration: 8, end: 8)
        var second = EditClip(fileName: "second.mov", sourceDuration: 4, end: 4)
        let third = EditClip(fileName: "third.mov", sourceDuration: 4, end: 4)
        second.transitionOut = "dissolve"; second.transitionTarget = third.id
        second.transitionBefore = 0.2; second.transitionAfter = 0.2
        let clips = [first, second, third]
        var draft = TransitionEditDraft(left: first, right: second, existing: nil)
        XCTAssertFalse(draft.allBoundaries)
        draft.allBoundaries = true
        XCTAssertEqual(draft.applying(to: clips), clips)
        draft.kind = "slide_left"
        let applied = draft.applying(to: clips)
        XCTAssertEqual(applied[0].transitionOut, "slide_left")
        XCTAssertEqual(applied[1].transitionOut, "slide_left")
        XCTAssertNil(applied[2].transitionOut)
        XCTAssertEqual(applied.map(\.duration), clips.map(\.duration))
    }

    func testAllClipsScopePreservesUneditedCanvasAndColorProperties() throws {
        var first = EditClip(fileName: "first.mov", sourceDuration: 8, end: 8)
        first.canvasScale = 0.8; first.tintFilter = "warm"; first.brightness = 0.1
        var second = EditClip(fileName: "second.mov", sourceDuration: 4, end: 4)
        second.canvasCenterX = 0.2; second.canvasCenterY = 0.8; second.canvasFill = true
        second.tintFilter = "cool"; second.contrast = 0.3; second.volume = 0.4
        let originals = [first, second]
        var canvas = CanvasEditDraft(clip: first, ratio: "9:16")
        XCTAssertFalse(canvas.allClips)
        canvas.allClips = true
        XCTAssertEqual(canvas.applying(to: originals), originals)
        canvas.clip.canvasScale = 1.1
        let placed = canvas.applying(to: originals)
        XCTAssertEqual(placed[1].canvasScale, 1.1)
        XCTAssertEqual(placed[1].canvasCenterX, second.canvasCenterX)
        XCTAssertEqual(placed[1].canvasCenterY, second.canvasCenterY)
        XCTAssertEqual(placed[1].canvasFill, second.canvasFill)
        var color = ColorEditDraft(clip: first)
        XCTAssertFalse(color.allClips)
        color.allClips = true
        XCTAssertEqual(color.applying(to: originals), originals)
        color.grade.brightness = 0.25
        let colored = color.applying(to: originals)
        XCTAssertEqual(colored[1].brightness, 0.25)
        XCTAssertEqual(colored[1].tintFilter, second.tintFilter)
        XCTAssertEqual(colored[1].contrast, second.contrast)
        XCTAssertEqual(colored[1].volume, second.volume)
        color.allClips = false
        XCTAssertEqual(color.applying(to: originals)[1], second)
    }

    func testAllClipsScopeEffectsScaleToDurationAndRetainExistingEffects() throws {
        let first = EditClip(fileName: "first.mov", sourceDuration: 8, end: 8)
        var second = EditClip(fileName: "second.mov", sourceDuration: 4, end: 4)
        let existing = ClipEffect(kind: "invert", start: 0.5, end: 2, intensity: 0.6)
        second.additionalEffects = [existing]; second.volume = 0.4
        let originals = [first, second]
        var draft = VideoEffectDraft(clip: first)
        XCTAssertFalse(draft.allClips)
        let id = draft.choose("glow")
        draft.set(.start, value: 2, id: id)
        draft.set(.end, value: 6, id: id)
        draft.set(.intensity, value: 0.5, id: id)
        XCTAssertEqual(draft.applying(to: originals)[1], second)
        draft.allClips = true
        let applied = draft.applying(to: originals)
        let effects = try XCTUnwrap(applied[1].additionalEffects)
        XCTAssertEqual(effects.count, 2)
        XCTAssertEqual(effects[0], existing)
        XCTAssertEqual(effects[1].start, 1)
        XCTAssertEqual(effects[1].end, 3)
        XCTAssertEqual(effects[1].intensity, 0.5)
        XCTAssertEqual(applied[1].volume, second.volume)
        var removal = VideoEffectDraft(clip: applied[0])
        removal.remove(id); removal.allClips = true
        XCTAssertEqual(removal.applying(to: applied)[1].additionalEffects, [existing])
    }

    func testAllClipsScopeRotationAndCropPreserveOtherEdits() throws {
        let first = EditClip(fileName: "first.mov", sourceDuration: 8, end: 8)
        var second = EditClip(fileName: "second.mov", sourceDuration: 4, end: 4)
        second.crop = ClipCrop(x: 0.1, y: 0.2, width: 0.4, height: 0.5)
        second.tintFilter = "warm"; second.volume = 0.4
        let clips = [first, second]
        var rotation = ClipRotationDraft(clip: first)
        XCTAssertFalse(rotation.allClips)
        rotation.clip.turnWithCrop(clockwise: true)
        XCTAssertEqual(rotation.applying(to: clips)[1], second)
        rotation.allClips = true
        var expected = second; expected.turnWithCrop(clockwise: true)
        XCTAssertEqual(rotation.applying(to: clips)[1], expected)
        XCTAssertEqual(clips[1], second)
        var crop = first; crop.crop = ClipCrop(x: 0.2, y: 0.1, width: 0.6, height: 0.7)
        let cropped = ClipCropScope.applying(original: first, edited: crop, allClips: true, to: clips)
        XCTAssertEqual(cropped[1].crop, crop.crop)
        XCTAssertEqual(cropped[1].fileName, second.fileName)
        XCTAssertEqual(cropped[1].duration, second.duration)
        XCTAssertEqual(cropped[1].tintFilter, second.tintFilter)
        XCTAssertEqual(cropped[1].volume, second.volume)
        XCTAssertEqual(ClipCropScope.applying(original: first, edited: crop, allClips: false, to: clips)[1], second)
    }

    func testAllClipsScopeAnimationRegeneratesForTargetSourceTime() throws {
        let first = EditClip(fileName: "first.mov", sourceDuration: 8, end: 8)
        var second = EditClip(fileName: "second.mov", sourceDuration: 6, start: 2, end: 6, speed: 2)
        second.advancedMask = AdvancedMask(shape: "ellipse")
        second.tintFilter = "cool"
        let project = EditProject(name: "scope", clips: [first, second])
        var draft = AdvancedVisualDraft(clip: first)
        XCTAssertFalse(draft.allClips)
        draft.animate(.fadeOut, seconds: 1.2)
        XCTAssertEqual(draft.applying(to: project).clips[1], second)
        draft.allClips = true
        let applied = draft.applying(to: project)
        XCTAssertEqual(applied.clips[1].mainMotion,
                       ClipAnimationPreset.fadeOut.tracks(start: second.start, end: second.end, length: 2.4))
        XCTAssertEqual(applied.clips[1].advancedMask, second.advancedMask)
        XCTAssertEqual(applied.clips[1].tintFilter, second.tintFilter)
        XCTAssertEqual(project.clips[1], second)
    }

    func testContextualDiamondTogglesOnlySelectedFrameAndNeverClampsOutside() {
        var draft = VisualMotionDraft(target:.main(UUID()),label:"영상",timelineStart:5,duration:4,
            origin:2,rate:2,fallback:VisualMotionValue(),tracks:VisualMotionTracks())
        XCTAssertFalse(draft.contains(4))
        XCTAssertNil(draft.key(at:4))
        XCTAssertNil(draft.toggleKey(at:4))
        XCTAssertFalse(draft.hasChanges)
        XCTAssertEqual(draft.toggleKey(at:6),4)
        XCTAssertEqual(draft.times,[4])
        XCTAssertEqual(draft.key(at:6.01),4)
        XCTAssertNil(draft.key(at:6.1))
        XCTAssertEqual(draft.toggleKey(at:8),8)
        XCTAssertEqual(draft.times,[4,8])
        XCTAssertNil(draft.toggleKey(at:6.01))
        XCTAssertEqual(draft.times,[8])
        XCTAssertNil(draft.toggleKey(at:10))
        XCTAssertEqual(draft.times,[8])
    }

    func testOrdinaryTransformsPreserveKeyTimesAndEasingWithoutAddingKeys() {
        var overlay = CanvasOverlay(text:"키프레임",x:0.5,y:0.5)
        overlay.motion = [MotionPoint(time:0,x:0.2,y:0.3,easing:"easeInOut"),
                          MotionPoint(time:4,x:0.6,y:0.7,easing:"hold")]
        overlay.scaleMotion = [MotionPoint(time:0,x:0.8,y:0,easing:"easeInOut"),
                               MotionPoint(time:4,x:1.2,y:0,easing:"hold")]
        overlay.setStaticPosition(CGPoint(x:0.5,y:0.6),at:2)
        overlay.setScale(1.2,at:2)
        XCTAssertEqual(overlay.motion?.map(\.time),[0,4])
        XCTAssertEqual(overlay.scaleMotion?.map(\.time),[0,4])
        XCTAssertEqual(overlay.motion?.first?.easing,"easeInOut")
        XCTAssertEqual(overlay.scaleMotion?.last?.easing,"hold")
        let position = MotionPoint.position(overlay.motion,at:2,fallback:.zero)
        XCTAssertEqual(position.x,0.5,accuracy:0.000001)
        XCTAssertEqual(position.y,0.6,accuracy:0.000001)
        XCTAssertEqual(overlay.scale(at:2),1.2,accuracy:0.000001)
        var pip = VideoLayer(clip:EditClip(fileName:"pip",sourceDuration:4,end:4),start:3)
        pip.rotationMotion = [MotionPoint(time:0,x:0,y:0),MotionPoint(time:4,x:40,y:0)]
        pip.setRotation(30,at:5)
        XCTAssertEqual(pip.rotationMotion?.map(\.time),[0,4])
        XCTAssertEqual(pip.rotation(at:5),30,accuracy:0.000001)
        pip.setOpacity(0.5,at:5)
        XCTAssertNil(pip.opacityMotion)
        XCTAssertEqual(pip.opacity(at:5),0.5,accuracy:0.000001)
    }

    func testInlineKeyAddAndTransformUseCurrentPlayhead() {
        let target = VisualMotionTarget.main(UUID())
        var draft = VisualMotionDraft(target:target,label:"영상",timelineStart:5,duration:4,
            origin:2,rate:2,fallback:VisualMotionValue(),tracks:VisualMotionTracks())
        // 중간에서 수동으로 추가하면 현재 프레임에만 키가 기록됩니다.
        let start = draft.storageTime(6)
        let pose = draft.value(at:6)
        draft.tracks.add(at:start,value:pose,anchor:start,fallback:pose)
        XCTAssertEqual(draft.times,[4])
        let end = draft.storageTime(8)
        draft.tracks.set(.scale,time:end,point:CGPoint(x:2,y:0),anchor:draft.storageRange.lowerBound,initial:CGPoint(x:1,y:0))
        draft.tracks.set(.position,time:end,point:CGPoint(x:0.25,y:0.5),anchor:draft.storageRange.lowerBound,initial:pose.position)
        XCTAssertEqual(draft.times,[4,8])
        XCTAssertEqual(draft.times.map { draft.globalTime($0) },[6,8])
        XCTAssertEqual(draft.value(at:7).scale,1.5,accuracy:0.0001)
        XCTAssertEqual(draft.value(at:7).position.x,0.375,accuracy:0.0001)
        XCTAssertEqual(draft.value(at:8).scale,2,accuracy:0.0001)
        XCTAssertTrue(draft.hasChanges)
    }

    func testQA75PropertySliderCreatesOnlyCursorKeyAcrossTargets() throws {
        // 메인 원본 트림/배속, PIP 상대 시간, 오버레이 프로젝트 시간, 병합 정규화 시간.
        let cases: [(VisualMotionTarget, Double, Double, Double)] = [
            (.main(UUID()), 3, 2, 10), (.pip(UUID()), 0, 1, 4),
            (.overlay(UUID()), 5, 1, 9), (.main(UUID()), 0.2, 0.15, 0.8)
        ]
        for (target, origin, rate, end) in cases {
            for channel in [VisualMotionChannel.position, .scale, .rotation, .opacity, .anchorX, .brightness] {
                var draft = VisualMotionDraft(target: target, label: "QA75", timelineStart: 5, duration: 4,
                    origin: origin, rate: rate, fallback: VisualMotionValue(), tracks: VisualMotionTracks(), storageEnd: end)
                let first = draft.storageTime(7)
                let second = draft.storageTime(8)
                let initial = channel.point(draft.fallback)
                let direction: CGFloat = channel == .opacity || channel == .anchorX ? -1 : 1
                let changed = CGPoint(x: initial.x + 0.2 * direction, y: initial.y)
                let later = CGPoint(x: initial.x + 0.4 * direction, y: initial.y)
                XCTAssertNil(draft.setPropertyKey(channel, point: changed, at: 7, frameDuration: 1.0/30, autoKey: false))
                XCTAssertFalse(draft.hasChanges)
                XCTAssertEqual(draft.setPropertyKey(channel, point: changed, at: 7, frameDuration: 1.0/30, autoKey: true), first)
                XCTAssertEqual(draft.times, [first])
                XCTAssertEqual(draft.tracks[channel]?.count, 1)
                XCTAssertEqual(channel.point(draft.value(at: 5)).x, changed.x, accuracy: 0.000001)
                XCTAssertEqual(channel.point(draft.value(at: 9)).x, changed.x, accuracy: 0.000001)
                // 반복 슬라이더/숫자 조절은 같은 키를 수정하며 끝점은 생성하지 않습니다.
                XCTAssertEqual(draft.setPropertyKey(channel, point: changed, at: 7, frameDuration: 1.0/30, autoKey: false), first)
                XCTAssertEqual(draft.times, [first])
                XCTAssertNil(draft.setPropertyKey(channel, point: later, at: 8, frameDuration: 1.0/30, autoKey: false))
                XCTAssertNil(draft.setPropertyKey(channel, point: later, at: 4, frameDuration: 1.0/30, autoKey: true))
                XCTAssertEqual(draft.setPropertyKey(channel, point: later, at: 8, frameDuration: 1.0/30, autoKey: true), second)
                XCTAssertEqual(draft.times, [first, second])
                XCTAssertEqual(channel.point(draft.value(at: 7.5)).x, (changed.x + later.x) / 2, accuracy: 0.000001)
                let decoded = try JSONDecoder().decode(VisualMotionTracks.self, from: JSONEncoder().encode(draft.tracks))
                XCTAssertEqual(decoded, draft.tracks)
                XCTAssertEqual(decoded.times(in: draft.storageRange), [first, second])
            }
        }
    }

    func testQA75PropertySliderPreservesExistingAndHiddenKeysAndIndependentAxes() throws {
        let hidden = MotionPoint(time: 0, x: 0.1, y: 0, easing: "hold")
        let existing = MotionPoint(time: 4, x: 0.4, y: 0, easing: "easeInOut")
        let other = MotionPoint(time: 6, x: 2, y: 0, easing: "hold")
        let tracks = VisualMotionTracks(scale: [other], positionX: [hidden, existing])
        var draft = VisualMotionDraft(target: .main(UUID()), label: "XY", timelineStart: 10, duration: 6,
            origin: 2, rate: 1, fallback: VisualMotionValue(), tracks: tracks)
        XCTAssertTrue(draft.tracks.hasIndependentPosition)
        // Y 채널이 비어 있어도 새 Y 키는 커서에만 추가, X 및 다른 채널 원형 보존.
        XCTAssertEqual(draft.setPropertyKey(.positionY, point: CGPoint(x: 0.7, y: 0), at: 13,
            frameDuration: 1.0/30, autoKey: true), 5)
        XCTAssertEqual(draft.tracks.positionY?.map(\.time), [5])
        XCTAssertEqual(draft.tracks.positionX, [hidden, existing])
        XCTAssertEqual(draft.tracks.scale, [other])
        let before = draft
        XCTAssertNil(draft.setPropertyKey(.position, point: CGPoint(x: 0.5, y: 0.5), at: 13,
            frameDuration: 1.0/30, autoKey: false))
        XCTAssertEqual(draft, before)
        XCTAssertEqual(draft.setPropertyKey(.position, point: CGPoint(x: 0.5, y: 0.5), at: 13,
            frameDuration: 1.0/30, autoKey: true), 5)
        XCTAssertEqual(draft.tracks.positionX?.map(\.time), [0, 4, 5])
        XCTAssertEqual(draft.tracks.positionY?.map(\.time), [5])
        XCTAssertEqual(draft.tracks.positionX?.first, hidden)
        XCTAssertEqual(draft.tracks.positionX?[1], existing)
        XCTAssertEqual(draft.tracks.scale, [other])
        XCTAssertEqual(draft.setPropertyKey(.positionX, point: CGPoint(x: 0.6, y: 0), at: 12,
            frameDuration: 1.0/30, autoKey: false), 4)
        XCTAssertEqual(draft.tracks.positionX?[1].easing, "easeInOut")
        XCTAssertFalse(draft.times.contains(2))
    }

    func testInlineMotionPresetPreservesOtherChannelsAndTrimmedKeys() {
        let target = VisualMotionTarget.main(UUID())
        var tracks = VisualMotionTracks()
        tracks.position = [MotionPoint(time:0,x:0.2,y:0.3),MotionPoint(time:4,x:0.8,y:0.9)]
        tracks.scale = [MotionPoint(time:0,x:1,y:0),MotionPoint(time:8,x:2,y:0)]
        tracks.rotation = [MotionPoint(time:4,x:30,y:0)]
        tracks.opacity = [MotionPoint(time:4,x:0.5,y:0)]
        var draft = VisualMotionDraft(target:target,label:"영상",timelineStart:4,duration:2,
            origin:2,rate:2,fallback:VisualMotionValue(),tracks:tracks,panRange:VisualPanRange(start:2,end:5))
        XCTAssertTrue(draft.hasPositionScaleKeys)
        for preset in VisualMotionPreset.allCases {
            XCTAssertTrue(draft.applyPreset(preset))
            XCTAssertEqual(draft.tracks.rotation,tracks.rotation)
            XCTAssertEqual(draft.tracks.opacity,tracks.opacity)
            XCTAssertEqual(draft.tracks.position?.first,tracks.position?.first)
            XCTAssertEqual(draft.tracks.scale?.last,tracks.scale?.last)
            XCTAssertEqual(draft.times,[2,4,6])
            XCTAssertNil(draft.panRange)
            let (first,last) = preset.endpoints
            XCTAssertEqual(draft.value(at:4).scale,first.scale,accuracy:0.0001)
            XCTAssertEqual(draft.value(at:6).scale,last.scale,accuracy:0.0001)
            XCTAssertEqual(draft.value(at:4).position,first.position)
            XCTAssertEqual(draft.value(at:6).position,last.position)
        }
        var overlay = VisualMotionDraft(target:.overlay(UUID()),label:"스티커",timelineStart:0,duration:2,
            origin:0,rate:1,fallback:VisualMotionValue(),tracks:VisualMotionTracks())
        XCTAssertFalse(overlay.applyPreset(.zoomIn))
        XCTAssertFalse(overlay.hasChanges)
    }

    func testVisualMotionUsesSourceTimeThroughClipTrimSpeedAndSplit() throws {
        let fallback = VisualMotionValue()
        var tracks = VisualMotionTracks()
        tracks.set(.scale,time:1,point:CGPoint(x:1,y:0),anchor:1,initial:CGPoint(x:1,y:0))
        tracks.set(.scale,time:5,point:CGPoint(x:3,y:0),anchor:1,initial:CGPoint(x:1,y:0))
        var clip = EditClip(fileName:"motion.mp4",sourceDuration:8,start:1,end:7)
        clip.mainMotion = tracks
        XCTAssertEqual(clip.visualMotion(at:2).scale,2,accuracy:0.000001)
        var trimmed = clip; trimmed.start = 3
        XCTAssertEqual(trimmed.visualMotion(at:0).scale,2,accuracy:0.000001)
        trimmed.speed = 2
        XCTAssertEqual(trimmed.visualMotion(at:0.5).scale,2.5,accuracy:0.000001)
        var left = clip; left.end = 3
        var right = clip; right.id = UUID(); right.start = 3
        XCTAssertEqual(left.visualMotion(at:left.duration),right.visualMotion(at:0))
        XCTAssertEqual(PreviewClipOptimizer.coalesced([left,right]).count,2)
        XCTAssertEqual(try JSONDecoder().decode(EditClip.self,from:JSONEncoder().encode(clip)),clip)
        var legacy = clip; legacy.mainMotion = nil
        XCTAssertEqual(legacy.visualMotion(at:2),fallback)
    }

    func testCommonEditorGridFitsNormalPanelAndPreservesActionSlots() {
        XCTAssertEqual(EditorActionLayout.columns,4)
        XCTAssertEqual(EditorActionLayout.standardGridHeight, EditorPlatformUI.isDesktop ? 111 : 95)
        XCTAssertEqual(EditorActionLayout.copyIndex,4)
        XCTAssertEqual(EditorActionLayout.deleteIndex,6)
        XCTAssertEqual(EditorActionLayout.moreIndex,7)
        let panel = EditorStandardPanelLayout.toolHeight(available: 800)
        XCTAssertLessThanOrEqual(44+2+EditorActionLayout.standardGridHeight+4,panel)
    }

    func testStandardToolPanelAndTimelineGeometryRemainBounded() {
        XCTAssertEqual(EditorStandardPanelLayout.toolHeight(available: 800), EditorPlatformUI.isDesktop ? 165 : 145)
        XCTAssertEqual(EditorStandardPanelLayout.toolHeight(available: 400),120)
        XCTAssertEqual(EditorStandardPanelLayout.toolHeight(available: 200),76)
        XCTAssertEqual(EditorStandardPanelLayout.timelineHeight(available: 800,
            hasAdditionalTracks: true,hasAudioTracks: true,storedHeight: nil,focused: false),320)
        XCTAssertEqual(EditorStandardPanelLayout.timelineHeight(available: 800,
            hasAdditionalTracks: true,hasAudioTracks: true,storedHeight: 260,focused: false),260)
        XCTAssertEqual(EditorStandardPanelLayout.timelineHeight(available: 800,
            hasAdditionalTracks: true,hasAudioTracks: true,storedHeight: 260,focused: false,translation: 20),240)
        let focused = EditorStandardPanelLayout.timelineHeight(available: 800,
            hasAdditionalTracks: true,hasAudioTracks: true,storedHeight: 260,focused: true)
        XCTAssertGreaterThan(focused,320)
        XCTAssertLessThanOrEqual(focused+EditorStandardPanelLayout.toolHeight(available: 800)+168,800)
    }

    func testCompactBottomPanelOnlyReservesSpaceForVisibleTools() {
        typealias Layout = EditorStandardPanelLayout
        XCTAssertEqual(Layout.toolHeight(available: 800, mode: .navigation), EditorPlatformUI.isDesktop ? 66 : 58)
        XCTAssertEqual(Layout.toolHeight(available: 800, mode: .inspectorCollapsed), EditorPlatformUI.isDesktop ? 96 : 88)
        XCTAssertEqual(Layout.toolHeight(available: 800, mode: .inspectorExpanded), EditorPlatformUI.isDesktop ? 152 : 136)
        XCTAssertEqual(Layout.toolHeight(available: 800, mode: .trackEditing), EditorPlatformUI.isDesktop ? 165 : 145)
        XCTAssertEqual(Layout.toolHeight(available: 400, mode: .navigation), EditorPlatformUI.isDesktop ? 66 : 58)
        XCTAssertEqual(Layout.toolHeight(available: 400, mode: .trackEditing), 120)
        let normalTimeline = Layout.timelineHeight(available: 800,
            hasAdditionalTracks: true, hasAudioTracks: true, storedHeight: nil, focused: false, mode: .navigation)
        let trackTimeline = Layout.timelineHeight(available: 800,
            hasAdditionalTracks: true, hasAudioTracks: true, storedHeight: nil, focused: false, mode: .trackEditing)
        XCTAssertEqual(normalTimeline, trackTimeline)
        let focusedNavigation = Layout.timelineHeight(available: 800,
            hasAdditionalTracks: true, hasAudioTracks: true, storedHeight: nil, focused: true, mode: .navigation)
        let focusedEditing = Layout.timelineHeight(available: 800,
            hasAdditionalTracks: true, hasAudioTracks: true, storedHeight: nil, focused: true, mode: .trackEditing)
        XCTAssertGreaterThan(focusedNavigation, focusedEditing)
        XCTAssertLessThanOrEqual(focusedNavigation + Layout.toolHeight(available: 800, mode: .navigation) + 168, 800)
    }

    func testDetailWorkspaceExpansionKeepsStoredRatioAndClamps() {
        let stored = 0.61
        let base = EditorDetailWorkspaceMath.base(stored: stored,fallback: 0.65,expanded: false)
        XCTAssertEqual(base,stored)
        let expanded = EditorDetailWorkspaceMath.base(stored: stored,fallback: 0.65,expanded: true)
        let normalFraction = StickerPanelLayout.fraction(base,available: 700,landscape: false)
        let expandedFraction = StickerPanelLayout.fraction(expanded,available: 700,landscape: false)
        XCTAssertGreaterThan(expandedFraction,normalFraction)
        XCTAssertLessThanOrEqual(expandedFraction,0.8)
        XCTAssertEqual(EditorDetailWorkspaceMath.base(stored: stored,fallback: 0.65,expanded: false),stored)
        XCTAssertEqual(EditorDetailWorkspaceMath.base(stored: .nan,fallback: 0.65,expanded: false),0.65)
    }

    func testExistingTimelineMarkerSelectsExactSourceKeyWithoutMutation() throws {
        let id = UUID()
        var tracks = VisualMotionTracks()
        tracks.position = [MotionPoint(time: 2,x: 0.5,y: 0.5),MotionPoint(time: 5.123,x: 0.8,y: 0.4),MotionPoint(time: 8,x: 0.4,y: 0.5)]
        let draft = VisualMotionDraft(target: .main(id),label: "영상",timelineStart: 10,duration: 3,
            origin: 2,rate: 2,fallback: VisualMotionValue(),tracks: tracks)
        let global = draft.globalTime(5.123)
        XCTAssertEqual(try XCTUnwrap(draft.existingMarkerKey(at: global)),5.123,accuracy: 0.000001)
        XCTAssertEqual(draft.existingMarkerKey(at: 10),2)
        XCTAssertEqual(draft.existingMarkerKey(at: 13),8)
        XCTAssertNil(draft.existingMarkerKey(at: global+0.01))
        XCTAssertNil(draft.existingMarkerKey(at: 9))
        XCTAssertNil(draft.existingMarkerKey(at: .nan))
        XCTAssertFalse(draft.hasChanges)
        XCTAssertEqual(draft.tracks,tracks)
    }

    func testDetailWorkspaceSelectedTimeAndDirectValueInput() throws {
        XCTAssertEqual(EditorDetailWorkspaceMath.fraction(time: 3,range: 5...10),0)
        XCTAssertEqual(EditorDetailWorkspaceMath.fraction(time: 7.5,range: 5...10),0.5)
        XCTAssertEqual(EditorDetailWorkspaceMath.fraction(time: 12,range: 5...10),1)
        XCTAssertEqual(EditorDetailWorkspaceMath.fraction(time: 5,range: 5...5),0)
        XCTAssertEqual(try XCTUnwrap(EditorDetailWorkspaceMath.number(" 150,5 ",range: 0.25...4,multiplier: 100)),1.505,accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(EditorDetailWorkspaceMath.number("-30",range: -360...360,multiplier: 1)),-30)
        XCTAssertNil(EditorDetailWorkspaceMath.number("NaN",range: 0...1,multiplier: 1))
        XCTAssertNil(EditorDetailWorkspaceMath.number("101",range: 0...1,multiplier: 100))
        XCTAssertNil(EditorDetailWorkspaceMath.number("abc",range: 0...1,multiplier: 1))
    }

    func testKeyframeWorkspaceChannelSelectionAndCollisionAreAtomic() {
        var tracks = VisualMotionTracks()
        tracks.position = [MotionPoint(time:0,x:0.2,y:0.3),MotionPoint(time:2,x:0.8,y:0.9)]
        tracks.scale = [MotionPoint(time:0,x:1,y:0),MotionPoint(time:2,x:2,y:0)]
        let selected: Set<MotionKeyReference> = [.init(channel:.position,time:0)]
        let old = tracks
        XCTAssertFalse(tracks.moveSelection(selected,delta:2,in:0...4))
        XCTAssertEqual(tracks,old)
        XCTAssertFalse(tracks.moveSelection(selected,delta:-1,in:0...4))
        XCTAssertTrue(tracks.moveSelection(selected,delta:1,in:0...4))
        XCTAssertEqual(tracks.position?.map(\.time),[1,2])
        XCTAssertEqual(tracks.scale,old.scale)
        tracks.remove(.position,at:1)
        XCTAssertEqual(tracks.position?.map(\.time),[2])
        XCTAssertEqual(tracks.scale,old.scale)
    }

    func testKeyframeWorkspaceBezierSpatialAndLegacyCurves() throws {
        XCTAssertEqual(MotionInterpolation.progress("linear",at:0.25),0.25,accuracy:0.00001)
        XCTAssertEqual(MotionInterpolation.progress("hold",at:0.99),0)
        let custom = MotionInterpolation.bezier(0.25,0.25,0.75,0.75)
        XCTAssertEqual(MotionInterpolation.progress(custom,at:0.35),0.35,accuracy:0.00001)
        for curve in ["bounce","elastic","overshoot",custom] {
            XCTAssertEqual(MotionInterpolation.progress(curve,at:0),0)
            XCTAssertEqual(MotionInterpolation.progress(curve,at:1),1)
        }
        let a = MotionPoint(time:0,x:0,y:0,easing:"linear|0.5")
        let b = MotionPoint(time:2,x:1,y:0)
        let mid = MotionPoint.position([a,b],at:1,fallback:.zero)
        XCTAssertEqual(mid.x,0.5,accuracy:0.00001)
        XCTAssertEqual(mid.y,0.25,accuracy:0.00001)
        let restored = try JSONDecoder().decode(MotionPoint.self,from:JSONEncoder().encode(a))
        XCTAssertEqual(restored,a)
    }

    func testKeyframeWorkspaceClipboardRateReverseAndRejectedPaste() throws {
        var source = VisualMotionTracks()
        source.scale = [MotionPoint(time:2,x:1,y:0,easing:"easeIn"),MotionPoint(time:6,x:2,y:0)]
        let selected: Set<MotionKeyReference> = [.init(channel:.scale,time:2),.init(channel:.scale,time:6)]
        let clipboard = try XCTUnwrap(MotionKeyClipboard(tracks:source,selection:selected,rate:2))
        XCTAssertEqual(clipboard.duration,2)
        var destination = VisualMotionTracks()
        XCTAssertNotNil(destination.paste(clipboard.reversed(),at:1,rate:0.5,in:0...4,allowed:[.scale]))
        XCTAssertEqual(destination.scale?.map(\.time),[1,2])
        XCTAssertEqual(destination.scale?.first?.x,2)
        XCTAssertEqual(destination.value(at:1.5,fallback:VisualMotionValue()).scale,1.25,accuracy:0.00001)
        let old = destination
        XCTAssertNil(destination.paste(clipboard,at:1,rate:1,in:0...4,allowed:[.scale]))
        XCTAssertEqual(destination,old)
        XCTAssertNil(destination.paste(clipboard,at:0,rate:1,in:0...4,allowed:[.opacity]))
    }

    func testKeyframeWorkspaceFrameSnapAndAnimatedColorRoundTrip() throws {
        var clip = EditClip(fileName:"main",sourceDuration:10,start:2,end:8,speed:2)
        clip.brightness = -0.1
        var tracks = VisualMotionTracks()
        tracks.set(.brightness,time:2,point:CGPoint(x:-0.1,y:0),anchor:2,initial:CGPoint(x:-0.1,y:0))
        tracks.set(.brightness,time:6,point:CGPoint(x:0.3,y:0),anchor:2,initial:CGPoint(x:-0.1,y:0))
        clip.mainMotion = tracks
        XCTAssertEqual(try XCTUnwrap(clip.animatedColor(at:1).brightness),0.1,accuracy:0.00001)
        XCTAssertEqual(clip.brightness,-0.1)
        var trimmed = clip; trimmed.start = 4
        XCTAssertEqual(try XCTUnwrap(trimmed.animatedColor(at:0).brightness),0.1,accuracy:0.00001)
        let restored = try JSONDecoder().decode(EditClip.self,from:JSONEncoder().encode(clip))
        XCTAssertEqual(restored,clip)
        let draft = VisualMotionDraft(target:.main(clip.id),label:"main",timelineStart:1,duration:3,
            origin:2,rate:2,fallback:VisualMotionValue(),tracks:tracks)
        XCTAssertEqual(draft.snappedStorageTime(1.043,frameDuration:1.0/24),2+2.0/24,accuracy:0.00001)
        XCTAssertEqual(draft.snappedStorageTime(4,frameDuration:1.0/24),8,accuracy:0.00001)
    }

    func testVisualMotionChannelsHoldMoveCopyAndPanRange() throws {
        var tracks = VisualMotionTracks()
        tracks.set(.rotation,time:0,point:CGPoint(x:0,y:0),anchor:0,initial:.zero)
        tracks.set(.rotation,time:2,point:CGPoint(x:90,y:0),anchor:0,initial:.zero)
        tracks.setEasing("hold",at:0)
        XCTAssertEqual(tracks.value(at:1,fallback:VisualMotionValue()).rotation,0)
        XCTAssertEqual(tracks.value(at:2,fallback:VisualMotionValue()).rotation,90)
        let oldRotation = tracks.rotation
        tracks.replacePan(start:1,end:3,first:VisualMotionValue(),
            last:VisualMotionValue(position:CGPoint(x:0.25,y:0.6),scale:2),in:0...4)
        XCTAssertEqual(tracks.rotation,oldRotation)
        XCTAssertEqual(tracks.value(at:0.5,fallback:VisualMotionValue()).scale,1)
        XCTAssertEqual(tracks.value(at:2,fallback:VisualMotionValue()).scale,1.5,accuracy:0.001)
        XCTAssertEqual(tracks.value(at:3.5,fallback:VisualMotionValue()).scale,2)
        let before = tracks
        XCTAssertFalse(tracks.move(from:1,to:2,in:0...4))
        XCTAssertEqual(tracks,before)
        XCTAssertTrue(tracks.move(from:1,to:0.5,in:0...4))
        XCTAssertTrue(tracks.times(in:0...4).contains(0.5))
        XCTAssertFalse(tracks.times(in:0...4).contains(1))
        tracks.remove(at:0.5)
        XCTAssertFalse(tracks.times(in:0...4).contains(0.5))
        XCTAssertEqual(MainVisualMotion.panPosition(CGPoint(x:-4,y:4),scale:2),CGPoint(x:0,y:1))
    }

    func testMotionDraftCommitsOnlySelectedTargetAndRoundTrips() throws {
        let clip = EditClip(fileName:"main",sourceDuration:7,start:1,end:6,speed:2)
        let overlay = CanvasOverlay(text:"안녕",x:0.2,y:0.3)
        let pip = VideoLayer(clip:EditClip(fileName:"pip",sourceDuration:3,end:3),start:0.5)
        var project = EditProject(name:"motion",clips:[clip])
        project.overlays = [overlay]; project.videoLayers = [pip]
        var draft = VisualMotionDraft(target:.main(clip.id),label:"영상",timelineStart:0,duration:clip.duration,
            origin:clip.start,rate:2,fallback:VisualMotionValue(),tracks:VisualMotionTracks())
        XCTAssertFalse(draft.hasChanges)
        XCTAssertEqual(draft.storageTime(1),3)
        XCTAssertEqual(draft.globalTime(3),1)
        draft.tracks.replacePan(start:2,end:4,first:VisualMotionValue(),last:VisualMotionValue(scale:2),in:draft.storageRange)
        draft.panRange = VisualPanRange(start:2,end:4)
        let updated = draft.applying(to:project)
        XCTAssertNil(project.clips[0].mainMotion)
        XCTAssertEqual(updated.clips[0].mainPanRange,draft.panRange)
        XCTAssertEqual(updated.canvasOverlays,[overlay])
        XCTAssertEqual(updated.videoLayers,[pip])
        XCTAssertEqual(updated.duration,project.duration)
        let roundTrip = try JSONDecoder().decode(EditProject.self,from:JSONEncoder().encode(updated))
        XCTAssertEqual(roundTrip.clips,updated.clips)

        var overlayDraft = VisualMotionDraft(target:.overlay(overlay.id),label:"텍스트",timelineStart:0,duration:2,origin:0,
            rate:1,fallback:VisualMotionValue(position:CGPoint(x:overlay.x,y:overlay.y)),tracks:overlay.visualTracks)
        overlayDraft.tracks.set(.position,time:1,point:CGPoint(x:0.8,y:0.9),anchor:0,initial:CGPoint(x:0.2,y:0.3))
        let afterOverlay = overlayDraft.applying(to:updated)
        XCTAssertEqual(afterOverlay.clips,updated.clips)
        XCTAssertEqual(afterOverlay.canvasOverlays[0].motion,overlayDraft.tracks.position)
        XCTAssertEqual(afterOverlay.videoLayers,updated.videoLayers)
        var pipDraft = VisualMotionDraft(target:.pip(pip.id),label:"PIP",timelineStart:0.5,duration:2,origin:0,
            rate:1,fallback:VisualMotionValue(),tracks:pip.visualTracks)
        pipDraft.tracks.set(.opacity,time:1,point:CGPoint(x:0.3,y:0),anchor:0,initial:CGPoint(x:1,y:0))
        let afterPIP = pipDraft.applying(to:afterOverlay)
        let newPIP = try XCTUnwrap(afterPIP.videoLayers?.first)
        XCTAssertEqual(newPIP.opacity(at:1.5),0.3,accuracy:0.001)
        XCTAssertEqual(afterPIP.canvasOverlays,afterOverlay.canvasOverlays)
    }

    @MainActor
    func testAnimatedColorPausedPreviewMatchesCommittedFrame() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let library = ProjectLibrary(documentsDirectory:directory)
        var project = EditProject(name:"색상 키프레임",clips:[],canvas:"16:9")
        let file = library.projectFile("source.mp4",projectID:project.id)
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        let image = UIGraphicsImageRenderer(size:CGSize(width:128,height:72)).image { ctx in
            UIColor(white:0.3,alpha:1).setFill()
            ctx.fill(CGRect(x:0,y:0,width:128,height:72))
        }
        _ = try await StillImageMovieWriter.write(imageData:try XCTUnwrap(image.pngData()),to:file)
        var clip = EditClip(fileName:file.lastPathComponent,sourceDuration:3,end:3)
        project.clips = [clip]
        let prepared = try await CompositionBuilder.make(project:project,library:library,quality:.p480,forceCustomVideoComposition:true)
        var keys = VisualMotionTracks()
        keys.set(.brightness,time:0,point:CGPoint(x:0,y:0),anchor:0,initial:.zero)
        keys.set(.brightness,time:2,point:CGPoint(x:0.3,y:0),anchor:0,initial:.zero)
        clip.mainMotion = keys
        project.clips = [clip]
        let committed = try await CompositionBuilder.make(project:project,library:library,quality:.p480)
        XCTAssertNotNil(committed.videoComposition.customVideoCompositorClass)
        let base = try await EditorPausedFrameRenderer.shared.frame(asset:prepared.composition,videoComposition:prepared.videoComposition,time:1)
        let draft = try await EditorPausedFrameRenderer.shared.frame(asset:prepared.composition,videoComposition:prepared.videoComposition,time:1,canvasOverrides:[clip.id:clip])
        let final = try await EditorPausedFrameRenderer.shared.frame(asset:committed.composition,videoComposition:committed.videoComposition,time:1)
        func red(_ frame: CGImage) throws -> UInt8 {
            let sample = try XCTUnwrap(frame.cropping(to:CGRect(x:CGFloat(frame.width/2),y:CGFloat(frame.height/2),width:1,height:1)))
            var rgba = [UInt8](repeating:0,count:4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                context.draw(sample,in:CGRect(x:0,y:0,width:1,height:1))
                return true
            }
            XCTAssertTrue(ok)
            return rgba[0]
        }
        XCTAssertGreaterThan(try red(draft),try red(base))
        XCTAssertEqual(try red(draft),try red(final))
    }

    @MainActor
    func testMainMotionPreviewOverridesMatchCommittedRendering() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let library = ProjectLibrary(documentsDirectory:directory)
        var project = EditProject(name:"팬 앤 줌",clips:[],canvas:"16:9")
        let file = library.projectFile("source.mp4",projectID:project.id)
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        let image = UIGraphicsImageRenderer(size:CGSize(width:128,height:72)).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x:0,y:0,width:64,height:72))
            UIColor.blue.setFill(); ctx.fill(CGRect(x:64,y:0,width:64,height:72))
        }
        _ = try await StillImageMovieWriter.write(imageData:try XCTUnwrap(image.pngData()),to:file)
        let original = EditClip(fileName:file.lastPathComponent,sourceDuration:3,end:3)
        project.clips = [original]
        let prepared = try await CompositionBuilder.make(project:project,library:library,quality:.p480,forceCustomVideoComposition:true)
        var clip = original; var tracks = VisualMotionTracks()
        tracks.replacePan(start:0,end:2,first:VisualMotionValue(),last:VisualMotionValue(position:CGPoint(x:0,y:0.5),scale:2),in:0...3)
        clip.mainMotion = tracks; project.clips = [clip]
        let committed = try await CompositionBuilder.make(project:project,library:library,quality:.p480)
        XCTAssertNotNil(committed.videoComposition.customVideoCompositorClass)
        let duration = try await committed.composition.load(.duration)
        XCTAssertEqual(duration.seconds,3,accuracy:0.05)
        let fast = try await EditorPausedFrameRenderer.shared.frame(asset:prepared.composition,videoComposition:prepared.videoComposition,time:2,canvasOverrides:[clip.id:clip])
        let rendered = try await EditorPausedFrameRenderer.shared.frame(asset:committed.composition,videoComposition:committed.videoComposition,time:2)
        func center(_ frame: CGImage) throws -> [UInt8] {
            let sample = try XCTUnwrap(frame.cropping(to:CGRect(x:CGFloat(frame.width/2),y:CGFloat(frame.height/2),width:1,height:1)))
            var rgba = [UInt8](repeating:0,count:4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let ctx = CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                ctx.draw(sample,in:CGRect(x:0,y:0,width:1,height:1)); return true
            }
            XCTAssertTrue(ok); return rgba
        }
        let a = try center(fast), b = try center(rendered)
        XCTAssertGreaterThan(a[2],150)
        XCTAssertLessThan(a[0],70)
        XCTAssertEqual(a,b)
        // 내보내기/AVPlayer와 동일한 AVVideoComposition 경로도 확인합니다.
        let generator = AVAssetImageGenerator(asset:committed.composition)
        generator.videoComposition = committed.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (frame,_) = try await generator.image(at:CMTime(seconds:2,preferredTimescale:600))
        XCTAssertGreaterThan(try center(frame)[2],150)
    }

    func testTransitionCatalogAndDraftPreserveTimeline() throws {
        XCTAssertEqual(TransitionCatalog.entries.count, 48)
        XCTAssertEqual(Set(TransitionCatalog.entries.map(\.id)).count, 48)
        let legacy = ["fade_black","fade_white","slide_left","slide_right","slide_up","slide_down","zoom","blur","spin","wipe"]
        XCTAssertTrue(legacy.allSatisfy { TransitionCatalog.byID[$0] != nil })
        XCTAssertTrue(TransitionCatalog.filtered(category:"전체",search:"디졸브",favorites:[]).contains { $0.id == "dissolve" })
        XCTAssertEqual(TransitionCatalog.filtered(category:"즐겨찾기",search:"",favorites:["glitch"]).map(\.id), ["glitch"])

        var a = EditClip(fileName:"a",sourceDuration:5,start:1,end:4)
        let b = EditClip(fileName:"b",sourceDuration:4,end:4)
        let c = EditClip(fileName:"c",sourceDuration:2,end:2)
        a.tintFilter = "warm"
        a.transitionOut = "fade_black"; a.transitionTarget = b.id; a.transitionDuration = 0.6
        let source = [a,b,c]
        let existing = try XCTUnwrap(TransitionTiming.resolved(source)[0])
        var draft = TransitionEditDraft(left:a,right:b,existing:existing)
        XCTAssertEqual(draft.applying(to:source),source)
        draft.kind = "slide_left"; draft.before = 0.7; draft.after = 0.25
        let edited = draft.applying(to:source)
        XCTAssertEqual(edited[0].transitionTarget,b.id)
        XCTAssertEqual(edited[0].transitionBefore,0.7)
        XCTAssertEqual(edited[0].transitionAfter,0.25)
        XCTAssertEqual(edited[0].tintFilter,"warm")
        XCTAssertEqual(edited[0].start,a.start)
        XCTAssertEqual(edited[0].end,a.end)
        XCTAssertEqual(edited[1],b)
        XCTAssertEqual(edited[2],c)
        XCTAssertEqual(edited.map(\.duration),source.map(\.duration))
        XCTAssertEqual(try JSONDecoder().decode([EditClip].self,from:JSONEncoder().encode(edited)), edited)
        XCTAssertEqual(draft.applying(to:[b,a,c]), [b,a,c])
        draft.allBoundaries = true
        let all = draft.applying(to:source)
        XCTAssertEqual(all[1].transitionTarget,c.id)
        XCTAssertNil(all[2].transitionTarget)
        draft.kind = nil
        XCTAssertTrue(draft.applying(to:all).allSatisfy { $0.transitionOut == nil })
    }

    func testTransitionTimingClampsAndAvoidsAdjacentOverlap() throws {
        var a = EditClip(fileName:"a",sourceDuration:3,end:3)
        var b = EditClip(fileName:"b",sourceDuration:1,end:1)
        let c = EditClip(fileName:"c",sourceDuration:2,end:2)
        a.transitionOut = "dissolve"; a.transitionTarget = b.id
        a.transitionBefore = 8; a.transitionAfter = 1
        b.transitionOut = "zoom"; b.transitionTarget = c.id
        b.transitionBefore = 1; b.transitionAfter = 0
        let timings = TransitionTiming.resolved([a,b,c])
        let first = try XCTUnwrap(timings[0]), second = try XCTUnwrap(timings[1])
        XCTAssertEqual(first.before,3,accuracy:0.001)
        XCTAssertEqual(first.after+second.before,1,accuracy:0.001)
        XCTAssertEqual(second.after,0)
        a.transitionBefore = .nan
        XCTAssertEqual(TransitionTiming.raw(left:a,right:b)?.before,0)
        a.transitionTarget = c.id
        XCTAssertNil(TransitionTiming.raw(left:a,right:b))
    }

    func testAllTransitionRenderersPreserveEndpointsAndOpaqueFrames() throws {
        let bounds = CGRect(x:0,y:0,width:64,height:36)
        let a = CIImage(color:CIColor(red:1,green:0.1,blue:0.2)).cropped(to:bounds)
        let b = CIImage(color:CIColor(red:0.2,green:0.8,blue:1)).cropped(to:bounds)
        let context = CIContext(options:[.useSoftwareRenderer:true])
        let space = try XCTUnwrap(CGColorSpace(name:CGColorSpace.sRGB))
        func pixels(_ image: CIImage) -> [UInt8] {
            var data = [UInt8](repeating:0,count:64*36*4)
            data.withUnsafeMutableBytes { bytes in
                if let buffer = bytes.baseAddress {
                    context.render(image,toBitmap:buffer,rowBytes:64*4,bounds:bounds,format:.RGBA8,colorSpace:space)
                }
            }
            return data
        }
        let original = pixels(a), destination = pixels(b)
        for entry in TransitionCatalog.entries {
            XCTAssertEqual(pixels(TransitionRenderer.render(entry.id,from:a,to:b,bounds:bounds,progress:0)),original,entry.id)
            XCTAssertEqual(pixels(TransitionRenderer.render(entry.id,from:a,to:b,bounds:bounds,progress:1)),destination,entry.id)
            for progress in [0.15,0.5,0.85] {
                let data = pixels(TransitionRenderer.render(entry.id,from:a,to:b,bounds:bounds,progress:progress))
                let opaque = stride(from:3,to:data.count,by:4).filter { data[$0] >= 250 }.count
                XCTAssertGreaterThan(opaque,Int(64*36*0.98),entry.id)
                if entry.id != "fade_black" {
                    let nonBlack = stride(from: 0, to: data.count, by: 4).filter { index in
                        let red = data[index], green = data[index + 1], blue = data[index + 2]
                        return red > 20 || green > 20 || blue > 20
                    }.count
                    XCTAssertGreaterThan(nonBlack,Int(64*36*0.98),entry.id)
                }
            }
        }
    }

    @MainActor
    func testDissolveUsesBothClipsWithoutChangingProjectDuration() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let library = ProjectLibrary(documentsDirectory:directory)
        var project = EditProject(name:"전환 검증",clips:[])
        let folder = directory.appendingPathComponent("Projects").appendingPathComponent(project.id.uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        for (name,color) in [("a.mp4",UIColor.red),("b.mp4",UIColor.blue)] {
            let image = UIGraphicsImageRenderer(size:CGSize(width:64,height:36)).image { ctx in
                color.setFill(); ctx.fill(CGRect(x:0,y:0,width:64,height:36))
            }
            _ = try await StillImageMovieWriter.write(imageData:try XCTUnwrap(image.pngData()),to:folder.appendingPathComponent(name))
        }
        let a = EditClip(fileName:"a.mp4",sourceDuration:3,end:3)
        let b = EditClip(fileName:"b.mp4",sourceDuration:3,end:3)
        var draft = TransitionEditDraft(left:a,right:b,existing:nil)
        draft.kind = "dissolve"; draft.before = 0.4; draft.after = 0.4
        project.clips = draft.applying(to:[a,b])
        let result = try await CompositionBuilder.make(project:project,library:library,quality:.p720)
        let duration = try await result.composition.load(.duration)
        XCTAssertEqual(duration.seconds,6,accuracy:0.05)
        let tracks = try await result.composition.loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 1, "전환만을 위한 늘린 단일 프레임 트랙은 만들지 않습니다.")
        let scenes = result.videoComposition.instructions.compactMap { $0 as? FrameInstruction }
        let transitionScenes = scenes.filter { $0.transition != nil }
        XCTAssertEqual(transitionScenes.count, 2)
        for scene in transitionScenes {
            XCTAssertNotNil(scene.transition?.heldFrame)
            XCTAssertEqual(scene.requiredSourceTrackIDs?.count, scene.planes.count)
            XCTAssertEqual(scene.requiredSourceTrackIDs?.compactMap { ($0 as? NSNumber)?.int32Value },
                           scene.planes.map(\.track))
        }
        func center(_ image: CGImage) throws -> [UInt8] {
            let sample = try XCTUnwrap(image.cropping(to:CGRect(x:CGFloat(image.width/2),y:CGFloat(image.height/2),width:1,height:1)))
            var rgba = [UInt8](repeating:0,count:4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let ctx = CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                ctx.draw(sample,in:CGRect(x:0,y:0,width:1,height:1)); return true
            }
            XCTAssertTrue(ok)
            return rgba
        }
        for seconds in [2.9,3.0,3.1] {
            let image = try await EditorPausedFrameRenderer.shared.frame(asset:result.composition,videoComposition:result.videoComposition,time:seconds)
            let rgba = try center(image)
            XCTAssertGreaterThan(rgba[0],65)
            XCTAssertGreaterThan(rgba[2],65)
        }
        let generator = AVAssetImageGenerator(asset:result.composition)
        generator.videoComposition = result.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (rendered,_) = try await generator.image(at:CMTime(seconds:3,preferredTimescale:600))
        let rgba = try center(rendered)
        XCTAssertGreaterThan(rgba[0],65)
        XCTAssertGreaterThan(rgba[2],65)
    }

    func testColorHistoryAndSelectedClipScope() throws {
        let ids = ColorFilterCatalog.entries.map(\.id)
        var recent: [String] = []
        for id in ids { recent = ColorFilterHistory.adding(id, to: recent) }
        XCTAssertEqual(recent.count, 20)
        let older = try XCTUnwrap(recent.last)
        recent = ColorFilterHistory.adding(older, to: recent)
        XCTAssertEqual(recent.first, older)
        XCTAssertEqual(Set(recent).count, 20)
        XCTAssertEqual(ColorFilterCatalog.filtered(category: "최근 사용", search: "", favorites: [], recent: recent).map(\.id), recent)

        let first = EditClip(fileName: "a", sourceDuration: 4, end: 4)
        let second = EditClip(fileName: "b", sourceDuration: 4, end: 4)
        var third = EditClip(fileName: "c", sourceDuration: 4, end: 4)
        third.tintFilter = "warm"
        var draft = ColorEditDraft(clip: first)
        draft.additionalClipIDs = [second.id]
        draft.grade.tintFilter = "cool"
        draft.grade.advancedColor = AdvancedColorGrade(vibrance: 0.3, grain: 0.2)
        let graded = draft.applying(to: [first, second, third])
        XCTAssertEqual(graded[0].tintFilter, "cool")
        XCTAssertEqual(graded[1].tintFilter, "cool")
        XCTAssertEqual(graded[1].advancedColor, draft.grade.advancedColor)
        XCTAssertEqual(graded[2], third)
        XCTAssertEqual(try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(graded[1])), graded[1])
        draft.grade.resetFilter()
        XCTAssertNil(draft.grade.tintFilter)
        XCTAssertNotNil(draft.grade.advancedColor)
        draft.grade.resetAdjustments()
        XCTAssertNil(draft.grade.advancedColor)
    }

    func testLegacyCurvesAndMasterCurve() throws {
        let legacy = Data(#"{"red":[0,0.25,0.5,0.75,1],"green":[0,0.25,0.5,0.75,1],"blue":[0,0.25,0.5,0.75,1]}"#.utf8)
        let curves = try JSONDecoder().decode(RGBCurves.self, from: legacy)
        XCTAssertNil(curves.master)
        XCTAssertEqual(curves.cube(dimension: 5), RGBCurves().cube(dimension: 5))
        var changed = curves
        changed.master = [0, 0.4, 0.7, 0.9, 1]
        XCTAssertNotEqual(changed.cube(dimension: 5), curves.cube(dimension: 5))
        XCTAssertEqual(try JSONDecoder().decode(RGBCurves.self, from: JSONEncoder().encode(changed)), changed)
        var advanced = AdvancedColorGrade()
        XCTAssertNil(ColorFilterRenderer.wheelCube(advanced))
        advanced.midtones = ColorWheelValue(x: 0.6, y: 0.2)
        let cube = try XCTUnwrap(ColorFilterRenderer.wheelCube(advanced))
        XCTAssertEqual(cube.data.count, 24 * 24 * 24 * 4 * MemoryLayout<Float>.size)
        let valid = cube.data.withUnsafeBytes { raw in raw.bindMemory(to: Float.self).allSatisfy { $0.isFinite && (0...1).contains($0) } }
        XCTAssertTrue(valid)
    }

    func testColorFrameHistogramAndAutoCorrectionAreBounded() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { context in
            UIColor(white: 0.2, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        let frame = try XCTUnwrap(image.cgImage)
        let histogram = try XCTUnwrap(ColorFrameHistogram.measure(frame))
        XCTAssertEqual(histogram.luminance.reduce(0, +), 64 * 64)
        XCTAssertGreaterThan(histogram.automaticExposure, 0)
        XCTAssertLessThanOrEqual(histogram.automaticExposure, 0.7)
        XCTAssertGreaterThanOrEqual(histogram.automaticContrast, 0.96)
        XCTAssertLessThanOrEqual(histogram.automaticContrast, 1.18)
    }

    func testColorFilterCatalogHas108DistinctPresetsAndPreservesLegacyIDs() throws {
        let entries = ColorFilterCatalog.entries
        XCTAssertEqual(entries.count, 108)
        XCTAssertEqual(Set(entries.map(\.id)).count, 108)
        XCTAssertEqual(Set(entries.map(\.category)).count, 10)
        XCTAssertEqual(entries.filter { $0.recipe != nil }.count, 100)
        XCTAssertEqual(Set(entries.filter { $0.legacyFilter != nil }.map(\.id)),
                       Set(["warm", "cool", "fade", "chrome", "instant", "mono", "noir", "tonal"]))
        XCTAssertTrue(ColorFilterCatalog.popularIDs.allSatisfy { ColorFilterCatalog.byID[$0] != nil })
        XCTAssertEqual(ColorFilterCatalog.filtered(category: "즐겨찾기", search: "", favorites: ["warm"]).map(\.id), ["warm"])
        XCTAssertTrue(ColorFilterCatalog.filtered(category: "전체", search: "클린 화이트", favorites: []).contains { $0.id == "grade_clean" })
        var distinct = Set<Data>()
        for entry in entries where entry.recipe != nil {
            let cube = try XCTUnwrap(ColorFilterRenderer.cube(for: entry))
            XCTAssertEqual(cube.dimension, 24)
            XCTAssertEqual(cube.data.count, 24 * 24 * 24 * 4 * MemoryLayout<Float>.size)
            let valid = cube.data.withUnsafeBytes { raw -> Bool in
                let values = raw.bindMemory(to: Float.self)
                return values.enumerated().allSatisfy { index, value in
                    value.isFinite && (index % 4 == 3 ? value == 1 : (0...1).contains(value))
                }
            }
            XCTAssertTrue(valid, entry.id)
            XCTAssertTrue(distinct.insert(cube.data).inserted, entry.id)
        }
    }

    func testColorDraftAffectsOnlyColorFieldsAndSupportsAllClipsAndComparison() throws {
        var first = EditClip(fileName: "one.mov", sourceDuration: 12, start: 1, end: 9, speed: 2)
        first.visualEffect = "invert"; first.volume = 0.7; first.tintFilter = "warm"
        var second = EditClip(fileName: "two.mov", sourceDuration: 7, end: 7)
        second.brightness = 0.12; second.rotationDegrees = 90
        let originals = [first, second]
        var draft = ColorEditDraft(clip: first)
        draft.grade.tintFilter = "grade_teal_orange"; draft.grade.filterIntensity = 0.5
        draft.grade.brightness = 0.2
        var expected = first
        expected.tintFilter = "grade_teal_orange"; expected.filterIntensity = 0.5; expected.brightness = 0.2
        XCTAssertEqual(draft.applying(to: originals), [expected, second])
        var raw = first; raw.tintFilter = nil
        XCTAssertEqual(draft.applying(to: originals, compareOriginal: true), [raw, second])
        XCTAssertEqual(originals[0], first)
        draft.allClips = true
        var secondExpected = second
        draft.grade.apply(to: &secondExpected)
        XCTAssertEqual(draft.applying(to: originals), [expected, secondExpected])
        XCTAssertEqual(secondExpected.rotationDegrees, second.rotationDegrees)
        XCTAssertEqual(try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(expected)), expected)
    }

    func testColorFilterStrengthZeroIsIdentityAndNewFilterChangesPixels() throws {
        let bounds = CGRect(x: 0, y: 0, width: 8, height: 8)
        let input = CIImage(color: CIColor(red: 0.24, green: 0.55, blue: 0.81)).cropped(to: bounds)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        func bytes(_ image: CIImage) -> [UInt8] {
            var rgba = [UInt8](repeating: 0, count: 8 * 8 * 4)
            rgba.withUnsafeMutableBytes { buffer in
                context.render(image, toBitmap: buffer.baseAddress!, rowBytes: 8 * 4, bounds: bounds,
                               format: .RGBA8, colorSpace: colorSpace)
            }
            return rgba
        }
        let original = bytes(input)
        var grade = ClipColorGrade()
        grade.tintFilter = "grade_teal_orange"; grade.filterIntensity = 0
        XCTAssertEqual(bytes(ColorFilterRenderer.render(grade, image: input, bounds: bounds)), original)
        grade.filterIntensity = 1
        let filtered = bytes(ColorFilterRenderer.render(grade, image: input, bounds: bounds))
        XCTAssertNotEqual(filtered, original)
        XCTAssertGreaterThan(Int(filtered[0]) + Int(filtered[1]) + Int(filtered[2]), 0)
        XCTAssertEqual(filtered[3], 255)
    }

    @MainActor
    func testSavedColorPresetCopiesLUTBetweenProjects() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = ProjectLibrary(documentsDirectory: root)
        let source = UUID(), destination = UUID()
        for id in [source, destination] {
            try FileManager.default.createDirectory(at: library.projectFile("test.cube", projectID: id).deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
        }
        let cube = Data("LUT_3D_SIZE 2\n0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1".utf8)
        try cube.write(to: library.projectFile("test.cube", projectID: source))
        var grade = ClipColorGrade(); grade.lutFile = "test.cube"; grade.lutIntensity = 0.6; grade.tintFilter = "grade_clean"
        let saved = try library.saveColorPreset(name: "내 색감", grade: grade, projectID: source)
        XCTAssertTrue(saved.hasLUT)
        XCTAssertNil(saved.grade.lutFile)
        XCTAssertEqual(library.loadColorPresets(), [saved])
        let renamed = try library.renameColorPreset(saved, name: "새 이름")
        XCTAssertEqual(renamed.id, saved.id)
        XCTAssertEqual(library.loadColorPresets(), [renamed])
        try library.copyColorGrade(grade, projectID: source)
        try FileManager.default.removeItem(at: library.projectFile("test.cube", projectID: source).deletingLastPathComponent())
        let pasted = try XCTUnwrap(library.pasteColorGrade(projectID: destination))
        let pastedName = try XCTUnwrap(pasted.lutFile)
        XCTAssertEqual(try Data(contentsOf: library.projectFile(pastedName, projectID: destination)), cube)
        XCTAssertEqual(pasted.tintFilter, grade.tintFilter)
        XCTAssertEqual(pasted.lutIntensity, grade.lutIntensity)
        let loaded = try library.materializeColorPreset(saved, projectID: destination)
        let name = try XCTUnwrap(loaded.lutFile)
        XCTAssertEqual(try Data(contentsOf: library.projectFile(name, projectID: destination)), cube)
        XCTAssertEqual(loaded.tintFilter, grade.tintFilter)
        XCTAssertEqual(loaded.lutIntensity, grade.lutIntensity)
        try library.deleteColorPreset(saved)
        XCTAssertTrue(library.loadColorPresets().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.projectFile(name, projectID: destination).path))
    }

    func testHorizontalClipMovePreservesLengthAndStaysInAvailableGap() {
        XCTAssertEqual(TimelineMath.movedRange(start: 2, end: 6, delta: 4, within: 0...10), 6...10)
        XCTAssertEqual(TimelineMath.movedRange(start: 2, end: 6, delta: -20, within: 0...10), 0...4)
        XCTAssertEqual(TimelineMath.movedRange(start: 3, end: 5, delta: 20, within: 2...8), 6...8)
        XCTAssertEqual(TimelineMath.movedRange(start: 3, end: 5, delta: -20, within: 2...8), 2...4)
        XCTAssertEqual(TimelineMath.movedRange(start: 0, end: 10, delta: 1, within: 0...10), 0...10)
        XCTAssertEqual(TimelineMath.movedRange(start: 3, end: 5, delta: .nan, within: 2...8), 3...5)
    }

    func testHorizontalAudioMovePreservesSourceAndEditingSettings() throws {
        var cue = AudioCue(file: "audio.m4a", label: "음원", start: 2, sourceStart: 1, length: 8, speed: 2, volume: 0.6,
                            fadeInDuration: 0.3, fadeOutDuration: 0.5, kind: "music", trackID: UUID())
        cue.setVolumePoint(at: 4, value: 0.4)
        let range = try XCTUnwrap(AudioEditorRange.make(cue: cue, sourceEnd: 10, projectDuration: 12))
        let moved = cue.moved(to: 6, visible: range, sourceEnd: 10, sourceBeginning: 0, projectDuration: 12)
        var expected = cue
        expected.start = 6
        XCTAssertEqual(moved, expected)
        let movedRange = try XCTUnwrap(AudioEditorRange.make(cue: moved, sourceEnd: 10, projectDuration: 12))
        XCTAssertEqual(movedRange.start, 6)
        XCTAssertEqual(movedRange.duration, 4)
    }

    func testHorizontalAudioMoveDoesNotRevealPreviouslyClippedSamples() throws {
        var cue = AudioCue(file: "audio.m4a", label: "음원", start: 7, sourceStart: 1, length: 8, speed: 1)
        cue.setVolumePoint(at: 2, value: 0.5)
        let visible = try XCTUnwrap(AudioEditorRange.make(cue: cue, sourceEnd: 12, projectDuration: 10))
        let moved = cue.moved(to: 2, visible: visible, sourceEnd: 12, sourceBeginning: 0, projectDuration: 10)
        XCTAssertEqual(moved.sourceStart, visible.sourceStart)
        XCTAssertEqual(moved.length, visible.sourceLength)
        XCTAssertEqual(moved.volumePoints, cue.volumePoints)
        let result = try XCTUnwrap(AudioEditorRange.make(cue: moved, sourceEnd: 12, projectDuration: 10))
        XCTAssertEqual(result.start, 2)
        XCTAssertEqual(result.duration, 3)
    }

    func testHorizontalOverlayAndVideoLayerMovePreserveAnimationTiming() {
        let point = MotionPoint(time: 3, x: 0.4, y: 0.6)
        var item = CanvasOverlay(text: "텍스트", x: 0.5, y: 0.5)
        item.visibleFrom = 2; item.visibleUntil = 6
        item.motion = [point]; item.scaleMotion = [point]; item.rotationMotion = [point]; item.opacityMotion = [point]
        item.move(to: 6...10, from: 2)
        XCTAssertEqual(item.interval(duration: 15), 6...10)
        XCTAssertEqual(item.motion?.first?.time, 7)
        XCTAssertEqual(item.scaleMotion?.first?.time, 7)
        XCTAssertEqual(item.rotationMotion?.first?.time, 7)
        XCTAssertEqual(item.opacityMotion?.first?.time, 7)
        XCTAssertEqual(item.motion?.first?.x, point.x)

        let clip = EditClip(fileName: "pip.mov", sourceDuration: 12, start: 1, end: 9, speed: 2)
        var layer = VideoLayer(clip: clip, start: 2, motion: [point])
        layer.move(to: 6...10)
        XCTAssertEqual(layer.start, 6)
        XCTAssertEqual(layer.clip, clip)
        XCTAssertEqual(layer.motion, [point])
        // 영상 끝에 잘렸던 레이어는 화면에 보이던 길이로 이동합니다.
        layer.start = 8
        layer.move(to: 2...4)
        XCTAssertEqual(layer.clip.duration, 2, accuracy: 0.000001)
        XCTAssertEqual(layer.clip.start, clip.start)
        XCTAssertEqual(layer.motion, [point])
    }

    func testTimelineOverlayDraftCrossesFixedPlayheadWithoutChangingOriginal() {
        let playhead = 5.0
        let duration = 12.0
        let item = CanvasOverlay(text: "자막", x: 0.5, y: 0.5, visibleFrom: 1, visibleUntil: 3)
        let original = item.interval(duration: duration)
        for (delta, expectedVisible) in [(0.0, false), (2.5, true), (6.0, false), (2.5, true), (-10.0, false), (20.0, false)] {
            let range = TimelineMath.movedRange(start: original.lowerBound, end: original.upperBound,
                                                delta: delta, within: 0...duration)
            let preview = item.applyingTimelineRange(range, movingFrom: original.lowerBound)
            XCTAssertEqual(preview.interval(duration: duration), range)
            XCTAssertEqual(preview.interval(duration: duration).contains(playhead), expectedVisible)
            XCTAssertEqual(preview.id, item.id)
            XCTAssertEqual(preview.text, item.text)
            XCTAssertEqual(range.upperBound - range.lowerBound, 2, accuracy: 0.000001)
            XCTAssertGreaterThanOrEqual(range.lowerBound, 0)
            XCTAssertLessThanOrEqual(range.upperBound, duration)
            XCTAssertEqual(item.interval(duration: duration), 1...3)
        }
    }

    func testTimelineOverlayDraftKeepsAllKeyframesAndGIFInSyncWithCommit() {
        let points = [MotionPoint(time: 2, x: 0.4, y: 0.6), MotionPoint(time: 4, x: 0.8, y: 0.2)]
        let original = CanvasOverlay(text: nil, x: 0.5, y: 0.5, motion: points,
                                     scaleMotion: points, rotationMotion: points, opacityMotion: points,
                                     visibleFrom: 1, visibleUntil: 5, gifFile: "sample.gif")
        let preview = original.applyingTimelineRange(4...8, movingFrom: 1)
        var expected = original
        expected.move(to: 4...8, from: 1)
        XCTAssertEqual(preview, expected)
        XCTAssertEqual(preview.gifFile, original.gifFile)
        XCTAssertEqual(preview.motion?.map(\.time), [5, 7])
        XCTAssertEqual(preview.scaleMotion?.map(\.time), [5, 7])
        XCTAssertEqual(preview.rotationMotion?.map(\.time), [5, 7])
        XCTAssertEqual(preview.opacityMotion?.map(\.time), [5, 7])
        XCTAssertEqual(original.motion, points)
        XCTAssertEqual(original.interval(duration: 12), 1...5)

        // 트림은 표시 범위만 바꾸고 키프레임의 절대 시간은 유지합니다.
        let range = TimelineMath.trimmed(start: 1, end: 5, delta: -2, leading: false, duration: 12)
        let trimmed = original.applyingTimelineRange(range, movingFrom: nil)
        XCTAssertEqual(trimmed.interval(duration: 12), 1...3)
        XCTAssertEqual(trimmed.motion, points)
        XCTAssertEqual(trimmed.scaleMotion, points)
        XCTAssertEqual(trimmed.rotationMotion, points)
        XCTAssertEqual(trimmed.opacityMotion, points)
        XCTAssertEqual(trimmed.gifFile, original.gifFile)
    }

    func testDetachedOriginalAudioKeepsLayerPosition() {
        let original = "cue:original"
        let music = "cue:music"
        let detached = "cue:detached"
        let current = [original, music]
        let order = TimelineTrackOrder.detaching(detached, from: original, keepingOriginal: false, in: current)
        XCTAssertEqual(order, [detached, music])
        // 음원 배열 순서가 달라져도 저장된 표시 순서를 우선합니다.
        XCTAssertEqual(TimelineTrackOrder.resolved(stored: order, available: [music, detached]), [detached, music])
    }

    func testDetachedOriginalAudioRespectsManualOrderAndRemainingOriginalClips() {
        let original = "cue:original"
        let firstDetached = "cue:first"
        let lastDetached = "cue:last"
        let overlay = "overlay:text"
        let music = "cue:music"
        let current = [music, original, overlay]
        let firstOrder = TimelineTrackOrder.detaching(firstDetached, from: original, keepingOriginal: true, in: current)
        XCTAssertEqual(firstOrder, [music, original, firstDetached, overlay])
        let lastOrder = TimelineTrackOrder.detaching(lastDetached, from: original, keepingOriginal: false, in: firstOrder)
        XCTAssertEqual(lastOrder, [music, lastDetached, firstDetached, overlay])
        XCTAssertEqual(
            TimelineTrackOrder.resolved(stored: lastOrder, available: [overlay, firstDetached, music, lastDetached]),
            lastOrder
        )
        XCTAssertEqual(TimelineTrackOrder.resolved(stored: current, available: [overlay, original, music]), current)
    }

    func testLinkedOriginalAudioDerivesStableIdentityAndTimingFromVideo() throws {
        let first = EditClip(fileName: "a.mov", sourceDuration: 10, start: 2, end: 8, speed: 2)
        let second = EditClip(fileName: "b.mov", sourceDuration: 6, end: 6)
        var project = EditProject(name: "원본 소리", clips: [first, second])
        let cues = project.linkedOriginalAudioCues
        XCTAssertEqual(cues.map(\.id), [first.id, second.id])
        XCTAssertEqual(cues.map(\.laneID), [project.id, project.id])
        XCTAssertEqual(cues.map(\.start), [0, 3])
        XCTAssertEqual(cues[0].sourceStart, 2)
        XCTAssertEqual(cues[0].length, 6)
        XCTAssertEqual(cues[0].speed, 2)
        XCTAssertNil(project.cues)

        project.clips.swapAt(0, 1)
        project.clips[0].end = 4
        XCTAssertEqual(project.linkedOriginalAudioCues.map(\.id), [second.id, first.id])
        XCTAssertEqual(project.linkedOriginalAudioCues.map(\.start), [0, 4])
        project.clips[0].speed = 2
        XCTAssertEqual(project.linkedOriginalAudioCues.map(\.start), [0, 2])
    }

    func testLinkedOriginalAudioSettingsRoundTripAndLegacyVolume() throws {
        var clip = EditClip(fileName: "a.mov", sourceDuration: 8, end: 8)
        clip.volume = 0
        let legacy = try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(clip))
        XCTAssertNil(legacy.originalAudioSettings)
        XCTAssertNil(legacy.originalAudioDetached)
        var project = EditProject(name: "원본 소리", clips: [legacy])
        var cue = try XCTUnwrap(project.audioCue(id: clip.id))
        XCTAssertEqual(cue.volume, 0)
        cue.volume = 0.6
        cue.fadeInDuration = 1
        cue.fadeOutDuration = 2
        cue.muted = true
        cue.setVolumePoint(at: 3, value: 0.4)
        project.storeAudioCueSettings(cue)
        let decoded = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(decoded.audioCue(id: clip.id), cue)
        XCTAssertNil(decoded.cues)
        XCTAssertEqual(decoded.clips[0].volume, 0.6)

        var restored = decoded
        cue.muted = false
        cue.fadeInDuration = nil
        cue.fadeOutDuration = nil
        cue.volumePoints = nil
        restored.storeAudioCueSettings(cue)
        XCTAssertNil(restored.clips[0].originalAudioSettings)
        XCTAssertEqual(restored.audioCue(id: clip.id)?.volume, 0.6)
    }

    func testDetachAndDeleteOriginalAudioDoNotDuplicateOrRippleDetachedCue() throws {
        let first = EditClip(fileName: "a.mov", sourceDuration: 4, end: 4)
        let second = EditClip(fileName: "b.mov", sourceDuration: 8, end: 8)
        var project = EditProject(name: "원본 소리", clips: [first, second])
        var detached = try XCTUnwrap(project.audioCue(id: second.id))
        detached.file = "audio.m4a"; detached.kind = "originalDetached"; detached.trackID = detached.id
        XCTAssertTrue(project.disconnectOriginalAudio(id: second.id, replacement: detached))
        XCTAssertTrue(project.clips[1].originalAudioDetached == true)
        XCTAssertEqual(project.linkedOriginalAudioCues.map(\.id), [first.id])
        XCTAssertEqual(project.cues, [detached])
        XCTAssertEqual(project.audioCue(id: second.id), detached)
        XCTAssertFalse(project.disconnectOriginalAudio(id: second.id, replacement: detached))
        project.shiftLayers(startingAt: 2, by: 3)
        project.shiftLayers(afterRemoving: 2..<5)
        XCTAssertEqual(project.cues, [detached])
        XCTAssertTrue(project.disconnectOriginalAudio(id: first.id))
        XCTAssertTrue(project.linkedOriginalAudioCues.isEmpty)
        XCTAssertEqual(project.clips.count, 2)
        XCTAssertEqual(project.cues, [detached])
    }

    func testReconnectOriginalAudioRestoresVideoTimingAndCompatibleSettings() throws {
        let first = EditClip(fileName: "a.mov", sourceDuration: 4, end: 4)
        let clip = EditClip(fileName: "b.mov", sourceDuration: 12, start: 2, end: 8, speed: 2)
        let music = AudioCue(file: "music.m4a", label: "음악", start: 0, kind: "music")
        var project = EditProject(name: "연결", clips: [first, clip], cues: [music])
        var detached = try XCTUnwrap(project.audioCue(id: clip.id))
        detached.file = "extracted.m4a"
        detached.kind = "originalDetached"; detached.trackID = clip.id
        detached.originalAudioSourceOffset = -1
        detached.start = 1; detached.sourceStart = 1
        detached.length = 3; detached.speed = 1
        detached.volume = 0.4; detached.fadeInDuration = 0.2; detached.fadeOutDuration = 0.3
        detached.muted = true
        detached.volumePoints = [AudioVolumePoint(sourceTime: 2, value: 0.6)]
        XCTAssertTrue(project.disconnectOriginalAudio(id: clip.id, replacement: detached))
        XCTAssertEqual(project.detachedOriginalOwner(for: detached), clip.id)
        project.clips.swapAt(0, 1)
        let detachedState = project
        XCTAssertTrue(project.reconnectOriginalAudio(id: clip.id, preferredCueID: detached.id))
        XCTAssertEqual(project.cues, [music])
        XCTAssertTrue(project.isLinkedOriginalAudio(clip.id))
        let linked = try XCTUnwrap(project.audioCue(id: clip.id))
        XCTAssertEqual(linked.file, clip.fileName)
        XCTAssertEqual(linked.start, 0)
        XCTAssertEqual(linked.sourceStart, 2)
        XCTAssertEqual(linked.length, 6)
        XCTAssertEqual(linked.speed, 2)
        XCTAssertEqual(linked.laneID, project.id)
        XCTAssertEqual(linked.volume, 0.4)
        XCTAssertEqual(linked.fadeInDuration, 0.2)
        XCTAssertEqual(linked.fadeOutDuration, 0.3)
        XCTAssertEqual(linked.muted, true)
        XCTAssertEqual(linked.volumePoints, [AudioVolumePoint(sourceTime: 3, value: 0.6)])
        XCTAssertFalse(project.reconnectOriginalAudio(id: clip.id))
        // 이전 스냅샷은 독립 파일을 그대로 참조하고, 저장한 결과는 연결된 원본을 참조합니다.
        let restored = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(restored.audioCue(id: clip.id), linked)
        XCTAssertEqual(detachedState.detachedOriginalAudio(for: clip.id), [detached])
    }

    func testReconnectOriginalAudioUsesLaneIdentityForSplitAndLegacyCues() throws {
        let clip = EditClip(fileName: "video.mov", sourceDuration: 10, end: 10)
        let other = EditClip(fileName: "other.mov", sourceDuration: 5, end: 5)
        var project = EditProject(name: "분할", clips: [clip, other])
        var detached = try XCTUnwrap(project.audioCue(id: clip.id))
        detached.kind = "originalDetached"; detached.trackID = clip.id; detached.file = "extracted.m4a"
        detached.volume = 0.2
        XCTAssertTrue(project.disconnectOriginalAudio(id: clip.id, replacement: detached))
        var (left, right) = try XCTUnwrap(detached.split(at: 4, sourceEnd: 10))
        left.volume = 0.3
        right.volume = 0.7; right.volumePoints = [AudioVolumePoint(sourceTime: 5, value: 0.5)]
        let unrelated = AudioCue(file: "extracted.m4a", label: "다른 오디오", start: 0, kind: "music")
        var foreign = try XCTUnwrap(project.audioCue(id: other.id))
        foreign.kind = "originalDetached"; foreign.file = "other.m4a"; foreign.trackID = other.id
        XCTAssertTrue(project.disconnectOriginalAudio(id: other.id, replacement: foreign))
        project.cues = [left, unrelated, right, foreign]
        XCTAssertEqual(project.detachedOriginalOwner(for: right), clip.id)
        XCTAssertNil(project.detachedOriginalOwner(for: unrelated))
        XCTAssertFalse(project.reconnectOriginalAudio(id: clip.id, preferredCueID: foreign.id))
        project.cues?[0].locked = true
        XCTAssertFalse(project.reconnectOriginalAudio(id: clip.id, preferredCueID: right.id))
        project.cues?[0].locked = nil
        XCTAssertTrue(project.reconnectOriginalAudio(id: clip.id, preferredCueID: right.id, sourceOffset: -1))
        XCTAssertEqual(project.cues, [unrelated, foreign])
        XCTAssertEqual(project.audioCue(id: clip.id)?.volume, 0.7)
        XCTAssertEqual(project.audioCue(id: clip.id)?.volumePoints, [AudioVolumePoint(sourceTime: 6, value: 0.5)])
        XCTAssertFalse(project.isLinkedOriginalAudio(other.id))
    }

    func testRestoreDeletedOriginalAudioAndKeepIndependentClips() throws {
        var clip = EditClip(fileName: "video.mov", sourceDuration: 5, end: 5)
        clip.volume = 0.5
        let music = AudioCue(file: "music.m4a", label: "배경 음악", start: 0, kind: "music")
        var project = EditProject(name: "복원", clips: [clip], cues: [music])
        XCTAssertTrue(project.disconnectOriginalAudio(id: clip.id))
        XCTAssertTrue(project.detachedOriginalAudio(for: clip.id).isEmpty)
        XCTAssertTrue(project.reconnectOriginalAudio(id: clip.id))
        XCTAssertEqual(project.cues, [music])
        XCTAssertEqual(project.audioCue(id: clip.id)?.volume, 0.5)
        XCTAssertTrue(project.isLinkedOriginalAudio(clip.id))
    }

    func testReconnectOriginalAudioKeepsOtherLaneOrder() {
        let original = "cue:original", detached = "cue:detached", music = "cue:music", text = "overlay:text"
        XCTAssertEqual(TimelineTrackOrder.reconnecting(detached, to: original, in: [music, detached, text]), [music, original, text])
        XCTAssertEqual(TimelineTrackOrder.reconnecting(detached, to: original, in: [music, original, text, detached]), [music, original, text])
        XCTAssertEqual(TimelineTrackOrder.reconnecting(detached, to: original, in: [music, text]), [original, music, text])
    }

    func testPreviewOptimizerKeepsLinkedAudioFadeAndDetachBoundaries() throws {
        var first = EditClip(fileName: "source.mov", sourceDuration: 8, end: 4)
        var second = EditClip(fileName: "source.mov", sourceDuration: 8, start: 4, end: 8)
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, second]).count, 1)
        var cue = try XCTUnwrap(first.linkedOriginalCue(at: 0, laneID: UUID()))
        cue.fadeOutDuration = 1
        first.originalAudioSettings = LinkedOriginalAudioSettings(cue: cue)
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, second]).count, 2)
        first.originalAudioSettings = nil
        second.originalAudioDetached = true
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, second]).count, 2)
    }

    @MainActor
    func testCompositionUsesOneOriginalAudioPathBeforeAndAfterDetach() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        var project = EditProject(name: "원본 소리 합성", clips: [])
        let folder = directory.appendingPathComponent("Projects").appendingPathComponent(project.id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        let silent = folder.appendingPathComponent("silent.mp4")
        _ = try await StillImageMovieWriter.write(imageData: try XCTUnwrap(image.pngData()), to: silent)
        let sound = try await library.prepareBuiltInAudio(try XCTUnwrap(AudioCatalog.effects.first { $0.id == "frame_recorded_sfx_v1_403570" }), projectID: project.id)
        let soundAsset = AVURLAsset(url: library.projectFile(sound, projectID: project.id))
        let videoAsset = AVURLAsset(url: silent)
        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        let soundTracks = try await soundAsset.loadTracks(withMediaType: .audio)
        let videoSource = try XCTUnwrap(videoTracks.first)
        let soundSource = try XCTUnwrap(soundTracks.first)
        let videoRange = try await videoSource.load(.timeRange)
        let soundRange = try await soundSource.load(.timeRange)
        let mux = AVMutableComposition()
        let muxVideo = try XCTUnwrap(mux.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        let muxAudio = try XCTUnwrap(mux.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        try muxVideo.insertTimeRange(videoRange, of: videoSource, at: .zero)
        let length = CMTimeMinimum(soundRange.duration, videoRange.duration)
        try muxAudio.insertTimeRange(CMTimeRange(start: soundRange.start, duration: length), of: soundSource, at: .zero)
        let source = folder.appendingPathComponent("with_audio.mov")
        let exporter = try XCTUnwrap(AVAssetExportSession(asset: mux, presetName: AVAssetExportPresetPassthrough))
        exporter.outputURL = source; exporter.outputFileType = .mov
        await withCheckedContinuation { continuation in exporter.exportAsynchronously { continuation.resume() } }
        guard exporter.status == .completed else { throw exporter.error ?? ExportError.exportFailed }

        let clip = EditClip(fileName: source.lastPathComponent, sourceDuration: videoRange.duration.seconds, end: videoRange.duration.seconds)
        project.clips = [clip]
        func audibleTrackCount(_ result: CompositionResult) -> Int {
            result.composition.tracks(withMediaType: .audio).filter { !$0.segments.allSatisfy { $0.isEmpty } }.count
        }

        let direct = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        XCTAssertEqual(audibleTrackCount(direct), 1)
        let directAudio = try await CompositionBuilder.makeAudioOnly(project: project, library: library)
        XCTAssertTrue(directAudio.composition.tracks(withMediaType: .video).isEmpty)
        XCTAssertEqual(directAudio.duration.seconds, direct.composition.duration.seconds, accuracy: 0.002)
        XCTAssertEqual(directAudio.composition.duration.seconds, directAudio.duration.seconds, accuracy: 0.002)
        let directRanges = direct.composition.tracks(withMediaType: .audio).flatMap { $0.segments.filter { !$0.isEmpty }.map { $0.timeMapping.target } }
        XCTAssertEqual(directAudio.audibleRanges.count, directRanges.count)
        for (range, directRange) in zip(directAudio.audibleRanges, directRanges) {
            XCTAssertEqual(range.lowerBound, directRange.start.seconds, accuracy: 0.002)
            XCTAssertEqual(range.upperBound, directRange.end.seconds, accuracy: 0.002)
        }
        var cue = try XCTUnwrap(project.audioCue(id: clip.id))
        cue.fadeInDuration = 0.05
        project.storeAudioCueSettings(cue)
        let edited = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        XCTAssertEqual(audibleTrackCount(edited), 1)
        cue.muted = true
        project.storeAudioCueSettings(cue)
        let muted = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        XCTAssertEqual(audibleTrackCount(muted), 0)
        let mutedAudio = try await CompositionBuilder.makeAudioOnly(project: project, library: library)
        XCTAssertTrue(mutedAudio.audibleRanges.isEmpty)
        XCTAssertEqual(mutedAudio.composition.duration.seconds, mutedAudio.duration.seconds, accuracy: 0.002)
        XCTAssertEqual(mutedAudio.duration.seconds, direct.composition.duration.seconds, accuracy: 0.002)


        cue.muted = nil
        cue.kind = "originalDetached"; cue.trackID = cue.id
        cue.file = sound; cue.sourceStart = soundRange.start.seconds; cue.length = length.seconds
        XCTAssertTrue(project.disconnectOriginalAudio(id: clip.id, replacement: cue))
        let detached = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        XCTAssertEqual(audibleTrackCount(detached), 1)
        let detachedAudio = try await CompositionBuilder.makeAudioOnly(project: project, library: library)
        XCTAssertEqual(detachedAudio.audibleRanges.count, 1)
        XCTAssertTrue(detachedAudio.composition.tracks(withMediaType: .video).isEmpty)

        XCTAssertTrue(project.reconnectOriginalAudio(id: clip.id, preferredCueID: cue.id))
        let reconnected = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        XCTAssertEqual(audibleTrackCount(reconnected), 1)
        XCTAssertTrue(project.cues?.isEmpty == true)
        XCTAssertTrue(project.disconnectOriginalAudio(id: clip.id))
        let deleted = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        XCTAssertEqual(audibleTrackCount(deleted), 0)
        XCTAssertTrue(project.reconnectOriginalAudio(id: clip.id))
        let restored = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        XCTAssertEqual(audibleTrackCount(restored), 1)
    }

    func testCanvasCenterSnapIndependentAxesAndHysteresis() {
        let canvas = CGSize(width: 300, height: 600)
        let first = CanvasCenterSnap.resolve(raw: CGPoint(x: 0.52, y: 0.4), canvas: canvas)
        XCTAssertEqual(first.point.x, 0.5)
        XCTAssertEqual(first.point.y, 0.4)
        XCTAssertTrue(first.axes.x)
        XCTAssertFalse(first.axes.y)
        let kept = CanvasCenterSnap.resolve(raw: CGPoint(x: 0.54, y: 0.51), canvas: canvas, previous: first.axes)
        XCTAssertEqual(kept.point, CGPoint(x: 0.5, y: 0.5))
        XCTAssertTrue(kept.axes.x && kept.axes.y)
        let escaped = CanvasCenterSnap.resolve(raw: CGPoint(x: 0.56, y: 0.53), canvas: canvas, previous: kept.axes)
        XCTAssertEqual(escaped.point, CGPoint(x: 0.56, y: 0.53))
        XCTAssertFalse(escaped.axes.x || escaped.axes.y)
        let bounded = CanvasCenterSnap.resolve(raw: CGPoint(x: -0.5, y: 1.5), canvas: canvas,
                                               inset: CGPoint(x: 0.15, y: 0.2))
        XCTAssertEqual(bounded.point, CGPoint(x: 0.15, y: 0.8))
        XCTAssertFalse(bounded.axes.x || bounded.axes.y)
        XCTAssertFalse(CanvasCenterSnap.resolve(raw: CGPoint(x: 0.5, y: 0.5), canvas: .zero).axes.x)
    }

    func testTimelineTrackOrderMovesAndPreservesProjectData() throws {
        let items = ["pip:1", "overlay:2", "music", "cue:3"]
        XCTAssertEqual(TimelineTrackOrder.resolved(stored: ["music", "deleted", "music"], available: items),
                       ["music", "pip:1", "overlay:2", "cue:3"])
        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 1, translation: -22, rowPitch: 42, count: 4), 0)
        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 1, translation: 90, rowPitch: 42, count: 4), 3)
        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 3, translation: 999, rowPitch: 42, count: 4), 3)
        let order = TimelineTrackOrder.moving("overlay:2", to: 3, in: items)
        XCTAssertEqual(order, ["pip:1", "music", "cue:3", "overlay:2"])
        XCTAssertEqual(TimelineTrackOrder.moving("missing", to: 0, in: items), items)
        var project = EditProject(name: "테스트", clips: [])
        project.overlays = [CanvasOverlay(text: "A", x: 0.3, y: 0.7), CanvasOverlay(text: "B", x: 0.5, y: 0.5)]
        let original = project.canvasOverlays
        XCTAssertNil(project.timelineTrackOrder)
        project.timelineTrackOrder = order
        let decoded = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(decoded.timelineTrackOrder, order)
        XCTAssertEqual(decoded.canvasOverlays, original)
        let snapshot = EditorSnapshot(clips: [], timelineTrackOrder: order, name: "테스트")
        XCTAssertEqual(try JSONDecoder().decode(EditorSnapshot.self, from: JSONEncoder().encode(snapshot)).timelineTrackOrder, order)
    }

    @MainActor
    func testFontImportValidTTFAndOTFReuseAndRejectInvalidFiles() throws {
        // 테스트용으로 자체 생성한 사각형 글리프 폰트입니다. 외부 글꼴을 포함하지 않습니다.
        let ttf = try XCTUnwrap(Data(base64Encoded:
            """
            AAEAAAAKAIAAAwAgT1MvMkUARCQAAAEoAAAAYGNtYXAAdABcAAABlAAAADxnbHlmKMbx3QAAAdgAAAA0aGVhZCyw8NgAAACs
            AAAANmhoZWEFegJcAAAA5AAAACRobXR4BtYAAAAAAYgAAAAMbG9jYQANACcAAAHQAAAACG1heHAABQAGAAABCAAAACBuYW1l
            aXWfRQAAAgwAAAEIcG9zdAAIACQAAAMUAAAAKAABAAAAAQAAhAEIq18PPPUAAQPoAAAAAOV6VoAAAAAA5XpWgAAoACgCgALQ
            AAAAAwACAAAAAAAAAAEAAAMg/zgAAAK8AAAAZAJYAAEAAAAAAAAAAAAAAAAAAAADAAEAAAADAAQAAQAAAAAAAgAAAAAAAAAA
            AAAAAAAAAAAAAwJHAZAABQAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAPz8/PwAA
            ACAAQQMg/zgAAAMgAMgAAAAAAAAAAAAAAAAAAAAgAAACvAAAAV4AAAK8AAAAAAACAAAAAwAAABQAAwABAAAAFAAEACgAAAAG
            AAQAAQACACAAQf//AAAAIABB////4f/BAAEAAAAAAAAAAAANAA0AGgABAFAAUAJYAlgAAwAANyERIVACCP34UAIIAAEAKAAo
            AoAC0AADAAA3IREhKAJY/agoAqgAAAAMAJYAAQAAAAAAAQAUAAAAAQAAAAAAAgAHABQAAQAAAAAAAwAUAAAAAQAAAAAABAAU
            AAAAAQAAAAAABQALABsAAQAAAAAABgAUAAAAAwABBAkAAQAoACYAAwABBAkAAgAOAE4AAwABBAkAAwAoACYAAwABBAkABAAo
            ACYAAwABBAkABQAWAFwAAwABBAkABgAoACZKR0ltcG9ydFRlc3RCbG9ja1RURlJlZ3VsYXJWZXJzaW9uIDEuMABKAEcASQBt
            AHAAbwByAHQAVABlAHMAdABCAGwAbwBjAGsAVABUAEYAUgBlAGcAdQBsAGEAcgBWAGUAcgBzAGkAbwBuACAAMQAuADAAAgAA
            AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADAAAAAwAk
            """, options: .ignoreUnknownCharacters))
        let otf = try XCTUnwrap(Data(base64Encoded:
            """
            T1RUTwAJAIAAAwAQQ0ZGIC8bpEAAAALEAAAAfk9TLzJFAEQkAAABAAAAAGBjbWFwAHQAXAAAAmgAAAA8aGVhZCyy8NgAAACc
            AAAANmhoZWEFegJcAAAA1AAAACRobXR4BtYAAAAAA0QAAAAMbWF4cAADUAAAAAD4AAAABm5hbWVpdZ87AAABYAAAAQhwb3N0
            AAMAAAAAAqQAAAAgAAEAAAABAAC4vkarXw889QADA+gAAAAA5XpWgAAAAADlelaAACgAKAKAAtAAAAADAAIAAAAAAAAAAQAA
            AyD/OAAAArwAAABkAlgAAQAAAAAAAAAAAAAAAAAAAAMAAFAAAAMAAAADAkcBkAAFAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
            AAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAA/Pz8/AAAAIABBAyD/OAAAAyAAyAAAAAAAAAAAAAAAAAAAACAAAAAAAAwAlgAB
            AAAAAAABABQAAAABAAAAAAACAAcAFAABAAAAAAADABQAAAABAAAAAAAEABQAAAABAAAAAAAFAAsAGwABAAAAAAAGABQAAAAD
            AAEECQABACgAJgADAAEECQACAA4ATgADAAEECQADACgAJgADAAEECQAEACgAJgADAAEECQAFABYAXAADAAEECQAGACgAJkpH
            SW1wb3J0VGVzdEJsb2NrT1RGUmVndWxhclZlcnNpb24gMS4wAEoARwBJAG0AcABvAHIAdABUAGUAcwB0AEIAbABvAGMAawBP
            AFQARgBSAGUAZwB1AGwAYQByAFYAZQByAHMAaQBvAG4AIAAxAC4AMAAAAAIAAAADAAAAFAADAAEAAAAUAAQAKAAAAAYABAAB
            AAIAIABB//8AAAAgAEH////h/8EAAQAAAAAAAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAEAQABAQEVSkdJ
            bXBvcnRUZXN0QmxvY2tPVEYAAQEBGfgbAvgbA/gYBLOz+RT5ZAXgD4v3EhLlEQABAQEVSkdJbXBvcnRUZXN0QmxvY2tPVEYA
            AAAAAQAiAAMBAQ4RHvlQ29sV+Jz4nPycBg738g75ULOzFfjs+Tz87AYOAAACvAAAAV4AAAK8AAA=
            """, options: .ignoreUnknownCharacters))
        let collision = try XCTUnwrap(Data(base64Encoded:
            """
            AAEAAAAKAIAAAwAgT1MvMkUARCQAAAEoAAAAYGNtYXAAdABcAAABlAAAADxnbHlmGT553gAAAdgAAAA0aGVhZCzY8NgAAACs
            AAAANmhoZWEFKgKsAAAA5AAAACRobXR4BtYAAAAAAYgAAAAMbG9jYQANACcAAAHQAAAACG1heHAABQAGAAABCAAAACBuYW1l
            aXWfRQAAAgwAAAEIcG9zdAAIACQAAAMUAAAAKAABAAAAAQAAo2H4CV8PPPUAAQPoAAAAAOV6VoAAAAAA5XpWgABQACgCgALQ
            AAAAAwACAAAAAAAAAAEAAAMg/zgAAAK8AAAAtAIIAAEAAAAAAAAAAAAAAAAAAAADAAEAAAADAAQAAQAAAAAAAgAAAAAAAAAA
            AAAAAAAAAAAAAwJHAZAABQAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAPz8/PwAA
            ACAAQQMg/zgAAAMgAMgAAAAAAAAAAAAAAAAAAAAgAAACvAAAAV4AAAK8AAAAAAACAAAAAwAAABQAAwABAAAAFAAEACgAAAAG
            AAQAAQACACAAQf//AAAAIABB////4f/BAAEAAAAAAAAAAAANAA0AGgABAFAAUAJYAlgAAwAANyERIVACCP34UAIIAAEAoAAo
            AoAC0AADAAA3IREhoAHg/iAoAqgAAAAMAJYAAQAAAAAAAQAUAAAAAQAAAAAAAgAHABQAAQAAAAAAAwAUAAAAAQAAAAAABAAU
            AAAAAQAAAAAABQALABsAAQAAAAAABgAUAAAAAwABBAkAAQAoACYAAwABBAkAAgAOAE4AAwABBAkAAwAoACYAAwABBAkABAAo
            ACYAAwABBAkABQAWAFwAAwABBAkABgAoACZKR0ltcG9ydFRlc3RCbG9ja1RURlJlZ3VsYXJWZXJzaW9uIDEuMABKAEcASQBt
            AHAAbwByAHQAVABlAHMAdABCAGwAbwBjAGsAVABUAEYAUgBlAGcAdQBsAGEAcgBWAGUAcgBzAGkAbwBuACAAMQAuADAAAgAA
            AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADAAAAAwAk
            """, options: .ignoreUnknownCharacters))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let projectDirectory = root.appendingPathComponent("project", isDirectory: true)
        let secondDirectory = root.appendingPathComponent("second", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let ttfURL = root.appendingPathComponent("Sample.TTF")
        let otfURL = root.appendingPathComponent("Sample.otf")
        let collisionURL = root.appendingPathComponent("Conflict.ttf")
        try ttf.write(to: ttfURL)
        try otf.write(to: otfURL)
        try collision.write(to: collisionURL)

        let first = try ProjectFont.importFile(ttfURL, into: projectDirectory)
        let second = try ProjectFont.importFile(otfURL, into: projectDirectory)
        XCTAssertEqual(first.name, "JGImportTestBlockTTF")
        XCTAssertEqual(second.name, "JGImportTestBlockOTF")
        XCTAssertNotNil(UIFont(name: try XCTUnwrap(first.name), size: 20))
        XCTAssertNotNil(UIFont(name: try XCTUnwrap(second.name), size: 20))
        let storedTTF = projectDirectory.appendingPathComponent(try XCTUnwrap(first.file))
        XCTAssertEqual(try Data(contentsOf: storedTTF), ttf)
        XCTAssertEqual(try Data(contentsOf: ttfURL), ttf)
        XCTAssertEqual(try ProjectFont.register(storedTTF), first.name)
        XCTAssertEqual(try ProjectFont.importFile(ttfURL, into: projectDirectory), first)
        XCTAssertEqual(ProjectFont.importedChoices(in: projectDirectory).count, 2)
        // 동일한 파일은 다른 프로젝트에서도 복사 및 등록할 수 있습니다.
        XCTAssertEqual(try ProjectFont.importFile(ttfURL, into: secondDirectory).name, first.name)

        let name = try XCTUnwrap(first.name)
        XCTAssertFalse(ProjectFont.hasMissingLetterGlyphs(in: "A A", fontName: name))
        XCTAssertTrue(ProjectFont.hasMissingLetterGlyphs(in: "A 한글", fontName: name))

        var item = CanvasOverlay(text: "AAAA", x: 0.5, y: 0.5)
        let size = CGSize(width: 320, height: 100)
        let before = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: 32).pngData())
        item.fontName = first.name
        item.fontFile = first.file
        let preview = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: 32).pngData())
        XCTAssertNotEqual(before, preview)
        XCTAssertEqual(preview, try XCTUnwrap(OverlayArtwork.image(for: item, size: size, fontSize: 32).pngData()))
        let restored = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(restored.fontName, first.name)
        XCTAssertEqual(restored.fontFile, first.file)

        // 다른 글꼴이 이미 사용 중인 내부 이름을 갖거나 파일이 손상된 경우 성공으로 처리하지 않습니다.
        XCTAssertThrowsError(try ProjectFont.importFile(collisionURL, into: projectDirectory))
        let broken = root.appendingPathComponent("Invalid.ttf")
        try Data("Not a font".utf8).write(to: broken)
        XCTAssertThrowsError(try ProjectFont.importFile(broken, into: projectDirectory))
        let archive = root.appendingPathComponent("Invalid.zip")
        try Data("Not a font".utf8).write(to: archive)
        XCTAssertThrowsError(try ProjectFont.importFile(archive, into: projectDirectory))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: projectDirectory.path).count, 2)
    }


    // ID는 유지하되 서식 편집마다 SwiftUI가 새 상태로 인식해야 합니다.
    func testEditorProjectStateChangesForEveryTextFormatWithoutChangingProjectID() throws {
        var project = EditProject(name: "텍스트 테스트", clips: [])
        project.overlays = [CanvasOverlay(text: "Hello", x: 0.5, y: 0.5)]
        let base = EditorProjectState(project: project)
        var previous = base
        let changes: [(inout CanvasOverlay) -> Void] = [
            { $0.style = "clean" },
            { $0.textColor = "FF334F" },
            { $0.fontName = "Menlo" },
            { $0.textAlignment = "left" },
            { $0.textAlignment = "right" },
            { $0.text = "Updated" }
        ]
        for change in changes {
            var overlay = try XCTUnwrap(project.overlays?.first)
            change(&overlay)
            project.overlays = [overlay]
            let next = EditorProjectState(project: project)
            XCTAssertEqual(next.project.id, base.project.id)
            XCTAssertEqual(next.project, base.project) // 목록 및 탐색의 ID 동일성은 유지
            XCTAssertNotEqual(next, previous) // 편집 화면 상태는 반드시 변경
            XCTAssertEqual(next.project.overlays?.first, overlay)
            previous = next
        }
        XCTAssertEqual(previous.project.overlays?.first?.textAlignment, "right")
        XCTAssertEqual(base.project.overlays?.first?.text, "Hello")
    }


    private func bundledMusicRows() throws -> [[String: Any]] {
        let root = try XCTUnwrap(AudioCatalog.musicResourceDirectory)
        let data = try Data(contentsOf: root.appendingPathComponent("catalog.json"))
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(manifest["tracks"] as? [[String: Any]])
    }

    func testAudioCatalogOriginalMusicAndPreservesEffectsAndSearch() throws {
        let rows = try bundledMusicRows()
        let ids = try rows.map { try XCTUnwrap($0["id"] as? String) }
        let categories = try rows.map { try XCTUnwrap($0["category_id"] as? String) }
        let count = rows.count
        #if JG_LITE_RESOURCES
        XCTAssertEqual(ids, ["01", "05", "07", "11", "15"].map { "frame_original_bgm_v1_" + $0 })
        #else
        XCTAssertLessThanOrEqual(count, 100)
        #endif
        XCTAssertEqual(AudioCatalog.music.map(\.id), ids)
        XCTAssertEqual(AudioCatalog.libraryMusic.count, count)
        XCTAssertEqual(Set(AudioCatalog.musicCategories.map { $0.0 }), Set(categories))
        let grouped = Dictionary(grouping: categories, by: { $0 })
        XCTAssertTrue(AudioCatalog.musicCategories.allSatisfy { $0.1.count == grouped[$0.0]?.count })
        #if JG_LITE_RESOURCES
        let effectCount = 50
        #else
        let effectCount = 500
        #endif
        XCTAssertEqual(AudioCatalog.effects.count, effectCount)
        XCTAssertEqual(AudioCatalog.libraryEffects.count, effectCount)
        XCTAssertEqual(Set(AudioCatalog.all.map(\.id)).count, count + effectCount)
        XCTAssertEqual(Set(AudioCatalog.all.map(\.fileName)).count, count + effectCount)
        XCTAssertEqual(AudioCatalog.byFileName["frame_sfx_0.caf"]?.title, AppString.pop.rawValue)
        XCTAssertEqual(AudioCatalog.byFileName["frame_sfx_57.caf"]?.id, "sfx-57")
        XCTAssertTrue(AudioCatalog.effects.allSatisfy { $0.fileName.hasPrefix("frame_sfx_recorded_") })
        XCTAssertEqual(AudioCatalog.filtered(kind: .music, category: "전체", search: "").count, count)
        let morning = ids.contains("frame_original_bgm_v1_01") ? ["frame_original_bgm_v1_01"] : []
        XCTAssertEqual(AudioCatalog.filtered(kind: .music, category: "vlog", search: "아침 Morning 朝").map(\.id),
                       morning)
        XCTAssertTrue(AudioCatalog.filtered(kind: .music, category: "travel", search: "햇살").isEmpty)
        let balloon = "frame_recorded_sfx_v1_403570"
        XCTAssertTrue(AudioCatalog.filtered(kind: .effect, category: "전체", search: "풍선 風船 Balloon").contains { $0.id == balloon })
        XCTAssertEqual(AudioCatalog.filtered(kind: nil, category: "전체", search: "", ids: ["frame_original_bgm_v1_01", "sfx-팝", balloon, balloon, "music-0"]).map(\.id),
                       morning + [balloon])
        XCTAssertEqual(AudioCatalog.removingRetiredAudioIDs(from: "music-0|sfx-팝|music-49|" + balloon), balloon)
    }

    func testRecordedEffectsCatalogLocalizesAndContainsPlayableFiles() throws {
        let root = try XCTUnwrap(AudioCatalog.effectResourceDirectory)
        let descriptors = AudioCatalog.loadRecordedEffects(from: root, language: "en", availableOnly: false)
        XCTAssertEqual(descriptors.count, 500)
        XCTAssertEqual(Set(descriptors.map(\.category)).count, 13)
        #if JG_LITE_RESOURCES
        XCTAssertEqual(AudioCatalog.effects.count, 50)
        #else
        XCTAssertEqual(AudioCatalog.effects.count, 500)
        #endif
        let totals = Dictionary(grouping: descriptors, by: { $0.category }).mapValues { $0.count }
        XCTAssertEqual(totals["recorded_horror"], 30)
        XCTAssertEqual(totals["recorded_action"], 30)
        for (id, category, query) in [("frame_recorded_sfx_v1_10342", "recorded_horror", "유령 ピアノ piano"),
                                       ("frame_recorded_sfx_v1_394178", "recorded_action", "장궁 ロングボウ Longbow")] {
            let entry = try XCTUnwrap(AudioCatalog.effects.first { $0.id == id })
            XCTAssertEqual(entry.category, category)
            XCTAssertTrue(AudioCatalog.filtered(kind: .effect, category: category, search: query).contains { $0.id == id })
            XCTAssertEqual(AudioCatalog.byFileName[entry.fileName]?.id, id)
            XCTAssertEqual(AudioCatalog.filtered(kind: nil, category: AppString.all.rawValue, search: "", ids: [id]).map(\.id), [id])
        }
        for language in FrameLocalization.supportedLanguages {
            let entries = AudioCatalog.loadRecordedEffects(from: root, language: language)
            XCTAssertEqual(entries.map(\.id), AudioCatalog.effects.map(\.id))
            for entry in entries {
                XCTAssertEqual(entry.title, entry.localizedTitles[language])
                XCTAssertEqual(entry.displayTitle(language: language), entry.localizedTitles[language])
                XCTAssertEqual(entry.displayCategory(language: language), entry.localizedCategories[language])
                XCTAssertTrue(entry.matches(entry.id))
            }
        }
        let disk = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("full_m4a").path)
        XCTAssertEqual(Set(disk), Set(AudioCatalog.effects.map(\.fileName)))
        for entry in AudioCatalog.effects {
            let url = try XCTUnwrap(AudioCatalog.effectResourceURL(for: entry))
            let player = try AVAudioPlayer(contentsOf: url)
            XCTAssertTrue(player.prepareToPlay(), entry.id)
            XCTAssertEqual(player.duration, entry.duration, accuracy: 0.1, entry.id)
            let audio = try AVAudioFile(forReading: url)
            XCTAssertGreaterThan(audio.length, 0, entry.id)
        }
        let retired = try XCTUnwrap(AudioCatalog.byFileName["frame_sfx_0.caf"])
        XCTAssertNil(AudioCatalog.effectResourceURL(for: retired))
        #if JG_LITE_RESOURCES
        let excluded = try XCTUnwrap(descriptors.first { item in !AudioCatalog.effects.contains { $0.id == item.id } })
        XCTAssertNotNil(AudioCatalog.byFileName[excluded.fileName])
        XCTAssertNil(AudioCatalog.effectResourceURL(for: excluded))
        #endif
    }

    func testBuiltInMusicCatalogLocalizesAndContainsPlayableFiles() throws {
        let root = try XCTUnwrap(AudioCatalog.musicResourceDirectory)
        let ko = AudioCatalog.loadMusicCatalog(from: root, language: "ko-KR")
        let ja = AudioCatalog.loadMusicCatalog(from: root, language: "ja-JP")
        let en = AudioCatalog.loadMusicCatalog(from: root, language: "en-US")
        let rows = try bundledMusicRows()
        XCTAssertEqual(ko.count, rows.count)
        for (language, locale) in [("ko", "ko-KR"), ("ja", "ja-JP"), ("en", "en-US"),
                                   ("zh-Hans", "zh_Hans_CN"), ("es", "es"), ("fr", "fr"), ("de", "de")] {
            let entries = AudioCatalog.loadMusicCatalog(from: root, language: locale)
            XCTAssertEqual(entries.count, rows.count)
            for (row, entry) in zip(rows, entries) {
                let titles = try XCTUnwrap(row["title"] as? [String: String])
                let categories = try XCTUnwrap(row["category"] as? [String: String])
                XCTAssertEqual(entry.title, titles[language])
                XCTAssertEqual(entry.displayTitle(language: locale), titles[language])
                XCTAssertEqual(entry.displayCategory(language: locale), categories[language])
                XCTAssertTrue(entry.matches(entry.id))
                XCTAssertEqual(AudioCatalog.musicResourceURL(for: entry),
                               AudioCatalog.musicResourceURL(for: try XCTUnwrap(AudioCatalog.music.first { $0.id == entry.id })))
            }
        }
        if let morning = AudioCatalog.music.first(where: { $0.id == "frame_original_bgm_v1_01" }) {
            XCTAssertEqual(morning.displayTitle(language: "ko-KR"), "아침의 작은 행복")
            XCTAssertEqual(morning.displayTitle(language: "ja-JP"), "朝の小さな幸せ")
            XCTAssertEqual(morning.displayTitle(language: "en-US"), "Morning Little Things")
            XCTAssertEqual(morning.displayTitle(language: "zh_Hans_CN"), "清晨的小幸福")
            XCTAssertEqual(morning.displayTitle(language: "fr"), "Les petits bonheurs du matin")
            XCTAssertEqual(morning.displayCategory(language: "es"), "Videoblog")
            XCTAssertTrue(morning.matches("清晨 matin Morgen"))
        }
        XCTAssertEqual(AudioCatalog.loadMusicCatalog(from: root, language: "xx"), en)
        XCTAssertEqual(ko.map(\.id), ja.map(\.id))
        XCTAssertEqual(ja.map(\.fileName), en.map(\.fileName))
        let disk = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("full_m4a").path)
        XCTAssertEqual(Set(disk), Set(AudioCatalog.music.map(\.fileName)))
        for entry in AudioCatalog.music {
            let url = try XCTUnwrap(AudioCatalog.musicResourceURL(for: entry))
            let player = try AVAudioPlayer(contentsOf: url)
            XCTAssertTrue(player.prepareToPlay())
            XCTAssertEqual(player.duration, entry.duration, accuracy: 0.2)
        }
    }

    @MainActor
    func testBuiltInMusicAuditionAndProjectCopyAreIndependent() async throws {
        guard let entry = AudioCatalog.music.first else { throw XCTSkip("Full BGM 선택이 0곡입니다.") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        let id = UUID()
        let folder = library.projectFile("placeholder", projectID: id).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = try XCTUnwrap(AudioCatalog.musicResourceURL(for: entry))
        let audition = try await library.prepareAudioAudition(entry, projectID: id)
        XCTAssertEqual(audition, source)
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.projectFile(entry.fileName, projectID: id).path))
        let name = try await library.prepareBuiltInAudio(entry, projectID: id)
        XCTAssertEqual(name, entry.fileName)
        let destination = library.projectFile(name, projectID: id)
        XCTAssertNotEqual(destination, source)
        XCTAssertEqual(try Data(contentsOf: destination), try Data(contentsOf: source))
        let audio = try AVAudioFile(forReading: destination)
        XCTAssertGreaterThan(audio.length, 0)
        let second = try await library.prepareBuiltInAudio(entry, projectID: id)
        XCTAssertEqual(second, name)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [name])
    }

    @MainActor
    func testRetiredMusicCannotBeAddedAndExistingProjectAudioIsPreserved() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        let name = "frame_bgm_v2_0.caf"
        var project = EditProject(name: "기존 음악", clips: [])
        let cue = AudioCue(file: name, label: "기존 배경 음악", start: 0, kind: "music")
        let legacyEffectName = "frame_sfx_0.caf"
        let legacyCue = AudioCue(file: legacyEffectName, label: "팝", start: 0, kind: "effect")
        project.cues = [cue, legacyCue]
        project.musicFile = name
        let file = library.projectFile(name, projectID: project.id)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = Data([1, 2, 3])
        try original.write(to: file)
        let legacyFile = library.projectFile(legacyEffectName, projectID: project.id)
        try original.write(to: legacyFile)
        XCTAssertTrue(library.save(project))

        let retired = AudioCatalogEntry(kind: .music, index: 0, title: "기존 배경 음악", category: "이전",
                                        id: "music-0", fileName: name, bpm: 90, duration: 20)
        do {
            _ = try await library.prepareAudioAudition(retired, projectID: project.id)
            XCTFail("삭제한 음악은 목록에서 다시 재생할 수 없습니다.")
        } catch {}
        do {
            _ = try await library.prepareBuiltInAudio(retired, projectID: project.id)
            XCTFail("삭제한 음악은 새로 추가할 수 없습니다.")
        } catch {}

        let legacy = try XCTUnwrap(AudioCatalog.byFileName[legacyEffectName])
        do {
            _ = try await library.prepareAudioAudition(legacy, projectID: project.id)
            XCTFail("Retired effect must not be auditioned")
        } catch {}
        do {
            _ = try await library.prepareBuiltInAudio(legacy, projectID: project.id)
            XCTFail("Retired effect must not be added")
        } catch {}
        let cache = directory.appendingPathComponent("FrameAudioAuditions", isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let retiredCache = cache.appendingPathComponent(name)
        let effectCache = cache.appendingPathComponent("frame_sfx_0.caf")
        try original.write(to: retiredCache)
        try original.write(to: effectCache)
        let unrelated = cache.appendingPathComponent("unrelated.caf")
        try original.write(to: unrelated)
        ProjectLibrary.removeRetiredAudioAuditions(in: cache)
        XCTAssertFalse(FileManager.default.fileExists(atPath: retiredCache.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: effectCache.path))
        XCTAssertEqual(try Data(contentsOf: unrelated), original)
        XCTAssertEqual(try Data(contentsOf: legacyFile), original)
        XCTAssertEqual(try Data(contentsOf: file), original)
        let restored = try XCTUnwrap(ProjectLibrary(documentsDirectory: directory).projects.first)
        XCTAssertEqual(restored.cues, [cue, legacyCue])
        XCTAssertEqual(restored.musicFile, name)
    }

    func testAudioEditorRangeMatchesCompositionWithSpeedAndClipping() throws {
        let cue = AudioCue(file: "test.caf", label: "테스트", start: 2, sourceStart: 1, length: 8, speed: 2)
        let range = try XCTUnwrap(AudioEditorRange.make(cue: cue, sourceEnd: 10, sourceBeginning: 3, projectDuration: 5))
        XCTAssertEqual(range.start, 3)
        XCTAssertEqual(range.sourceStart, 3)
        XCTAssertEqual(range.sourceLength, 4)
        XCTAssertEqual(range.duration, 2)
        XCTAssertEqual(range.end, 5)
        XCTAssertEqual(range.fraction(at: 4), 0.5)
        XCTAssertEqual(range.time(at: 0.75), 4.5)
        XCTAssertEqual(range.fraction(at: 99), 1)
        XCTAssertNil(AudioEditorRange.make(cue: cue, sourceEnd: 1, projectDuration: 5))
        XCTAssertNil(AudioEditorRange.make(cue: cue, sourceEnd: 10, projectDuration: 1))
    }

    @MainActor
    func testPrepareBuiltInAudioKeepsStableFilenameAndReusesValidFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        let id = UUID()
        let folder = library.projectFile("placeholder", projectID: id).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let entry = try XCTUnwrap(AudioCatalog.effects.first)
        let source = try XCTUnwrap(AudioCatalog.effectResourceURL(for: entry))
        let audition = try await library.prepareAudioAudition(entry, projectID: id)
        XCTAssertEqual(audition, source)
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.projectFile(entry.fileName, projectID: id).path))
        let name = try await library.prepareBuiltInAudio(entry, projectID: id)
        XCTAssertEqual(name, entry.fileName)
        let file = library.projectFile(name, projectID: id)
        let audio = try AVAudioFile(forReading: file)
        XCTAssertGreaterThan(audio.length, 0)
        XCTAssertEqual(Double(audio.length) / audio.processingFormat.sampleRate, entry.duration, accuracy: 0.1)
        let original = try Data(contentsOf: file)
        XCTAssertEqual(original, try Data(contentsOf: source))
        let second = try await library.prepareBuiltInAudio(entry, projectID: id)
        XCTAssertEqual(name, second)
        XCTAssertEqual(original, try Data(contentsOf: file))
    }

    func testAudioKeyframesStayAtSourceTimesAfterSplitAndTrim() throws {
        var cue = AudioCue(file: "a.m4a", label: "소리", start: 2, sourceStart: 4, length: 8, speed: 2)
        cue.setVolumePoint(at: 4, value: 0)
        cue.setVolumePoint(at: 12, value: 1)
        XCTAssertEqual(cue.volumeMultiplier(at: 8), 0.5, accuracy: 0.0001)
        let (_, right) = try XCTUnwrap(cue.split(at: 4, sourceEnd: 12))
        XCTAssertEqual(right.sourceStart, 8)
        XCTAssertEqual(right.volumeMultiplier(at: right.sourceStart), 0.5, accuracy: 0.0001)
        let trimmed = cue.trimmed(to: 3...6, leading: true, sourceEnd: 12)
        XCTAssertEqual(trimmed.sourceStart, 6)
        XCTAssertEqual(trimmed.volumeMultiplier(at: trimmed.sourceStart), 0.25, accuracy: 0.0001)
    }
    func testSRTImportAndExportKeepsTimingAndMultilineText() throws {
        let input = "\u{FEFF}1\r\n00:00:01,250 --> 00:00:03,750\r\n안녕하세요\r\nHello\r\n\r\n2\r\n00:01:02,000 --> 00:01:03,500\r\n다음"
        let cues = try SubtitleCodec.parse(Data(input.utf8))
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].start, 1.25, accuracy: 0.001)
        XCTAssertEqual(cues[0].end, 3.75, accuracy: 0.001)
        XCTAssertEqual(cues[0].text, "안녕하세요\nHello")
        XCTAssertEqual(try SubtitleCodec.parse(Data(SubtitleCodec.encode(cues).utf8)), cues)
    }

    func testSRTRejectsMalformedAndReversedTimes() {
        XCTAssertThrowsError(try SubtitleCodec.parse(Data("1\n00:00:04,000 --> 00:00:03,000\n자막".utf8)))
        XCTAssertThrowsError(try SubtitleCodec.parse(Data("1\n00:00:01,000 --> broken\n자막".utf8)))
    }
    func testClipEffectRangeRespectsSplitBoundary() {
        var clip = EditClip(fileName: "a.mov", sourceDuration: 10, end: 10)
        clip.visualEffect = "blur"; clip.effectStart = 3; clip.effectEnd = 8
        XCTAssertEqual(clip.effectRange(in: 0..<5), 3...5)
        XCTAssertEqual(clip.effectRange(in: 5..<10), 0...3)
        XCTAssertNil(clip.effectRange(in: 0..<2))
    }

    func testVideoEffectDraftPreservesLegacyEffectAndDoesNotChangeOriginal() throws {
        var clip = EditClip(fileName: "a.mov", sourceDuration: 12, start: 2, end: 10)
        clip.visualEffect = "blur"
        clip.effectStart = 1; clip.effectEnd = 4; clip.effectIntensity = 0.6
        let extra = ClipEffect(kind: "vhs", start: 2, end: 3, intensity: 0.4)
        clip.additionalEffects = [extra]
        clip.tintFilter = "mono"
        var draft = VideoEffectDraft(clip: clip)
        let primary = try XCTUnwrap(draft.effects.first)
        XCTAssertFalse(draft.hasChanges)
        XCTAssertEqual(draft.renderedClip(), clip)
        draft.set(.intensity, value: 0.8, id: primary.id)
        let edited = draft.renderedClip()
        XCTAssertTrue(draft.hasChanges)
        XCTAssertEqual(edited.visualEffect, "blur")
        XCTAssertEqual(edited.effectIntensity, 0.8)
        XCTAssertEqual(edited.effectStart, 1)
        XCTAssertEqual(edited.additionalEffects, [extra])
        XCTAssertEqual(edited.tintFilter, "mono")
        XCTAssertEqual(clip.effectIntensity, 0.6)
        draft.remove(primary.id)
        XCTAssertNil(draft.renderedClip().visualEffect)
        XCTAssertEqual(draft.renderedClip().additionalEffects, [extra])
    }

    func testVideoEffectDraftCandidateReplacementAndStacking() throws {
        let clip = EditClip(fileName: "a.mov", sourceDuration: 12, end: 12, speed: 2)
        var draft = VideoEffectDraft(clip: clip)
        let first = draft.choose("glitch")
        XCTAssertEqual(draft.effect(first)?.end, 6)
        draft.set(.start, value: 2, id: first)
        draft.set(.intensity, value: 0.7, id: first)
        XCTAssertEqual(draft.choose("shake", replacing: first), first)
        XCTAssertEqual(draft.effects.count, 1)
        XCTAssertEqual(draft.effect(first)?.kind, "shake")
        XCTAssertEqual(draft.effect(first)?.start, 2)
        let second = draft.choose("shake")
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(draft.effects.count, 2)
        draft.set(.end, value: 0, id: first)
        let effect = try XCTUnwrap(draft.effect(first))
        XCTAssertGreaterThan(effect.end, effect.start)
        XCTAssertEqual(effect.intensity, 0.7, accuracy: 0.000001)
        draft.set(.intensity, value: 3, id: first)
        XCTAssertEqual(draft.effect(first)?.intensity, 1)
        draft.fullRange(first)
        XCTAssertEqual(draft.effect(first)?.start, 0)
        XCTAssertEqual(draft.effect(first)?.end, 6)
        let rendered = draft.renderedClip()
        XCTAssertEqual(rendered.allEffects.map(\.id), [first, second])
        XCTAssertEqual(clip.allEffects.count, 0)
        XCTAssertEqual(try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(rendered)), rendered)
        draft.removeAll()
        XCTAssertFalse(draft.hasChanges)
        XCTAssertEqual(draft.renderedClip(), clip)
    }

    func testPanelResizeUsesOriginalFractionForEveryCumulativeDragSample() {
        let samples: [CGFloat] = [-14, -28, -70, -35, 0]
        let expected: [CGFloat] = [0.67, 0.69, 0.75, 0.70, 0.65]
        for (movement, fraction) in zip(samples, expected) {
            XCTAssertEqual(StickerPanelLayout.fraction(0.65, available: 700, landscape: false, translation: movement), fraction, accuracy: 0.0001)
        }
        let committed = StickerPanelLayout.fraction(0.65, available: 700, landscape: false, translation: -70)
        XCTAssertEqual(StickerPanelLayout.fraction(Double(committed), available: 700, landscape: false), committed, accuracy: 0.0001)
    }

    func testStickerPanelFractionClampsAndRespondsToDrag() {
        XCTAssertEqual(StickerPanelLayout.fraction(0.65, available: 700, landscape: false), 0.65, accuracy: 0.0001)
        XCTAssertEqual(StickerPanelLayout.fraction(0.65, available: 700, landscape: false, translation: -70), 0.75, accuracy: 0.0001)
        XCTAssertEqual(StickerPanelLayout.fraction(0.65, available: 700, landscape: false, translation: 700), 0.4, accuracy: 0.0001)
        XCTAssertEqual(StickerPanelLayout.fraction(0.65, available: 700, landscape: false, translation: -700), 0.8, accuracy: 0.0001)
        XCTAssertEqual(StickerPanelLayout.fraction(0.55, available: 800, landscape: true, translation: -80), 0.65, accuracy: 0.0001)
        XCTAssertEqual(StickerPanelLayout.fraction(.nan, available: 700, landscape: false), 0.65, accuracy: 0.0001)
        let compact = StickerPanelLayout.fraction(0.8, available: 400, landscape: false)
        XCTAssertGreaterThanOrEqual(400 * compact, 220)
        XCTAssertGreaterThanOrEqual(400 * (1 - compact), 125)
    }

    func testStickerCatalogSearchFavoritesAndReplacement() throws {
        let entries = StickerCatalog.entries
        XCTAssertEqual(entries.count, Set(entries.map(\.id)).count)
        XCTAssertGreaterThanOrEqual(entries.count, 80)
        XCTAssertTrue(StickerCatalog.popular.allSatisfy { id in entries.contains { $0.id == id } })
        let searched = StickerCatalog.filtered(category: "전체", search: "비행기", recent: [], favorites: [])
        XCTAssertTrue(searched.map(\.id).contains("emoji:✈️"))
        XCTAssertTrue(searched.map(\.id).contains("pack:travel-plane.pastel"))
        XCTAssertEqual(StickerCatalog.filtered(category: "도형", search: "star", recent: [], favorites: []).map(\.id), ["shape:star"])
        let favorites = StickerCatalog.filtered(category: "즐겨찾기", search: "", recent: [], favorites: ["shape:heart", "emoji:🔥"])
        XCTAssertEqual(favorites.map(\.id), ["shape:heart", "emoji:🔥"])
        XCTAssertEqual(StickerCatalog.remembering("shape:heart", in: ["emoji:🔥", "shape:heart"]), ["shape:heart", "emoji:🔥"])

        var item = CanvasOverlay(text: nil, x: 0.3, y: 0.4, visibleFrom: 1, visibleUntil: 4, gifFile: "sample.gif")
        let id = item.id
        item.animationIn = "pop"
        let shape = try XCTUnwrap(entries.first { $0.id == "shape:star" })
        shape.apply(to: &item)
        XCTAssertEqual(item.id, id)
        XCTAssertEqual(item.x, 0.3)
        XCTAssertEqual(item.visibleFrom, 1)
        XCTAssertEqual(item.animationIn, "pop")
        XCTAssertEqual(item.stickerCatalogID, "shape:star")
        XCTAssertNil(item.gifFile)
        let emoji = try XCTUnwrap(entries.first { $0.id == "emoji:❤️" })
        emoji.apply(to: &item)
        XCTAssertNil(item.shape)
        XCTAssertEqual(item.stickerCatalogID, "emoji:❤️")
    }

    func testBuildModePackagesOnlySelectedResources() throws {
        let root = try XCTUnwrap(Bundle.main.resourceURL)
        let files = FileManager.default
        #if JG_LITE_RESOURCES
        XCTAssertTrue(BuiltInResourceMode.isLite)
        XCTAssertTrue(Bundle.main.bundleIdentifier?.hasSuffix(".lite") == true)
        XCTAssertFalse(files.fileExists(atPath: root.appendingPathComponent("StickerPack.json").path))
        XCTAssertFalse(files.fileExists(atPath: root.appendingPathComponent("BuiltInGIFs").path))
        XCTAssertTrue(files.fileExists(atPath: root.appendingPathComponent("ResourcesLite/StickerPack.json").path))
        XCTAssertEqual(StickerGIFLibrary.assets.count, 5)
        #else
        XCTAssertFalse(BuiltInResourceMode.isLite)
        XCTAssertFalse(Bundle.main.bundleIdentifier?.hasSuffix(".lite") == true)
        XCTAssertTrue(files.fileExists(atPath: root.appendingPathComponent("StickerPack.json").path))
        XCTAssertTrue(files.fileExists(atPath: root.appendingPathComponent("BuiltInGIFs").path))
        XCTAssertFalse(files.fileExists(atPath: root.appendingPathComponent("ResourcesLite").path))
        XCTAssertEqual(StickerGIFLibrary.assets.count, 60)
        #endif
        XCTAssertTrue(StickerGIFLibrary.assets.allSatisfy { StickerGIFLibrary.url($0.file) != nil })
    }

    func testStickerPackCountsSearchAndPersistence() throws {
        #if JG_LITE_RESOURCES
        XCTAssertEqual(StickerPackLibrary.motifs.count, 10)
        XCTAssertEqual(StickerPackLibrary.designs.count, 20)
        XCTAssertEqual(StickerPackLibrary.designs.filter(\.animated).count, 4)
        XCTAssertEqual(Set(StickerCatalog.entries.map(\.id)).count, StickerCatalog.entries.count)
        #else
        XCTAssertEqual(StickerPackLibrary.motifs.count, 225)
        XCTAssertEqual(StickerPackLibrary.categories.count, 30)
        XCTAssertEqual(StickerPackLibrary.designs.filter { !$0.animated }.count, 920)
        XCTAssertEqual(StickerPackLibrary.designs.filter(\.animated).count, 150)
        XCTAssertEqual(StickerCatalog.entries.count, 1217)
        XCTAssertEqual(Set(StickerCatalog.entries.map(\.id)).count, 1217)
        let counts = Dictionary(grouping: StickerPackLibrary.designs, by: { $0.motif.category })
        XCTAssertEqual(counts[AppString.emotions.rawValue]?.count, 56)
        XCTAssertEqual(counts[AppString.mood.rawValue]?.count, 66)
        XCTAssertEqual(counts[AppString.familyParenting.rawValue]?.count, 27)
        #endif
        func search(_ text: String) -> [String] {
            StickerCatalog.filtered(category: "전체", search: text, recent: [], favorites: []).map(\.id)
        }
        XCTAssertTrue(search("camera glossy").contains("pack:travel-camera.glossy"))
        XCTAssertTrue(search("飛行機").contains("pack:travel-plane.pastel"))
        XCTAssertTrue(search("고양이 파스텔").contains("pack:animal-cat.pastel"))
        #if JG_LITE_RESOURCES
        XCTAssertEqual(StickerCatalog.filtered(category: "움직이는", search: "", recent: [], favorites: []).count, 9)
        #else
        XCTAssertEqual(StickerCatalog.filtered(category: "움직이는", search: "", recent: [], favorites: []).count, 210)
        #endif
        let choice = try XCTUnwrap(StickerCatalog.entries.first { $0.id == "pack:animal-cat.motion" })
        var item = CanvasOverlay(text: nil, x: 0.22, y: 0.64, visibleFrom: 2, visibleUntil: 7, gifFile: "old.gif")
        item.animationIn = "fade"; item.animationOut = "pop"
        let originalID = item.id
        choice.apply(to: &item)
        XCTAssertEqual(item.id, originalID)
        XCTAssertEqual(item.x, 0.22)
        XCTAssertEqual(item.visibleFrom, 2)
        XCTAssertEqual(item.animationIn, "fade")
        XCTAssertEqual(item.stickerPackID, "animal-cat.motion")
        XCTAssertTrue(item.hasBuiltInStickerMotion)
        XCTAssertTrue(item.supportsStickerColor)
        XCTAssertNil(item.gifFile)
        let copy = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(copy, item)
        let originalMotion = StickerPackLibrary.motion(for: item, elapsed: 0.125)
        XCTAssertNotEqual(originalMotion.rotation, 0)
        let combined = OverlayAnimationState.value(for: item, time: 2.125, duration: 10)
        XCTAssertEqual(combined.rotation, originalMotion.rotation, accuracy: 0.0001)
        XCTAssertLessThan(combined.opacity, 1)
        let emoji = try XCTUnwrap(StickerCatalog.entries.first { $0.id == "emoji:❤️" })
        emoji.apply(to: &item)
        XCTAssertNil(item.stickerPackID)
        XCTAssertFalse(item.hasBuiltInStickerMotion)
    }

    @MainActor
    func testBuiltInGIFCatalogFramesAndProjectCompatibility() throws {
        let gifs = StickerCatalog.filtered(category: "GIF", search: "", recent: [], favorites: [])
        #if JG_LITE_RESOURCES
        XCTAssertEqual(StickerGIFLibrary.assets.count, 5)
        XCTAssertEqual(gifs.count, 5)
        XCTAssertEqual(StickerCatalog.filtered(category: "신규", search: "", recent: [], favorites: []).count, 7)
        #else
        XCTAssertEqual(StickerGIFLibrary.assets.count, 60)
        XCTAssertEqual(gifs.count, 60)
        XCTAssertEqual(StickerCatalog.filtered(category: "신규", search: "", recent: [], favorites: []).count, 360)
        #endif
        XCTAssertTrue(gifs.allSatisfy { $0.isGIF && $0.animated })
        XCTAssertTrue(StickerCatalog.filtered(category: "GIF", search: "우주", recent: [], favorites: []).contains { $0.title == AppString.rocket.rawValue })
        // 기존 벡터/이모지 ID 및 가져온 파일 사용법은 변경하지 않습니다.
        let asset = try XCTUnwrap(StickerGIFLibrary.assets.first)
        var item = CanvasOverlay(text: nil, x: 0.25, y: 0.7, visibleFrom: 1, visibleUntil: 4)
        let original = item.id
        asset.entry.apply(to: &item)
        XCTAssertEqual(item.id, original)
        XCTAssertEqual(item.stickerCatalogID, asset.entry.id)
        XCTAssertEqual(item.label, asset.title)
        XCTAssertFalse(item.supportsStickerColor)
        let decoded = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(decoded, item)
        XCTAssertEqual(StickerCatalog.filtered(category: "즐겨찾기", search: "", recent: [], favorites: [asset.entry.id]), [asset.entry])
        let docs = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: docs) }
        let library = ProjectLibrary(documentsDirectory: docs)
        let projectID = UUID()
        for asset in StickerGIFLibrary.assets {
            let url = try XCTUnwrap(StickerGIFLibrary.url(asset.file))
            XCTAssertEqual(library.stickerMediaURL(asset.file, projectID: projectID), url)
            let frames = GIFFrames.load(url)
            XCTAssertGreaterThanOrEqual(frames.count, 2, asset.file)
            XCTAssertTrue(frames.allSatisfy { $0.0.width == 160 && $0.0.height == 160 })
            let duration = frames.reduce(0.0) { $0 + $1.1 }
            XCTAssertEqual(duration, 1.44, accuracy: 0.1, asset.file)
            XCTAssertEqual(GIFFrames.frameIndex(frames, at: 0), GIFFrames.frameIndex(frames, at: duration + 0.001))
        }
        XCTAssertNotNil(StickerGIFLibrary.thumbnail(asset.file))
        XCTAssertEqual(library.stickerMediaURL("imported.gif", projectID: projectID), library.projectFile("imported.gif", projectID: projectID))
        item.gifFile = "imported.gif"
        XCTAssertNil(item.stickerCatalogID)
    }

    @MainActor
    func testStickerPackVectorArtworkAndCustomization() throws {
        let size = CGSize(width: 144, height: 144)
        let ids = ["reaction-smile.pastel", "reaction-smile.line", "reaction-smile.glossy", "reaction-smile.retro", "reaction-smile.paper"]
        var images = Set<Data>()
        for id in ids {
            var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5)
            item.stickerPackID = id
            let preview = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: nil).pngData())
            XCTAssertTrue(images.insert(preview).inserted, id)
            XCTAssertEqual(preview, try XCTUnwrap(OverlayArtwork.image(for: item, size: size).pngData()))
            item.textColor = "00FF11"; item.stickerStrokeColor = "EE00CC"; item.stickerStrokeWidth = 0.05
            let changed = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: nil).pngData())
            XCTAssertNotEqual(preview, changed)
        }
        // 각 원본 모티프를 렌더링하고 빈 투명 이미지인지 검사합니다.
        for motif in StickerPackLibrary.motifs {
            var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5)
            item.stickerPackID = motif.id + ".pastel"
            let artwork = OverlayArtwork.image(for: item, size: CGSize(width: 96, height: 96))
            let cg = try XCTUnwrap(artwork.cgImage)
            var bytes = [UInt8](repeating: 0, count: 96 * 96 * 4)
            let visible = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: 96, height: 96, bitsPerComponent: 8,
                                              bytesPerRow: 96 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(cg, in: CGRect(x: 0, y: 0, width: 96, height: 96))
                return stride(from: 3, to: buffer.count, by: 4).contains { buffer[$0] > 0 }
            }
            XCTAssertTrue(visible, motif.id)
        }
    }

    @MainActor
    func testStickerTextLegibilityAndSharedArtwork() throws {
        let designs = StickerPackLibrary.designs.filter { $0.motif.layers.contains { $0.text != nil } }
        XCTAssertFalse(designs.isEmpty)
        for design in designs {
            let motif = design.motif
            let withoutText = StickerPackDesign(motif: StickerPackMotif(
                id: motif.id, title: motif.title, category: motif.category, keywords: motif.keywords,
                palette: motif.palette, layers: motif.layers.filter { $0.text == nil }, motion: motif.motion),
                style: design.style)
            var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5)
            item.stickerPackID = design.id
            for side in [64, 192] {
                let size = CGSize(width: CGFloat(side), height: CGFloat(side))
                let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
                let blank = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
                    StickerPackArtwork.draw(withoutText, item: item, in: CGRect(origin: .zero, size: size), context: ctx.cgContext)
                }
                let rendered = OverlayArtwork.image(for: item, size: size)
                XCTAssertNotEqual(rendered.pngData(), blank.pngData(), "Missing text: \(design.id), \(side)")
                XCTAssertEqual(rendered.pngData(), OverlayArtwork.previewImage(for: item, size: size, fontSize: nil).pngData(), design.id)
            }
            for layer in motif.layers where layer.text != nil {
                guard layer.textBackgroundRole == "primary",
                      design.style != .glossy, design.style != .motion else { continue }
                for hex in ["FFFFFF", "000000", "808080", "transparent"] {
                    item.textColor = hex
                    let colors = StickerPackArtwork.textColors(layer, design: design, item: item)
                    if hex == "transparent" { XCTAssertNotNil(colors.outline, design.id); continue }
                    let background = try XCTUnwrap(OverlayArtwork.color(hex: hex))
                    XCTAssertGreaterThanOrEqual(StickerPackArtwork.textContrast(colors.fill, background), 4.5, design.id)
                }
            }
        }
    }

    @MainActor
    func testStickerStyleSerializationAndRasterUpdates() throws {
        var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5, shape: "arrow")
        let legacy = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item))
        XCTAssertNil(legacy.stickerStrokeColor)
        XCTAssertNil(legacy.stickerShadow)
        XCTAssertNil(legacy.stickerFlipX)
        XCTAssertEqual(legacy.safeStickerStrokeWidth, 0)
        let size = CGSize(width: 160, height: 160)
        let baseline = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: nil).pngData())
        item.textColor = "FF334F"
        item.stickerStrokeColor = "58A6FF"
        item.stickerStrokeWidth = 0.05
        let colored = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: nil).pngData())
        XCTAssertNotEqual(colored, baseline)
        item.stickerFlipX = true
        let flipped = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: nil).pngData())
        XCTAssertNotEqual(flipped, colored)
        item.stickerShadow = true
        item.stickerFlipY = true
        let shaded = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: nil).pngData())
        XCTAssertNotEqual(shaded, flipped)
        XCTAssertEqual(shaded, try XCTUnwrap(OverlayArtwork.image(for: item, size: size).pngData()))
        let restored = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(restored, item)
        XCTAssertEqual(restored.safeStickerStrokeWidth, 0.05, accuracy: 0.0001)
        item.textColor = "transparent"
        XCTAssertEqual(OverlayArtwork.stickerFillColor(for: item).cgColor.alpha, 0, accuracy: 0.0001)
        item.stickerStrokeWidth = 9
        XCTAssertEqual(item.safeStickerStrokeWidth, 0.12)
    }

    @MainActor
    func testStickerShadowSettingsRoundTripAndRasterCache() throws {
        var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5, shape: "arrow")
        item.stickerShadow = true
        let size = CGSize(width: 160, height: 160)
        let legacy = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: nil).pngData())
        XCTAssertNil(try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item)).stickerShadowSettings)
        var settings = StickerShadowSettings()
        settings.colorHex = "FF0000"; settings.opacity = 0.9
        settings.distance = 0.09; settings.direction = -45; settings.blur = 0.03
        item.stickerShadowSettings = settings
        let changed = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: nil).pngData())
        XCTAssertNotEqual(legacy, changed)
        XCTAssertEqual(changed, OverlayArtwork.image(for: item, size: size).pngData())
        XCTAssertEqual(item, try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item)))
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let raw = try XCTUnwrap(UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(x: 40, y: 40, width: 80, height: 80))
        }.cgImage)
        let imported = try XCTUnwrap(LazyGIFArtwork.render(raw, size: size,
            style: .init(flipX: false, flipY: false, shadow: true, settings: settings)))
        XCTAssertEqual(UIImage(cgImage: imported).pngData(),
            OverlayArtwork.image(for: item, size: size, importedFrame: raw).pngData())
        item.stickerShadow = false
        let disabled = OverlayArtwork.previewImage(for: item, size: size, fontSize: nil).pngData()
        item.stickerShadowSettings = nil
        XCTAssertEqual(disabled, OverlayArtwork.previewImage(for: item, size: size, fontSize: nil).pngData())
    }

    @MainActor
    func testStickerHorizontalMirrorSwapsAsymmetricPixels() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = true
        let size = CGSize(width: 80, height: 40)
        let source = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 40, y: 0, width: 40, height: 40))
        }
        let pixels = try XCTUnwrap(source.cgImage)
        func color(_ image: CGImage, x: Int) throws -> [UInt8] {
            let crop = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: 20, width: 1, height: 1)))
            var rgba = [UInt8](repeating: 0, count: 4)
            let valid = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1)); return true
            }
            XCTAssertTrue(valid); return rgba
        }
        var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5, gifFile: "asymmetric.png")
        let before = try XCTUnwrap(OverlayArtwork.image(for: item, size: size, importedFrame: pixels).cgImage)
        item.stickerFlipX = true
        let after = try XCTUnwrap(OverlayArtwork.image(for: item, size: size, importedFrame: pixels).cgImage)
        let left = try color(before, x: 10), mirrored = try color(after, x: 10)
        XCTAssertGreaterThan(left[0], left[2])
        XCTAssertGreaterThan(mirrored[2], mirrored[0])
        XCTAssertEqual(try color(before, x: 10), try color(after, x: 70))
        XCTAssertEqual(try color(before, x: 70), try color(after, x: 10))
    }

    @MainActor
    func testImportedStickerPNGAndGIFUseSharedRenderer() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let directory = root.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 40), format: format)
        let red = renderer.image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 4, y: 4, width: 25, height: 32))
        }
        let blue = renderer.image { ctx in
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 50, y: 4, width: 25, height: 32))
        }
        let pngURL = root.appendingPathComponent("source.png")
        let png = try XCTUnwrap(red.pngData())
        try png.write(to: pngURL)
        let file = try StickerMedia.importFile(pngURL, into: directory)
        let saved = directory.appendingPathComponent(file)
        XCTAssertEqual(try Data(contentsOf: saved), png)
        XCTAssertEqual(try Data(contentsOf: pngURL), png)
        let frames = GIFFrames.load(saved)
        XCTAssertEqual(frames.count, 1)
        let frame = try XCTUnwrap(GIFFrames.frame(frames, at: 2))
        var item = CanvasOverlay(text: nil, x: 0.5, y: 0.5, gifFile: file)
        let size = CGSize(width: 120, height: 120)
        let plain = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: nil, importedFrame: frame, frameIndex: 0).pngData())
        item.stickerFlipX = true
        item.stickerShadow = true
        let transformed = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: nil, importedFrame: frame, frameIndex: 0).pngData())
        XCTAssertNotEqual(plain, transformed)
        XCTAssertEqual(transformed, try XCTUnwrap(OverlayArtwork.image(for: item, size: size, importedFrame: frame).pngData()))

        let gifURL = root.appendingPathComponent("motion.gif")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(gifURL as CFURL, "com.compuserve.gif" as CFString, 2, nil))
        let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.2]] as CFDictionary
        CGImageDestinationAddImage(destination, try XCTUnwrap(red.cgImage), properties)
        CGImageDestinationAddImage(destination, try XCTUnwrap(blue.cgImage), properties)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let gif = try StickerMedia.importFile(gifURL, into: directory)
        let animation = GIFFrames.load(directory.appendingPathComponent(gif))
        XCTAssertEqual(animation.count, 2)
        XCTAssertEqual(GIFFrames.frameIndex(animation, at: 0), 0)
        XCTAssertEqual(GIFFrames.frameIndex(animation, at: 0.25), 1)
        XCTAssertEqual(GIFFrames.frameIndex(animation, at: 0.45), 0)
        let invalid = root.appendingPathComponent("invalid.png")
        try Data("not an image".utf8).write(to: invalid)
        XCTAssertThrowsError(try StickerMedia.importFile(invalid, into: directory))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 2)
        XCTAssertLessThanOrEqual(GIFFrames.maximumPixelSize(frameCount: 300), 200)
    }

    func testShapeOverlayRoundTrips() throws {
        var overlay = CanvasOverlay(text: nil, x: 0.5, y: 0.5)
        overlay.shape = "arrow"; overlay.textColor = "FF334F"
        let decoded = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(overlay))
        XCTAssertEqual(decoded.shape, "arrow")
        XCTAssertEqual(decoded.textColor, "FF334F")
    }
    func testPreviewOptimizerKeepsColorAdjustmentsOnSeparateClips() {
        var first = EditClip(fileName: "a.mov", sourceDuration: 10, end: 5)
        let second = EditClip(fileName: "a.mov", sourceDuration: 10, start: 5, end: 10)
        first.brightness = 0.2
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, second]).count, 2)
        first.brightness = nil
        first.saturation = 1.3
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, second]).count, 2)
        first.saturation = nil
        first.tintFilter = "warm"; first.filterIntensity = 0.4
        var filteredSecond = second
        filteredSecond.tintFilter = "warm"; filteredSecond.filterIntensity = 0.8
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, filteredSecond]).count, 2)
    }
    func testLegacyVideoLayerDecodesWithoutLayoutIndex() throws {
        let clip = EditClip(fileName: "pip.mov", sourceDuration: 4, end: 4)
        let original = VideoLayer(clip: clip, start: 1)
        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(VideoLayer.self, from: encoded)
        XCTAssertNil(decoded.layoutIndex)
        XCTAssertEqual(decoded.defaultPosition(index: 1, in: CGSize(width: 100, height: 100), size: CGSize(width: 20, height: 20)),
                       original.defaultPosition(index: 1, in: CGSize(width: 100, height: 100), size: CGSize(width: 20, height: 20)))
    }
    func testCanvasBackdropRoundTripAndValidation() throws {
        XCTAssertEqual(CanvasBackdrop.hex(" #f0ab12 "), "F0AB12")
        XCTAssertNil(CanvasBackdrop.hex("12#3456"))
        XCTAssertNil(CanvasBackdrop.hex("12345"))
        XCTAssertNil(CanvasBackdrop.hex("xyzxyz"))
        XCTAssertEqual(CanvasBackdrop.parse(nil), .solid("000000"))
        XCTAssertEqual(CanvasBackdrop.parse("black"), .solid("000000"))
        XCTAssertEqual(CanvasBackdrop.parse("blur"), .blur(0.5))
        XCTAssertEqual(CanvasBackdrop.parse("image"), .image)
        XCTAssertEqual(CanvasBackdrop.parse("gradient_sunset"), .gradient("FF7A5C", "8542AD", 315))
        XCTAssertEqual(CanvasBackdrop.parse("blur_nan"), .solid("000000"))
        XCTAssertEqual(CanvasBackdrop.parse("blur_8"), .blur(1))
        var styles = CanvasBackdrop.solids.map { CanvasBackdrop.solid($0.1) }
        styles.append(contentsOf: CanvasBackdrop.gradients.map { CanvasBackdrop.gradient($0.1, $0.2, 45) })
        styles.append(contentsOf: CanvasBackdrop.patterns.map { CanvasBackdrop.pattern($0.0) })
        styles.append(contentsOf: [.blur(0.35), .gradient("123456", "FEDCBA", 135), .image])
        for style in styles { XCTAssertEqual(CanvasBackdrop.parse(style.storage), style) }
        XCTAssertEqual(Set(CanvasBackdrop.solids.map { $0.1 }).count, 24)
        XCTAssertEqual(CanvasBackdrop.gradients.count, 12)
        XCTAssertEqual(CanvasBackdrop.patterns.count, 6)
    }

    func testCanvasScopePreservesOtherClipFieldsAndUnchangedPlacement() throws {
        var first = EditClip(fileName: "first.mp4", sourceDuration: 8, end: 8)
        first.visualEffect = "invert"; first.tintFilter = "warm"; first.canvasScale = 0.8
        var second = EditClip(fileName: "second.mp4", sourceDuration: 6, start: 1, end: 5, speed: 2)
        second.canvasScale = 1.3; second.canvasX = 0.2; second.volume = 0.25
        second.backdrop = "image"; second.backgroundFile = "original.jpg"
        let third = EditClip(fileName: "third.mp4", sourceDuration: 3, end: 3)
        let originals = [first, second, third]
        var draft = CanvasEditDraft(clip: first, ratio: "9:16")
        draft.ratio = "1:1"
        XCTAssertEqual(draft.applying(to: originals), originals)
        draft.clip.backdrop = CanvasBackdrop.solid("ABCDEF").storage
        draft.clip.backgroundFile = nil
        draft.additionalClipIDs = [second.id]
        let applied = draft.applying(to: originals)
        var expectedFirst = first; expectedFirst.backdrop = "solid_ABCDEF"
        var expectedSecond = second; expectedSecond.backdrop = "solid_ABCDEF"; expectedSecond.backgroundFile = nil
        XCTAssertEqual(applied, [expectedFirst, expectedSecond, third])
        XCTAssertEqual(originals[1], second)
        var scopeOnly = CanvasEditDraft(clip: first, ratio: nil)
        scopeOnly.copyPlacement = true; scopeOnly.allClips = true
        let copied = scopeOnly.applying(to: originals)
        XCTAssertEqual(copied[1].canvasScale, first.canvasScale)
        XCTAssertEqual(copied[1].backgroundFile, second.backgroundFile)
        draft.clip.canvasScale = 0.6; draft.clip.canvasCenterX = 0.25; draft.clip.canvasCenterY = 0.75
        draft.allClips = true
        let all = draft.applying(to: originals)
        XCTAssertTrue(all.allSatisfy { $0.canvasScale == 0.6 && $0.canvasCenterX == 0.25 && $0.canvasCenterY == 0.75 })
        XCTAssertEqual(all[1].speed, second.speed)
        XCTAssertEqual(all[1].volume, second.volume)
        XCTAssertEqual(all[0].visualEffect, first.visualEffect)
        XCTAssertEqual(all[0].tintFilter, first.tintFilter)
        XCTAssertEqual(try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(all[0])), all[0])
        let legacy = try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(first))
        XCTAssertNil(legacy.canvasCenterX); XCTAssertNil(legacy.canvasCenterY)
    }

    func testCanvasPlacementLegacyAlignmentAndNormalizedCenter() {
        var clip = EditClip(fileName: "a.mp4", sourceDuration: 4, end: 4)
        let source = CGSize(width: 160, height: 90), canvas = CGSize(width: 100, height: 100)
        clip.canvasX = 0; clip.canvasY = 1
        let legacy = CanvasPlacement.rect(source: source, canvas: canvas, clip: clip)
        XCTAssertEqual(legacy.minX, 0, accuracy: 0.001)
        XCTAssertEqual(legacy.maxY, 100, accuracy: 0.001)
        XCTAssertEqual(legacy.height, 56.25, accuracy: 0.001)
        clip.canvasCenterX = 0.75; clip.canvasCenterY = 0.25; clip.canvasScale = 0.5
        let moved = CanvasPlacement.rect(source: source, canvas: canvas, clip: clip)
        XCTAssertEqual(moved.midX, 75, accuracy: 0.001)
        XCTAssertEqual(moved.midY, 25, accuracy: 0.001)
        XCTAssertEqual(moved.width, 50, accuracy: 0.001)
        clip.canvasFill = true; clip.canvasScale = 1
        let filled = CanvasPlacement.rect(source: source, canvas: canvas, clip: clip)
        XCTAssertEqual(filled.height, 100, accuracy: 0.001)
        XCTAssertEqual(filled.midX, 75, accuracy: 0.001)
        XCTAssertEqual(filled.midY, 25, accuracy: 0.001)
        let a = EditClip(fileName: "same.mp4", sourceDuration: 8, start: 0, end: 4)
        var b = EditClip(fileName: "same.mp4", sourceDuration: 8, start: 4, end: 8)
        XCTAssertEqual(PreviewClipOptimizer.coalesced([a,b]).count, 1)
        b.canvasCenterX = 0.25
        XCTAssertEqual(PreviewClipOptimizer.coalesced([a,b]).count, 2)
    }

    func testCanvasBackgroundRendererGeneratedPatternsAndCustomColors() throws {
        let bounds = CGRect(x: 0, y: 0, width: 180, height: 120)
        let width = Int(bounds.width), height = Int(bounds.height)
        let input = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: bounds)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        func pixels(_ style: CanvasBackdrop) -> [UInt8] {
            let output = CanvasBackgroundRenderer.render(style, source: input, photo: nil, bounds: bounds)
            XCTAssertEqual(output.extent, bounds)
            var result = [UInt8](repeating: 0, count: width * height * 4)
            result.withUnsafeMutableBytes {
                context.render(output, toBitmap: $0.baseAddress!, rowBytes: width * 4, bounds: bounds,
                               format: .RGBA8, colorSpace: colorSpace)
            }
            return result
        }
        let solid = pixels(.solid("FF0000"))
        XCTAssertGreaterThan(solid[0], 240)
        XCTAssertLessThan(solid[1], 15)
        XCTAssertEqual(solid[3], 255)
        XCTAssertNotEqual(pixels(.gradient("FF0000","0000FF",0)), pixels(.gradient("FF0000","0000FF",90)))
        for pattern in CanvasBackdrop.patterns {
            let data = pixels(.pattern(pattern.0))
            let distinct = Set(stride(from: 0, to: data.count, by: 4).map { index in
                let red = UInt32(data[index]) << 16, green = UInt32(data[index + 1]) << 8
                return red | green | UInt32(data[index + 2])
            })
            XCTAssertGreaterThan(distinct.count, 1, pattern.0)
            XCTAssertTrue(stride(from: 3, to: data.count, by: 4).allSatisfy { data[$0] == 255 }, pattern.0)
        }
    }

    @MainActor
    func testCanvasFastPreviewMatchesCommittedComposition() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        var project = EditProject(name: "캔버스 렌더링 검증", clips: [], canvas: "1:1")
        let file = library.projectFile("source.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 36)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
        }
        _ = try await StillImageMovieWriter.write(imageData: try XCTUnwrap(image.pngData()), to: file)
        let original = EditClip(fileName: file.lastPathComponent, sourceDuration: 3, end: 3)
        project.clips = [original]
        let before = try await CompositionBuilder.make(project: project, library: library, quality: .p480, forceCustomVideoComposition: true)
        var draft = CanvasEditDraft(clip: original, ratio: project.canvas)
        draft.clip.backdrop = "solid_00FF00"
        draft.clip.canvasScale = 0.5
        draft.clip.canvasCenterX = 0.25; draft.clip.canvasCenterY = 0.75
        let edited = draft.applying(to: project.clips)
        let fast = try await EditorPausedFrameRenderer.shared.frame(asset: before.composition, videoComposition: before.videoComposition,
                                                                    time: 1, canvasOverrides: [original.id: edited[0]])
        project.clips = edited
        let committed = try await CompositionBuilder.make(project: project, library: library, quality: .p480)
        let normal = try await EditorPausedFrameRenderer.shared.frame(asset: committed.composition, videoComposition: committed.videoComposition, time: 1)
        XCTAssertEqual(fast.width, normal.width)
        XCTAssertEqual(fast.height, normal.height)
        func sample(_ frame: CGImage, x: Int, y: Int) throws -> [UInt8] {
            let crop = try XCTUnwrap(frame.cropping(to: CGRect(x: CGFloat(x), y: CGFloat(y), width: 1, height: 1)))
            var value = [UInt8](repeating: 0, count: 4)
            let ok = value.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            XCTAssertTrue(ok)
            return value
        }
        let background = try sample(fast, x: fast.width * 3 / 4, y: fast.height / 4)
        XCTAssertGreaterThan(background[1], 220)
        XCTAssertLessThan(background[0], 30)
        let finalBackground = try sample(normal, x: normal.width * 3 / 4, y: normal.height / 4)
        XCTAssertEqual(background, finalBackground)
        let foreground = try sample(fast, x: fast.width / 4, y: fast.height * 3 / 4)
        XCTAssertGreaterThan(foreground[0], 180)
        let finalForeground = try sample(normal, x: normal.width / 4, y: normal.height * 3 / 4)
        XCTAssertEqual(foreground, finalForeground)
    }

    func testCustomCanvasRatioValidation() throws {
        XCTAssertEqual(try XCTUnwrap(CanvasAspectRatio.value("21:9")), 21.0 / 9, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(CanvasAspectRatio.value("5:7")), 5.0 / 7, accuracy: 0.0001)
        XCTAssertNil(CanvasAspectRatio.value("0:5"))
        XCTAssertNil(CanvasAspectRatio.value("1:1000"))
        XCTAssertNil(CanvasAspectRatio.value("abc:9"))
        XCTAssertNil(CanvasAspectRatio.value(nil))
    }
    func testRemovingRangeKeepsLegacyMusicSourceAndVolume() throws {
        var project = EditProject(name: "기존 음악", clips: [], musicStart: 0, musicFile: "music.m4a")
        project.shiftLayers(afterRemoving: 4..<7, audioSourceEnds: ["music.m4a": 13], audioSourceStarts: ["music.m4a": 1])
        XCTAssertNil(project.musicFile)
        let cues = try XCTUnwrap(project.cues)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].sourceStart, 1)
        XCTAssertEqual(cues[0].length, 4)
        XCTAssertEqual(cues[1].start, 4)
        XCTAssertEqual(cues[1].sourceStart, 8)
        XCTAssertEqual(cues[1].length, 5)
        XCTAssertEqual(cues[1].volume, 0.25)
        XCTAssertNotEqual(cues[0].id, cues[1].id)
        XCTAssertEqual(cues[0].laneID, cues[1].laneID)
    }
    func testRemovingRangeSplitsPIPAndKeepsOtherLayerPlacement() throws {
        let clip = EditClip(fileName: "pip.mov", sourceDuration: 20, end: 12, speed: 2)
        let layer = VideoLayer(clip: clip, start: 2, motion: [MotionPoint(time: 0, x: 0, y: 0), MotionPoint(time: 6, x: 1, y: 0)])
        var otherClip = clip
        otherClip.id = UUID()
        let other = VideoLayer(clip: otherClip, start: 8)
        var project = EditProject(name: "PIP", clips: [], videoLayers: [layer, other])
        let canvas = CGSize(width: 720, height: 1280)
        let size = CGSize(width: 200, height: 200)
        let originalPosition = other.defaultPosition(index: 1, in: canvas, size: size)
        project.shiftLayers(afterRemoving: 4..<6)
        let layers = try XCTUnwrap(project.videoLayers)
        XCTAssertEqual(layers.count, 3)
        XCTAssertEqual(layers[0].start, 2)
        XCTAssertEqual(layers[0].clip.end, 4)
        XCTAssertEqual(layers[1].start, 4)
        XCTAssertEqual(layers[1].clip.start, 8)
        XCTAssertNotEqual(layers[0].id, layers[1].id)
        XCTAssertEqual(try XCTUnwrap(layers[1].motion?.first).x, 4.0 / 6, accuracy: 0.001)
        XCTAssertEqual(layers[2].start, 6)
        XCTAssertEqual(layers[2].defaultPosition(index: 2, in: canvas, size: size), originalPosition)
    }
    func testRemovingRangeTrimsOverlappingPIPAndRebasesMotion() throws {
        let clip = EditClip(fileName: "pip.mov", sourceDuration: 20, end: 14, speed: 2)
        let layer = VideoLayer(clip: clip, start: 5, motion: [MotionPoint(time: 0, x: 0, y: 0), MotionPoint(time: 7, x: 1, y: 0)])
        var project = EditProject(name: "PIP 동기화", clips: [], videoLayers: [layer])
        project.shiftLayers(afterRemoving: 4..<7)
        let result = try XCTUnwrap(project.videoLayers?.first)
        XCTAssertEqual(result.start, 4)
        XCTAssertEqual(result.clip.start, 4)
        XCTAssertEqual(result.clip.end, 14)
        XCTAssertEqual(try XCTUnwrap(result.motion?.first).time, 0)
        XCTAssertEqual(try XCTUnwrap(result.motion?.first).x, 2.0 / 7, accuracy: 0.001)
        XCTAssertEqual(result.id, layer.id)
    }

    func testRemovingRangeShortensPIPThatEndsInsideIt() throws {
        let clip = EditClip(fileName: "pip.mov", sourceDuration: 10, end: 4)
        var project = EditProject(name: "PIP 동기화", clips: [], videoLayers: [VideoLayer(clip: clip, start: 2)])
        project.shiftLayers(afterRemoving: 4..<7)
        let result = try XCTUnwrap(project.videoLayers?.first)
        XCTAssertEqual(result.start, 2)
        XCTAssertEqual(result.clip.end, 2)
    }

    func testRemovingRangeSplitsOverlappingAudioWithCorrectSourceOffsets() throws {
        var project = EditProject(name: "오디오 동기화", clips: [])
        project.cues = [AudioCue(file: "a.m4a", label: "음악", start: 2, sourceStart: 3, length: 16, speed: 2, fadeInDuration: 0.5, fadeOutDuration: 1)]
        project.shiftLayers(afterRemoving: 4..<7, audioSourceEnds: ["a.m4a": 19])
        let cues = try XCTUnwrap(project.cues)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].start, 2)
        XCTAssertEqual(cues[0].sourceStart, 3)
        XCTAssertEqual(cues[0].length, 4)
        XCTAssertEqual(cues[1].start, 4)
        XCTAssertEqual(cues[1].sourceStart, 13)
        XCTAssertEqual(cues[1].length, 6)
        XCTAssertNil(cues[0].fadeOutDuration)
        XCTAssertNil(cues[1].fadeInDuration)
        XCTAssertNotEqual(cues[0].id, cues[1].id)
    }

    func testRemovingRangeTrimsAudioStartingInsideDeletedRange() throws {
        var project = EditProject(name: "오디오 동기화", clips: [])
        project.cues = [AudioCue(file: "a.m4a", label: "음성", start: 5, sourceStart: 1, length: 8)]
        project.shiftLayers(afterRemoving: 4..<7)
        let cue = try XCTUnwrap(project.cues?.first)
        XCTAssertEqual(cue.start, 4)
        XCTAssertEqual(cue.sourceStart, 3)
        XCTAssertEqual(cue.length, 6)
    }

    func testRemovingClipShiftsFollowingLayersWithoutDeletingOverlaps() throws {
        let pipClip = EditClip(fileName: "pip.mov", sourceDuration: 8, end: 3)
        let overlay = CanvasOverlay(text: "자막", x: 0.5, y: 0.5,
                                    motion: [MotionPoint(time: 9, x: 0.2, y: 0.3)], visibleFrom: 8, visibleUntil: 10)
        let overlapping = CanvasOverlay(text: "유지", x: 0.5, y: 0.5, visibleFrom: 3, visibleUntil: 9)
        var project = EditProject(name: "동기화", clips: [], musicStart: 9,
                                  overlays: [overlay, overlapping], videoLayers: [VideoLayer(clip: pipClip, start: 8)])
        project.cues = [AudioCue(file: "a.m4a", label: "음악", start: 7), AudioCue(file: "b.m4a", label: "효과", start: 3)]
        project.shiftLayers(afterRemoving: 4..<7)
        XCTAssertEqual(project.musicStart, 6)
        XCTAssertEqual(project.cues?[0].start, 4)
        XCTAssertEqual(project.cues?[1].start, 3)
        XCTAssertEqual(project.videoLayers?[0].start, 5)
        XCTAssertEqual(project.overlays?[0].visibleFrom, 5)
        XCTAssertEqual(project.overlays?[0].visibleUntil, 7)
        XCTAssertEqual(try XCTUnwrap(project.overlays?[0].motion?.first).time, 6)
        XCTAssertEqual(project.overlays?[1].visibleFrom, 3)
        XCTAssertEqual(project.overlays?[1].visibleUntil, 6)
    }

    func testRemovingRangeRemapsOverlappingOverlayAndKeyframes() throws {
        let overlay = CanvasOverlay(text: "움직임", x: 0, y: 0,
                                    motion: [MotionPoint(time: 0, x: 0, y: 0), MotionPoint(time: 10, x: 1, y: 0)],
                                    visibleFrom: 2, visibleUntil: 9)
        var project = EditProject(name: "동기화", clips: [], overlays: [overlay])
        project.shiftLayers(afterRemoving: 4..<7)
        let edited = try XCTUnwrap(project.overlays?.first)
        XCTAssertEqual(edited.visibleFrom, 2)
        XCTAssertEqual(edited.visibleUntil, 6)
        XCTAssertEqual(MotionPoint.position(edited.motion, at: 4, fallback: .zero).x, 0.7, accuracy: 0.001)
        XCTAssertEqual(MotionPoint.position(edited.motion, at: 7, fallback: .zero).x, 1, accuracy: 0.001)
    }

    func testMovingFollowingLayersKeepsRelativeTimes() throws {
        let overlay = CanvasOverlay(text: "자막", x: 0.5, y: 0.5, motion: [MotionPoint(time: 9, x: 0, y: 0)], visibleFrom: 8, visibleUntil: 10)
        var project = EditProject(name: "길이 변경", clips: [], musicStart: 8, overlays: [overlay])
        project.cues = [AudioCue(file: "a.m4a", label: "음성", start: 8)]
        project.shiftLayers(startingAt: 8, by: 2)
        XCTAssertEqual(project.musicStart, 10)
        XCTAssertEqual(project.cues?.first?.start, 10)
        XCTAssertEqual(project.overlays?.first?.visibleUntil, 12)
        XCTAssertEqual(try XCTUnwrap(project.overlays?.first?.motion?.first).time, 11)
    }

    @MainActor
    func testWaveformReadsRealAudioSamples() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        let id = UUID()
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Projects").appendingPathComponent(id.uuidString), withIntermediateDirectories: true)
        let name = try await library.prepareBuiltInAudio(try XCTUnwrap(AudioCatalog.effects.first { $0.id == "frame_recorded_sfx_v1_403570" }), projectID: id)
        let waveform = try await AudioWaveform.read(url: library.projectFile(name, projectID: id), bins: 32)
        XCTAssertEqual(waveform.peaks.count, 32)
        XCTAssertGreaterThan(waveform.duration, 0)
        XCTAssertGreaterThan(waveform.peaks.max() ?? 0, 0)
    }

    func testWaveformResolutionAndResamplingPreserveTransientPeak() {
        let waveform = AudioWaveform(start: 2, duration: 4, peaks: [0.1, 0.9, 0.2, 0])
        XCTAssertEqual(AudioWaveform.recommendedBinCount(duration: 0.2), 256)
        XCTAssertEqual(AudioWaveform.recommendedBinCount(duration: 30), 4800)
        XCTAssertEqual(AudioWaveform.recommendedBinCount(duration: 3600), 48000)
        XCTAssertEqual(waveform.peak(from: 2, to: 4), 0.9, accuracy: 0.00001)
        XCTAssertEqual(waveform.peak(from: 3.2, to: 3.3), 0.9, accuracy: 0.00001)
        XCTAssertEqual(waveform.peak(from: 4, to: 5), 0.2, accuracy: 0.00001)
        XCTAssertEqual(waveform.peak(from: 5, to: 6), 0)
        XCTAssertEqual(waveform.peak(from: 6, to: 7), 0)
    }

    func testVisibleTimelineAudioSlicePreservesSourceCoordinates() throws {
        let full = try XCTUnwrap(TimelineAudioSlice.make(start: 2, end: 6, center: 4,
                                                        pixelsPerSecond: 20, viewportWidth: 100))
        XCTAssertEqual(full.x, 10)
        XCTAssertEqual(full.width, 80)
        XCTAssertTrue(full.showsStart)
        XCTAssertTrue(full.showsEnd)
        XCTAssertEqual(full.fraction(at: 40), 0.5, accuracy: 0.000001)
        let zoomed = try XCTUnwrap(TimelineAudioSlice.make(start: 2, end: 6, center: 4,
                                                          pixelsPerSecond: 50, viewportWidth: 100))
        XCTAssertEqual(zoomed.x, 0)
        XCTAssertEqual(zoomed.width, 100)
        XCTAssertFalse(zoomed.showsStart)
        XCTAssertFalse(zoomed.showsEnd)
        XCTAssertEqual(zoomed.startFraction, 0.25, accuracy: 0.000001)
        XCTAssertEqual(zoomed.endFraction, 0.75, accuracy: 0.000001)
        XCTAssertEqual(zoomed.fraction(at: 50), 0.5, accuracy: 0.000001)
        XCTAssertNil(TimelineAudioSlice.make(start: 2, end: 6, center: 20,
                                             pixelsPerSecond: 50, viewportWidth: 100))
    }

    func testTimelineFadeAndKeyframesFollowTrimmedSourceAtChangedSpeed() throws {
        var cue = AudioCue(file: "a.m4a", label: "음악", start: 3, sourceStart: 4, length: 8,
                           speed: 2, fadeInDuration: 1, fadeOutDuration: 0.5)
        cue.setVolumePoint(at: 2, value: 0.2)
        cue.setVolumePoint(at: 6, value: 0.4)
        cue.setVolumePoint(at: 10, value: 0.8)
        cue.setVolumePoint(at: 13, value: 1)
        let range = try XCTUnwrap(AudioEditorRange.make(cue: cue, sourceEnd: 20, projectDuration: 20))
        let annotations = TimelineAudioAnnotations(cue: cue, range: range)
        XCTAssertEqual(annotations.fadeInFraction, 0.25, accuracy: 0.000001)
        XCTAssertEqual(annotations.fadeOutFraction, 0.125, accuracy: 0.000001)
        XCTAssertEqual(annotations.fadeLevel(at: 0.125), 0.5, accuracy: 0.000001)
        XCTAssertEqual(annotations.fadeLevel(at: 0.5), 1, accuracy: 0.000001)
        XCTAssertEqual(annotations.fadeLevel(at: 0.9375), 0.5, accuracy: 0.000001)
        XCTAssertEqual(annotations.keyframes, [TimelineAudioMarker(fraction: 0.25, value: 0.4),
                                               TimelineAudioMarker(fraction: 0.75, value: 0.8)])
    }

    func testTimelineKeyframeTapOnlyHitsVisibleDiamond() throws {
        var cue = AudioCue(file: "a.m4a", label: "음악", start: 3, sourceStart: 4, length: 8, speed: 2)
        cue.setVolumePoint(at: 4, value: 0.6)
        cue.setVolumePoint(at: 6, value: 0.4)
        cue.setVolumePoint(at: 10, value: 0.8)
        let range = try XCTUnwrap(AudioEditorRange.make(cue: cue, sourceEnd: 20, projectDuration: 20))
        let annotations = TimelineAudioAnnotations(cue: cue, range: range)
        let slice = try XCTUnwrap(TimelineAudioSlice.make(start: 3, end: 7, center: 5,
                                                         pixelsPerSecond: 50, viewportWidth: 100))
        let size = CGSize(width: 100, height: 56)
        let left = TimelineAudioMarker(fraction: 0.25, value: 0.4)
        let right = TimelineAudioMarker(fraction: 0.75, value: 0.8)
        let leftCenter = slice.markerCenter(left, in: size)
        let rightCenter = slice.markerCenter(right, in: size)
        XCTAssertEqual(leftCenter.x, 0, accuracy: 0.000001)
        XCTAssertEqual(rightCenter.x, 100, accuracy: 0.000001)
        XCTAssertEqual(annotations.keyframe(at: leftCenter, in: slice, size: size), left)
        XCTAssertEqual(annotations.keyframe(at: rightCenter, in: slice, size: size), right)
        // 같은 시간의 파형을 탭해도 다이아몬드에서 멀면 탐색하지 않습니다.
        XCTAssertNil(annotations.keyframe(at: CGPoint(x: leftCenter.x, y: 5), in: slice, size: size))
        XCTAssertNil(annotations.keyframe(at: CGPoint(x: 50, y: 28), in: slice, size: size))
        XCTAssertNil(annotations.keyframe(at: slice.markerCenter(TimelineAudioMarker(fraction: 0, value: 0.6), in: size),
                                         in: slice, size: size))
    }

    func testTimelineTrackOrderUsesVariableRowHeights() {
        let pitches: [CGFloat] = [42, 108, 54, 42]
        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 0, translation: 30, rowPitches: pitches), 0)
        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 0, translation: 50, rowPitches: pitches), 1)
        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 1, translation: 50, rowPitches: pitches), 2)
        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 2, translation: -90, rowPitches: pitches), 1)
        XCTAssertEqual(TimelineTrackOrder.targetIndex(start: 3, translation: -999, rowPitches: pitches), 0)
    }

    func testAudioTrimMapsTimelineToSourceAtPlaybackSpeed() throws {
        let cue = AudioCue(file: "audio.m4a", label: "음성", start: 3, sourceStart: 4, length: 8, speed: 2)
        let left = cue.trimmed(to: 4...7, leading: true, sourceEnd: 20)
        XCTAssertEqual(left.start, 4, accuracy: 0.001)
        XCTAssertEqual(left.sourceStart, 6, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(left.length), 6, accuracy: 0.001)
        let right = cue.trimmed(to: 3...5, leading: false, sourceEnd: 20)
        XCTAssertEqual(try XCTUnwrap(right.length), 4, accuracy: 0.001)
    }

    func testAudioSplitPreservesSourceAndOuterFades() throws {
        let cue = AudioCue(file: "audio.m4a", label: "음성", start: 2, sourceStart: 4, length: 8, speed: 2, fadeInDuration: 0.5, fadeOutDuration: 1)
        let (left, right) = try XCTUnwrap(cue.split(at: 4, sourceEnd: 20))
        XCTAssertEqual(left.length, 4)
        XCTAssertEqual(right.sourceStart, 8)
        XCTAssertEqual(right.length, 4)
        XCTAssertEqual(left.fadeInDuration, 0.5)
        XCTAssertNil(left.fadeOutDuration)
        XCTAssertNil(right.fadeInDuration)
        XCTAssertEqual(right.fadeOutDuration, 1)
        XCTAssertNotEqual(left.id, right.id)
        XCTAssertNil(cue.split(at: 2, sourceEnd: 20))
    }

    func testAudioSplitKeepsLaneIdentityAcrossRepeatedSplitsAndEncoding() throws {
        let original = AudioCue(file: "audio.m4a", label: "음악", start: 1, length: 9)
        // 이전 버전의 저장 데이터에는 trackID가 없습니다.
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AudioCue.self, from: data)
        XCTAssertNil(decoded.trackID)
        XCTAssertEqual(decoded.laneID, decoded.id)

        let (left, right) = try XCTUnwrap(decoded.split(at: 4, sourceEnd: 10))
        let (middle, last) = try XCTUnwrap(right.split(at: 7, sourceEnd: 10))
        XCTAssertEqual(Set([left.id, middle.id, last.id]).count, 3)
        XCTAssertEqual(Set([left.laneID, middle.laneID, last.laneID]), [original.id])
        let restored = try JSONDecoder().decode([AudioCue].self, from: JSONEncoder().encode([middle, last]))
        // 첫 클립을 삭제해도 나머지 클립의 트랙과 순서는 변경되지 않습니다.
        XCTAssertEqual(restored.map(\.laneID), [original.id, original.id])
        let key = "cue:" + original.id.uuidString
        XCTAssertEqual(TimelineTrackOrder.resolved(stored: [key], available: restored.map { "cue:" + $0.laneID.uuidString }), [key])
    }

    func testAudioDuplicateInsertsBetweenSplitPartsAndOnlyPushesCollidingClips() throws {
        var original = AudioCue(file:"audio.m4a",label:"오디오",start:2,sourceStart:10,length:12,speed:2,volume:0.7)
        original.volumePoints = [AudioVolumePoint(sourceTime:10,value:0.5),AudioVolumePoint(sourceTime:18,value:0.8)]
        original.fadeInDuration = 0.4
        let (left,right) = try XCTUnwrap(original.split(at:5,sourceEnd:22))
        let next = AudioCue(file:"next.m4a",label:"다음",start:9.5,length:1,trackID:left.laneID)
        let far = AudioCue(file:"far.m4a",label:"멀리",start:15,length:1,locked:true,trackID:left.laneID)
        let unrelated = AudioCue(file:"other.m4a",label:"다른 트랙",start:0,length:20)
        let cues = [left,right,next,far,unrelated]
        let spans = try cues.map { cue -> AudioLaneSpan in
            let range = try XCTUnwrap(AudioEditorRange.make(cue:cue,sourceEnd:nil,projectDuration:20))
            return AudioLaneSpan(id:cue.id,laneID:cue.laneID,start:range.start,end:range.end)
        }
        let range = try XCTUnwrap(AudioEditorRange.make(cue:left,sourceEnd:22,projectDuration:20))
        let result = try AudioLaneLayout.duplicate(left,range:range,in:cues,spans:spans,duration:20).get()
        XCTAssertEqual(result.cues.count,6)
        XCTAssertEqual(result.cues[0],left)
        XCTAssertEqual(result.cues[1],result.copy)
        XCTAssertNotEqual(result.copy.id,left.id)
        var expectedCopy = left
        expectedCopy.id = result.copy.id
        expectedCopy.start = 5
        expectedCopy.trackID = left.laneID
        XCTAssertEqual(result.copy,expectedCopy)
        var expectedRight = right
        expectedRight.start = 8
        XCTAssertEqual(result.cues[2],expectedRight)
        var expectedNext = next
        expectedNext.start = 11
        XCTAssertEqual(result.cues[3],expectedNext)
        XCTAssertEqual(result.cues[4],far)
        XCTAssertEqual(result.cues[5],unrelated)
        XCTAssertEqual(cues,[left,right,next,far,unrelated])
    }

    func testAudioDuplicateUsesExistingGapAndBlocksLockedOrOutOfBoundsInsertion() throws {
        let a = AudioCue(file:"a.m4a",label:"A",start:0,length:2)
        var b = AudioCue(file:"b.m4a",label:"B",start:5,length:2,locked:true,trackID:a.laneID)
        let range = try XCTUnwrap(AudioEditorRange.make(cue:a,sourceEnd:2,projectDuration:10))
        func spans(_ cues: [AudioCue], duration: Double) throws -> [AudioLaneSpan] {
            try cues.map { cue in
                let range = try XCTUnwrap(AudioEditorRange.make(cue:cue,sourceEnd:nil,projectDuration:duration))
                return AudioLaneSpan(id:cue.id,laneID:cue.laneID,start:range.start,end:range.end)
            }
        }
        let free = try AudioLaneLayout.duplicate(a,range:range,in:[a,b],
            spans:spans([a,b],duration:10),duration:10).get()
        XCTAssertEqual(free.copy.start,2)
        XCTAssertEqual(free.cues.last,b) // 잠겨 있어도 움직일 필요가 없으면 복제 가능.
        b.start = 2
        let locked = AudioLaneLayout.duplicate(a,range:range,in:[a,b],spans:try spans([a,b],duration:10),duration:10)
        if case .failure(let error) = locked { XCTAssertEqual(error,.blockedClip) }
        else { XCTFail("잠금 상태의 후속 오디오를 움직이면 안 됩니다.") }
        b.locked = false
        let noSpace = AudioLaneLayout.duplicate(a,range:range,in:[a,b],spans:try spans([a,b],duration:5),duration:5)
        if case .failure(let error) = noSpace { XCTAssertEqual(error,.noSpace) }
        else { XCTFail("프로젝트 끝을 넘으면 길이를 자르지 말고 실패해야 합니다.") }
        let missing = AudioLaneLayout.duplicate(a,range:range,in:[a,b],spans:try spans([a],duration:10),duration:10)
        if case .failure(let error) = missing { XCTAssertEqual(error,.invalidLayout) }
        else { XCTFail("범위 미확인 클립은 이동시키면 안 됩니다.") }
    }

    func testAudioLaneBoundsIgnoreOtherLanesAndPreventOverlap() throws {
        let lane = UUID()
        let selected = AudioLaneSpan(id: UUID(), laneID: lane, start: 3, end: 5)
        let left = AudioLaneSpan(id: UUID(), laneID: lane, start: 0, end: 2)
        let right = AudioLaneSpan(id: UUID(), laneID: lane, start: 8, end: 10)
        let unrelated = AudioLaneSpan(id: UUID(), laneID: UUID(), start: 0, end: 12)
        let spans = [selected, left, right, unrelated]
        XCTAssertEqual(AudioLaneLayout.bounds(for: selected, in: spans, duration: 12), 2...8)
        let overlapping = AudioLaneSpan(id: UUID(), laneID: lane, start: 4, end: 6)
        XCTAssertNil(AudioLaneLayout.bounds(for: selected, in: spans + [overlapping], duration: 12))
        let adjacent = AudioLaneSpan(id: UUID(), laneID: lane, start: 5, end: 7)
        XCTAssertEqual(AudioLaneLayout.bounds(for: selected, in: spans + [adjacent], duration: 12), 2...5)
    }

    func testAudioSpeedDraftKeepsOriginalLengthUntilConfirmed() throws {
        let cue = AudioCue(file: "music.m4a", label: "음악", start: 0, length: 14.76, speed: 1)
        let range = try XCTUnwrap(AudioEditorRange.make(cue: cue, sourceEnd: 14.76, projectDuration: 20))
        var draft = AudioSpeedDraft(cue: cue, range: range)
        XCTAssertFalse(draft.hasChanges)
        draft.selectRate(2)
        XCTAssertEqual(draft.originalDuration, 14.76, accuracy: 0.000001)
        XCTAssertEqual(draft.proposedDuration, 7.38, accuracy: 0.000001)
        XCTAssertEqual(cue.speed, 1)
        XCTAssertTrue(draft.hasChanges)
        draft.selectRate(1)
        XCTAssertEqual(draft.originalDuration, 14.76, accuracy: 0.000001)
        XCTAssertEqual(draft.proposedDuration, 14.76, accuracy: 0.000001)
        XCTAssertFalse(draft.hasChanges)
        draft.selectRate(0.5)
        XCTAssertFalse(draft.fits(maximumDuration: 20))
        XCTAssertTrue(draft.fits(maximumDuration: 30))
        XCTAssertTrue(draft.matches(cue: cue, range: range))
    }

    func testAudioSpeedDraftRejectsStaleClipAndSupportsPreviouslyAppliedRate() throws {
        let cue = AudioCue(file: "music.m4a", label: "음악", start: 2, length: 14.76, speed: 2)
        let range = try XCTUnwrap(AudioEditorRange.make(cue: cue, sourceEnd: 14.76, projectDuration: 25))
        var draft = AudioSpeedDraft(cue: cue, range: range)
        draft.selectRate(1)
        XCTAssertEqual(draft.originalDuration, 7.38, accuracy: 0.000001)
        XCTAssertEqual(draft.proposedDuration, 14.76, accuracy: 0.000001)
        XCTAssertTrue(draft.fits(maximumDuration: 23))
        var edited = cue
        edited.start = 3
        let moved = try XCTUnwrap(AudioEditorRange.make(cue: edited, sourceEnd: 14.76, projectDuration: 25))
        XCTAssertFalse(draft.matches(cue: edited, range: moved))
    }

    func testAudioFadesFitWithinShortClip() {
        let cue = AudioCue(file: "audio.m4a", label: "음성", start: 0, fadeInDuration: 2, fadeOutDuration: 1)
        let (fadeIn, fadeOut) = cue.fadeDurations(for: 1)
        XCTAssertEqual(fadeIn, 0.5)
        XCTAssertEqual(fadeOut, 0.5)
    }

    func testLegacyAudioCueDecodesWithoutNewSettings() throws {
        let json = #"{"id":"CA76130C-57B8-4A00-91D2-0B131ADEADEF","file":"music.m4a","label":"음악","start":0,"sourceStart":0,"speed":1,"volume":0.25}"#
        let cue = try JSONDecoder().decode(AudioCue.self, from: Data(json.utf8))
        XCTAssertNil(cue.fadeInDuration)
        XCTAssertNil(cue.fadeOutDuration)
        XCTAssertNil(cue.kind)
    }

    @MainActor
    func testExportPreservesSplitTimingAndPlaybackSpeed() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        var project = EditProject(name: "내보내기 검증", clips: [])
        let folder = directory.appendingPathComponent("Projects").appendingPathComponent(project.id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 9)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 16, height: 9))
        }
        let data = try XCTUnwrap(image.pngData())
        let file = folder.appendingPathComponent("source.mp4")
        _ = try await StillImageMovieWriter.write(imageData: data, to: file)
        let first = EditClip(fileName: "source.mp4", sourceDuration: 3, end: 1)
        let second = EditClip(fileName: "source.mp4", sourceDuration: 3, start: 1, end: 2, speed: 2)
        project.clips = [first, second]
        project.canvas = "2:3"
        let output = try await VideoExporter().export(project: project, library: library, quality: .p720, frameRate: 25)
        defer { try? FileManager.default.removeItem(at: output) }
        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 1.5, accuracy: 0.08)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let actualFrameRate = try await track.load(.nominalFrameRate)
        XCTAssertEqual(actualFrameRate, 25, accuracy: 0.5)
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let bounds = CGRect(origin: .zero, size: size).applying(transform).standardized
        XCTAssertEqual(bounds.width / bounds.height, 2.0 / 3.0, accuracy: 0.01)
        let generator = AVAssetImageGenerator(asset: asset)
        let (frame, _) = try await generator.image(at: CMTime(seconds: 1.2, preferredTimescale: 600))
        XCTAssertGreaterThan(frame.width, 0)
        XCTAssertGreaterThan(frame.height, 0)
    }

    func testVideoEffectSampleDescriptionsAreComplete() {
        let entries = VideoEffectCatalog.entries
        XCTAssertEqual(entries.count, 121)
        XCTAssertEqual(Set(entries.map(\.detail)).count, entries.count)
        XCTAssertTrue(entries.allSatisfy { !$0.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
    }

    @MainActor
    func testBundledSampleUsesRealVideoAndSharedEffectRenderer() async throws {
        let url = try XCTUnwrap(VideoEffectSampleCache.sampleURL)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, VideoEffectSampleCache.duration, accuracy: 0.05)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertTrue(audioTracks.isEmpty)
        let cache = VideoEffectSampleCache()
        let original = try await cache.preview(kind: "none", animated: false)
        let inverted = try await cache.preview(kind: "invert", animated: false)
        let newEffect = try await cache.preview(kind: "white_border", animated: false)
        XCTAssertEqual(original.frames.count, 1)
        XCTAssertEqual(inverted.frames.count, 1)
        XCTAssertEqual(newEffect.frames.count, 1)
        func pixels(_ image: CGImage) throws -> Data {
            try XCTUnwrap(image.dataProvider?.data) as Data
        }
        let input = try XCTUnwrap(original.frames.first)
        XCTAssertEqual(input.width, 240)
        XCTAssertEqual(input.height, 135)
        XCTAssertNotEqual(try pixels(input), try pixels(XCTUnwrap(inverted.frames.first)))
        XCTAssertNotEqual(try pixels(input), try pixels(XCTUnwrap(newEffect.frames.first)))

        let loop = try await cache.preview(kind: "sway", animated: true)
        XCTAssertEqual(loop.frames.count, VideoEffectSampleCache.frameCount)
        XCTAssertEqual(loop.interval, 1 / VideoEffectSampleCache.fps, accuracy: 0.0001)
        XCTAssertTrue(loop.frames.allSatisfy { $0.width == 240 && $0.height == 135 })
        XCTAssertNotEqual(try pixels(XCTUnwrap(loop.frames.first)), try pixels(XCTUnwrap(loop.frames.last)))
        XCTAssertNotNil(loop.frame(at: Date()))
        let cached = try await cache.preview(kind: "sway", animated: true)
        XCTAssertEqual(try pixels(XCTUnwrap(cached.frames.first)), try pixels(XCTUnwrap(loop.frames.first)))
    }

    func testTimedColorCatalogKeepsLegacyEffectIDsAndSeparatesNewEntries() {
        let all = VideoEffectCatalog.entries
        let timed = all.filter { VideoEffectCatalog.browsable($0, timedColor: true) }
        let regular = all.filter { VideoEffectCatalog.browsable($0, timedColor: false) }
        XCTAssertEqual(Set(timed.map(\.id)), VideoEffectCatalog.timedColorIDs)
        XCTAssertTrue(Set(timed.map(\.id)).isDisjoint(with: Set(regular.map(\.id))))
        XCTAssertEqual(timed.count + regular.count, all.count)
        XCTAssertTrue(timed.allSatisfy { VideoEffectCatalog.byID[$0.id] != nil })
    }

    func testExpandedVideoEffectCatalogKeepsOldIDsAndSearchesAcrossCategories() {
        let entries = VideoEffectCatalog.entries
        let legacy: Set<String> = [
            "zoom_in", "zoom_out", "pulse_zoom", "shake", "flash", "flicker", "beat",
            "noise", "retro", "vhs", "vignette", "sepia", "mono", "noir", "fade",
            "warm", "cool", "vivid", "dream", "bloom", "invert", "poster", "glitch",
            "rgb_split", "swirl", "mosaic", "blur", "motion_blur", "crystal", "comic", "edges", "mirror"
        ]
        XCTAssertEqual(entries.count, 121)
        XCTAssertEqual(Set(entries.map(\.id)).count, 121)
        XCTAssertTrue(legacy.isSubset(of: Set(entries.map(\.id))))
        XCTAssertEqual(VideoEffectCatalog.Category.allCases.count, 10)
        XCTAssertEqual(VideoEffectCatalog.entries(in: "전체").count, 121)
        XCTAssertEqual(VideoEffectCatalog.entries(in: "인기").map(\.id), VideoEffectCatalog.popularIDs)
        for category in VideoEffectCatalog.Category.allCases {
            XCTAssertFalse(VideoEffectCatalog.entries(in: category.displayKey).isEmpty)
        }
        XCTAssertEqual(VideoEffectCatalog.entries(in: "필름", search: "컨페티").map(\.id), ["confetti"])
        XCTAssertEqual(VideoEffectCatalog.entries(in: "인기", search: "TEAL_ORANGE").map(\.id), ["teal_orange"])
        XCTAssertEqual(VideoEffectCatalog.entries(in: "인기", search: "  "), VideoEffectCatalog.entries(in: "인기"))
        XCTAssertTrue(VideoEffectCatalog.entries(in: "전체", search: "no_such_effect").isEmpty)
        XCTAssertTrue(entries.allSatisfy { !$0.title.isEmpty && !$0.icon.isEmpty })
    }

    @MainActor
    func testNewVideoEffectsRenderDifferentNonemptyFramesAndKeepFrameSize() throws {
        let legacy: Set<String> = [
            "zoom_in", "zoom_out", "pulse_zoom", "shake", "flash", "flicker", "beat",
            "noise", "retro", "vhs", "vignette", "sepia", "mono", "noir", "fade",
            "warm", "cool", "vivid", "dream", "bloom", "invert", "poster", "glitch",
            "rgb_split", "swirl", "mosaic", "blur", "motion_blur", "crystal", "comic", "edges", "mirror"
        ]
        let added = VideoEffectCatalog.entries.filter { !legacy.contains($0.id) }
        XCTAssertEqual(added.count, 89)
        let context = CIContext(options: [.cacheIntermediates: false])
        let space = CGColorSpaceCreateDeviceRGB()
        let width = 240, height = 160
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let input = UIGraphicsImageRenderer(size: bounds.size, format: UIGraphicsImageRendererFormat.default()).image { draw in
            UIColor(red: 0.27, green: 0.39, blue: 0.55, alpha: 1).setFill()
            draw.fill(bounds)
            for (index, color) in [UIColor.red, .green, .blue, .orange, .purple, .yellow].enumerated() {
                color.setFill()
                draw.fill(CGRect(x: CGFloat(index * 33 + 5), y: CGFloat(9 + (index % 3) * 43), width: 28, height: 61))
            }
            UIColor.white.setFill()
            draw.fill(CGRect(x: 32, y: 128, width: 110, height: 10))
        }
        let cg = try XCTUnwrap(input.cgImage)
        let source = CIImage(cgImage: cg)
            .transformed(by: CGAffineTransform(scaleX: CGFloat(width) / CGFloat(cg.width),
                                                y: CGFloat(height) / CGFloat(cg.height)))
            .cropped(to: bounds)

        func pixels(_ frame: CIImage) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            bytes.withUnsafeMutableBytes { buffer in
                if let ptr = buffer.baseAddress {
                    context.render(frame, toBitmap: ptr, rowBytes: width * 4, bounds: bounds, format: .RGBA8, colorSpace: space)
                }
            }
            return bytes
        }
        func changed(_ a: [UInt8], _ b: [UInt8]) -> Bool {
            zip(a, b).contains { abs(Int($0.0) - Int($0.1)) > 4 }
        }
        let baseline = pixels(source)
        for entry in added {
            try autoreleasepool {
                let first = try XCTUnwrap(VideoEffectRenderer.render(entry.id, image: source, time: 0.37, duration: 3),
                                          "렌더러 누락: \(entry.id)")
                XCTAssertEqual(first.extent, bounds, entry.id)
                let result = pixels(first)
                XCTAssertTrue(changed(result, baseline), "실제 프레임이 변경되어야 합니다: \(entry.id)")
                XCTAssertTrue(stride(from: 0, to: result.count, by: 4).contains {
                    result[$0] > 60 || result[$0 + 1] > 60 || result[$0 + 2] > 60
                }, "프레임 전체가 검으면 안 됩니다: \(entry.id)")
                XCTAssertTrue(stride(from: 3, to: result.count, by: 4).allSatisfy { result[$0] >= 250 },
                              "불투명 원본의 알파를 보존해야 합니다: \(entry.id)")
                if entry.animated {
                    let later = try XCTUnwrap(VideoEffectRenderer.render(entry.id, image: source, time: 1.13, duration: 3))
                    XCTAssertTrue(changed(result, pixels(later)), "동적 효과는 시간에 따라 변해야 합니다: \(entry.id)")
                }
            }
        }
    }

    func testCamcorderVHSSettingsRoundTripAndDraftIsolation() throws {
        let clip = EditClip(fileName: "test.mov", sourceDuration: 4, end: 4)
        var draft = VideoEffectDraft(clip: clip)
        let id = draft.choose("camcorder_vhs")
        XCTAssertNotNil(draft.effect(id)?.camcorder)
        var options = CamcorderVHSSettings.sample
        options.showREC = false
        options.noise = 0.25
        options.showDate = false
        draft.setCamcorder(options, id: id)
        _ = draft.choose("vhs")
        XCTAssertTrue(clip.allEffects.isEmpty)
        let saved = draft.renderedClip()
        let decoded = try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(saved, decoded)
        XCTAssertEqual(decoded.allEffects.map(\.kind), ["camcorder_vhs", "vhs"])
        XCTAssertEqual(decoded.allEffects.first?.camcorder, options)
        XCTAssertEqual(decoded.allEffects.first?.slice(1..<3)?.camcorder, options)
        XCTAssertEqual(options.stampLines, ["PM 12:00"])
        let old = try JSONDecoder().decode(ClipEffect.self, from: JSONEncoder().encode(ClipEffect(kind: "vhs", end: 2)))
        XCTAssertNil(old.camcorder)
        var grouped = clip
        let group = UUID()
        grouped.compoundGroupID = group
        var groupDraft = VideoEffectDraft(clip: grouped, compoundGroup: group, compoundDuration: 4)
        let gid = groupDraft.choose("camcorder_vhs")
        groupDraft.setCamcorder(options, id: gid)
        let result = try XCTUnwrap(groupDraft.applying(to: [grouped]).first)
        XCTAssertEqual(result.compoundAppearance?.camcorder, options)
    }

    @MainActor
    func testCamcorderVHSOverlayControlsAndIntensity() throws {
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 180)
        let input = CIImage(color: CIColor(red: 0.22, green: 0.35, blue: 0.48)).cropped(to: bounds)
        let context = CIContext(options: [.cacheIntermediates: false])
        func bytes(_ frame: CIImage) -> Data {
            var pixels = [UInt8](repeating: 0, count: 320 * 180 * 4)
            pixels.withUnsafeMutableBytes { buffer in
                if let ptr = buffer.baseAddress {
                    context.render(frame, toBitmap: ptr, rowBytes: 320 * 4, bounds: bounds, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
                }
            }
            return Data(pixels)
        }
        var options = CamcorderVHSSettings.sample
        options.noise = 0
        func render(_ time: Double) -> CIImage {
            VideoEffectRenderer.apply("camcorder_vhs", image: input, bounds: bounds, time: time, duration: 3, camcorder: options)
        }
        let full = render(0.2)
        XCTAssertEqual(full.extent, bounds)
        XCTAssertNotEqual(bytes(full), bytes(render(0.8)), "REC dot must blink")
        options.showREC = false
        options.showFrame = false
        let stamp = bytes(render(0.2))
        options.showDate = false
        options.showTime = false
        let clean = bytes(render(0.2))
        XCTAssertNotEqual(stamp, clean, "The date/time glyphs must render")
        options.showFrame = true
        XCTAssertNotEqual(bytes(render(0.2)), clean)
        XCTAssertEqual(bytes(input), bytes(VideoEffectRenderer.apply("camcorder_vhs", image: input, bounds: bounds, time: 0.2, duration: 3, intensity: 0, camcorder: options)))
    }

    func testExpandedEffectsRemainCompatibleWithSavedProjectsAndDrafts() throws {
        let clip = EditClip(fileName: "test.mov", sourceDuration: 4, end: 4)
        var draft = VideoEffectDraft(clip: clip)
        let first = draft.choose("light_leak")
        draft.set(.intensity, value: 0.35, id: first)
        draft.set(.start, value: 0.6, id: first)
        _ = draft.choose("confetti")
        let saved = draft.renderedClip()
        let decoded = try JSONDecoder().decode(EditClip.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(saved, decoded)
        XCTAssertEqual(decoded.allEffects.map(\.kind), ["light_leak", "confetti"])
        XCTAssertEqual(decoded.allEffects.first?.intensity, 0.35)
        XCTAssertEqual(decoded.allEffects.first?.start, 0.6)
        XCTAssertTrue(clip.allEffects.isEmpty)
    }

    func testPreviewScrubQueueCoalescesWithoutStarvingCompletedFrames() {
        var queue = PreviewScrubQueue()
        queue.request(1)
        XCTAssertEqual(queue.takeNext(), 1)
        queue.request(2)
        queue.request(3)
        queue.request(4)
        XCTAssertNil(queue.takeNext())
        XCTAssertEqual(queue.pending, 4)
        queue.finish(rendered: true)
        XCTAssertEqual(queue.lastRendered, 1)
        XCTAssertEqual(queue.takeNext(), 4)
        queue.request(2)
        queue.request(1)
        queue.finish(rendered: true)
        XCTAssertEqual(queue.takeNext(), 1)
        queue.finish(rendered: true)
        queue.request(1.001)
        XCTAssertNil(queue.takeNext())
    }

    func testPreviewScrubQueueClearsSupersededRequestsAndRetriesAfterFailure() {
        var queue = PreviewScrubQueue()
        queue.request(2)
        XCTAssertEqual(queue.takeNext(), 2)
        queue.request(10)
        queue.request(2.001)
        XCTAssertNil(queue.pending)
        queue.finish(rendered: false)
        XCTAssertNil(queue.lastRendered)
        queue.request(2)
        XCTAssertEqual(queue.takeNext(), 2)
        queue.finish(rendered: true)
        queue.request(.nan)
        XCTAssertNil(queue.takeNext())
        queue.request(-3)
        XCTAssertEqual(queue.takeNext(), 0)
    }

    func testPreviewDecodeTimeDoesNotSeekPastLastAvailableFrame() {
        XCTAssertEqual(PreviewFrameTime.decodable(3, duration: 3, frameDuration: 1.0 / 30),
                       3 - 1.0 / 30, accuracy: 0.000001)
        XCTAssertEqual(PreviewFrameTime.decodable(0.5, duration: 3, frameDuration: 1.0 / 30), 0.5)
        XCTAssertEqual(PreviewFrameTime.decodable(-1, duration: 3, frameDuration: 1.0 / 30), 0)
        XCTAssertEqual(PreviewFrameTime.decodable(0.02, duration: 0.02, frameDuration: 1.0 / 30), 0)
    }

    @MainActor
    func testCustomEffectPreviewRendersSourceAndSelectedEffectRatherThanBlack() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        var project = EditProject(name: "효과 미리보기 검증", clips: [])
        let folder = directory.appendingPathComponent("Projects").appendingPathComponent(project.id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 36)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
        }
        let file = folder.appendingPathComponent("source.mp4")
        _ = try await StillImageMovieWriter.write(imageData: try XCTUnwrap(image.pngData()), to: file)
        let clip = EditClip(fileName: file.lastPathComponent, sourceDuration: 3, end: 3)
        var draft = VideoEffectDraft(clip: clip)
        let id = draft.choose("invert")
        draft.set(.start, value: 1, id: id)
        draft.set(.end, value: 2, id: id)
        let border = draft.choose("white_border")
        draft.set(.start, value: 1, id: border)
        draft.set(.end, value: 2, id: border)
        project.clips = [draft.renderedClip()]
        let result = try await CompositionBuilder.make(project: project, library: library, quality: .p720)
        XCTAssertNotNil(result.videoComposition.customVideoCompositorClass)
        let generator = AVAssetImageGenerator(asset: result.composition)
        generator.videoComposition = result.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        func pixelRGB(_ frame: CGImage, x: Int? = nil, y: Int? = nil) throws -> [UInt8] {
            let center = try XCTUnwrap(frame.cropping(to: CGRect(x: CGFloat(x ?? frame.width / 2),
                                                                 y: CGFloat(y ?? frame.height / 2), width: 1, height: 1)))
            var rgba = [UInt8](repeating: 0, count: 4)
            let succeeded = rgba.withUnsafeMutableBytes { buffer -> Bool in
                guard let ctx = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                ctx.draw(center, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            XCTAssertTrue(succeeded)
            return rgba
        }

        // 직접 미리보기 렌더러: AVPlayerItem 준비/seek 및 커스텀 생성기 없이도 같은 효과를 그려야 합니다.
        let directBefore = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
            videoComposition: result.videoComposition, time: 0.5)
        let directInside = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
            videoComposition: result.videoComposition, time: 1.5)
        let directAfter = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
            videoComposition: result.videoComposition, time: 2.5)
        let scrubSession = UUID()
        let scrubBefore = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
            videoComposition: result.videoComposition, time: 0.5, quality: .scrub, scrubSession: scrubSession)
        let scrubInside = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
            videoComposition: result.videoComposition, time: 1.5, quality: .scrub, scrubSession: scrubSession)
        await EditorPausedFrameRenderer.shared.endScrubSession(scrubSession)
        XCTAssertLessThanOrEqual(max(scrubInside.width, scrubInside.height), 640)
        XCTAssertEqual(Double(scrubInside.width) / Double(scrubInside.height),
                       Double(directInside.width) / Double(directInside.height), accuracy: 0.02)
        XCTAssertGreaterThan(try pixelRGB(scrubBefore)[0], 135)
        XCTAssertGreaterThan(try pixelRGB(scrubInside)[1], 130)
        XCTAssertGreaterThan(try pixelRGB(scrubInside)[2], 130)
        XCTAssertLessThan(try pixelRGB(scrubInside)[0], 110)
        // 근접 프레임 캐시를 사용한 뒤에도 정밀 출력의 크기와 합성 결과가 유지됩니다.
        let preciseAfterScrub = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
            videoComposition: result.videoComposition, time: 1.5)
        XCTAssertEqual(preciseAfterScrub.width, directInside.width)
        XCTAssertEqual(preciseAfterScrub.height, directInside.height)
        XCTAssertEqual(try pixelRGB(preciseAfterScrub), try pixelRGB(directInside))
        var dark = ClipColorGrade(); dark.brightness = -0.3
        let override = PreviewColorOverride(grade: dark, lutURL: nil)
        let overridden = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
            videoComposition: result.videoComposition, time: 0.5, colorOverrides: [clip.id: override])
        XCTAssertLessThan(try pixelRGB(overridden)[0], try pixelRGB(directBefore)[0])
        let thumbnailSource = try await ColorFilterThumbnailCache.shared.sourceFrame(url: file, seconds: 0.5)
        let thumbnail = try await ColorFilterThumbnailCache.shared.thumbnail(key: "test-original", grade: ClipColorGrade(), source: thumbnailSource)
        XCTAssertGreaterThan(try pixelRGB(thumbnail)[0], 135)
        XCTAssertLessThan(try pixelRGB(thumbnail)[1], 110)

        let directOriginalRGB = try pixelRGB(directBefore)
        let directEffectRGB = try pixelRGB(directInside)
        let directAfterRGB = try pixelRGB(directAfter)
        XCTAssertGreaterThan(directOriginalRGB[0], 135)
        XCTAssertLessThan(directOriginalRGB[1], 110)
        XCTAssertGreaterThan(directEffectRGB[1], 130)
        XCTAssertGreaterThan(directEffectRGB[2], 130)
        XCTAssertLessThan(directEffectRGB[0], 110)
        XCTAssertGreaterThan(directAfterRGB[0], 135)
        XCTAssertLessThan(directAfterRGB[1], 110)
        XCTAssertGreaterThan(try pixelRGB(directInside, x: directInside.width / 2, y: 5)[0], 180)

        let (before, _) = try await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600))
        let beforeRGB = try pixelRGB(before)
        XCTAssertGreaterThan(beforeRGB[0], 135, "원본 프레임이 검게 렌더링되면 안 됩니다")
        XCTAssertLessThan(beforeRGB[1], 110)
        let (inside, _) = try await generator.image(at: CMTime(seconds: 1.5, preferredTimescale: 600))
        let insideRGB = try pixelRGB(inside)
        XCTAssertGreaterThan(insideRGB[1], 130, "반전 효과 적용 시 녹색/파랑 채널이 보여야 합니다")
        XCTAssertGreaterThan(insideRGB[2], 130)
        XCTAssertLessThan(insideRGB[0], 110)
        let borderRGB = try pixelRGB(inside, x: inside.width / 2, y: 5)
        XCTAssertGreaterThan(borderRGB[0], 180, "신규 테두리 효과가 합성 경로에도 적용되어야 합니다")
        XCTAssertGreaterThan(borderRGB[1], 180)
        XCTAssertGreaterThan(borderRGB[2], 180)
        let (after, _) = try await generator.image(at: CMTime(seconds: 2.5, preferredTimescale: 600))
        let afterRGB = try pixelRGB(after)
        XCTAssertGreaterThan(afterRGB[0], 135)
        XCTAssertLessThan(afterRGB[1], 110)

        var switched = project
        switched.clips[0].visualEffect = nil
        switched.clips[0].additionalEffects = nil
        let plainResult = try await CompositionBuilder.make(project: switched, library: library, quality: .p720)
        let plainFrame = try await EditorPausedFrameRenderer.shared.frame(asset: plainResult.composition,
            videoComposition: plainResult.videoComposition, time: 1.5)
        XCTAssertGreaterThan(try pixelRGB(plainFrame)[0], 135)
        let plainScrub = try await EditorPausedFrameRenderer.shared.frame(asset: plainResult.composition,
            videoComposition: plainResult.videoComposition, time: 1.5, quality: .scrub)
        XCTAssertGreaterThan(try pixelRGB(plainScrub)[0], 135)
        XCTAssertLessThanOrEqual(max(plainScrub.width, plainScrub.height), 640)
        switched.clips[0].visualEffect = "invert"
        switched.clips[0].effectStart = 0
        switched.clips[0].effectEnd = 3
        switched.clips[0].speed = 2
        let switchedResult = try await CompositionBuilder.make(project: switched, library: library, quality: .p720)
        let spedFrame = try await EditorPausedFrameRenderer.shared.frame(asset: switchedResult.composition,
            videoComposition: switchedResult.videoComposition, time: 0.75)
        XCTAssertGreaterThan(try pixelRGB(spedFrame)[1], 130)
        XCTAssertGreaterThan(try pixelRGB(spedFrame)[2], 130)
    }

    func testCompositionRejectsInvalidClipInsteadOfDroppingIt() throws {
        let valid = EditClip(fileName: "ok.mov", sourceDuration: 10, end: 10)
        let invalid = EditClip(fileName: "broken.mov", sourceDuration: 10, start: 4, end: 4)
        XCTAssertThrowsError(try CompositionBuilder.validatedClips([valid, invalid])) { error in
            guard case CompositionError.invalidClipRange(let name) = error else {
                return XCTFail("잘못된 오류: \(error)")
            }
            XCTAssertEqual(name, "broken.mov")
        }
        XCTAssertEqual(try CompositionBuilder.validatedClips([valid]).count, 1)
    }

    func testCompositionRejectsNonFiniteClipTimes() {
        let clip = EditClip(fileName: "invalid.mov", sourceDuration: 10, end: .infinity)
        XCTAssertThrowsError(try CompositionBuilder.validatedClips([clip]))
    }

    @MainActor
    func testProjectRenamePersistsNameWithoutChangingMediaAndKeepsUndoSnapshot() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        let clip = EditClip(fileName: "source.mov", sourceDuration: 6, end: 6)
        var project = EditProject(name: "새 프로젝트", clips: [clip])
        XCTAssertTrue(library.save(project))
        let snapshot = EditorSnapshot(clips: project.clips, name: project.name)
        project.name = "여행 브이로그"
        XCTAssertTrue(library.save(project, history: EditorHistory(undo: [snapshot])))
        let reopened = ProjectLibrary(documentsDirectory: directory)
        let saved = try XCTUnwrap(reopened.projects.first)
        XCTAssertEqual(saved.id, project.id)
        XCTAssertEqual(saved.name, "여행 브이로그")
        XCTAssertEqual(saved.clips, [clip])
        let undo = reopened.loadHistory(projectID: project.id).undo
        XCTAssertEqual(undo.last?.name, "새 프로젝트")
        XCTAssertEqual(undo.last?.clips, [clip])
    }

    func testHomeProjectCardUpdatesNameWithoutChangingIdentityOrThumbnail() throws {
        let clip = EditClip(fileName: "source.mov", sourceDuration: 6, end: 6)
        var project = EditProject(name: "Old", clips: [clip])
        let request = try XCTUnwrap(ProjectThumbnailRequest(clip: clip, url: URL(fileURLWithPath: "/test/source.mov")))
        let before = HomeProjectCardData(project: project, thumbnailRequest: request, syncStatus: .notLinked, hasRemoteUpdate: false)
        let original = project
        project.name = "New"
        let after = HomeProjectCardData(project: project, thumbnailRequest: request, syncStatus: .notLinked, hasRemoteUpdate: false)
        XCTAssertEqual(original, project) // 모델의 UUID 기반 동일성/화면 이동은 유지
        XCTAssertEqual(before.id, after.id)
        XCTAssertNotEqual(before, after) // 카드 비교에는 이름을 포함
        XCTAssertNotEqual([before], [after])
        XCTAssertEqual(after.name, "New")
        XCTAssertEqual(before.thumbnailRequest, after.thumbnailRequest)
        XCTAssertEqual(before.duration, after.duration)
        // 같은 ID/이름에서도 표시용 수정일, 길이, 클립 수, 동기화 상태가 갱신됩니다.
        project.modifiedAt = project.modifiedAt.addingTimeInterval(1)
        project.clips.append(EditClip(fileName: "second.mov", sourceDuration: 3, end: 3))
        let changed = HomeProjectCardData(project: project, thumbnailRequest: request, syncStatus: .waiting, hasRemoteUpdate: true)
        XCTAssertNotEqual(after, changed)
        XCTAssertEqual(changed.duration, 9)
        XCTAssertEqual(changed.clipCount, 2)
        XCTAssertEqual(changed.syncStatus, .waiting)
        XCTAssertTrue(changed.hasRemoteUpdate)
    }

    @MainActor
    func testHomeRenamePublishesLatestProjectAndPersistsWithoutChangingHistory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        let initial = EditProject(name: "Old", clips: [EditClip(fileName: "source.mov", sourceDuration: 6, end: 6)])
        XCTAssertTrue(library.save(initial))
        // 이름 편집을 연 뒤 기존 스냅샷보다 최신 편집 데이터가 저장된 경우
        var latest = initial
        latest.clips[0].end = 4
        let history = EditorHistory(undo: [EditorSnapshot(clips: initial.clips, name: initial.name)])
        XCTAssertTrue(library.save(latest, history: history))
        let revision = try XCTUnwrap(library.projects.first?.historyRevision)
        let savedHistory = library.loadHistory(projectID: initial.id)
        XCTAssertTrue(library.save(EditProject(name: "Other", clips: [])))
        var observedName: String?
        let subscription = library.$projects.sink { items in
            observedName = items.first(where: { $0.id == initial.id })?.name
        }
        defer { subscription.cancel() }
        XCTAssertTrue(library.rename(projectID: initial.id, to: "  New  "))
        XCTAssertEqual(observedName, "New")
        let renamed = try XCTUnwrap(library.projects.first)
        XCTAssertEqual(renamed.id, initial.id)
        XCTAssertEqual(renamed.name, "New")
        XCTAssertEqual(renamed.clips, latest.clips)
        XCTAssertEqual(renamed.historyRevision, revision)
        XCTAssertEqual(library.loadHistory(projectID: initial.id), savedHistory)
        XCTAssertFalse(library.rename(projectID: initial.id, to: "   "))
        XCTAssertTrue(library.rename(projectID: initial.id, to: "New"))
        XCTAssertEqual(library.projects.first?.modifiedAt, renamed.modifiedAt)
        XCTAssertFalse(library.rename(projectID: UUID(), to: "Missing"))
        XCTAssertEqual(library.projects.count, 2)
        let reopened = ProjectLibrary(documentsDirectory: directory)
        let stored = try XCTUnwrap(reopened.projects.first(where: { $0.id == initial.id }))
        XCTAssertEqual(stored.name, "New")
        XCTAssertEqual(stored.clips, latest.clips)
        XCTAssertEqual(reopened.loadHistory(projectID: initial.id), savedHistory)
    }

    @MainActor
    func testHomeRenameFailedSaveKeepsPreviousNameInPublishedList() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        let project = EditProject(name: "Old", clips: [])
        XCTAssertTrue(library.save(project))
        let index = directory.appendingPathComponent("projects.json")
        let originalData = try Data(contentsOf: index)
        try FileManager.default.removeItem(at: index)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
        // 인덱스 위치가 디렉터리여서 쓰기 실패: 실패한 이름을 화면에 표시하지 않습니다.
        XCTAssertFalse(library.rename(projectID: project.id, to: "New"))
        XCTAssertTrue(library.indexSaveFailed)
        XCTAssertEqual(library.projects.first?.name, "Old")
        try FileManager.default.removeItem(at: index)
        try originalData.write(to: index)
        XCTAssertTrue(library.rename(projectID: project.id, to: "New"))
        XCTAssertFalse(library.indexSaveFailed)
        XCTAssertEqual(ProjectLibrary(documentsDirectory: directory).projects.first?.name, "New")
    }

    @MainActor
    func testHistoryIsLoadedOnlyForMatchingSavedProjectRevision() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        let project = EditProject(name: "편집", clips: [])
        let history = EditorHistory(undo: [EditorSnapshot(clips: [], name: "이전")])
        XCTAssertTrue(library.save(project, history: history))
        XCTAssertEqual(library.loadHistory(projectID: project.id).undo.count, 1)

        var newerProject = try XCTUnwrap(library.projects.first)
        newerProject.historyRevision = UUID()
        XCTAssertTrue(library.save(newerProject))
        let reopened = ProjectLibrary(documentsDirectory: directory)
        XCTAssertTrue(reopened.loadHistory(projectID: project.id).undo.isEmpty)
    }

    func testPreviewOptimizerPreservesIncomingTransitionDuration() {
        var before = EditClip(fileName: "before.mov", sourceDuration: 5, end: 5)
        let first = EditClip(fileName: "a.mov", sourceDuration: 10, end: 0.2)
        let second = EditClip(fileName: "a.mov", sourceDuration: 10, start: 0.2, end: 10)
        before.transitionOut = "fade_black"
        before.transitionTarget = first.id
        XCTAssertEqual(PreviewClipOptimizer.coalesced([before, first, second]).count, 3)
    }

    func testPreviewOptimizerPreservesShortFadeInDuration() {
        var first = EditClip(fileName: "a.mov", sourceDuration: 10, end: 0.2)
        first.fadeIn = true
        let second = EditClip(fileName: "a.mov", sourceDuration: 10, start: 0.2, end: 10)
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, second]).count, 2)
    }

    func testPreviewOptimizerKeepsOutgoingTransitionOnSecondClip() {
        let first = EditClip(fileName: "a.mov", sourceDuration: 10, end: 5)
        var second = EditClip(fileName: "a.mov", sourceDuration: 10, start: 5, end: 10)
        second.transitionOut = "fade_black"
        second.transitionTarget = UUID()
        let result = PreviewClipOptimizer.coalesced([first, second])
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[1].transitionTarget, second.transitionTarget)
    }

    func testPreviewOptimizerKeepsTimeDependentEffectsSeparate() {
        var first = EditClip(fileName: "a.mov", sourceDuration: 10, end: 5)
        first.visualEffect = "zoom_in"
        var second = EditClip(fileName: "a.mov", sourceDuration: 10, start: 5, end: 10)
        second.visualEffect = "zoom_in"
        XCTAssertEqual(PreviewClipOptimizer.coalesced([first, second]).count, 2)
    }

    func testPreviewOptimizerCombinesPlainContinuousClips() {
        let first = EditClip(fileName: "a.mov", sourceDuration: 10, end: 5)
        let second = EditClip(fileName: "a.mov", sourceDuration: 10, start: 5, end: 10)
        let result = PreviewClipOptimizer.coalesced([first, second])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].end, 10)
    }

    @MainActor
    func testUnreadableIndexIsNotOverwrittenBySaveOrDelete() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let index = directory.appendingPathComponent("projects.json")
        let invalidData = Data("{incomplete".utf8)
        try invalidData.write(to: index)
        let library = ProjectLibrary(documentsDirectory: directory)
        XCTAssertTrue(library.indexLoadFailed)
        let project = EditProject(name: "보호", clips: [])
        let mediaFolder = directory.appendingPathComponent("Projects").appendingPathComponent(project.id.uuidString)
        try FileManager.default.createDirectory(at: mediaFolder, withIntermediateDirectories: true)
        XCTAssertFalse(library.save(project))
        library.delete(project)
        XCTAssertTrue(library.indexSaveFailed)
        XCTAssertEqual(try Data(contentsOf: index), invalidData)
        XCTAssertTrue(FileManager.default.fileExists(atPath: mediaFolder.path))
    }

    @MainActor
    func testFreshProjectDirectoryIsNotAnIndexLoadFailure() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        XCTAssertFalse(library.indexLoadFailed)
        XCTAssertTrue(library.save(EditProject(name: "새 프로젝트", clips: [])))
        XCTAssertFalse(library.indexSaveFailed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("projects.json").path))
    }

    func testRotationChangesPortraitBoundsToLandscape() {
        let bounds = CompositionBuilder.rotatedBounds(size: CGSize(width: 1080, height: 1920), degrees: 90)
        XCTAssertEqual(bounds.width, 1920, accuracy: 0.001)
        XCTAssertEqual(bounds.height, 1080, accuracy: 0.001)
    }

    func testHalfTurnPreservesBounds() {
        let bounds = CompositionBuilder.rotatedBounds(size: CGSize(width: 1080, height: 1920), degrees: 180)
        XCTAssertEqual(bounds.width, 1080, accuracy: 0.001)
        XCTAssertEqual(bounds.height, 1920, accuracy: 0.001)
    }

    func testMotionInterpolationAndReplacingKeyAtSameFrame() {
        let a = MotionPoint.setting(nil, time: 1, position: CGPoint(x: 0.1, y: 0.8))
        let b = MotionPoint.setting(a, time: 3, position: CGPoint(x: 0.9, y: 0.2))
        let mid = MotionPoint.position(b, at: 2, fallback: .zero)
        XCTAssertEqual(mid.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(mid.y, 0.5, accuracy: 0.0001)
        XCTAssertEqual(MotionPoint.setting(b, time: 3.001, position: .zero).count, 2)
        XCTAssertEqual(MotionPoint.position(b, at: 8, fallback: .zero).x, 0.9, accuracy: 0.0001)
    }

    func testLayerTimingMovesWithoutChangingLength() {
        XCTAssertEqual(TimelineMath.moved(start: 3, length: 4, delta: 20, duration: 10), 6)
        XCTAssertEqual(TimelineMath.moved(start: 3, length: 4, delta: -20, duration: 10), 0)
        XCTAssertEqual(TimelineMath.moved(start: 3, length: 4, delta: 1.5, duration: 10), 4.5)
    }

    func testLayerTrimCannotCrossOppositeEdge() {
        let left = TimelineMath.trimmed(start: 2, end: 5, delta: 10, leading: true, duration: 8)
        XCTAssertEqual(left.lowerBound, 4.9, accuracy: 0.001)
        XCTAssertEqual(left.upperBound, 5, accuracy: 0.001)
        let right = TimelineMath.trimmed(start: 2, end: 5, delta: 10, leading: false, duration: 8)
        XCTAssertEqual(right.upperBound, 8, accuracy: 0.001)
    }

    func testLegacyOverlayDecodesWithoutNewFields() throws {
        let json = #"{"id":"CA76130C-57B8-4A00-91D2-0B131ADEADEF","text":"hello","x":0.5,"y":0.6}"#
        let overlay = try JSONDecoder().decode(CanvasOverlay.self, from: Data(json.utf8))
        XCTAssertEqual(overlay.safeScale, 1)
        XCTAssertEqual(overlay.safeOpacity, 1)
        XCTAssertEqual(overlay.interval(duration: 5), 0...5)
    }

    func testStyledOverlayRoundTripAndIntervalClamping() throws {
        let overlay = CanvasOverlay(text: nil, x: 0.3, y: 0.7, visibleFrom: 2, visibleUntil: 9,
                                    scale: 1.5, rotation: 15, opacity: 0.75, sticker: "✨")
        let copy = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(overlay))
        XCTAssertEqual(copy, overlay)
        XCTAssertEqual(copy.interval(duration: 4), 2...4)
    }

    func testLayerPlacementUsesNormalizedPosition() {
        let clip = EditClip(fileName: "pip.mov", sourceDuration: 6, end: 6)
        let pip = VideoLayer(clip: clip, start: 1, x: 0.4, y: 0.6, scale: 2)
        let canvas = CGSize(width: 1080, height: 1920)
        let size = pip.fittedSize(in: canvas, source: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(size.width, 626.4, accuracy: 0.001)
        XCTAssertEqual(size.height, 352.35, accuracy: 0.001)
        let position = pip.position(index: 0, in: canvas, size: size, at: 2)
        XCTAssertEqual(position.x, 0.4, accuracy: 0.001)
        XCTAssertEqual(position.y, 0.6, accuracy: 0.001)
    }

    func testMainClipSpeedDraftOnlyAppliesOnConfirmationAndRestoresSourceRange() throws {
        let first = EditClip(fileName: "first.mov", sourceDuration: 4, end: 4)
        var edited = EditClip(fileName: "edited.mov", sourceDuration: 20, start: 2, end: 16.76)
        edited.visualEffect = "shake"
        edited.effectStart = 2
        edited.effectEnd = 6
        edited.additionalEffects = [ClipEffect(kind: "zoom", start: 4, end: 8)]
        let last = EditClip(fileName: "last.mov", sourceDuration: 10, end: 10)
        let boundary = first.duration + edited.duration
        let music = AudioCue(file: "music.m4a", label: "Music", start: boundary + 1, kind: "music")
        let detached = AudioCue(file: "detached.m4a", label: "Detached", start: boundary + 2, kind: "originalDetached")
        var project = EditProject(name: "Speed", clips: [first, edited, last], cues: [music, detached])
        var draft = MainClipSpeedDraft(clip: edited)

        draft.selectRate(2)
        XCTAssertEqual(draft.proposedDuration, 7.38, accuracy: 0.001)
        XCTAssertEqual(project.clips, [first, edited, last])
        XCTAssertEqual(project.cues, [music, detached])
        draft.selectRate(1)
        XCTAssertFalse(draft.hasChanges)
        XCTAssertEqual(draft.proposedDuration, 14.76, accuracy: 0.001)
        XCTAssertFalse(project.applyMainClipSpeed(draft))

        draft.selectRate(2)
        XCTAssertTrue(project.applyMainClipSpeed(draft))
        XCTAssertEqual(project.clips[1].duration, 7.38, accuracy: 0.001)
        XCTAssertEqual(project.clips[1].start, edited.start)
        XCTAssertEqual(project.clips[1].end, edited.end)
        XCTAssertEqual(project.clips[1].sourceDuration, edited.sourceDuration)
        XCTAssertEqual(project.clips[1].effectStart, 1)
        XCTAssertEqual(project.clips[1].effectEnd, 3)
        XCTAssertEqual(project.clips[1].additionalEffects?.first?.start, 2)
        XCTAssertEqual(project.clips[1].additionalEffects?.first?.end, 4)
        XCTAssertEqual(try XCTUnwrap(project.cues?.first?.start), music.start - 7.38, accuracy: 0.001)
        XCTAssertEqual(project.cues?.last, detached)
        XCTAssertEqual(project.linkedOriginalAudioCues[1].speed, 2)
        XCTAssertEqual(project.linkedOriginalAudioCues[1].id, edited.id)
        XCTAssertEqual(project.linkedOriginalAudioCues[2].start, first.duration + 7.38, accuracy: 0.001)
        XCTAssertFalse(project.applyMainClipSpeed(draft))

        var restore = MainClipSpeedDraft(clip: project.clips[1])
        restore.selectRate(1)
        XCTAssertTrue(project.applyMainClipSpeed(restore))
        XCTAssertEqual(project.clips[1], edited)
        XCTAssertEqual(try XCTUnwrap(project.cues?.first?.start), music.start, accuracy: 0.001)
        XCTAssertEqual(project.cues?.last, detached)
        XCTAssertEqual(project.duration, first.duration + 14.76 + last.duration, accuracy: 0.001)
    }

    func testClipCropDraftPresetsAndGesturesStayInsideSource() throws {
        let source = CGSize(width: 1920, height: 1080)
        let original = EditClip(fileName: "crop.mov", sourceDuration: 10, start: 2, end: 8)
        var draft = ClipCropDraft(clip: original)
        XCTAssertEqual(draft.renderedClip(), original)
        draft.choosePreset(.portrait, source: source)
        let portrait = draft.region.rect(in: source)
        XCTAssertEqual(portrait.width / portrait.height, 9.0/16, accuracy: 0.00001)
        let resized = draft.region.resized(horizontal: 1, vertical: 1, dx: -0.1, dy: -0.2,
                                           aspect: 9.0/16, in: source)
        let pixels = resized.rect(in: source)
        XCTAssertEqual(pixels.width / pixels.height, 9.0/16, accuracy: 0.00001)
        XCTAssertEqual(resized.x, draft.region.x, accuracy: 0.00001)
        XCTAssertEqual(resized.y, draft.region.y, accuracy: 0.00001)
        let moved = resized.moved(dx: 5, dy: -5)
        XCTAssertEqual(moved.x + moved.width, 1, accuracy: 0.00001)
        XCTAssertEqual(moved.y, 0)
        let zoomed = moved.zoomed(by: 2)
        XCTAssertEqual(zoomed.width, moved.width/2, accuracy: 0.00001)
        XCTAssertEqual(zoomed.height, moved.height/2, accuracy: 0.00001)
        draft.region = zoomed
        draft.region.straighten = 8.5
        let committed = draft.renderedClip()
        XCTAssertEqual(committed.start, original.start)
        XCTAssertEqual(committed.end, original.end)
        XCTAssertEqual(committed.duration, original.duration)
        XCTAssertEqual(committed.id, original.id)
        XCTAssertEqual(try JSONDecoder().decode(EditClip.self,
                              from: JSONEncoder().encode(committed)), committed)
        draft.reset()
        XCTAssertEqual(draft.renderedClip(), original)
    }

    func testClipCropRotatesReflectsAndKeepsSplitBoundaries() throws {
        var clip = EditClip(fileName: "a.mov", sourceDuration: 8, end: 4)
        clip.crop = ClipCrop(x: 0.1, y: 0.2, width: 0.3, height: 0.4, straighten: 5)
        let original = try XCTUnwrap(clip.crop)
        clip.turnWithCrop(clockwise: true)
        let turned = try XCTUnwrap(clip.crop)
        XCTAssertEqual(turned.x, 0.4, accuracy: 0.00001)
        XCTAssertEqual(turned.y, 0.1, accuracy: 0.00001)
        XCTAssertEqual(turned.width, 0.4, accuracy: 0.00001)
        XCTAssertEqual(turned.height, 0.3, accuracy: 0.00001)
        clip.turnWithCrop(clockwise: false)
        clip.flipWithCrop()
        XCTAssertEqual(try XCTUnwrap(clip.crop).straighten, -5)
        clip.flipWithCrop()
        XCTAssertEqual(try XCTUnwrap(clip.crop).x, original.x, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(clip.crop).y, original.y, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(clip.crop).straighten, 5)
        var next = EditClip(fileName: clip.fileName, sourceDuration: 8, start: 4, end: 8)
        XCTAssertEqual(PreviewClipOptimizer.coalesced([clip, next]).count, 2)
        next.crop = clip.crop
        next.mirrored = clip.mirrored
        next.rotationDegrees = clip.rotationDegrees
        XCTAssertEqual(PreviewClipOptimizer.coalesced([clip, next]).count, 1)
        let scale = ClipCropGeometry.straightenScale(size: CGSize(width: 1920, height: 1080), degrees: 15)
        XCTAssertGreaterThan(scale, 1)
        XCTAssertEqual(ClipCropGeometry.straightenScale(size: CGSize(width: 1920, height: 1080), degrees: 0), 1)
    }

    func testPreviewHDRSharedToneMapPreservesMidtonesAndCompressesHighlights() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let context = CIContext(options: [.workingColorSpace: space, .workingFormat: CIFormat.RGBAh.rawValue])
        let bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        func mapped(_ value: CGFloat) throws -> Float {
            let color = try XCTUnwrap(CGColor(colorSpace: space, components: [value, value, value, 1]))
            let source = CIImage(color: CIColor(cgColor: color)).cropped(to: bounds)
            let result = try XCTUnwrap(FrameCompositor.toneMappedHDRImage(source))
            var pixel = [Float](repeating: 0, count: 4)
            pixel.withUnsafeMutableBytes {
                context.render(result, toBitmap: $0.baseAddress!, rowBytes: 16, bounds: bounds, format: .RGBAf, colorSpace: space)
            }
            return pixel[0]
        }
        XCTAssertEqual(try mapped(0.25), 0.25, accuracy: 0.01)
        XCTAssertEqual(try mapped(0.70), 0.70, accuracy: 0.01)
        let shoulder = try mapped(1.0)
        let highlight = try mapped(4.0)
        XCTAssertGreaterThan(shoulder, 0.75)
        XCTAssertGreaterThan(highlight, shoulder)
        XCTAssertLessThanOrEqual(highlight, 1.001)
    }

    @MainActor
    func testMixedOrientationPreviewColorParity() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        var project = EditProject(name: "Preview parity", clips: [], canvas: "16:9")
        for (index, size) in [CGSize(width: 128, height: 72), CGSize(width: 72, height: 128)].enumerated() {
            let file = library.projectFile("gray-\(index).mp4", projectID: project.id)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let image = UIGraphicsImageRenderer(size: size).image { ctx in
                UIColor(white: 0.55, alpha: 1).setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
            }
            _ = try await StillImageMovieWriter.write(imageData: try XCTUnwrap(image.pngData()), to: file)
            project.clips.append(EditClip(fileName: file.lastPathComponent, sourceDuration: 3, end: 3))
        }
        func gray(_ frame: CGImage) throws -> Int {
            let patch = try XCTUnwrap(frame.cropping(to: CGRect(x: frame.width/2, y: frame.height/2, width: 1, height: 1)))
            var rgba = [UInt8](repeating: 0, count: 4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let ctx = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                        bytesPerRow: 4, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                ctx.draw(patch, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            XCTAssertTrue(ok)
            return Int(rgba[0])
        }
        for custom in [false, true] {
            let result = try await CompositionBuilder.make(project: project, library: library, quality: .p480, forceCustomVideoComposition: custom)
            XCTAssertEqual(result.videoComposition.colorPrimaries, AVVideoColorPrimaries_ITU_R_709_2)
            XCTAssertEqual(result.videoComposition.colorTransferFunction, AVVideoTransferFunction_ITU_R_709_2)
            XCTAssertEqual(result.videoComposition.colorYCbCrMatrix, AVVideoYCbCrMatrix_ITU_R_709_2)
            let generator = AVAssetImageGenerator(asset: result.composition)
            generator.videoComposition = result.videoComposition
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            for time in [1.0, 4.0] {
                let paused = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
                    videoComposition: result.videoComposition, time: time)
                let scrub = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
                    videoComposition: result.videoComposition, time: time, quality: .scrub)
                let composed = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).0
                let reference = try gray(composed)
                XCTAssertGreaterThan(reference, 70)
                XCTAssertLessThan(reference, 200)
                XCTAssertLessThanOrEqual(abs(try gray(paused) - reference), 8)
                XCTAssertLessThanOrEqual(abs(try gray(scrub) - reference), 8)
            }
        }
    }

    @MainActor
    func testClipCropPausedAndVideoCompositionRenderSameVisibleRegion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        var project = EditProject(name: "크롭 렌더 검증", clips: [], canvas: "16:9")
        let file = library.projectFile("source.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 72)).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
            UIColor.green.setFill(); ctx.fill(CGRect(x: 64, y: 0, width: 64, height: 36))
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 0, y: 36, width: 64, height: 36))
            UIColor.yellow.setFill(); ctx.fill(CGRect(x: 64, y: 36, width: 64, height: 36))
        }
        _ = try await StillImageMovieWriter.write(imageData: try XCTUnwrap(image.pngData()), to: file)
        var clip = EditClip(fileName: file.lastPathComponent, sourceDuration: 3, end: 3)
        clip.crop = ClipCrop(x: 0.1, y: 0.1, width: 0.3, height: 0.3)
        clip.canvasScale = 0.5
        project.clips = [clip]
        let result = try await CompositionBuilder.make(project: project, library: library, quality: .p480)
        XCTAssertNotNil(result.videoComposition.customVideoCompositorClass)
        let frame = try await EditorPausedFrameRenderer.shared.frame(asset: result.composition,
                         videoComposition: result.videoComposition, time: 1)
        func pixel(_ frame: CGImage, x: Int, y: Int) throws -> [UInt8] {
            let sample = try XCTUnwrap(frame.cropping(to: CGRect(x: CGFloat(x), y: CGFloat(y), width: 1, height: 1)))
            var rgba = [UInt8](repeating: 0, count: 4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let ctx = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                ctx.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            XCTAssertTrue(ok)
            return rgba
        }
        func assertCrop(_ image: CGImage) throws {
            let center = try pixel(image, x: image.width/2, y: image.height/2)
            XCTAssertGreaterThan(center[0], 160)
            XCTAssertLessThan(center[1], 90)
            XCTAssertLessThan(center[2], 90)
            let outside = try pixel(image, x: image.width/8, y: image.height/8)
            XCTAssertLessThan(outside[0], 45)
            XCTAssertLessThan(outside[1], 45)
            XCTAssertLessThan(outside[2], 45)
        }
        try assertCrop(frame)
        let generator = AVAssetImageGenerator(asset: result.composition)
        generator.videoComposition = result.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (composed, _) = try await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600))
        try assertCrop(composed)
    }

    func testMainClipSpeedSliderMapsAbsoluteTouchToStableRateSteps() {
        let bounds = MainClipSpeedDraft.allowedRates
        XCTAssertEqual(MainClipSpeedDraft.rate(atNormalizedPosition: -0.1), bounds.lowerBound)
        XCTAssertEqual(MainClipSpeedDraft.rate(atNormalizedPosition: 0), 0.1)
        XCTAssertEqual(MainClipSpeedDraft.rate(atNormalizedPosition: 1), 10)
        XCTAssertEqual(MainClipSpeedDraft.rate(atNormalizedPosition: 1.1), bounds.upperBound)
        XCTAssertEqual(MainClipSpeedDraft.rate(atNormalizedPosition: 0.5), 2, accuracy: 0.000001)
        for tick in 0...198 {
            let rate = (Double(tick) + 2) / 20
            let position = MainClipSpeedDraft.normalizedPosition(forRate: rate)
            XCTAssertEqual(MainClipSpeedDraft.rate(atNormalizedPosition: position), rate, accuracy: 0.000001)
        }

        let clip = EditClip(fileName: "video.mov", sourceDuration: 14.76, end: 14.76)
        var project = EditProject(name: "Speed slider", clips: [clip])
        var draft = MainClipSpeedDraft(clip: clip)
        for position in [0.0, 0.2, 0.56, 0.95, 0.3, 1.0] {
            draft.selectRate(MainClipSpeedDraft.rate(atNormalizedPosition: position))
            XCTAssertEqual(project.clips[0], clip)
        }
        XCTAssertEqual(draft.proposedDuration, 1.476, accuracy: 0.000001)
        XCTAssertTrue(project.applyMainClipSpeed(draft))
        XCTAssertEqual(project.clips[0].duration, 1.476, accuracy: 0.000001)
        let linked = project.clips[0].linkedOriginalCue(at: 0, laneID: UUID())
        XCTAssertEqual(linked?.speed, 10)
        var restored = MainClipSpeedDraft(clip: project.clips[0])
        restored.selectRate(MainClipSpeedDraft.rate(atNormalizedPosition: MainClipSpeedDraft.normalizedPosition(forRate: 1)))
        XCTAssertTrue(project.applyMainClipSpeed(restored))
        XCTAssertEqual(project.clips[0], clip)
    }

    func testUltraSlowFreezeAndCursorSnap() throws {
        let clip = EditClip(fileName: "short.mov", sourceDuration: 0.5, end: 0.5)
        var draft = MainClipSpeedDraft(clip: clip)
        draft.selectRate(0.1)
        XCTAssertEqual(draft.proposedDuration, 5, accuracy: 0.000001)
        var project = EditProject(name: "hold", clips: [clip])
        XCTAssertTrue(project.applyMainClipSpeed(draft))
        let slow = project.clips[0]
        XCTAssertEqual(slow.duration, 5, accuracy: 0.000001)
        let frozen = DerivedClipEdit.freeze(slow, file: "still.mp4", seconds: 2, duration: 60)
        XCTAssertTrue(project.insertFreeze(original: slow, frozen: frozen, at: 2))
        XCTAssertEqual(project.duration, 65, accuracy: 0.000001)
        XCTAssertTrue(project.clips[1].isStillImage)
        XCTAssertEqual(project.clips[2].start, 0.2, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(project.clips[1].settingPhotoDuration(90)).duration, 90, accuracy: 0.000001)
        var snap = TimelineKeyframeSnap(keys: [3, 5], strength: .weak)
        XCTAssertEqual(snap.resolve(3.03, pixelsPerSecond: 100, enabled: true), 3)
        XCTAssertEqual(snap.resolve(3.07, pixelsPerSecond: 100, enabled: true), 3)
        XCTAssertEqual(snap.resolve(3.2, pixelsPerSecond: 100, enabled: true), 3.2)
        XCTAssertEqual(snap.resolve(5.01, pixelsPerSecond: 100, enabled: true, velocity: 900), 5.01)
    }

    func testMainClipSpeedDraftClampsRatesAndRejectsStaleClip() {
        let clip = EditClip(fileName: "video.mov", sourceDuration: 8, end: 8)
        var draft = MainClipSpeedDraft(clip: clip)
        draft.selectRate(11)
        XCTAssertEqual(draft.rate, 10)
        draft.selectRate(0.01)
        XCTAssertEqual(draft.rate, 0.1)
        draft.selectRate(.infinity)
        XCTAssertEqual(draft.rate, 0.1)
        var project = EditProject(name: "Stale", clips: [clip])
        project.clips[0].end = 5
        XCTAssertFalse(project.applyMainClipSpeed(draft))
        XCTAssertEqual(project.clips[0].end, 5)
        XCTAssertEqual(project.clips[0].speed, 1)
    }

    func testClipDurationUsesPlaybackSpeed() {
        let fastClip = EditClip(fileName: "fast.mov", sourceDuration: 10, end: 10, speed: 2)
        let slowClip = EditClip(fileName: "slow.mov", sourceDuration: 10, end: 10, speed: 0.5)

        XCTAssertEqual(fastClip.duration, 5, accuracy: 0.001)
        XCTAssertEqual(slowClip.duration, 20, accuracy: 0.001)
    }

    func testClipDurationClampsUnsupportedSpeedValues() {
        let tooFast = EditClip(fileName: "fast.mov", sourceDuration: 10, end: 10, speed: 20)
        let tooSlow = EditClip(fileName: "slow.mov", sourceDuration: 10, end: 10, speed: 0.01)

        XCTAssertEqual(tooFast.duration, 5, accuracy: 0.001)
        XCTAssertEqual(tooSlow.duration, 40, accuracy: 0.001)
    }

    func testExportQualityDefinesExpectedLongEdge() {
        XCTAssertEqual(ExportQuality.p480.longEdge, 854)
        XCTAssertEqual(ExportQuality.p720.longEdge, 1280)
        XCTAssertEqual(ExportQuality.p1080.longEdge, 1920)
        XCTAssertEqual(ExportQuality.p2K.longEdge, 2048)
        XCTAssertEqual(ExportQuality.p4K.longEdge, 3840)
    }

    func testSnackbarReportsMosaicApplyUndoRedoAndDeletion() throws {
        let clip = EditClip(fileName: "clip.mov", sourceDuration: 4, end: 4)
        let before = EditorSnapshot(clips: [clip], name: "test")
        var draft = VideoEffectDraft(clip: clip)
        let id = draft.choose("mosaic")
        let after = EditorSnapshot(clips: draft.applying(to: [clip]), name: "test")
        let applied = try XCTUnwrap(EditorOperationFeedback.effectChange(before: before.clips, after: after.clips))
        XCTAssertEqual(applied.appliedMessage, "모자이크 효과를 적용했습니다.")
        XCTAssertEqual(applied.localizedAppliedMessage(language: "en"), "Applied Mosaic effect.")
        XCTAssertEqual(EditorOperationFeedback.localizedHistoryMessage(before: before, after: after, undo: true, language: "en"), "Undid: Apply Mosaic effect")
        XCTAssertEqual(EditorOperationFeedback.historyMessage(before: before, after: after, undo: true), "모자이크 효과 적용 작업을 되돌렸습니다.")
        XCTAssertEqual(EditorOperationFeedback.historyMessage(before: before, after: after, undo: false), "모자이크 효과 적용 작업을 다시 실행했습니다.")
        draft.set(.intensity, value: 0.4, id: id)
        let adjusted = try XCTUnwrap(EditorOperationFeedback.effectChange(before: after.clips, after: draft.applying(to: [clip])))
        XCTAssertEqual(adjusted.appliedMessage, "모자이크 효과를 조절했습니다.")
        XCTAssertEqual(EditorOperationFeedback.effectChange(before: after.clips, after: before.clips)?.appliedMessage, "모자이크 효과를 삭제했습니다.")
        let stored = try JSONDecoder().decode(EditorSnapshot.self, from: JSONEncoder().encode(after))
        XCTAssertEqual(EditorOperationFeedback.historyMessage(before: before, after: stored, undo: true), "모자이크 효과 적용 작업을 되돌렸습니다.")
    }

    func testSnackbarIgnoresLegacyEffectIdentityAndRecognizesActualOperations() throws {
        var clip = EditClip(fileName: "clip.mov", sourceDuration: 4, end: 4)
        clip.visualEffect = "mosaic"
        XCTAssertNil(EditorOperationFeedback.effectChange(before: [clip], after: [clip]))
        let before = EditorSnapshot(clips: [clip], name: "test")
        var left = clip; left.end = 2
        var right = clip; right.id = UUID(); right.start = 2
        let split = EditorSnapshot(clips: [left, right], name: "test")
        XCTAssertEqual(EditorOperationFeedback.action(before: before, after: split), "영상 분할")
        var duplicate = clip; duplicate.id = UUID()
        let copied = EditorSnapshot(clips: [clip, duplicate], name: "test")
        XCTAssertEqual(EditorOperationFeedback.action(before: before, after: copied), "영상 복제")
        var faster = clip; faster.speed = 2
        XCTAssertEqual(EditorOperationFeedback.action(before: before, after: EditorSnapshot(clips: [faster], name: "test")), "영상 속도 변경")
        var detached = clip; detached.originalAudioDetached = true
        XCTAssertEqual(EditorOperationFeedback.action(before: before, after: EditorSnapshot(clips: [detached], name: "test")), "원본 오디오 연결 해제")
        var text = before
        text.overlays = [CanvasOverlay(text: "hello", x: 0.5, y: 0.5)]
        XCTAssertEqual(EditorOperationFeedback.action(before: before, after: text), "텍스트 추가")
        var audio = before
        audio.cues = [AudioCue(file: "music.m4a", label: "music", start: 0)]
        XCTAssertEqual(EditorOperationFeedback.action(before: before, after: audio), "오디오 추가")
        XCTAssertEqual(EditorOperationFeedback.historyMessage(before: before, after: before, undo: true), "되돌릴 변경 사항이 없습니다.")
    }

    func testUndoAndRedoHistoryRoundTripsThroughProjectJSONCodec() throws {
        let original = EditorHistory(
            undo: [EditorSnapshot(clips: [EditClip(fileName: "a.mov", sourceDuration: 4, end: 3)], name: "이전")],
            redo: [EditorSnapshot(clips: [EditClip(fileName: "b.mov", sourceDuration: 8, end: 6, speed: 2)], name: "다음")]
        )

        let data = try JSONEncoder.projectEncoder.encode(original)
        let decoded = try JSONDecoder.projectDecoder.decode(EditorHistory.self, from: data)

        XCTAssertEqual(decoded.undo, original.undo)
        XCTAssertEqual(decoded.redo, original.redo)
    }

    func testProjectDurationSumsSpeedAdjustedClips() {
        let project = EditProject(name: "검증", clips: [
            EditClip(fileName: "a.mov", sourceDuration: 8, end: 8),
            EditClip(fileName: "b.mov", sourceDuration: 6, end: 6, speed: 2)
        ])

        XCTAssertEqual(project.duration, 11, accuracy: 0.001)
    }
    @MainActor
    func testExpandedTextStyleCatalogRendersAndPreservesEditState() throws {
        let presets = BuiltInTextStyle.all
        XCTAssertEqual(presets.count, 25)
        XCTAssertEqual(Set(presets.map(\.id)).count, presets.count)
        XCTAssertEqual(Array(presets.prefix(5).map(\.id)), ["default", "clean", "paper", "violet", "cinema"])
        var original = CanvasOverlay(text: "한글 日本語 Aa", x: 1.3, y: -0.2, visibleFrom: 2, visibleUntil: 7)
        original.motion = [MotionPoint(time: 2, x: 0.5, y: 0.5), MotionPoint(time: 7, x: 1.3, y: -0.2)]
        original.fontName = "Menlo"; original.fontFile = "font_saved.ttf"
        original.textBoxWidth = 0.55; original.textBoxHeight = 0.4
        original.animationIn = "left"
        var rasterSamples = Set<Data>()
        for preset in presets {
            var item = original
            preset.apply(to: &item)
            XCTAssertEqual(item.id, original.id)
            XCTAssertEqual(item.text, original.text)
            XCTAssertEqual(item.x, original.x); XCTAssertEqual(item.y, original.y)
            XCTAssertEqual(item.visibleFrom, original.visibleFrom); XCTAssertEqual(item.visibleUntil, original.visibleUntil)
            XCTAssertEqual(item.motion, original.motion)
            XCTAssertEqual(item.fontName, original.fontName); XCTAssertEqual(item.fontFile, original.fontFile)
            XCTAssertEqual(item.textBoxWidth, original.textBoxWidth); XCTAssertEqual(item.textBoxHeight, original.textBoxHeight)
            XCTAssertEqual(item.animationIn, original.animationIn)
            XCTAssertEqual(item.style ?? "default", preset.id)
            XCTAssertEqual(try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item)), item)
            let sample = OverlayArtwork.previewImage(for: preset.sample, size: CGSize(width: 240, height: 120), fontSize: 32)
            rasterSamples.insert(try XCTUnwrap(sample.pngData()))
        }
        XCTAssertGreaterThanOrEqual(rasterSamples.count, 20)
        var legacy = original
        legacy.style = "paper"; legacy.outline = true; legacy.textShadow = true
        presets[1].apply(to: &legacy)
        XCTAssertEqual(legacy.outline, true); XCTAssertEqual(legacy.textShadow, true)
        let expanded = try XCTUnwrap(presets.first { $0.id == "neon" })
        expanded.apply(to: &legacy)
        presets[1].apply(to: &legacy)
        XCTAssertNil(legacy.outline); XCTAssertNil(legacy.textShadow)
    }

    @MainActor
    func testExpandedSystemFontsAreInstalledUniqueAndRequireNoFile() {
        let recommended = ProjectFont.recommendedChoices
        let system = ProjectFont.systemChoices
        XCTAssertEqual(recommended.first, TextFontChoice.system)
        XCTAssertGreaterThan(recommended.count, 15)
        XCTAssertGreaterThan(system.count, 15)
        XCTAssertEqual(Set(recommended.map(\.id)).count, recommended.count)
        XCTAssertEqual(Set(system.map(\.id)).count, system.count)
        for choice in Array(recommended.dropFirst()) + system {
            XCTAssertNil(choice.file)
            if let name = choice.name { XCTAssertNotNil(UIFont(name: name, size: 20)) }
            else { XCTFail("시스템 글꼴 ID 누락") }
        }
        XCTAssertEqual(SharedTextTool.input.rawValue, "input")
        XCTAssertEqual(SharedTextTool.input.displayTitle(editingExisting: true), AppString.edit_3537f0.rawValue)
        XCTAssertEqual(SharedTextTool.input.displayTitle(editingExisting: false), AppString.input.rawValue)
        XCTAssertEqual(SharedTextTool.style.displayTitle(editingExisting: true), AppString.style.rawValue)
    }

    func testApplyingTextStylePreservesContentTimingAndPosition() {
        var source = CanvasOverlay(text: "원본", x: 0.2, y: 0.3)
        source.textColor = "FF0000"; source.lineSpacing = 4; source.textShadow = true
        var target = CanvasOverlay(text: "대상", x: 0.7, y: 0.8, visibleFrom: 2, visibleUntil: 4)
        target.applyTextStyle(from: source)
        XCTAssertEqual(target.text, "대상")
        XCTAssertEqual(target.x, 0.7)
        XCTAssertEqual(target.visibleFrom, 2)
        XCTAssertEqual(target.visibleUntil, 4)
        XCTAssertEqual(target.textColor, "FF0000")
        XCTAssertEqual(target.lineSpacing, 4)
        XCTAssertEqual(target.textShadow, true)
    }

    func testLockedLayersKeepTheirTimelinePositionsWhenMainClipIsRemoved() {
        var overlay = CanvasOverlay(text: "자막", x: 0.5, y: 0.5, visibleFrom: 5, visibleUntil: 8)
        overlay.locked = true
        var cue = AudioCue(file: "sound.m4a", label: "음악", start: 5, length: 3)
        cue.locked = true
        var project = EditProject(name: "잠금", clips: [EditClip(fileName: "a.mov", sourceDuration: 10, end: 10)])
        project.overlays = [overlay]; project.cues = [cue]
        project.shiftLayers(afterRemoving: 1..<3)
        XCTAssertEqual(project.overlays?.first, overlay)
        XCTAssertEqual(project.cues?.first, cue)
    }

    func testRecentUsageBoundedDeduplicatesAndKeepsScopesSeparate() {
        var data = Data()
        for id in ["ko-KR", "ja-JP", "en-US", "fr-FR", "de-DE", "es-ES", "en-US"] {
            data = EditorRecentUsage.recording(id, scope: .caption, in: data)
        }
        XCTAssertEqual(EditorRecentUsage.ids(.caption, in: data), ["en-US", "es-ES", "de-DE", "fr-FR", "ja-JP"])
        data = EditorRecentUsage.recording("ja", scope: .translationSource, in: data)
        XCTAssertEqual(EditorRecentUsage.ids(.translationSource, in: data), ["ja"])
        XCTAssertTrue(EditorRecentUsage.ids(.translationTarget, in: data).isEmpty)
        XCTAssertTrue(EditorRecentUsage.ids(.caption, in: Data([0xff])).isEmpty)
        XCTAssertEqual(EditorRecentUsage.recording("", scope: .caption, in: data), data)
        XCTAssertEqual(EditorRecentUsage.prioritized(["a", "b", "c"], ids: ["removed", "c", "c"], id: { $0 }), ["c", "a", "b"])
        XCTAssertEqual(TransitionCatalog.filtered(category: "최근 사용", search: "", favorites: [], recent: ["gone", "dissolve"]).map(\.id), ["dissolve"])
        XCTAssertEqual(VideoEffectCatalog.entries(in: "최근 사용", recent: ["gone", "glitch"]).map(\.id), ["glitch"])
    }

    @MainActor
    func testAutomaticTextWidthKeepsHorizontalPaddingWithoutShrinkingFont() {
        for canvas in [CGSize(width: 1920, height: 1080), CGSize(width: 1080, height: 1920)] {
            for role in [nil, "caption", "translation"] as [String?] {
                var item = CanvasOverlay(text: String(repeating: "한국어 English 日本語 長い字幕 ", count: 24),
                    x: 0.5, y: 0.85, subtitleRole: role)
                let automatic = OverlayArtwork.layout(for: item, in: canvas)
                XCTAssertEqual(automatic.size.width, canvas.width * 0.9, accuracy: 0.001)
                XCTAssertLessThanOrEqual(automatic.size.height, canvas.height)
                item.textBoxWidth = 1
                var design = item.effectiveTextDesign; design.autoWidth = false; item.textDesign = design
                let fixed = OverlayArtwork.layout(for: item, in: canvas)
                XCTAssertEqual(fixed.size.width, canvas.width, accuracy: 0.001)
                XCTAssertEqual(automatic.fontSize, fixed.fontSize)
                XCTAssertEqual(item.y, 0.85)
            }
        }
    }

    @MainActor
    func testEditorTimelineZoomPreferenceIsProjectLocalAndSurvivesReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let a = EditProject(name: "A", clips: [EditClip(fileName: "a.mp4", sourceDuration: 10, end: 10)])
        let b = EditProject(name: "B", clips: [EditClip(fileName: "b.mp4", sourceDuration: 10, end: 10)])
        let library = ProjectLibrary(documentsDirectory: directory)
        defer {
            UserDefaults.standard.removeObject(forKey: "frame.editor.timelineZoom." + a.id.uuidString)
            UserDefaults.standard.removeObject(forKey: "frame.editor.timelineZoom." + b.id.uuidString)
        }
        XCTAssertTrue(library.save(a)); XCTAssertTrue(library.save(b))
        XCTAssertNil(library.editorTimelineZoom(for: a))
        let manual = EditorTimelineZoomPreference(zoom: 3.75, fitActive: false)
        let fit = EditorTimelineZoomPreference(zoom: 0.5, fitActive: true)
        library.saveEditorTimelineZoom(manual, for: a)
        library.saveEditorTimelineZoom(fit, for: b)
        library.saveEditorTimelineZoom(.init(zoom: .nan, fitActive: false), for: a)
        let reopened = ProjectLibrary(documentsDirectory: directory)
        XCTAssertEqual(reopened.editorTimelineZoom(for: a), manual)
        XCTAssertEqual(reopened.editorTimelineZoom(for: b), fit)
        XCTAssertEqual(TimelineZoomLayout.resolvedZoom(duration: 10, width: 400, requested: CGFloat(manual.zoom), fitActive: manual.fitActive), 3.75)
        XCTAssertEqual(TimelineZoomLayout.resolvedZoom(duration: 10, width: 400, requested: CGFloat(fit.zoom), fitActive: fit.fitActive), TimelineZoomLayout.fit(duration: 10, width: 400))
        reopened.delete(a)
        XCTAssertNil(reopened.editorTimelineZoom(for: a))
        XCTAssertEqual(reopened.editorTimelineZoom(for: b), fit)
    }

    func testVideoSpeedCursorMappingPreservesOriginalFrameAndRipple() {
        let start = 5.0, old = 8.0
        for new in [2.0, 4.0, 8.0, 16.0, 32.0] {
            let duration = 25 + new - old
            func main(_ cursor: Double) -> Double {
                VideoSpeedCursorMapping.time(cursor, start: start, oldDuration: old,
                    newDuration: new, projectDuration: duration, ripple: true)
            }
            XCTAssertEqual(main(2), 2, accuracy: 0.000001)
            XCTAssertEqual(main(start), start, accuracy: 0.000001)
            XCTAssertEqual(main(7), start + new / 4, accuracy: 0.000001)
            XCTAssertEqual(main(13), start + new, accuracy: 0.000001)
            XCTAssertEqual(main(17), 17 + new - old, accuracy: 0.000001)
            XCTAssertEqual(main(25), duration, accuracy: 0.000001)
            let pip = VideoSpeedCursorMapping.time(7, start: start, oldDuration: old, newDuration: new,
                projectDuration: 25, ripple: false)
            XCTAssertEqual(pip, start + new / 4, accuracy: 0.000001)
            XCTAssertEqual(VideoSpeedCursorMapping.time(17, start: start, oldDuration: old, newDuration: new,
                projectDuration: 25, ripple: false), 17)
        }
        let curve = SpeedCurve(rates: [0.5, 0.8, 1.2, 2, 3])
        let segments = curve.segments(from: 3, to: 11)
        let expected = segments.reduce(0.0) { $0 + $1.length }
        let mapped = VideoSpeedCursorMapping.time(7, start: 5, oldDuration: 8, newDuration: expected,
            projectDuration: 25 + expected - 8, ripple: true) { local in
                SpeedCurve.outputTime(3 + local, segments: segments)
            }
        XCTAssertEqual(mapped, 5 + SpeedCurve.outputTime(5, segments: segments), accuracy: 0.000001)
        XCTAssertNotEqual(mapped, 5 + expected / 4, accuracy: 0.01)
    }

    func testProjectThumbnailIdentityTracksVisualEdits() throws {
        let url = URL(fileURLWithPath: "/test/cover.mp4")
        let clip = EditClip(fileName: "cover.mp4", sourceDuration: 10, end: 10)
        let original = try XCTUnwrap(ProjectThumbnailRequest(clip: clip, url: url))
        var rotated = clip; rotated.rotationDegrees = 90
        var cropped = clip; cropped.crop = ClipCrop(x: 0.25, width: 0.5)
        var scaled = AdvancedVisualDraft(clip: clip); scaled.setAdjustmentScale(0.5, at: 0)
        var faded = AdvancedVisualDraft(clip: clip); faded.setAdjustmentOpacity(0.5, at: 0)
        var masked = clip; masked.advancedMask = AdvancedMask(shape: "ellipse")
        for changed in [rotated, cropped, scaled.clip, faded.clip, masked] {
            XCTAssertNotEqual(original, ProjectThumbnailRequest(clip: changed, url: url))
        }
        XCTAssertNotEqual(original, ProjectThumbnailRequest(clip: clip, url: url, canvas: "9:16"))
        XCTAssertEqual(original, ProjectThumbnailRequest(clip: clip, url: url))
        var audioOnly = clip; audioOnly.volume = 0.25
        XCTAssertEqual(original, ProjectThumbnailRequest(clip: audioOnly, url: url))
    }

    func testProjectThumbnailIdentityTracksFirstRetainedSourceFrame() throws {
        let url = URL(fileURLWithPath: "/test/video.mov")
        var clip = EditClip(fileName: "video.mov", sourceDuration: 20, start: 0, end: 20)
        let original = try XCTUnwrap(ProjectThumbnailRequest(clip: clip, url: url))
        clip.start = 5
        let trimmed = try XCTUnwrap(ProjectThumbnailRequest(clip: clip, url: url))
        XCTAssertNotEqual(original, trimmed)
        XCTAssertEqual(trimmed.start, 5)
        clip.id = UUID()
        XCTAssertNotEqual(trimmed, ProjectThumbnailRequest(clip: clip, url: url))
        clip.end = 5
        XCTAssertNil(ProjectThumbnailRequest(clip: clip, url: url))
        var photo = EditClip.photo(fileName: "photo.mp4", duration: 3)
        photo.setTrimEnd(40)
        let photoRequest = try XCTUnwrap(ProjectThumbnailRequest(clip: photo, url: url))
        XCTAssertEqual(photoRequest.start, 0)
        XCTAssertEqual(photoRequest.end, 0)
    }

    @MainActor
    func testCutoutThumbnailRendersMaskBeforeDisplayDownsample() async throws {
        let sourceSize = CGSize(width: 960, height: 540)
        let workingSize = CGSize(width: 768, height: 432)
        let outputSize = CGSize(width: 240, height: 135)
        let context = CIContext(options: [.cacheIntermediates: false])
        let source = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(origin: .zero, size: sourceSize))
        let decoded = try XCTUnwrap(context.createCGImage(source, from: source.extent))
        let url = URL(fileURLWithPath: "/test/cutout.mp4")
        var clip = EditClip(fileName: "cutout.mp4", sourceDuration: 5, end: 5)
        let oldRequest = try XCTUnwrap(ProjectThumbnailRequest(clip: clip, url: url))
        XCTAssertEqual(ProjectThumbnailRenderPolicy.workingEdge(for: clip), 240)
        clip.automaticCutout = "person"
        XCTAssertNotEqual(oldRequest, ProjectThumbnailRequest(clip: clip, url: url))
        XCTAssertEqual(ProjectThumbnailRenderPolicy.workingEdge(for: clip), 768)
        XCTAssertEqual(ProjectThumbnailRenderPolicy.size(sourceSize, edge: 768), workingSize)
        let (transform, cropPlacement) = try CompositionBuilder.mainFrameGeometry(clip: clip, naturalSize: sourceSize,
            preferredTransform: .identity, renderSize: workingSize)
        let plane = FramePlane(track: kCMPersistentTrackID_Invalid, transform: transform, clip: clip, start: 0,
            sourceURL: url, sourceRange: CMTimeRange(start: .zero, duration: CMTime(seconds: 5, preferredTimescale: 600)),
            sourceSize: sourceSize, cropPlacement: cropPlacement)
        // Vision 모델에 의존하지 않는 결정론적 실제 알파 마스크로 커버의 전체 합성 경로를 검증합니다.
        let raster = try await ProjectThumbnailRasterizer.shared.render(decoded, plane: plane, workingSize: workingSize,
            outputSize: outputSize, cutout: { image, mode, quality in
                XCTAssertEqual(mode, "person")
                XCTAssertEqual(quality, .cover)
                XCTAssertEqual(image.extent.width, workingSize.width, accuracy: 0.01)
                let box = image.extent
                let keep = CGRect(x: box.midX - box.width / 4, y: box.minY, width: box.width / 2, height: box.height)
                let mask = CIImage(color: .white).cropped(to: keep).composited(over: CIImage(color: .black).cropped(to: box))
                return AutomaticCutoutRenderer.Outcome(image: AutomaticCutoutRenderer.applyingMask(mask, to: image), status: .applied)
            })
        let result = try XCTUnwrap(raster)
        XCTAssertEqual(result.image.width, 240); XCTAssertEqual(result.image.height, 135)
        XCTAssertTrue(result.cacheable)
        func blue(_ x: CGFloat, _ y: CGFloat) -> UInt8 {
            var rgba = [UInt8](repeating: 0, count: 4)
            rgba.withUnsafeMutableBytes { buffer in
                context.render(CIImage(cgImage: result.image), toBitmap: buffer.baseAddress!, rowBytes: 4,
                    bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            }
            return rgba[2]
        }
        XCTAssertGreaterThan(blue(120, 67), 180)
        XCTAssertLessThan(blue(10, 67), 20)
        XCTAssertLessThan(blue(230, 67), 20)

        let temporaryFailure = try await ProjectThumbnailRasterizer.shared.render(decoded, plane: plane,
            workingSize: workingSize, outputSize: outputSize, cutout: { image, _, _ in
                AutomaticCutoutRenderer.Outcome(image: image, status: .failed)
            })
        XCTAssertFalse(try XCTUnwrap(temporaryFailure).cacheable)
        let noSubject = try await ProjectThumbnailRasterizer.shared.render(decoded, plane: plane,
            workingSize: workingSize, outputSize: outputSize, cutout: { image, _, _ in
                AutomaticCutoutRenderer.Outcome(image: image, status: .noSubject)
            })
        XCTAssertTrue(try XCTUnwrap(noSubject).cacheable)
    }

    func testProjectThumbnailSampleWindowNeverUsesDeletedIntro() throws {
        let clip = EditClip(fileName: "trim.mp4", sourceDuration: 20, start: 5.017, end: 5.06)
        let request = try XCTUnwrap(ProjectThumbnailRequest(clip: clip, url: URL(fileURLWithPath: "/test/trim.mp4")))
        let window = try XCTUnwrap(ProjectThumbnailWindow(request: request, trackStart: 0, trackEnd: 20, frameDuration: 1.0 / 30))
        XCTAssertEqual(window.start, 5.017, accuracy: 0.00001)
        XCTAssertTrue(window.accepts(5.0)) // 시작 경계를 덮는 실제 프레임
        XCTAssertFalse(window.accepts(4.9))
        XCTAssertFalse(window.accepts(5.06))
        XCTAssertTrue(window.candidates.allSatisfy { $0 >= window.start && $0 < window.end })
        let photo = EditClip.photo(fileName: "photo.mp4", duration: 40)
        let photoRequest = try XCTUnwrap(ProjectThumbnailRequest(clip: photo, url: request.url))
        let still = try XCTUnwrap(ProjectThumbnailWindow(request: photoRequest, trackStart: 0.12, trackEnd: 1, frameDuration: 1.0 / 30))
        XCTAssertEqual(still.start, 0.12, accuracy: 0.00001)
        XCTAssertGreaterThan(still.end, still.start)
    }

    @MainActor
    func testProjectThumbnailDecodesTrimmedVideoAndStillCarrier() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func write(_ name: String, color: UIColor) async throws -> URL {
            let url = directory.appendingPathComponent(name)
            let source = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 60)).image { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 80, height: 60))
            }
            _ = try await StillImageMovieWriter.write(imageData: try XCTUnwrap(source.pngData()), to: url, duration: 1)
            return url
        }
        let red = try await write("red.mp4", color: .red)
        let blue = try await write("blue.mp4", color: .blue)
        let composition = AVMutableComposition()
        let destination = try XCTUnwrap(composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        for (index, source) in [red, blue].enumerated() {
            let asset = AVURLAsset(url: source)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            try destination.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 1, preferredTimescale: 600)),
                                            of: track, at: CMTime(seconds: Double(index), preferredTimescale: 600))
        }
        let url = directory.appendingPathComponent("sample.mp4")
        let exporter = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        exporter.outputURL = url; exporter.outputFileType = .mp4
        await withCheckedContinuation { continuation in exporter.exportAsynchronously { continuation.resume() } }
        XCTAssertEqual(exporter.status, .completed)

        func pixel(_ image: UIImage?, x: Double = 0.5, y: Double = 0.5) throws -> [UInt8] {
            let cg = try XCTUnwrap(image?.cgImage)
            let center = try XCTUnwrap(cg.cropping(to: CGRect(x: Int(Double(cg.width) * x), y: Int(Double(cg.height) * y), width: 1, height: 1)))
            var rgba = [UInt8](repeating: 0, count: 4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                context.draw(center, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            XCTAssertTrue(ok)
            return rgba
        }
        // 앞 빨간 장면을 제거하면 다른 색인 남은 파란 장면이 보여야 합니다.
        let video = EditClip(fileName: "sample.mp4", sourceDuration: 2, start: 1.137, end: 1.78)
        let videoRequest = try XCTUnwrap(ProjectThumbnailRequest(clip: video, url: url))
        let videoImage = try await ProjectThumbnailLoader.image(for: videoRequest)
        let videoPixel = try pixel(videoImage)
        XCTAssertGreaterThan(videoPixel[2], 100)
        XCTAssertGreaterThan(videoPixel[2], videoPixel[0])
        // 같은 URL/트림이라도 실제 렌더링 픽셀과 캔버스 방향이 바뀌어야 합니다.
        var rotated = video; rotated.rotationDegrees = 90
        let rotatedImage = try await ProjectThumbnailLoader.image(for: XCTUnwrap(ProjectThumbnailRequest(clip: rotated, url: url)))
        let rotatedCG = try XCTUnwrap(rotatedImage?.cgImage)
        XCTAssertLessThan(rotatedCG.width, rotatedCG.height)

        var faded = AdvancedVisualDraft(clip: video)
        faded.setAdjustmentOpacity(0, at: 0)
        let transparent = try await ProjectThumbnailLoader.image(for: XCTUnwrap(ProjectThumbnailRequest(clip: faded.clip, url: url)))
        XCTAssertLessThan(try pixel(transparent)[2], 20)

        var scaled = AdvancedVisualDraft(clip: video)
        scaled.setAdjustmentScale(0.5, at: 0)
        let small = try await ProjectThumbnailLoader.image(for: XCTUnwrap(ProjectThumbnailRequest(clip: scaled.clip, url: url)))
        XCTAssertGreaterThan(try pixel(small)[2], 100)
        XCTAssertLessThan(try pixel(small, x: 0.05, y: 0.05)[2], 20)

        var masked = video; masked.advancedMask = AdvancedMask(shape: "ellipse")
        let mask = try await ProjectThumbnailLoader.image(for: XCTUnwrap(ProjectThumbnailRequest(clip: masked, url: url)))
        XCTAssertGreaterThan(try pixel(mask)[2], 100)
        XCTAssertLessThan(try pixel(mask, x: 0.05, y: 0.05)[2], 20)

        var cropped = video; cropped.crop = ClipCrop(x: 0.25, width: 0.5)
        let crop = try await ProjectThumbnailLoader.image(for: XCTUnwrap(ProjectThumbnailRequest(clip: cropped, url: url)))
        XCTAssertGreaterThan(try pixel(crop)[2], 100)
        XCTAssertLessThan(try pixel(crop, x: 0.05, y: 0.5)[2], 20)

        let still = EditClip.photo(fileName: "red.mp4", duration: 40)
        let photoRequest = try XCTUnwrap(ProjectThumbnailRequest(clip: still, url: red))
        let photoImage = try await ProjectThumbnailLoader.image(for: photoRequest)
        let photoPixel = try pixel(photoImage)
        XCTAssertGreaterThan(photoPixel[0], 100)
        XCTAssertGreaterThan(photoPixel[0], photoPixel[2])
    }

    @MainActor
    func testLongTextWrapsAndFitsAndWidthCanBeAdjusted() {
        let canvas = CGSize(width: 360, height: 640)
        var item = CanvasOverlay(text: String(repeating: "길고 긴 텍스트를 여러 줄로 보여줍니다. ", count: 5), x: 0.5, y: 0.5)
        let standard = OverlayArtwork.layout(for: item, in: canvas)
        XCTAssertGreaterThan(standard.size.height, min(canvas.width, canvas.height) * 0.16)
        item.textBoxWidth = 0.45
        let narrow = OverlayArtwork.layout(for: item, in: canvas)
        XCTAssertLessThan(narrow.size.width, standard.size.width)
        XCTAssertGreaterThanOrEqual(narrow.size.height, standard.size.height)
        XCTAssertEqual(narrow.fontSize, standard.fontSize)
        XCTAssertLessThanOrEqual(narrow.size.height, canvas.height)
    }

    @MainActor
    func testManualTextBoxHeightExpandsWithoutReducingFont() {
        let canvas = CGSize(width: 360, height: 640)
        var item = CanvasOverlay(text: "짧은 문장", x: 0.5, y: 0.5)
        item.textBoxWidth = 0.55
        item.textBoxHeight = 0.20
        let short = OverlayArtwork.layout(for: item, in: canvas)
        XCTAssertGreaterThanOrEqual(short.size.height, 128)
        item.text = String(repeating: "긴 문장이 여러 줄로 표시됩니다. ", count: 8)
        let long = OverlayArtwork.layout(for: item, in: canvas)
        XCTAssertGreaterThan(long.size.height, short.size.height)
        XCTAssertEqual(long.fontSize, short.fontSize)
        XCTAssertLessThanOrEqual(long.size.height, canvas.height)
    }

    @MainActor
    func testAutoTextBoxGrowsWhenFontSizeIncreases() {
        let canvas = CGSize(width: 360, height: 640)
        var item = CanvasOverlay(text: "FRAME", x: 0.5, y: 0.5)
        let small = OverlayArtwork.layout(for: item, in: canvas)
        var design = item.effectiveTextDesign
        design.fontScale = 2
        item.textDesign = design
        let large = OverlayArtwork.layout(for: item, in: canvas)
        XCTAssertGreaterThan(large.size.width, small.size.width)
        XCTAssertGreaterThan(large.size.height, small.size.height)
        XCTAssertGreaterThan(large.fontSize ?? 0, small.fontSize ?? 0)
    }

    func testFadeEnvelopeLongAndNonlinearCurves() {
        let envelope = AudioFadeEnvelope(incoming: 8, outgoing: 2, duration: 10,
                                         inCurve: .easeIn, outCurve: .smooth)
        XCTAssertEqual(envelope.incoming, 8)
        XCTAssertEqual(envelope.outgoing, 2)
        XCTAssertEqual(envelope.gain(at: 0), 0)
        XCTAssertEqual(envelope.gain(at: 4), 0.25, accuracy: 0.000001)
        XCTAssertEqual(envelope.gain(at: 8), 1)
        XCTAssertEqual(envelope.gain(at: 9), 0.5, accuracy: 0.000001)
        XCTAssertEqual(envelope.gain(at: 10), 0)
    }

    func testTextBoxWidthSurvivesProjectSerialization() throws {
        var item = CanvasOverlay(text: "자막", x: 0.5, y: 0.5)
        item.textBoxWidth = 0.42
        item.textBoxHeight = 0.33
        let decoded = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(decoded.textBoxWidth, 0.42)
        XCTAssertEqual(decoded.textBoxHeight, 0.33)
    }

    @MainActor
    func testTextPreviewRasterUpdatesImmediatelyForFormattingChanges() throws {
        OverlayArtwork.clearLayoutCache()
        let size = CGSize(width: 320, height: 100)
        let fontSize: CGFloat = 30
        let baseline = CanvasOverlay(text: "Edit Aa", x: 0.5, y: 0.5)
        let original = OverlayArtwork.previewImage(for: baseline, size: size, fontSize: fontSize)
        let originalBytes = try XCTUnwrap(original.pngData())

        // 위치 변경은 동일한 이미지 캐시를 재사용합니다.
        var moved = baseline
        moved.x = 0.2
        moved.y = 0.7
        XCTAssertTrue(original === OverlayArtwork.previewImage(for: moved, size: size, fontSize: fontSize))

        let changes: [(inout CanvasOverlay) -> Void] = [
            { $0.style = "paper" },
            { $0.textColor = "FF334F" },
            { $0.fontName = "Menlo" },
            { $0.textAlignment = "left" },
            { $0.text = "Updated" },
            { $0.textBackground = "58A6FF" }
        ]
        for change in changes {
            var edited = baseline
            change(&edited)
            let preview = OverlayArtwork.previewImage(for: edited, size: size, fontSize: fontSize)
            let previewBytes = try XCTUnwrap(preview.pngData())
            XCTAssertNotEqual(previewBytes, originalBytes)
            // 미리보기와 출력은 같은 렌더러를 사용합니다.
            let output = OverlayArtwork.image(for: edited, size: size, fontSize: fontSize)
            XCTAssertEqual(previewBytes, try XCTUnwrap(output.pngData()))
        }
        // 원본으로 되돌렸을 때도 현재 서식이 즉시 표시됩니다.
        XCTAssertEqual(try XCTUnwrap(OverlayArtwork.previewImage(for: baseline, size: size, fontSize: fontSize).pngData()), originalBytes)
    }

    @MainActor
    func testCustomTextBackgroundColorsAndOpacity() throws {
        var item = CanvasOverlay(text: "Sample", x: 0.5, y: 0.5)
        item.textBackground = "58A6FF"
        XCTAssertEqual(OverlayArtwork.normalizedHex(" #58a6ff "), "58A6FF")
        XCTAssertNil(OverlayArtwork.normalizedHex("ZZZZZZ"))
        XCTAssertNil(OverlayArtwork.normalizedHex("123"))
        XCTAssertEqual(OverlayArtwork.hexString(for: OverlayArtwork.textBackgroundColor(for: item)), "58A6FF")
        // 기존 프로젝트의 배경색 불투명도를 보존합니다.
        XCTAssertEqual(OverlayArtwork.textBackgroundColor(for: item).cgColor.alpha, 0.85, accuracy: 0.001)
        let size = CGSize(width: 320, height: 100)
        let original = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: 30).pngData())
        item.textBackgroundOpacity = 0.37
        XCTAssertEqual(OverlayArtwork.textBackgroundColor(for: item).cgColor.alpha, 0.37, accuracy: 0.001)
        let preview = try XCTUnwrap(OverlayArtwork.previewImage(for: item, size: size, fontSize: 30).pngData())
        XCTAssertNotEqual(original, preview)
        XCTAssertEqual(preview, try XCTUnwrap(OverlayArtwork.image(for: item, size: size, fontSize: 30).pngData()))
        item.textBackground = "transparent"
        XCTAssertEqual(OverlayArtwork.textBackgroundColor(for: item).cgColor.alpha, 0, accuracy: 0.001)
        item.textColor = "C9184A"
        XCTAssertEqual(OverlayArtwork.hexString(for: OverlayArtwork.textForegroundColor(for: item)), "C9184A")
    }

    func testNewTextOptionsSerializeAndOlderProjectRemainsReadable() throws {
        var item = CanvasOverlay(text: "Sample", x: 0.5, y: 0.5)
        let legacy = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item))
        XCTAssertNil(legacy.textBackgroundOpacity)
        XCTAssertNil(legacy.animationInDuration)
        XCTAssertNil(legacy.animationOutDuration)
        XCTAssertNil(legacy.animationLoopSpeed)

        item.textBackground = "58A6FF"
        item.textBackgroundOpacity = 0.37
        item.animationIn = "spin"
        item.animationOut = "pop"
        item.animationLoop = "swing"
        item.animationInDuration = 0.7
        item.animationOutDuration = 1.2
        item.animationLoopSpeed = 1.5
        let decoded = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(decoded, item)
        var copy = CanvasOverlay(text: "Other", x: 0.5, y: 0.5)
        copy.applyTextStyle(from: decoded)
        XCTAssertEqual(copy.textBackground, item.textBackground)
        XCTAssertEqual(copy.textBackgroundOpacity, item.textBackgroundOpacity)
        XCTAssertEqual(copy.text, "Other")
    }

    private func components(_ state: OverlayAnimationState) -> [Double] {
        [state.opacity, state.scale, state.x, state.y, state.rotation]
    }

    func testSavedOverlayAnimationKeyframesRoundTrip() throws {
        var item = CanvasOverlay(text: "FRAME", x: 0.5, y: 0.5, visibleFrom: 1, visibleUntil: 4)
        item.animationIn = "fade"
        item.animationOut = "zoom"
        item.refreshAnimationKeyframes(duration: 5)
        let cache = try XCTUnwrap(item.animationKeyframeCache)
        XCTAssertEqual(cache.tracks, item.convertedAnimationTracks(duration: 5))
        XCTAssertTrue(TimelineVisualKeyTimes.overlay(item, projectDuration: 5).contains(1))
        let restored = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(restored.animationKeyframeCache, cache)
        XCTAssertTrue(restored.hasAppliedOverlayAnimation)
        item.animationInDuration = 0.2
        item.refreshAnimationKeyframes(duration: 5)
        XCTAssertNotEqual(item.animationKeyframeCache?.source, cache.source)
        item.animationIn = nil; item.animationOut = nil
        item.refreshAnimationKeyframes(duration: 5)
        XCTAssertNil(item.animationKeyframeCache)
        XCTAssertFalse(item.hasAppliedOverlayAnimation)
    }

    func testQA84ObjectTrackingRecoveryPolicyAndOverlayTransform() {
        let overlay = TrackKind.overlay(UUID()), pip = TrackKind.pip(UUID())
        for target in [overlay, pip] {
            XCTAssertTrue(target.allowsSubjectTrackingOperation(.move))
            XCTAssertFalse(target.allowsSubjectTrackingOperation(.resize(.topLeading)))
            XCTAssertFalse(target.allowsSubjectTrackingOperation(.transform))
        }
        XCTAssertFalse(TrackKind.music.allowsSubjectTrackingOperation(.move))
        let center=CGPoint(x:0.5,y:0.5)
        for size in [0.05,0.13,0.2,0.37,0.8] {
            XCTAssertEqual(ObjectTracker.normalizedRegion(center:center,boxSize:size).width,CGFloat(size),accuracy:0.000001)
        }
        let box = CGRect(x: 0.3, y: 0.4, width: 0.2, height: 0.2)
        XCTAssertTrue(ObjectTrackingRecoveryPolicy.plausible(box.offsetBy(dx: 0.07, dy: 0.05), from: box, elapsed: 0.1))
        XCTAssertFalse(ObjectTrackingRecoveryPolicy.plausible(CGRect(x: 0.95, y: 0.95, width: 0.03, height: 0.03), from: box, elapsed: 0.1))
        XCTAssertTrue(ObjectTrackingRecoveryPolicy.canRecover(lastConfirmed: 95, at: 96))
        XCTAssertFalse(ObjectTrackingRecoveryPolicy.canRecover(lastConfirmed: 95, at: 96.3))
        XCTAssertFalse(ObjectTrackingRecoveryPolicy.canRecover(lastConfirmed: 95, at: 94))
        XCTAssertTrue(ObjectTrackingRecoveryPolicy.complete(lastDecoded: 179.93, lastConfirmed: 179.93, until: 180))
        XCTAssertFalse(ObjectTrackingRecoveryPolicy.complete(lastDecoded: 179.93, lastConfirmed: 179.5, until: 180))
        XCTAssertFalse(ObjectTrackingRecoveryPolicy.complete(lastDecoded: 176, lastConfirmed: 176, until: 180))
        // 20초 경계에서 미확인은 체크포인트로 저장하지 않고 재관측을 기다립니다.
        XCTAssertEqual(ObjectTrackingRecoveryPolicy.checkpointTarget(from: 3.5, to: 180), 23.5)
        XCTAssertEqual(ObjectTrackingRecoveryPolicy.checkpointTarget(from: 175, to: 180), 180)
        XCTAssertTrue(ObjectTrackingRecoveryPolicy.isCheckpointFrame(20.0001, expected: 20))
        XCTAssertFalse(ObjectTrackingRecoveryPolicy.isCheckpointFrame(20.0667, expected: 20))
        XCTAssertFalse(ObjectTrackingRecoveryPolicy.canCheckpoint(time: 20, target: 20, lastConfirmed: 19.9, hasMissing: true, hasPending: false))
        XCTAssertFalse(ObjectTrackingRecoveryPolicy.canCheckpoint(time: 20, target: 20, lastConfirmed: 20, hasMissing: false, hasPending: true))
        XCTAssertTrue(ObjectTrackingRecoveryPolicy.canCheckpoint(time: 20.4, target: 20, lastConfirmed: 20.4, hasMissing: false, hasPending: false))
        // 3분 동안 15Hz의 실제 순차 관측은 구간 전체에서 동일 정책을 사용합니다.
        for n in 1...2700 {
            let time = Double(n) / 15
            XCTAssertTrue(ObjectTrackingRecoveryPolicy.canRecover(lastConfirmed: time - 1.0/15, at: time))
        }
    }

    // 실제 AVAssetReader/Vision 합성 디코딩: 저해상도 3분짜리 움직이는 고유 패턴.
    @MainActor
    func testQA84ThreeMinuteSubjectTrackingSequentialMedia() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("subject.mp4")
        let width = 256, height = 160, sourceFPS: Int32 = 5, duration = 180.0
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]])
        guard writer.canAdd(input) else { throw ObjectTrackingError.unavailable }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ObjectTrackingError.unavailable }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        let context = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        func center(_ time: Double) -> Double { 0.40 + 0.16 * sin(time * .pi / 90) }
        for n in 0..<Int(duration * Double(sourceFPS)) {
            let deadline = ProcessInfo.processInfo.systemUptime + 30
            while !input.isReadyForMoreMediaData {
                try Task.checkCancellation()
                guard writer.status == .writing, ProcessInfo.processInfo.systemUptime < deadline else { throw writer.error ?? ObjectTrackingError.unavailable }
                try await Task.sleep(for: .milliseconds(10))
            }
            let time = Double(n) / Double(sourceFPS)
            let image = renderer.image { ctx in
                UIColor(white: 0.11, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
                let region = CGRect(x: center(time) * Double(width) - 32, y: 60, width: 64, height: 40)
                for row in 0..<5 { for col in 0..<8 {
                    let index = (row * 11 + col * 7 + row * col * 3) % 13
                    UIColor(hue: CGFloat(index) / 13, saturation: 0.90, brightness: index % 3 == 0 ? 0.48 : 0.96, alpha: 1).setFill()
                    ctx.fill(CGRect(x: region.minX + CGFloat(col)*8, y: region.minY + CGFloat(row)*8, width: 8, height: 8))
                }}
            }
            let pool = try XCTUnwrap(adaptor.pixelBufferPool)
            var buffer: CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer), kCVReturnSuccess)
            let pixel = try XCTUnwrap(buffer)
            context.render(CIImage(cgImage: try XCTUnwrap(image.cgImage)), to: pixel)
            guard adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(n), timescale: sourceFPS)) else {
                throw writer.error ?? ObjectTrackingError.unavailable
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: duration, preferredTimescale: 600))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let video = AVMutableVideoComposition()
        video.renderSize = CGSize(width: width, height: height)
        video.frameDuration = CMTime(value: 1, timescale: 30)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: duration, preferredTimescale: 600))
        instruction.layerInstructions = [AVMutableVideoCompositionLayerInstruction(assetTrack: track)]
        video.instructions = [instruction]
        var progress = 0.0
        let points = try await ObjectTracker.analyze(asset: asset, videoComposition: video, from: 0, to: duration,
            center: CGPoint(x: center(0), y: 0.5), boxSize: 0.25) { value in
                XCTAssertGreaterThanOrEqual(value, progress)
                progress = value
            }
        XCTAssertEqual(progress, 1)
        XCTAssertGreaterThan(points.count, 800)
        XCTAssertEqual(points.first?.time, 0)
        XCTAssertEqual(try XCTUnwrap(points.last).time, duration)
        XCTAssertTrue(zip(points, points.dropFirst()).allSatisfy { $0.1.time > $0.0.time && $0.1.time - $0.0.time <= ObjectTrackingRecoveryPolicy.maxRecoveryGap + 0.000001 })
        // 재시드 경계에서 위치가 초기점으로 되돌아가거나 키가 중복되지 않습니다.
        for boundary in stride(from: 20.0, to: duration, by: 20.0) {
            let before = MotionPoint.position(points, at: boundary - 0.1, fallback: .zero)
            let after = MotionPoint.position(points, at: boundary + 0.1, fallback: .zero)
            XCTAssertLessThan(hypot(after.x - before.x, after.y - before.y), 0.08)
        }
        for time in [30.0, 90.0, 150.0] {
            let point = MotionPoint.position(points, at: time, fallback: .zero)
            XCTAssertEqual(Double(point.x), center(time), accuracy: 0.10)
            XCTAssertEqual(point.y, 0.5, accuracy: 0.10)
        }
        XCTAssertEqual(video.frameDuration, CMTime(value: 1, timescale: 30))
        let cancelled = Task {
            try await ObjectTracker.analyze(asset: asset, videoComposition: video, from: 0, to: duration,
                center: CGPoint(x: center(0), y: 0.5), boxSize: 0.25) { _ in }
        }
        cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("Cancelled tracking published a result") }
        catch is CancellationError {}
    }

    func testQA79StickerTrackingUsesSharedPipelineAndRestoresKeys() throws {
        for gif in [false, true] {
            var sticker = CanvasOverlay(text: nil, x: 0.5, y: 0.5, visibleFrom: 1, visibleUntil: 8)
            sticker.shape = gif ? nil : "arrow"
            sticker.gifFile = gif ? "sticker.gif" : nil
            sticker.animationIn = "pop"
            sticker.stickerFlipX = true
            var tracks = sticker.visualTracks
            let before = MotionPoint(time: 1, x: 0.2, y: 0.3)
            let prior = MotionPoint(time: 3, x: 0.4, y: 0.5)
            let after = MotionPoint(time: 9, x: 0.8, y: 0.9)
            tracks.position = [before, prior, after]
            tracks.scale = [MotionPoint(time: 4, x: 1.2, y: 0)]
            tracks.rotation = [MotionPoint(time: 5, x: 12, y: 0)]
            tracks.opacity = [MotionPoint(time: 6, x: 0.5, y: 0)]
            if gif {
                tracks[.positionX] = [MotionPoint(time: 3, x: 0.4, y: 0)]
                tracks[.positionY] = [MotionPoint(time: 3, x: 0.5, y: 0)]
            }
            sticker.visualTracks = tracks
            sticker.refreshAnimationKeyframes(duration: 10)
            let original = sticker
            XCTAssertNil(sticker.subjectTrackingRange(at: 0, duration: 10))
            XCTAssertNil(sticker.subjectTrackingRange(at: 7.99, duration: 10))
            XCTAssertNil(sticker.subjectTrackingRange(at: 8, duration: 10))
            sticker.locked = true
            XCTAssertNil(sticker.subjectTrackingRange(at: 2, duration: 10))
            sticker = original
            sticker.hidden = true
            XCTAssertNil(sticker.subjectTrackingRange(at: 2, duration: 10))
            sticker = original

            let range = try XCTUnwrap(sticker.subjectTrackingRange(at: 2, duration: 10))
            XCTAssertEqual(range, 2...8)
            let positions = [MotionPoint(time: 2, x: 0.4, y: 0.5), MotionPoint(time: 3, x: 0.6, y: 0.7)]
            sticker.applySubjectTracking([], range: range, duration: 10)
            XCTAssertEqual(sticker, original)
            sticker.applySubjectTracking(positions, range: range, duration: 10)
            XCTAssertTrue(sticker.subjectTrackingApplied)
            XCTAssertEqual(sticker.motionValue(at: 3).position.x, 0.6, accuracy: 0.000001)
            XCTAssertEqual(sticker.motionValue(at: 3).position.y, 0.7, accuracy: 0.000001)
            XCTAssertEqual(sticker.visualTracks.scale, tracks.scale)
            XCTAssertEqual(sticker.visualTracks.rotation, tracks.rotation)
            XCTAssertEqual(sticker.visualTracks.opacity, tracks.opacity)
            XCTAssertEqual(sticker.gifFile, original.gifFile)
            XCTAssertEqual(sticker.animationIn, original.animationIn)
            XCTAssertEqual(sticker.stickerFlipX, original.stickerFlipX)
            var restored = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(sticker))
            XCTAssertEqual(restored, sticker)
            XCTAssertTrue(restored.subjectTrackingApplied)
            // 재추적은 기존 생성 키를 먼저 걷고 최초 수동 키의 복원 정보를 유지한다.
            restored.applySubjectTracking([MotionPoint(time: 2, x: 0.7, y: 0.8)], range: range, duration: 10)
            XCTAssertTrue(restored.subjectTrackingApplied)
            restored.clearSubjectTracking(duration: 10)
            XCTAssertEqual(restored, original)
            XCTAssertFalse(restored.subjectTrackingApplied)
        }
    }

    func testTrackingRemovalPreservesManualKeys() {
        var item = CanvasOverlay(text: "FRAME", x: 0.5, y: 0.5, visibleFrom: 0, visibleUntil: 7)
        let prior = MotionPoint(time: 2, x: 0.1, y: 0.2)
        let outside = MotionPoint(time: 6, x: 0.3, y: 0.4)
        item.motion = [prior, outside]
        let tracked = [MotionPoint(time: 1, x: 0.5, y: 0.5), MotionPoint(time: 2, x: 0.6, y: 0.6)]
        item.applySubjectTracking(tracked, range: 1...4, duration: 7)
        XCTAssertTrue(item.subjectTrackingApplied)
        XCTAssertTrue(item.motion?.contains(tracked[0]) == true)
        let manual = MotionPoint(time: 3, x: 0.25, y: 0.8)
        item.motion?.append(manual)
        item.clearSubjectTracking(duration: 7)
        XCTAssertNil(item.subjectTracking)
        XCTAssertFalse(item.subjectTrackingApplied)
        XCTAssertEqual(item.motion, [prior, manual, outside])
    }

    func testAnimatedCoverUsesVisibleTime() {
        var clip = EditClip(fileName: "clip.mov", sourceDuration: 10, start: 2, end: 8)
        XCTAssertEqual(ProjectThumbnailRenderPolicy.coverLocalTime(for: clip), 0)
        clip.fadeIn = true
        XCTAssertGreaterThan(ProjectThumbnailRenderPolicy.coverLocalTime(for: clip), 0)
        clip.fadeIn = false
        var tracks = VisualMotionTracks()
        tracks.opacity = [MotionPoint(time: 2, x: 0, y: 0), MotionPoint(time: 3, x: 1, y: 0)]
        clip.mainMotion = tracks
        let time = ProjectThumbnailRenderPolicy.coverLocalTime(for: clip)
        XCTAssertGreaterThan(time, 0)
        XCTAssertLessThan(time, clip.duration)
        XCTAssertGreaterThanOrEqual(clip.visualMotion(at: time).opacity, 0.85)
        tracks.opacity = [MotionPoint(time: 2, x: 0.5, y: 0), MotionPoint(time: 8, x: 0.5, y: 0)]
        clip.mainMotion = tracks
        XCTAssertEqual(ProjectThumbnailRenderPolicy.coverLocalTime(for: clip), 0)
    }

    func testOverlayAnimationConversionMatchesRenderedPoseAndPreservesUnrelatedKeys() throws {
        var item = CanvasOverlay(text: "FRAME", x: 0.5, y: 0.6, visibleFrom: 2, visibleUntil: 8)
        item.scale = 0.4
        item.animationIn = "pop"; item.animationOut = "fade"; item.animationLoop = "wiggle"
        item.motion = [MotionPoint(time: 1, x: 0.4, y: 0.6),
                       MotionPoint(time: 3, x: 0.5, y: 0.6, easing: "easeInOut"),
                       MotionPoint(time: 6, x: 0.7, y: 0.4),
                       MotionPoint(time: 9, x: 0.8, y: 0.4)]
        var sourceTracks = item.visualTracks
        sourceTracks[.textFillOpacity] = [MotionPoint(time: 3, x: 0.4, y: 0)]
        item.visualTracks = sourceTracks
        let converted = try XCTUnwrap(item.convertedAnimationTracks(duration: 10))
        XCTAssertEqual(converted[.textFillOpacity], sourceTracks[.textFillOpacity])
        XCTAssertTrue(converted.position?.contains(item.motion![0]) == true)
        XCTAssertTrue(converted.position?.contains(item.motion![3]) == true)
        XCTAssertTrue(converted.position?.contains { $0.time == 3 } == true)
        XCTAssertTrue(converted.times(in: 2...8).contains(2))
        XCTAssertTrue(converted.times(in: 2...8).contains(8))
        var project = EditProject(name: "Animation", clips: [EditClip(fileName: "clip.mov", sourceDuration: 10, end: 10)])
        project.overlays = [item]
        var draft = VisualMotionDraft(target: .overlay(item.id), label: "Text", timelineStart: 2, duration: 6,
            origin: 2, rate: 1, fallback: item.motionValue(at: 2), tracks: sourceTracks, storageEnd: 8)
        draft.tracks = converted; draft.convertsOverlayAnimation = true; draft.extendsOverlayScale = true
        let baked = try XCTUnwrap(draft.applying(to: project).canvasOverlays.first)
        XCTAssertNil(baked.animationIn); XCTAssertNil(baked.animationOut); XCTAssertNil(baked.animationLoop)
        XCTAssertEqual(baked.convertedAnimationTracks(duration: 10), nil)
        XCTAssertEqual(project.canvasOverlays.first, item) // 원본은 취소 시 유지
        for frame in 0...360 {
            let time = 2 + Double(frame) / 60
            let before = item.motionValue(at: time)
            let effect = OverlayAnimationState.value(for: item, time: time, duration: 10)
            let after = baked.motionValue(at: time)
            XCTAssertEqual(after.position.x, before.position.x + effect.x, accuracy: 0.001)
            XCTAssertEqual(after.position.y, before.position.y + effect.y, accuracy: 0.001)
            XCTAssertEqual(after.scale, before.scale * effect.scale, accuracy: 0.004)
            XCTAssertEqual(after.rotation, before.rotation + effect.rotation, accuracy: 0.3)
            XCTAssertEqual(after.opacity, before.opacity * effect.opacity, accuracy: 0.004)
        }
        let roundTrip = try JSONDecoder.projectDecoder.decode(CanvasOverlay.self, from: JSONEncoder.projectEncoder.encode(baked))
        XCTAssertEqual(roundTrip, baked)
    }

    func testOverlayAnimationConversionKeepsSplitPhaseAndUnwrappedRotation() throws {
        var item = CanvasOverlay(text: "FRAME", x: 0.5, y: 0.5, visibleFrom: 5, visibleUntil: 9)
        item.animationReference = OverlayAnimationReference(start: 0, end: 30)
        item.animationLoop = "rotate"; item.animationLoopSpeed = 2
        let tracks = try XCTUnwrap(item.convertedAnimationTracks(duration: 30))
        XCTAssertEqual(tracks.rotation?.first?.time, 5)
        XCTAssertEqual(tracks.rotation?.last?.time, 9)
        for frame in 0...240 {
            let time = 5 + Double(frame) / 60
            let expected = OverlayAnimationState.value(for: item, time: time, duration: 30).rotation
            let actual = tracks.value(at: time, fallback: VisualMotionValue()).rotation
            XCTAssertEqual(cos(actual * .pi / 180), cos(expected * .pi / 180), accuracy: 0.004)
            XCTAssertEqual(sin(actual * .pi / 180), sin(expected * .pi / 180), accuracy: 0.004)
        }
        item.animationLoop = "shake"; item.visibleFrom = 0; item.visibleUntil = 1800
        item.animationReference = nil
        XCTAssertNil(item.convertedAnimationTracks(duration: 1800))
        XCTAssertEqual(item.animationLoop, "shake")
    }

    func testDenseAnimationMarkersCoalesceOnlyAtDisplayScale() {
        let times = (0...1000).map { Double($0) / 100 }
        let displayed = TimelineVisualKeyTimes.displayMarkers(times, pointsPerSecond: 20, preferred: [4.25])
        XCTAssertLessThan(displayed.count, 100)
        XCTAssertTrue(displayed.contains(4.25))
        XCTAssertTrue(displayed.allSatisfy { times.contains($0) })
        XCTAssertEqual(TimelineVisualKeyTimes.displayMarkers(times, pointsPerSecond: 1000, preferred: []), times)
        XCTAssertEqual(TimelineVisualKeyTimes.markers(in: times, range: 0...10).count, 1001)
    }

    func testOverlayTransformResetKeepsOtherChannelsAndStickerPosition() {
        var item = CanvasOverlay(text: nil, x: 0.2, y: 0.7)
        var tracks = VisualMotionTracks()
        tracks[.position] = [MotionPoint(time: 0, x: 0.3, y: 0.7)]
        tracks[.scale] = [MotionPoint(time: 0, x: 0.1, y: 0)]
        tracks[.anchorX] = [MotionPoint(time: 0, x: 0.6, y: 0)]
        item.visualTracks = tracks; item.extendedMotionScale = true
        item.resetOverlayTransform(includePosition: false)
        XCTAssertEqual(item.visualTracks.position, tracks.position)
        XCTAssertEqual(item.visualTracks[.anchorX], tracks[.anchorX])
        XCTAssertNil(item.scaleMotion)
        XCTAssertNil(item.extendedMotionScale)
        item.resetOverlayTransform(includePosition: true)
        XCTAssertNil(item.motion)
        XCTAssertEqual(item.x, 0.5); XCTAssertEqual(item.y, 0.5)
    }

    func testNewAnimationsAndTiming() {
        var item = CanvasOverlay(text: "Sample", x: 0.5, y: 0.5)
        item.visibleFrom = 1
        item.visibleUntil = 5
        item.animationInDuration = 1
        item.animationOutDuration = 1
        let neutral = components(OverlayAnimationState())
        for effect in ["zoomFade", "shrink", "pop", "spin", "tilt", "bounceIn", "diagonalUp", "diagonalDown"] {
            item.animationIn = effect
            item.animationOut = effect
            for time in [1.125, 4.875] {
                let values = components(OverlayAnimationState.value(for: item, time: time, duration: 6))
                XCTAssertTrue(values.allSatisfy { $0.isFinite }, effect)
                XCTAssertNotEqual(values, neutral, effect)
            }
            let midpoint = components(OverlayAnimationState.value(for: item, time: 3, duration: 6))
            for (actual, expected) in zip(midpoint, neutral) {
                XCTAssertEqual(actual, expected, accuracy: 0.00001, effect)
            }
        }
        item.animationIn = nil
        item.animationOut = nil
        for effect in ["shake", "swing", "bounce", "breathe", "drift", "rotate", "heartbeat", "wiggle"] {
            item.animationLoop = effect
            let values = components(OverlayAnimationState.value(for: item, time: 1.18, duration: 6))
            XCTAssertTrue(values.allSatisfy { $0.isFinite }, effect)
            XCTAssertNotEqual(values, neutral, effect)
        }
        item.animationIn = "spin"
        item.animationOut = "pop"
        item.animationLoop = "rotate"
        let isolated = OverlayAnimationState.preview(for: item, elapsed: 0.18, duration: 6, part: .entrance)
        item.animationOut = nil
        item.animationLoop = nil
        XCTAssertEqual(components(isolated), components(OverlayAnimationState.preview(for: item, elapsed: 0.18, duration: 6, part: .entrance)))
        item.visibleUntil = 1.2
        item.animationInDuration = 2
        XCTAssertEqual(OverlayAnimationState.span(for: item, duration: 6, entering: true), 0.1, accuracy: 0.00001)
    }

    func testBounceEntranceLandsAndReboundsWithDecreasingHeight() {
        var item = CanvasOverlay(text: "Bounce", x: 0.5, y: 0.5)
        item.visibleFrom = 1
        item.visibleUntil = 5
        item.animationIn = "bounceIn"
        item.animationInDuration = 1
        func state(_ progress: Double) -> OverlayAnimationState {
            OverlayAnimationState.value(for: item, time: 1 + progress, duration: 6)
        }

        XCTAssertEqual(state(0).y, -0.18, accuracy: 0.000001)
        XCTAssertEqual(state(1 / 2.75).y, 0, accuracy: 0.000001)
        XCTAssertEqual(state(1.5 / 2.75).y, -0.045, accuracy: 0.000001)
        XCTAssertEqual(state(2.25 / 2.75).y, -0.01125, accuracy: 0.000001)
        XCTAssertEqual(state(1).y, 0, accuracy: 0.000001)
        XCTAssertEqual(state(1).opacity, 1, accuracy: 0.000001)

        for step in 0...1000 {
            let progress = Double(step) / 1000
            let value = state(progress)
            XCTAssertTrue((-0.180001...0.000001).contains(value.y))
            XCTAssertTrue((0...1).contains(value.opacity))
        }

        let entrance = item
        item.animationIn = nil
        item.animationOut = "bounceIn"
        item.animationOutDuration = 1
        // 퇴장에서는 같은 궤적을 역재생합니다.
        for step in 0...100 {
            let progress = Double(step) / 100
            let entered = OverlayAnimationState.value(for: entrance, time: 1 + progress, duration: 6)
            let exited = OverlayAnimationState.value(for: item, time: 5 - progress, duration: 6)
            XCTAssertEqual(entered.y, exited.y, accuracy: 0.000001)
            XCTAssertEqual(entered.opacity, exited.opacity, accuracy: 0.000001)
        }
    }

    func testLoopEffectsHaveSeamlessCyclesAndDistinctMotion() {
        var item = CanvasOverlay(text: "Loop", x: 0.5, y: 0.5)
        item.visibleFrom = 1
        item.visibleUntil = 9

        func state(_ time: Double) -> OverlayAnimationState {
            OverlayAnimationState.value(for: item, time: 1 + time, duration: 10)
        }
        let neutral = components(OverlayAnimationState())
        for effect in ["pulse", "blink", "breathe", "heartbeat", "bounce"] {
            item.animationLoop = effect
            let period = effect == "breathe" ? 2.0 : 1.0
            for time in [0.0, period, period * 2] {
                for (actual, expected) in zip(components(state(time)), neutral) {
                    XCTAssertEqual(actual, expected, accuracy: 0.000001, effect)
                }
            }
            XCTAssertNotEqual(components(state(0.18)), neutral, effect)
        }

        item.animationLoop = "pulse"
        XCTAssertEqual(state(0.5).scale, 1.12, accuracy: 0.000001)
        item.animationLoop = "blink"
        XCTAssertEqual(state(0.5).opacity, 0.15, accuracy: 0.000001)
        item.animationLoop = "breathe"
        XCTAssertEqual(state(1).scale, 1.08, accuracy: 0.000001)
        item.animationLoop = "heartbeat"
        XCTAssertEqual(state(0.12).scale, 1.16, accuracy: 0.000001)
        XCTAssertEqual(state(0.38).scale, 1.10, accuracy: 0.000001)
        XCTAssertEqual(state(0.7).scale, 1, accuracy: 0.000001)
        item.animationLoop = "bounce"
        XCTAssertEqual(state(0.34).y, -0.065, accuracy: 0.000001)
        XCTAssertEqual(state(0.85).y, 0, accuracy: 0.000001)
        item.animationLoopSpeed = 2
        XCTAssertEqual(state(0.17).y, -0.065, accuracy: 0.000001)
    }

    func testBounceAndLoopPreviewUseSameAnimationStateAsComposition() {
        var item = CanvasOverlay(text: "Preview", x: 0.5, y: 0.5)
        item.visibleFrom = 1
        item.visibleUntil = 5
        item.animationInDuration = 1
        item.animationIn = "bounceIn"
        XCTAssertEqual(
            components(OverlayAnimationState.preview(for: item, elapsed: 0.25, duration: 6, part: .entrance)),
            components(OverlayAnimationState.value(for: item, time: 1.25, duration: 6))
        )
        item.animationIn = nil
        for effect in ["pulse", "blink", "breathe", "heartbeat", "bounce"] {
            item.animationLoop = effect
            XCTAssertEqual(
                components(OverlayAnimationState.preview(for: item, elapsed: 0.25, duration: 6, part: .loop)),
                components(OverlayAnimationState.value(for: item, time: 1.25, duration: 6))
            )
        }
    }

    func testSpeedCurveMapsTrimmedSourceToContinuousOutput() {
        let curve = SpeedCurve(rates:[0.5,1,3,1,0.5])
        let segments = curve.segments(from:2,to:12)
        XCTAssertEqual(segments.count,80)
        XCTAssertEqual(segments.first?.sourceStart,2)
        XCTAssertEqual(segments.last?.sourceEnd,12)
        XCTAssertEqual(curve.rate(at:0.5),3,accuracy:0.000001)
        for (a,b) in zip(segments,segments.dropFirst()) {
            XCTAssertEqual(a.sourceEnd,b.sourceStart,accuracy:0.000001)
            XCTAssertEqual(a.outputStart+a.length,b.outputStart,accuracy:0.000001)
        }
        XCTAssertEqual(SpeedCurve.outputTime(2,segments:segments),0,accuracy:0.000001)
        XCTAssertEqual(SpeedCurve.outputTime(12,segments:segments),curve.duration(from:2,to:12),accuracy:0.000001)
        XCTAssertEqual(SpeedCurve(rates:[2,2,2,2,2]).duration(from:2,to:12),5,accuracy:0.000001)
    }

    func testAdvancedRetimeAndFreezePreserveTimelineIdentityAndShiftUnlockedTracks() {
        let clip = EditClip(fileName:"original.mp4",sourceDuration:8,start:2,end:6)
        let other = EditClip(fileName:"other.mp4",sourceDuration:3,end:3)
        var project = EditProject(name:"advanced",clips:[clip,other],
            cues:[AudioCue(file:"sound.m4a",label:"sound",start:4.5)])
        let updated = DerivedClipEdit.retimed(clip,file:"new.mp4",duration:2,type:.curve,
                                             timeMap:{ ($0-2)/2 })
        XCTAssertTrue(project.replaceRetime(original:clip,updated:updated))
        XCTAssertEqual(project.clips.map(\.id),[clip.id,other.id])
        XCTAssertEqual(project.duration,5,accuracy:0.000001)
        XCTAssertEqual(project.cues?.first?.start,2.5)
        XCTAssertFalse(project.replaceRetime(original:clip,updated:updated))
        let frozen = DerivedClipEdit.freeze(updated,file:"still.mp4",seconds:1,duration:2)
        XCTAssertTrue(project.insertFreeze(original:updated,frozen:frozen,at:1))
        XCTAssertEqual(project.clips.map(\.fileName),["new.mp4","still.mp4","new.mp4","other.mp4"])
        XCTAssertEqual(project.clips[0].end,1,accuracy:0.000001)
        XCTAssertEqual(project.clips[2].start,1,accuracy:0.000001)
        XCTAssertTrue(project.clips[1].originalAudioDetached == true)
        XCTAssertEqual(project.duration,7,accuracy:0.000001)
        XCTAssertEqual(project.cues?.first?.start,4.5)
    }

    func testAdvancedVisualSettingsRoundTripAndCancelDoesNotChangeProject() throws {
        let clip = EditClip(fileName:"source.mp4",sourceDuration:3,end:3)
        let project = EditProject(name:"visual",clips:[clip])
        var draft = AdvancedVisualDraft(clip:clip)
        draft.mask = AdvancedMask(shape:"star",scale:0.8,feather:0.07)
        draft.chroma = AdvancedChroma(red:0,green:0,blue:1)
        draft.clip.automaticCutout = "person"
        draft.animate(.zoomIn,seconds:0.8)
        XCTAssertTrue(draft.hasChanges)
        XCTAssertNil(project.clips[0].advancedMask)
        let result = draft.applying(to:project)
        let decoded = try JSONDecoder().decode(EditClip.self,from:JSONEncoder().encode(result.clips[0]))
        XCTAssertEqual(decoded,result.clips[0])
        XCTAssertNotNil(decoded.mainMotion)
        XCTAssertEqual(decoded.advancedMask?.shape,"star")
        XCTAssertEqual(decoded.automaticCutout,"person")
        XCTAssertLessThan(decoded.advancedChroma?.alphaAndColor(red:0,green:0,blue:1).3 ?? 1,0.001)
        draft.disableChroma()
        draft.mask = AdvancedMask(shape:"none")
        XCTAssertNil(draft.clip.advancedMask)
        XCTAssertNil(draft.clip.advancedChroma)
        XCTAssertEqual(AdvancedBlendMode.options.count,16)
    }

    func testAdvancedChromaKeepsNonKeyColorsAndCubeHasExpectedSize() {
        let chroma = AdvancedChroma()
        XCTAssertEqual(chroma.alphaAndColor(red:0,green:0.55,blue:0).3,0,accuracy:0.001)
        XCTAssertEqual(chroma.alphaAndColor(red:1,green:0,blue:0).3,1,accuracy:0.001)
        XCTAssertEqual(chroma.alphaAndColor(red:0,green:0,blue:0).3,1,accuracy:0.001)
        XCTAssertEqual(chroma.cube().count,32*32*32*4*MemoryLayout<Float>.size)
        let black = AdvancedChroma(red:0,green:0,blue:0)
        XCTAssertEqual(black.alphaAndColor(red:0,green:0,blue:0).3,0,accuracy:0.001)
        XCTAssertEqual(black.alphaAndColor(red:1,green:1,blue:1).3,1,accuracy:0.001)
    }

    func testBottomToolOffsetRestoresGlobalAndTrackScopesIndependentlyBySession() {
        let memory = EditorBrowseMemory()
        let viewCopy = memory
        let global = EditorBrowseMemory.globalToolScope
        let track = EditorBrowseMemory.trackToolScope("main", id: UUID())
        XCTAssertNotEqual(global, track)
        XCTAssertEqual(memory.toolOffset(for: global), 0)
        memory.rememberToolOffset(137.5, for: global)
        memory.rememberToolOffset(284.25, for: track)
        XCTAssertEqual(viewCopy.toolOffset(for: global), 137.5)
        XCTAssertEqual(viewCopy.toolOffset(for: track), 284.25)
        memory.rememberToolOffset(.nan, for: global)
        memory.rememberToolOffset(-4, for: global)
        XCTAssertEqual(memory.toolOffset(for: global), 137.5)
        XCTAssertEqual(EditorBrowseMemory.clampedToolOffset(137.5, maximum: 90), 90)
        XCTAssertEqual(EditorBrowseMemory.clampedToolOffset(137.5, maximum: -10), 0)
        XCTAssertEqual(EditorBrowseMemory.clampedToolOffset(.infinity, maximum: 90), 0)
        XCTAssertEqual(EditorBrowseMemory().toolOffset(for: global), 0)
        memory.forgetToolOffset(for: track)
        XCTAssertEqual(viewCopy.toolOffset(for: global), 137.5)
        memory.rememberToolOffset(0, for: global)
        XCTAssertEqual(viewCopy.toolOffset(for: global), 0)
        memory.rememberToolOffset(20, for: global)
        memory.rememberToolOffset(30, for: track)
        memory.clearToolOffsets()
        XCTAssertEqual(viewCopy.toolOffset(for: global), 0)
        XCTAssertEqual(viewCopy.toolOffset(for: track), 0)
    }

    func testBrowseMemoryIsolatedByPageCategorySearchAndSession() {
        let memory = EditorBrowseMemory()
        let effects = EditorBrowseKey(page: "effect.list", category: "빛", search: "")
        let searched = EditorBrowseKey(page: "effect.list", category: "search", search: "빛")
        let music = EditorBrowseKey(page: "audio:음악", category: "전체")
        let sound = EditorBrowseKey(page: "audio:효과음", category: "전체")
        memory.remember("e-17", for: effects)
        memory.remember("e-42", for: searched)
        memory.remember("music-3", for: music)
        memory.remember("sfx-19", for: sound)
        // 목록이 사라질 때 들어오는 nil, 더 이상 존재하지 않는 항목은 이전 상태를 덮지 않습니다.
        memory.remember(nil, for: effects)
        memory.remember("invalid", for: effects, validIDs: ["e-17"])
        XCTAssertEqual(memory.anchor(for: effects), "e-17")
        XCTAssertEqual(memory.anchor(for: searched), "e-42")
        XCTAssertEqual(memory.anchor(for: music), "music-3")
        XCTAssertEqual(memory.anchor(for: sound), "sfx-19")
        XCTAssertNil(memory.anchor(for: effects, validIDs: ["other"]))
        XCTAssertNil(EditorBrowseMemory().anchor(for: effects))
    }

    func testBrowseMemoryKeepsAudioFiltersSeparateAndBoundsAnchors() {
        var memory = EditorBrowseMemory()
        memory.audio["음악"] = EditorBrowseFilter(category: "여행", query: "walking")
        memory.audio["효과음"] = EditorBrowseFilter(category: "전환", query: "whoosh")
        memory.audio["즐겨찾기:최근 사용"] = EditorBrowseFilter(category: "전체", query: "wind")
        XCTAssertEqual(memory.audioFilter(for: "음악").query, "walking")
        XCTAssertEqual(memory.audioFilter(for: "효과음").category, "전환")
        XCTAssertEqual(memory.audioFilter(for: "즐겨찾기:즐겨찾기").query, "")
        XCTAssertEqual(memory.audioFilter(for: "즐겨찾기:최근 사용").query, "wind")
        for i in 0...EditorBrowseMemory.maxContexts {
            memory.remember("item", for: EditorBrowseKey(page: "effect.list", search: String(i)))
        }
        XCTAssertNil(memory.anchor(for: EditorBrowseKey(page: "effect.list", search: "0")))
        XCTAssertEqual(memory.anchor(for: EditorBrowseKey(page: "effect.list", search: String(EditorBrowseMemory.maxContexts))), "item")
    }

    func testReturningToEffectBrowserReplacesInsteadOfDuplicating() {
        // 일반 목록 토글과 명시적인 종류 변경을 별도로 검증합니다.
        let source = EditClip(fileName: "toggle.mov", sourceDuration: 8, end: 8)
        var toggled = VideoEffectDraft(clip: source)
        guard let blur = toggled.toggleCatalogEffect("blur") else {
            return XCTFail("Expected blur to be added")
        }
        toggled.set(.intensity, value: 0.65, id: blur)
        toggled.set(.start, value: 2, id: blur)
        guard let glow = toggled.toggleCatalogEffect("glow") else {
            return XCTFail("Expected glow to be added")
        }
        XCTAssertEqual(toggled.effects.map(\.kind), ["blur", "glow"])
        XCTAssertEqual(toggled.effect(blur)?.intensity, 0.65)
        XCTAssertEqual(toggled.effect(blur)?.start, 2)
        XCTAssertNil(toggled.toggleCatalogEffect("glow"))
        XCTAssertNil(toggled.effect(glow))
        XCTAssertEqual(toggled.effects.map(\.id), [blur])
        XCTAssertEqual(toggled.renderedClip().allEffects.map(\.kind), ["blur"])
        XCTAssertTrue(source.allEffects.isEmpty)
        XCTAssertNil(toggled.toggleCatalogEffect("blur"))
        XCTAssertTrue(toggled.effects.isEmpty)
        XCTAssertFalse(toggled.hasChanges)
        // 예전 프로젝트의 동일 종류 효과도 목록에서 일관되게 해제됩니다.
        _ = toggled.choose("shake")
        _ = toggled.choose("shake")
        XCTAssertNil(toggled.toggleCatalogEffect("shake"))
        XCTAssertTrue(toggled.effects.isEmpty)
        var group = VideoEffectDraft(clip: source, compoundGroup: UUID(), compoundDuration: 8)
        _ = group.toggleCatalogEffect("blur")
        _ = group.toggleCatalogEffect("glow")
        XCTAssertEqual(group.effects.map(\.kind), ["glow"])
        XCTAssertNil(group.toggleCatalogEffect("glow"))
        XCTAssertTrue(group.effects.isEmpty)

        let clip = EditClip(fileName: "video.mov", sourceDuration: 10, end: 10)
        var draft = VideoEffectDraft(clip: clip)
        let first = draft.choose("blur")
        draft.set(.intensity, value: 0.65, id: first)
        draft.set(.start, value: 2, id: first)
        let returned = EditorBrowseMemory.validEffectSelection(selected: first, browsing: nil, available: draft.effects.map(\.id))
        XCTAssertEqual(returned, first)
        XCTAssertEqual(draft.choose("glow", replacing: returned), first)
        XCTAssertEqual(draft.effects.count, 1)
        XCTAssertEqual(draft.effect(first)?.intensity, 0.65)
        XCTAssertEqual(draft.effect(first)?.start, 2)
        XCTAssertEqual(EditorBrowseMemory.validEffectSelection(selected: UUID(), browsing: first, available: [first]), first)
        XCTAssertNil(EditorBrowseMemory.validEffectSelection(selected: first, browsing: nil, available: []))
        let added = draft.choose("glow")
        XCTAssertNotEqual(added, first)
        XCTAssertEqual(draft.effects.count, 2)
    }

    func testMainClipToolNavigationReturnsToImmediateParent() {
        XCTAssertNil(MainClipTool.actions.parent)
        XCTAssertEqual(MainClipTool.more.parent, .actions)
        XCTAssertEqual(MainClipTool.speed.parent, .actions)
        XCTAssertEqual(MainClipTool.rotation.parent, .actions)
    }

    func testProjectTemplateSelectionAndSafeBasicReset() throws {
        var first = EditClip(fileName: "original.mov", sourceDuration: 8, end: 8)
        first.tintFilter = "warm"; first.visualEffect = "invert"; first.volume = 0.4
        let second = EditClip(fileName: "second.mov", sourceDuration: 4, end: 4)
        let text = CanvasOverlay(text: "Keep me", x: 0.5, y: 0.5)
        let cue = AudioCue(file: "music.m4a", label: "music", start: 0)
        let originals = EditProject(name: "FRAME", clips: [first, second], cues: [cue], overlays: [text])
        XCTAssertNil(ProjectTemplateChoice.resolve(ProjectTemplateChoice.askID, users: []))
        XCTAssertNil(ProjectTemplateChoice.resolve("deleted-user", users: []))
        let basic = try XCTUnwrap(ProjectTemplateChoice.resolve(ProjectTemplateChoice.basicID, users: []))
        let fresh = basic.applying(to: originals, addTitle: false, isNew: true)
        XCTAssertEqual(fresh.clips, originals.clips)
        let template = try XCTUnwrap(ProjectTemplateChoice.resolve("travel", users: []))
        let applied = template.applying(to: originals, addTitle: false)
        XCTAssertEqual(applied.recentTemplateID, "travel")
        XCTAssertEqual(applied.clips.map(\.id), originals.clips.map(\.id))
        XCTAssertEqual(applied.clips.map(\.fileName), originals.clips.map(\.fileName))
        XCTAssertEqual(applied.canvasOverlays, [text])
        XCTAssertEqual(applied.cues, originals.cues)
        XCTAssertEqual(applied.clips[0].visualEffect, "invert")
        XCTAssertEqual(applied.clips[0].volume, 0.4)
        let reset = basic.applying(to: applied, addTitle: false)
        XCTAssertNil(reset.canvas); XCTAssertNil(reset.clips[0].tintFilter)
        XCTAssertNil(reset.clips[0].transitionOut); XCTAssertNil(reset.clips[0].mainMotion)
        XCTAssertEqual(reset.canvasOverlays, [text]); XCTAssertEqual(reset.cues, originals.cues)
        let decoded = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(applied))
        XCTAssertEqual(decoded.recentTemplateID, applied.recentTemplateID)
    }

    func testUserTemplateIsPortableAndKeepsMediaAndTiming() throws {
        var clip = EditClip(fileName: "not-copied.mov", sourceDuration: 10, start: 2, end: 8)
        clip.tintFilter = "cool"; clip.lutFile = "private.cube"; clip.lutIntensity = 0.8
        clip.backdrop = "image"; clip.backgroundFile = "not-copied.jpg"
        clip.canvasScale = 0.8
        clip.mainMotion = ClipAnimationPreset.zoomIn.tracks(start: 2, end: 8, length: 2)
        let source = EditProject(name: "source", clips: [clip], canvas: "9:16")
        let saved = UserEditTemplate(name: "my style", project: source, clipID: clip.id)
        XCTAssertNil(saved.grade.lutFile); XCTAssertNil(saved.grade.lutIntensity)
        XCTAssertFalse(saved.includesBackdrop); XCTAssertNil(saved.backdrop)
        let data = try XCTUnwrap(ProjectTemplateChoice.encodeUsers([saved]))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("not-copied")); XCTAssertFalse(json.contains("private.cube"))
        let decoded = try XCTUnwrap(ProjectTemplateChoice.decodeUsers(data).first)
        XCTAssertEqual(decoded, saved)
        var target = EditClip(fileName: "target.mov", sourceDuration: 12, start: 4, end: 10, speed: 2)
        target.backdrop = "solid_123456"; target.volume = 0.6
        let project = EditProject(name: "target", clips: [target])
        let applied = ProjectTemplateChoice.user(decoded).applying(to: project, addTitle: false)
        XCTAssertEqual(applied.clips[0].fileName, target.fileName)
        XCTAssertEqual(applied.clips[0].id, target.id)
        XCTAssertEqual(applied.clips[0].duration, target.duration)
        XCTAssertEqual(applied.clips[0].volume, target.volume)
        XCTAssertEqual(applied.clips[0].backdrop, target.backdrop)
        XCTAssertEqual(applied.clips[0].canvasScale, 0.8)
        XCTAssertEqual(applied.canvas, "9:16")
        let motion = try XCTUnwrap(applied.clips[0].mainMotion)
        XCTAssertTrue(motion.times(in: 4...10).contains(4))
        XCTAssertTrue(motion.times(in: 4...10).contains(10))
    }

    func testEditingTemplatesPreserveSourceClipIdsAndAudio() {
        let first = EditClip(fileName:"a.mp4",sourceDuration:3,end:3)
        let second = EditClip(fileName:"b.mp4",sourceDuration:4,end:4)
        let original = EditProject(name:"template",clips:[first,second],
            cues:[AudioCue(file:"music.m4a",label:"music",start:1)])
        XCTAssertEqual(EditTemplate.catalog.count,12)
        for template in EditTemplate.catalog {
            XCTAssertNotNil(ColorFilterCatalog.byID[template.filter],template.id)
            XCTAssertNotNil(TransitionCatalog.byID[template.transition],template.id)
            let result = template.applying(to:original,addTitle:true)
            XCTAssertEqual(result.clips.map(\.id),[first.id,second.id])
            XCTAssertEqual(result.cues,original.cues)
            XCTAssertEqual(result.duration,original.duration,accuracy:0.000001)
            XCTAssertEqual(result.canvas,template.ratio)
            XCTAssertEqual(result.clips[0].transitionTarget,second.id)
            XCTAssertEqual(result.canvasOverlays.count,1)
        }
    }

    func testCustomClipRenderingPreservesEveryEffectTrigger() {
        let plain = EditClip(fileName: "plain.mp4", sourceDuration: 3, end: 3)
        XCTAssertFalse(CompositionBuilder.requiresCustomClipRendering(plain))

        // 기존 합성 선택 조건들을 각각 독립적으로 검증합니다.
        func assertCustom<T>(_ keyPath: WritableKeyPath<EditClip, T?>, _ value: T,
                             file: StaticString = #filePath, line: UInt = #line) {
            var clip = plain
            clip[keyPath: keyPath] = value
            XCTAssertTrue(CompositionBuilder.requiresCustomClipRendering(clip), file: file, line: line)
        }

        assertCustom(\.advancedMask, AdvancedMask())
        assertCustom(\.advancedChroma, AdvancedChroma())
        assertCustom(\.automaticCutout, "person")
        assertCustom(\.crop, ClipCrop())
        assertCustom(\.visualEffect, "invert")
        assertCustom(\.additionalEffects, [ClipEffect(kind: "invert", end: 1)])
        assertCustom(\.backdrop, "black")
        assertCustom(\.tintFilter, "warm")
        assertCustom(\.lutFile, "test.cube")
        assertCustom(\.rgbCurves, RGBCurves())
        assertCustom(\.hslAdjustments, HSLAdjustments())
        assertCustom(\.advancedColor, AdvancedColorGrade())
        let colorFields: [WritableKeyPath<EditClip, Double?>] = [
            \.brightness, \.contrast, \.saturation, \.exposure, \.warmth, \.hue,
            \.sharpness, \.vignetteAmount, \.highlights, \.shadows
        ]
        for field in colorFields { assertCustom(field, 0.1) }

        var emptyEffects = plain
        emptyEffects.additionalEffects = []
        XCTAssertFalse(CompositionBuilder.requiresCustomClipRendering(emptyEffects))
    }

    func testCurrentClipFrontBoundaryForLongVideo() {
        let a = EditClip(fileName: "a.mp4", sourceDuration: 18, end: 18)
        let b = EditClip(fileName: "b.mp4", sourceDuration: 320, end: 320)
        let project = EditProject(name: "insert", clips: [a, b])
        XCTAssertEqual(project.mainMediaInsertionIndex(at: 22), 1)
        XCTAssertEqual(project.mainMediaInsertionIndex(at: 18), 1)
        XCTAssertEqual(project.mainMediaInsertionIndex(at: 17.9), 0)
        XCTAssertEqual(project.mainMediaInsertionIndex(at: 338), 2)
    }

    func testWaveformGainMatchesClipVolumeKeysFadesAndMute() {
        var cue = AudioCue(file: "test.caf", label: "QA", start: 3, sourceStart: 7, length: 8, speed: 2, volume: 0.5, kind: "import")
        cue.fadeInDuration = 1; cue.fadeOutDuration = 1
        cue.setVolumePoint(at: 7, value: 0)
        cue.setVolumePoint(at: 15, value: 1)
        let range = AudioEditorRange(start: 3, duration: 4, sourceStart: 7, sourceLength: 8)
        let gain = AudioWaveformGain(cue: cue, range: range, muted: false)
        XCTAssertEqual(gain.level(at: 0), 0)
        XCTAssertEqual(gain.level(at: 0.125), 0.03125, accuracy: 0.00001)
        XCTAssertEqual(gain.level(at: 0.5), 0.25, accuracy: 0.00001)
        XCTAssertEqual(gain.level(at: 1), 0)
        XCTAssertEqual(AudioWaveformGain(cue: cue, range: range, muted: true).level(at: 0.5), 0)
        cue.volume = 0
        XCTAssertEqual(AudioWaveformGain(cue: cue, range: range, muted: false).level(at: 0.5), 0)
    }

    func testSelectedPIPInteractionPriorityAndTrackingRegion() {
        let layer = VideoLayer(clip: EditClip(fileName: "a.mp4", sourceDuration: 5, end: 5), start: 0)
        let sticker = CanvasOverlay(text: nil, x: 0.5, y: 0.5, shape: "arrow")
        let pip = PreviewInteractionEntry.pip(0, layer)
        let overlay = PreviewInteractionEntry.overlay(sticker)
        XCTAssertEqual(pip.hitPriority(selected: nil), 0)
        XCTAssertEqual(overlay.hitPriority(selected: pip.id), 1)
        XCTAssertEqual(pip.hitPriority(selected: pip.id), 2)
        XCTAssertEqual(pip.id, .pip(layer.id))
        let region = ObjectTracker.normalizedRegion(center: CGPoint(x: 0.99, y: 0.02), boxSize: 0.4)
        XCTAssertEqual(region.minX, 0.6, accuracy: 0.00001)
        XCTAssertEqual(region.minY, 0, accuracy: 0.00001)
        XCTAssertEqual(region.width, 0.4, accuracy: 0.00001)
    }

    func testMainMediaInsertionKeepsOrderAndMovesFollowingLayers() throws {
        var first = EditClip(fileName: "a.mp4", sourceDuration: 3, end: 3)
        let second = EditClip(fileName: "b.mp4", sourceDuration: 4, end: 4)
        let inserted = EditClip(fileName: "new.mp4", sourceDuration: 2, end: 2)
        first.transitionOut = "dissolve"
        first.transitionTarget = second.id
        first.transitionBefore = 0.2; first.transitionAfter = 0.3
        var project = EditProject(name: "insert", clips: [first, second])
        project.cues = [AudioCue(file: "music.m4a", label: "music", start: 3)]
        XCTAssertEqual(project.mainMediaInsertionIndex(at: 0), 0)
        XCTAssertEqual(project.mainMediaInsertionIndex(at: 1), 0)
        XCTAssertEqual(project.mainMediaInsertionIndex(at: 5), 1)
        XCTAssertEqual(project.mainMediaInsertionIndex(at: 3), 1)
        XCTAssertEqual(project.mainMediaInsertionIndex(at: 7), 2)
        XCTAssertNil(project.insertMainMedia([inserted], before: UUID()))
        XCTAssertEqual(project.clips.count, 2)
        let boundary = try XCTUnwrap(project.insertMainMedia([inserted], before: second.id))
        XCTAssertEqual(boundary, 3, accuracy: 0.001)
        XCTAssertEqual(project.clips.map(\.id), [first.id, inserted.id, second.id])
        XCTAssertNil(project.clips[0].transitionOut)
        XCTAssertEqual(project.clips[1].transitionTarget, second.id)
        XCTAssertEqual(project.cues?.first?.start, 5)
        XCTAssertEqual(project.duration, 9, accuracy: 0.001)
    }

    func testStreamlinedWorkspaceKeepsOneToolRowAndTrackSpace() {
        for height: CGFloat in [0, 100, 180, 260, 400, 720] {
            for landscape in [false, true] {
                for quick in [false, true] {
                    for transitions in [false, true] {
                        let base = EditorWorkspaceHeights.streamlined(available: height, landscape: landscape,
                            quick: quick, previewFraction: 0.4, workFraction: 0.28,
                            mainLaneHeight: 56, hasTransitions: transitions)
                        for delta: CGFloat in [-10000, 0, 10000] {
                            let value = base.movingUpper(by: delta).movingLower(by: quick ? 0 : delta)
                            XCTAssertEqual(value.preview + value.work + value.timeline, value.total, accuracy: 0.001)
                            XCTAssertGreaterThanOrEqual(value.timeline + 0.001, value.minTimeline)
                            XCTAssertGreaterThanOrEqual(value.preview + 0.001, value.minPreview)
                            XCTAssertGreaterThanOrEqual(value.work + 0.001, value.minWork)
                            if quick && value.total >= 81 + EditorToolbarMetrics.rowHeight { XCTAssertEqual(value.work, EditorToolbarMetrics.rowHeight, accuracy: 0.001) }
                        }
                    }
                }
            }
        }
    }

    func testDuplicateMaintainsActualTransitionBoundaryAndUniqueEffects() throws {
        var first = EditClip(fileName: "a.mp4", sourceDuration: 5, start: 1, end: 4)
        let second = EditClip(fileName: "b.mp4", sourceDuration: 3, end: 3)
        first.transitionOut = "dissolve"
        first.transitionTarget = second.id
        first.transitionBefore = 0.2; first.transitionAfter = 0.3
        first.additionalEffects = [ClipEffect(kind: "invert", end: 1)]
        var project = EditProject(name: "duplicate", clips: [first, second])
        project.cues = [AudioCue(file: "music.m4a", label: "music", start: 3)]
        let copy = try XCTUnwrap(project.duplicateMainClip(id: first.id))
        XCTAssertEqual(project.clips.map(\.id), [first.id, copy.id, second.id])
        XCTAssertEqual(copy.fileName, first.fileName)
        XCTAssertEqual(copy.start, first.start)
        XCTAssertEqual(copy.duration, first.duration)
        XCTAssertNil(project.clips[0].transitionOut)
        XCTAssertNil(project.clips[0].transitionTarget)
        XCTAssertEqual(copy.transitionTarget, second.id)
        XCTAssertEqual(copy.transitionOut, "dissolve")
        XCTAssertNotEqual(copy.additionalEffects?.first?.id, first.additionalEffects?.first?.id)
        XCTAssertEqual(project.cues?.first?.start, 6)
        XCTAssertEqual(project.duration, 9, accuracy: 0.001)
        XCTAssertTrue(CompositionBuilder.requiresAlternatingMainVideoTracks(project.clips))
        XCTAssertEqual(PreviewFrameTime.repeatedSourceBoundary(3, clips: project.clips, frameDuration: 1.0 / 30), 3 + 1.0 / 60, accuracy: 0.000001)
        XCTAssertEqual(PreviewFrameTime.repeatedSourceBoundary(2.9, clips: project.clips, frameDuration: 1.0 / 30), 2.9)
        let contiguous = EditClip(fileName: first.fileName, sourceDuration: 5, start: 4, end: 5)
        XCTAssertFalse(CompositionBuilder.requiresAlternatingMainVideoTracks([first, contiguous]))
    }

    func testTextDuplicatePreservesPoseAndTimeOnIndependentRow() throws {
        let clip = EditClip(fileName: "a.mp4", sourceDuration: 12, end: 12)
        var original = CanvasOverlay(text: "hello", x: 0.23, y: 0.72,
                                     visibleFrom: 1, visibleUntil: 3)
        original.motion = [MotionPoint(time: 1.5, x: 0.3, y: 0.6, easing: "linear")]
        original.scaleMotion = [MotionPoint(time: 2, x: 1.2, y: 0)]
        original.rotation = 15
        var project = EditProject(name: "text rows", clips: [clip], overlays: [original])
        let duplicate = try XCTUnwrap(project.duplicateTextOverlay(id: original.id))
        XCTAssertNotEqual(duplicate.id, original.id)
        XCTAssertEqual(duplicate.x, original.x)
        XCTAssertEqual(duplicate.y, original.y)
        XCTAssertEqual(duplicate.rotation, original.rotation)
        XCTAssertEqual(duplicate.interval(duration: 12), 1...3)
        XCTAssertEqual(duplicate.motion, original.motion)
        XCTAssertEqual(duplicate.scaleMotion, original.scaleMotion)
        XCTAssertNotEqual(project.textTimelineRows[duplicate.id], project.textTimelineRows[original.id])
        XCTAssertFalse(project.moveTextOverlay(id: duplicate.id, toRow: project.textTimelineRows[original.id]))
        let other = CanvasOverlay(text: "next", x: 0.4, y: 0.4, visibleFrom: 4, visibleUntil: 6)
        project.overlays = project.canvasOverlays + [other]
        XCTAssertTrue(project.moveTextOverlay(id: duplicate.id, toRow: project.textTimelineRows[other.id]))
        XCTAssertEqual(project.textTimelineRows[duplicate.id], project.textTimelineRows[other.id])
        XCTAssertEqual(project.canvasOverlays.first(where: { $0.id == duplicate.id })?.motion, original.motion)
        XCTAssertTrue(project.moveTextOverlay(id: duplicate.id, toRow: nil))
        XCTAssertNotEqual(project.textTimelineRows[duplicate.id], project.textTimelineRows[other.id])
        let decoded = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(decoded.textTimelineRows, project.textTimelineRows)
        XCTAssertEqual(decoded.canvasOverlays, project.canvasOverlays)
    }

    func testTextDuplicateAtProjectEndDoesNotExtendOrOverlapRow() throws {
        let clip = EditClip(fileName: "a.mp4", sourceDuration: 4, end: 4)
        let original = CanvasOverlay(text: "end", x: 0.5, y: 0.5, visibleFrom: 3, visibleUntil: 4)
        var project = EditProject(name: "end", clips: [clip], overlays: [original])
        let copy = try XCTUnwrap(project.duplicateTextOverlay(id: original.id))
        XCTAssertEqual(copy.interval(duration: 4), 3...4)
        XCTAssertNotEqual(project.textTimelineRows[copy.id], project.textTimelineRows[original.id])
        XCTAssertEqual(project.duration, 4)
    }

    func testSmartReviewSelectsOnlyApprovedRemovalOrSplit() throws {
        let clip = EditClip(fileName: "review.mp4", sourceDuration: 10, end: 10)
        let removal = SmartClipEditPlan(original: clip, mode: .silence, ranges: [0..<2, 4..<6, 8..<10])
        XCTAssertEqual(removal.reviewCandidates, [2..<4, 6..<8])
        XCTAssertNil(removal.reviewed(including: []))
        let reviewed = try XCTUnwrap(removal.reviewed(including: [1]))
        XCTAssertEqual(reviewed.ranges, [0..<6, 8..<10])
        XCTAssertEqual(reviewed.removedDuration, 2)
        let split = SmartClipEditPlan(original: clip, mode: .beats, ranges: [0..<2, 2..<5, 5..<10])
        XCTAssertEqual(try XCTUnwrap(split.reviewed(including: [1])).ranges, [0..<5, 5..<10])
        var project = EditProject(name: "review", clips: [clip])
        XCTAssertEqual(project.clips, [clip])
        XCTAssertTrue(project.applySmartClipEdit(reviewed))
        XCTAssertEqual(project.duration, 8)
        XCTAssertEqual(removal.ranges, [0..<2, 4..<6, 8..<10])
    }

    func testSmartAnalysisSettingsChangeSilenceCandidates() throws {
        var options = SmartClipAnalysisOptions()
        options.silenceThresholdDB = -100
        options.silencePadding = 0.3
        options.minimumSilence = 0.4
        options.highlightFraction = 1
        XCTAssertEqual(options.validated.silenceThresholdDB, -60)
        XCTAssertGreaterThanOrEqual(options.validated.minimumSilence, 0.68 - 0.000001)
        XCTAssertEqual(options.validated.highlightFraction, 0.8)
        var peaks = [Float](repeating: 0.2, count: 1000)
        for index in 300..<600 { peaks[index] = 0.01 }
        let waveform = AudioWaveform(start: 0, duration: 10, peaks: peaks)
        let defaultRanges = try XCTUnwrap(waveform.smartEditRanges(clipStart: 0, clipEnd: 10, speed: 1, mode: .silence))
        XCTAssertEqual(defaultRanges, [0..<10])
        let adjusted = try XCTUnwrap(waveform.smartEditRanges(clipStart: 0, clipEnd: 10, speed: 1, mode: .silence,
            options: SmartClipAnalysisOptions(silenceThresholdDB: -30)))
        XCTAssertEqual(adjusted.count, 2)
        XCTAssertEqual(adjusted[0].upperBound, 3.12, accuracy: 0.02)
        XCTAssertEqual(adjusted[1].lowerBound, 5.88, accuracy: 0.02)
    }

    func testCaptionSelectedScopeAndBoundedMixedAudioWindows() throws {
        let clip = EditClip(fileName: "scope.mp4", sourceDuration: 15, start: 3, end: 13, speed: 2)
        XCTAssertEqual(CaptionRecognitionPolicy.sourceSlice(clip: clip, cursor: 10, scope: 11..<13), 5..<9)
        XCTAssertNil(CaptionRecognitionPolicy.sourceSlice(clip: clip, cursor: 10, scope: 15..<17))
        XCTAssertEqual(CaptionRecognitionPolicy.scope(-1..<20, duration: 10), 0..<10)
        XCTAssertNil(CaptionRecognitionPolicy.scope(11..<20, duration: 10))
        let windows = CaptionRecognitionPolicy.recognitionWindows(core: 30..<130, context: 30..<130)
        XCTAssertEqual(windows.map(\.core), [30..<73, 73..<116, 116..<130])
        XCTAssertEqual(windows.map(\.input), [30..<74, 72..<117, 115..<130])
    }

    func testCaptionReviewEditsExcludesAndClampsBeforeApply() {
        let cues = [SubtitleCue(start: 1, end: 3, text: "one"), SubtitleCue(start: 3, end: 4, text: "two"),
                    SubtitleCue(start: 4, end: 6, text: "three"), SubtitleCue(start: 6, end: 7, text: "four")]
        var rows = CaptionReviewRow.rows(from: cues)
        rows[0].text = " corrected "
        rows[1].included = false
        rows[2].text = "  "
        let approved = CaptionReviewRow.approved(rows, scope: 2..<6.5)
        XCTAssertEqual(approved, [SubtitleCue(start: 2, end: 3, text: "corrected"), SubtitleCue(start: 6, end: 6.5, text: "four")])
        XCTAssertEqual(cues[0].text, "one")
    }

    func testMediaPickerControlsHaveDisjointHitRegionsAndFrozenSelectionStrip() {
        for size in [CGFloat(68), 80, 92, 154, 210] {
            let tile = CGRect(x: 0, y: 0, width: size, height: size)
            let badge = MediaPickerInteraction.selectionRect(in: tile)
            let preview = MediaPickerInteraction.previewRects(in: tile)
            XCTAssertEqual(badge.width, 44)
            XCTAssertEqual(badge.height, 44)
            XCTAssertEqual(badge.maxX, tile.maxX)
            XCTAssertEqual(badge.minY, tile.minY)
            XCTAssertTrue(preview.allSatisfy { $0.intersection(badge).isEmpty })
            XCTAssertEqual(preview.reduce(badge.width * badge.height) { $0 + $1.width * $1.height },
                           tile.width * tile.height)
            XCTAssertFalse(preview.contains { $0.contains(CGPoint(x: size - 22, y: 22)) })
            XCTAssertTrue(preview.contains { $0.contains(CGPoint(x: 10, y: size - 10)) })
        }
        XCTAssertTrue(MediaPickerInteraction.isSelectionDrag(CGPoint(x: -60, y: 20)))
        XCTAssertTrue(MediaPickerInteraction.isSelectionDrag(CGPoint(x: 60, y: -20)))
        XCTAssertFalse(MediaPickerInteraction.isSelectionDrag(CGPoint(x: 20, y: -60)))
        XCTAssertFalse(MediaPickerInteraction.isSelectionDrag(CGPoint(x: 20, y: 20)))
        XCTAssertFalse(MediaPickerInteraction.showsSelectionStrip(baselineCount: 0, selectedCount: 3))
        XCTAssertTrue(MediaPickerInteraction.showsSelectionStrip(baselineCount: 3, selectedCount: 0))
        XCTAssertFalse(MediaPickerInteraction.showsSelectionStrip(baselineCount: nil, selectedCount: 0))
        XCTAssertTrue(MediaPickerInteraction.showsSelectionStrip(baselineCount: nil, selectedCount: 3))
    }

    func testMediaDragSelectionOrderReversalAndLayoutCount() throws {
        let forward = try XCTUnwrap(MediaDragSelection(visibleIDs: ["a", "b", "c", "d", "e"],
            baseline: ["other", "b"], anchorID: "c", limit: nil))
        XCTAssertEqual(forward.selection(through: "e"), ["other", "b", "c", "d", "e"])
        XCTAssertEqual(forward.selection(through: "c"), ["other", "b", "c"])
        XCTAssertEqual(forward.selection(through: "a"), ["other", "b", "c", "a"])
        XCTAssertNil(forward.selection(through: "missing"))
        let reverse = try XCTUnwrap(MediaDragSelection(visibleIDs: ["a", "b", "c", "d"],
            baseline: [], anchorID: "d", limit: 2))
        XCTAssertEqual(reverse.selection(through: "a"), ["d", "c"])
        let remove = try XCTUnwrap(MediaDragSelection(visibleIDs: ["a", "b", "c", "d"],
            baseline: ["other", "d", "b", "c"], anchorID: "d", limit: nil))
        XCTAssertEqual(remove.selection(through: "b"), ["other"])
        XCTAssertEqual(remove.selection(through: "d"), ["other", "b", "c"])
        XCTAssertNil(MediaDragSelection(visibleIDs: ["a"], baseline: [], anchorID: "b", limit: nil))
    }

    func testCaptionOverlappingRecognitionWindowOwnershipAndRetryContext() {
        let windows = CaptionRecognitionPolicy.recognitionWindows(core: 0..<100, context: 0..<100)
        XCTAssertEqual(windows.map(\.core), [0..<43, 43..<86, 86..<100])
        XCTAssertTrue(windows.allSatisfy { $0.input.upperBound - $0.input.lowerBound <= 45 })
        let before = CaptionRecognitionPolicy.ownedSegments([("left", 42, 1), ("cross", 42.8, 0.6)],
            inputStart: 0, core: windows[0].core)
        let after = CaptionRecognitionPolicy.ownedSegments([("left", 0, 1), ("cross", 0.8, 0.6)],
            inputStart: 42, core: windows[1].core)
        XCTAssertEqual(before.map { $0.0 }, ["left"])
        XCTAssertEqual(after.map { $0.0 }, ["cross"])
        let retry = CaptionRecognitionPolicy.recognitionWindows(core: 43..<86, context: 0..<100)
        XCTAssertEqual(retry.first?.input, 42..<87)
        XCTAssertEqual(CaptionRecognitionPolicy.workRanges([86..<110, 43..<65, 64..<86], in: 0..<100), [43..<100])
    }

    func testCaptionRetryPreservesEditedAndExcludedRows() {
        var rows = CaptionReviewRow.rows(from: [SubtitleCue(start: 0, end: 1, text: "old"),
                                               SubtitleCue(start: 4, end: 5, text: "excluded")])
        rows[0].text = "corrected"; rows[1].included = false
        let merged = CaptionReviewRow.appendingRecognized([
            SubtitleCue(start: 0.1, end: 0.9, text: "old"),
            SubtitleCue(start: 2, end: 3, text: "new"),
            SubtitleCue(start: 4.1, end: 4.9, text: "excluded"),
        ], to: rows)
        XCTAssertEqual(merged.map(\.id), [0, 2, 1])
        XCTAssertEqual(merged.map(\.text), ["corrected", "new", "excluded"])
        XCTAssertEqual(merged.map(\.included), [true, true, false])
        XCTAssertEqual(CaptionReviewRow.approved(merged, scope: 0..<5).map(\.text), ["corrected", "new"])
    }

    func testSharedCaptionCompositionClipTiming() throws {
        let clip = EditClip(fileName: "example.mov", sourceDuration: 10, start: 2, end: 8, speed: 2)
        let available = CMTimeRange(start: .zero, duration: CMTime(seconds: 10, preferredTimescale: 600))
        let main = try CompositionClipTiming.main(clip, available: available)
        XCTAssertEqual(main.sourceRange.start.seconds, 2, accuracy: 0.00001)
        XCTAssertEqual(main.sourceRange.end.seconds, 8, accuracy: 0.00001)
        XCTAssertEqual(main.outputDuration.seconds, 3, accuracy: 0.00001)
        let pip = try CompositionClipTiming.pip(clip, available: available, remaining: CMTime(seconds: 1, preferredTimescale: 600))
        XCTAssertEqual(pip.sourceRange.duration.seconds, 2, accuracy: 0.00001)
        XCTAssertEqual(pip.outputDuration.seconds, 1, accuracy: 0.00001)
    }

    func testAdaptiveAppleWorkspaceAndFrameAccurateKeyboard() {
        XCTAssertTrue(EditorAdaptiveLayout.usesFullWidthTimeline(CGSize(width: 820, height: 650), tablet: true))
        XCTAssertFalse(EditorAdaptiveLayout.usesFullWidthTimeline(CGSize(width: 500, height: 900), tablet: true))
        XCTAssertTrue(EditorAdaptiveLayout.usesFullWidthTimeline(CGSize(width: 920, height: 520), desktop: true))
        XCTAssertTrue(EditorAdaptiveLayout.usesWideInspector(CGSize(width: 920, height: 450), desktop: true))
        XCTAssertFalse(EditorAdaptiveLayout.usesWideInspector(CGSize(width: 700, height: 900), tablet: true))
        XCTAssertEqual(TimelineKeyboardPolicy.steppedTime(1, direction: 1, frameDuration: 1.0 / 60, bounds: 0...2), 1 + 1.0 / 60, accuracy: 0.000001)
        XCTAssertEqual(TimelineKeyboardPolicy.steppedTime(0, direction: -1, frameDuration: 1.0 / 60, bounds: 0...2), 0)
        XCTAssertEqual(TimelineKeyboardPolicy.steppedTime(2, direction: 1, frameDuration: 1.0 / 60, bounds: 0...2), 2)
    }

    func testSmartEditInputAndNoChangeFeedback() throws {
        let clip = EditClip(fileName: "a.mp4", sourceDuration: 10, end: 10)
        let project = EditProject(name: "feedback", clips: [clip])
        let full = AudioWaveform(start: 0, duration: 10, peaks: Array(repeating: 0.2, count: 1000))
        XCTAssertNil(project.smartClipEditIssue(clip, mode: .silence))
        XCTAssertNotNil(full.smartEditInputIssue(clipStart: 0, clipEnd: 11, speed: 1, mode: .silence))
        XCTAssertNotNil(full.smartEditInputIssue(clipStart: 0, clipEnd: 2, speed: 1, mode: .beats))
        XCTAssertNil(full.smartEditInputIssue(clipStart: 0, clipEnd: 10, speed: 1, mode: .silence))
        let ranges = try XCTUnwrap(full.smartEditRanges(clipStart: 0, clipEnd: 10, speed: 1, mode: .silence))
        XCTAssertFalse(SmartClipEditPlan(original: clip, mode: .silence, ranges: ranges).hasEffectiveChange)
        XCTAssertFalse(SmartClipEditPlan(original: clip, mode: .transients, ranges: [0..<10]).hasEffectiveChange)
        XCTAssertTrue(SmartClipEditPlan(original: clip, mode: .transients, ranges: [0..<5, 5..<10]).hasEffectiveChange)
        XCTAssertTrue(SmartClipEditPlan(original: clip, mode: .silence, ranges: [0..<5]).hasEffectiveChange)
        XCTAssertEqual(SmartClipEditMode.sectionTitle, AppString.analysisBasedEditing.rawValue)
    }

    func testSmartSilencePlanUsesSourceRangeAndPreservesOriginal() throws {
        let clip = EditClip(fileName: "a.mp4", sourceDuration: 10, start: 2, end: 8, speed: 2)
        var peaks = [Float](repeating: 0.4, count: 1000)
        for i in 300..<600 { peaks[i] = 0 }
        let waveform = AudioWaveform(start: 0, duration: 10, peaks: peaks)
        let ranges = try XCTUnwrap(waveform.smartEditRanges(clipStart: clip.start, clipEnd: clip.end, speed: clip.speed, mode: .silence))
        XCTAssertEqual(ranges.count, 2)
        let plan = SmartClipEditPlan(original: clip, mode: .silence, ranges: ranges)
        XCTAssertEqual(plan.removedDuration, 1.26, accuracy: 0.001)
        let next = EditClip(fileName: "b.mp4", sourceDuration: 4, end: 4)
        var project = EditProject(name: "smart", clips: [clip, next])
        XCTAssertTrue(project.applySmartClipEdit(plan))
        XCTAssertEqual(project.clips.count, 3)
        XCTAssertEqual(project.clips[0].id, clip.id)
        XCTAssertEqual(project.clips[0].fileName, clip.fileName)
        XCTAssertEqual(project.clips[1].fileName, clip.fileName)
        XCTAssertEqual(project.clips[0].start, 2, accuracy: 0.001)
        XCTAssertEqual(project.clips[0].end, 3.24, accuracy: 0.001)
        XCTAssertEqual(project.clips[1].start, 5.76, accuracy: 0.001)
        XCTAssertEqual(project.clips[1].end, 8, accuracy: 0.001)
        XCTAssertEqual(project.clips.last, next)
        XCTAssertEqual(project.duration, 7 - plan.removedDuration, accuracy: 0.001)
        let after = project.clips
        XCTAssertFalse(project.applySmartClipEdit(plan))
        XCTAssertEqual(project.clips, after)
        var complex = EditProject(name: "complex", clips: [clip])
        complex.overlays = [CanvasOverlay(text: "keep", x: 0.5, y: 0.5)]
        XCTAssertTrue(complex.applySmartClipEdit(plan))
        XCTAssertEqual(complex.clips.count, 2)
        XCTAssertEqual(complex.canvasOverlays.count, 2)
        XCTAssertEqual(complex.duration, 3 - plan.removedDuration, accuracy: 0.001)
        XCTAssertNil(AudioWaveform(start: 0, duration: 10, peaks: Array(repeating: 0, count: 1000))
            .smartEditRanges(clipStart: 2, clipEnd: 8, speed: 2, mode: .silence))
    }

    func testExtendedSmartRipplePreservesUnrelatedAndLockedLayers() throws {
        let clip = EditClip(fileName: "a.mp4", sourceDuration: 10, end: 10)
        var project = EditProject(name: "ripple", clips: [clip])
        var before = CanvasOverlay(text: "before", x: 0.5, y: 0.5)
        before.visibleFrom = 0; before.visibleUntil = 2
        var after = CanvasOverlay(text: "after", x: 0.5, y: 0.5)
        after.visibleFrom = 7; after.visibleUntil = 9
        var locked = CanvasOverlay(text: "locked", x: 0.5, y: 0.5)
        locked.visibleFrom = 3; locked.visibleUntil = 7; locked.locked = true
        project.overlays = [before, after, locked]
        let audio = AudioCue(file: "a.caf", label: "voice", start: 1, sourceStart: 2, length: 8)
        project.cues = [audio]
        let plan = SmartClipEditPlan(original: clip, mode: .silence, ranges: [0..<3, 5..<10])
        XCTAssertTrue(project.applySmartClipEdit(plan))
        XCTAssertEqual(project.duration, 8, accuracy: 0.001)
        XCTAssertEqual(project.canvasOverlays[0], before)
        XCTAssertEqual(project.canvasOverlays[1].visibleFrom ?? -1, 5, accuracy: 0.001)
        XCTAssertEqual(project.canvasOverlays[2], locked)
        let pieces = try XCTUnwrap(project.cues)
        XCTAssertEqual(pieces.count, 2)
        XCTAssertEqual(pieces[1].start, 3, accuracy: 0.001)
        XCTAssertEqual(pieces[1].sourceStart, 6, accuracy: 0.001)
        XCTAssertEqual(pieces[0].laneID, pieces[1].laneID)
    }

    func testExtendedMotionAndAudioBalanceRoundTrip() throws {
        var item = CanvasOverlay(text: "motion", x: 0.5, y: 0.5)
        var tracks = item.visualTracks
        tracks[.scaleX] = [MotionPoint(time: 0, x: 1, y: 0), MotionPoint(time: 2, x: 3, y: 0)]
        tracks[.anchorY] = [MotionPoint(time: 0, x: 0.25, y: 0)]
        tracks[.textFillOpacity] = [MotionPoint(time: 0, x: 0.5, y: 0)]
        item.visualTracks = tracks
        let restored = try JSONDecoder().decode(CanvasOverlay.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(restored.visualTracks, tracks)
        let value = restored.motionValue(at: 1)
        XCTAssertEqual(value.axisScale.width, 2, accuracy: 0.001)
        XCTAssertEqual(value.anchor.y, 0.25, accuracy: 0.001)
        XCTAssertEqual(value.scalar(.textFillOpacity), 0.5, accuracy: 0.001)
        var audio = AudioCue(file: "voice.caf", label: "voice", start: 0)
        audio.setBalancePoint(at: 0, value: -1)
        audio.setBalancePoint(at: 2, value: 1)
        let decoded = try JSONDecoder().decode(AudioCue.self, from: JSONEncoder().encode(audio))
        XCTAssertEqual(decoded.balance(at: 1), 0, accuracy: 0.001)
        let gains = AudioBalancePoint.gains(-0.5)
        XCTAssertEqual(gains.0, 1, accuracy: 0.001)
        XCTAssertEqual(gains.1, 0.5, accuracy: 0.001)
    }

    func testPeriodicBeatAndShortCaptionCandidates() throws {
        var peaks = [Float](repeating: 0.01, count: 1000)
        for i in stride(from: 25, to: 1000, by: 50) { peaks[i] = 0.85 }
        let wave = AudioWaveform(start: 0, duration: 10, peaks: peaks)
        let ranges = try XCTUnwrap(wave.smartEditRanges(clipStart: 0, clipEnd: 10, speed: 1, mode: .beats))
        XCTAssertGreaterThan(ranges.count, 5)
        XCTAssertEqual(ranges.first?.lowerBound ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(ranges.last?.upperBound ?? -1, 10, accuracy: 0.001)
        let cues = CaptionRecognitionPolicy.cues(segments: [("하나", 0, 0.4), ("둘", 0.5, 0.4)],
            sourceStart: 0, sourceEnd: 2, clipStart: 0, clipDuration: 2, speed: 1, cursor: 0, locale: "ko-KR", shortSegments: true)
        XCTAssertEqual(cues.map(\.text), ["하나", "둘"])
    }

    func testSmartTransientSplitKeepsDurationAndRejectsInvalidPlan() throws {
        let clip = EditClip(fileName: "beat.mp4", sourceDuration: 4, end: 4)
        var peaks = [Float](repeating: 0.02, count: 400)
        for index in [100, 200, 300] { peaks[index] = 0.8 }
        let waveform = AudioWaveform(start: 0, duration: 4, peaks: peaks)
        let ranges = try XCTUnwrap(waveform.smartEditRanges(clipStart: 0, clipEnd: 4, speed: 1, mode: .transients))
        XCTAssertEqual(ranges, [0..<1, 1..<2, 2..<3, 3..<4])
        var project = EditProject(name: "split", clips: [clip])
        XCTAssertFalse(project.applySmartClipEdit(SmartClipEditPlan(original: clip, mode: .transients, ranges: [0..<1, 2..<4])))
        XCTAssertTrue(project.applySmartClipEdit(SmartClipEditPlan(original: clip, mode: .transients, ranges: ranges)))
        XCTAssertEqual(project.duration, 4, accuracy: 0.001)
        XCTAssertEqual(project.clips.count, 4)
        XCTAssertEqual(Set(project.clips.map(\.id)).count, 4)
    }

    func testIndependentMainAxesPreserveLegacyCurveAndSeparateKeyTimes() throws {
        var tracks = VisualMotionTracks(position: [
            MotionPoint(time: 0, x: 0.2, y: 0.3, easing: "easeInOut"),
            MotionPoint(time: 4, x: 0.8, y: 0.7)
        ])
        let old = tracks
        XCTAssertTrue(tracks.separatePositionAxes(at: 0, fallback: CGPoint(x: 0.5, y: 0.5)))
        XCTAssertNil(tracks.position)
        for time in stride(from: 0.0, through: 4.0, by: 0.125) {
            let expected = old.value(at: time, fallback: VisualMotionValue()).position
            let actual = tracks.value(at: time, fallback: VisualMotionValue()).position
            XCTAssertEqual(actual.x, expected.x, accuracy: 0.00001)
            XCTAssertEqual(actual.y, expected.y, accuracy: 0.00001)
        }
        tracks.set(.positionX, time: 1, point: CGPoint(x: 0.9, y: 0), anchor: 0, initial: .zero)
        XCTAssertEqual(tracks.times(for: .positionX, in: 0...4), [0, 1, 4])
        XCTAssertEqual(tracks.times(for: .positionY, in: 0...4), [0, 4])
        let decoded = try JSONDecoder().decode(VisualMotionTracks.self, from: JSONEncoder().encode(tracks))
        XCTAssertEqual(decoded, tracks)
        var bent = old
        bent.setSegment(.position, at: 0, spatial: 0.6)
        let original = bent
        XCTAssertFalse(bent.separatePositionAxes(at: 0, fallback: .zero))
        XCTAssertEqual(bent, original)
        var clip = EditClip(fileName: "a.mp4", sourceDuration: 4, end: 4)
        clip.mainMotion = tracks
        XCTAssertEqual(clip.visualMotion(at: 1).position.x, 0.9, accuracy: 0.00001)
    }

    func testMotionChannelRejectsDuplicateTimesAndNonFinitePaste() {
        var tracks = VisualMotionTracks()
        tracks[.scale] = [MotionPoint(time: 0, x: 1, y: 0), MotionPoint(time: 0, x: 2, y: 0)]
        XCTAssertEqual(tracks[.scale]?.count, 1)
        XCTAssertEqual(tracks.value(at: 0, fallback: VisualMotionValue()).scale, 2, accuracy: 0.00001)
        let nested = String(repeating: "reverse:", count: 1000) + "easeIn"
        XCTAssertEqual(MotionInterpolation.progress(nested, at: 0.25), 0.0625, accuracy: 0.00001)
    }

    func testQuickKeyAdditionDoesNotDeleteExistingKey() {
        let target = VisualMotionTarget.main(UUID())
        var draft = VisualMotionDraft(target: target, label: "video", timelineStart: 0, duration: 4,
            origin: 0, rate: 1, fallback: VisualMotionValue(), tracks: VisualMotionTracks())
        XCTAssertTrue(draft.addKeyIfMissing(at: 1))
        let saved = draft.tracks
        XCTAssertFalse(draft.addKeyIfMissing(at: 1))
        XCTAssertEqual(draft.tracks, saved)
        XCTAssertFalse(draft.addKeyIfMissing(at: 5))
        XCTAssertTrue(draft.addKeyIfMissing(at: 2))
        XCTAssertEqual(draft.times.count, 2)
    }

    func testInitialTimelineActualViewportMatchesStoredGeometryAndRestoredCursor() {
        let duration = 18.0
        let cursor = 13.0
        let wide: CGFloat = 1200
        let narrow: CGFloat = 300
        let requested: CGFloat = 1
        let wideZoom = TimelineZoomLayout.resolvedZoom(duration: duration, width: wide, requested: requested, fitActive: false)
        XCTAssertEqual(TimelineZoomLayout.center(playhead: cursor, offset: 0, duration: duration, width: wide, zoom: wideZoom), 9, accuracy: 0.001)
        let narrowZoom = TimelineZoomLayout.resolvedZoom(duration: duration, width: narrow, requested: requested, fitActive: false)
        XCTAssertEqual(TimelineZoomLayout.center(playhead: cursor, offset: 0, duration: duration, width: narrow, zoom: narrowZoom), cursor, accuracy: 0.001)
        let fit = TimelineZoomLayout.resolvedZoom(duration: duration, width: wide, requested: requested, fitActive: true)
        XCTAssertEqual(TimelineZoomLayout.resolvedZoom(duration: duration, width: wide, requested: fit, fitActive: true), fit, accuracy: 0.00001)
        XCTAssertEqual(TimelineZoomLayout.center(playhead: cursor, offset: 0, duration: duration, width: wide, zoom: fit), duration / 2, accuracy: 0.00001)
    }

    func testDynamicTimelineZoomFitsLongProjectsWithoutChangingPlayhead() {
        for duration: Double in [0.2, 1, 10, 60, 600, 3600, 86400] {
            for width: CGFloat in [100, 200, 300, 550, 1024] {
                let minimum = TimelineZoomLayout.minimum(duration: duration, width: width)
                let fit = TimelineZoomLayout.fit(duration: duration, width: width)
                XCTAssertGreaterThanOrEqual(fit, minimum)
                XCTAssertLessThanOrEqual(fit, TimelineZoomLayout.maximum)
                XCTAssertLessThanOrEqual(CGFloat(duration) * fit * 60, width + 0.001)
                for playhead in [0, duration / 3, duration] {
                    let center = TimelineZoomLayout.center(playhead: playhead, offset: 0, duration: duration, width: width, zoom: fit)
                    XCTAssertEqual(center, duration / 2, accuracy: 0.001)
                    let x = width / 2 + CGFloat(playhead - center) * 60 * fit
                    XCTAssertGreaterThanOrEqual(x, 0)
                    XCTAssertLessThanOrEqual(x, width)
                }
                let interval = TimelineZoomLayout.tickInterval(pps: fit * 60)
                XCTAssertGreaterThanOrEqual(CGFloat(interval) * fit * 60 + 0.001, 48)
            }
        }
        XCTAssertEqual(TimelineZoomLayout.maximum, 32)
    }

    func testFittedTimelineCanScrollToBothProjectEdgesWithoutChangingZoom() {
        for duration: Double in [0.2, 1, 18, 900, 10620] {
            for width: CGFloat in [180, 360, 780, 1440] {
                let zoom = TimelineZoomLayout.fit(duration: duration, width: width)
                let pps = 60 * zoom
                let initial = duration / 2
                for cursor in [0, duration / 3, duration] {
                    XCTAssertEqual(TimelineZoomLayout.center(playhead: cursor, offset: 0, duration: duration,
                        width: width, zoom: zoom), initial, accuracy: 0.000001)
                    let start = TimelineZoomLayout.center(playhead: cursor, offset: initial - cursor,
                        duration: duration, width: width, zoom: zoom, overviewPinned: false)
                    XCTAssertEqual(start, initial, accuracy: 0.000001)
                    let still = TimelineZoomLayout.fittedDragCenter(initialCenter: start, initialPlayhead: cursor,
                        target: cursor, translation: 0, pps: pps, duration: duration)
                    XCTAssertEqual(still, initial, accuracy: 0.000001)
                    for (translation, target, edge) in [(CGFloat(duration * 2) * pps, 0.0, 0.0),
                                                        (-CGFloat(duration * 2) * pps, duration, duration)] {
                        let moved = TimelineZoomLayout.fittedDragCenter(initialCenter: start, initialPlayhead: cursor,
                            target: target, translation: translation, pps: pps, duration: duration)
                        XCTAssertEqual(moved, edge, accuracy: 0.000001)
                        let released = TimelineZoomLayout.center(playhead: target, offset: moved - target,
                            duration: duration, width: width, zoom: zoom, overviewPinned: false)
                        XCTAssertEqual(width / 2 + CGFloat(target - released) * pps, width / 2, accuracy: 0.001)
                    }
                }
            }
        }
    }

    func testFittedTimelineKeepsGestureAndSnappedTimeAligned() {
        let center = TimelineZoomLayout.fittedDragCenter(initialCenter: 5, initialPlayhead: 2,
            target: 3, translation: -60, pps: 60, duration: 10)
        XCTAssertEqual(center, 6, accuracy: 0.000001)
        let snapped = TimelineZoomLayout.fittedDragCenter(initialCenter: 5, initialPlayhead: 2,
            target: 3.1, translation: -60, pps: 60, duration: 10)
        XCTAssertEqual(snapped - 3.1, 3, accuracy: 0.000001)
        XCTAssertEqual(TimelineZoomLayout.fittedDragCenter(initialCenter: 5, initialPlayhead: 0,
            target: 0, translation: 120, pps: 60, duration: 10), 3, accuracy: 0.000001)
        XCTAssertEqual(TimelineZoomLayout.center(playhead: 3, offset: 4, duration: 30,
            width: 300, zoom: 1, overviewPinned: false), 7, accuracy: 0.000001)
    }

    func testTextSplitPreservesRowOrderContentMotionAndAnimation() throws {
        let clip = EditClip(fileName: "a.mp4", sourceDuration: 12, end: 12)
        var item = CanvasOverlay(text: "caption", x: 0.2, y: 0.6, visibleFrom: 1, visibleUntil: 9)
        item.textColor = "#ff0000"; item.fontName = "Helvetica"; item.textDesign = TextDesign()
        item.subtitleRole = "source"; item.subtitleLanguage = "ja"; item.subtitleTranslationGroup = UUID()
        item.motion = [MotionPoint(time: 1, x: 0.2, y: 0.6, easing: "easeInOut"),
                       MotionPoint(time: 9, x: 0.8, y: 0.4)]
        var tracks = item.visualTracks
        tracks[.scaleX] = [MotionPoint(time: 2, x: 1, y: 0, easing: "easeOut"), MotionPoint(time: 8, x: 1.5, y: 0)]
        item.visualTracks = tracks
        item.animationIn = "fade"; item.animationOut = "zoomFade"; item.animationLoop = "float"
        item.animationInDuration = 2; item.animationOutDuration = 2; item.animationLoopSpeed = 1.2
        var sibling = CanvasOverlay(text: "next", x: 0.5, y: 0.5, visibleFrom: 9, visibleUntil: 11)
        sibling.textTrackID = item.id
        let other = CanvasOverlay(text: nil, x: 0.7, y: 0.1, visibleFrom: 0, visibleUntil: 12)
        var project = EditProject(name: "split", clips: [clip], overlays: [other, item, sibling])
        let order = [TrackKind.overlay(item.id).storageID]
        project.timelineTrackOrder = order
        let right = try XCTUnwrap(project.splitTextOverlay(id: item.id, at: 1.7))
        let left = project.canvasOverlays[1]
        XCTAssertEqual(project.canvasOverlays.map(\.id), [other.id, item.id, right.id, sibling.id])
        XCTAssertEqual(project.canvasOverlays[0], other)
        XCTAssertEqual(project.canvasOverlays[3], sibling)
        XCTAssertEqual(project.textTimelineRows[left.id], item.id)
        XCTAssertEqual(project.textTimelineRows[right.id], item.id)
        XCTAssertEqual(project.textTimelineRows[sibling.id], item.id)
        XCTAssertEqual(project.timelineTrackOrder, order)
        XCTAssertEqual(left.interval(duration: 12), 1...1.7)
        XCTAssertEqual(right.interval(duration: 12), 1.7...9)
        for part in [left, right] {
            XCTAssertEqual(part.text, item.text); XCTAssertEqual(part.textDesign, item.textDesign)
            XCTAssertEqual(part.fontName, item.fontName); XCTAssertEqual(part.textColor, item.textColor)
            XCTAssertEqual(part.subtitleTranslationGroup, item.subtitleTranslationGroup)
            XCTAssertEqual(part.visualTracks, item.visualTracks)
            XCTAssertEqual(part.animationReference, OverlayAnimationReference(start: 1, end: 9))
        }
        for time in [1.0, 1.15, 1.69, 1.7, 2.3, 4.5, 7.9, 8.99] {
            let part = time < 1.7 ? left : right
            let before = item.motionValue(at: time), after = part.motionValue(at: time)
            XCTAssertEqual(before.position, after.position)
            XCTAssertEqual(before.axisScale, after.axisScale)
            let a = OverlayAnimationState.value(for: item, time: time, duration: 12)
            let b = OverlayAnimationState.value(for: part, time: time, duration: 12)
            XCTAssertEqual(a.opacity, b.opacity, accuracy: 0.000001)
            XCTAssertEqual(a.scale, b.scale, accuracy: 0.000001)
            XCTAssertEqual(a.y, b.y, accuracy: 0.000001)
        }
        // 출력의 반개구간 인덱스와 정지/재생 프리뷰에서 경계 프레임이 한 번만 표시됩니다.
        XCTAssertFalse(left.isVisible(at: 1.7, duration: 12))
        XCTAssertTrue(right.isVisible(at: 1.7, duration: 12))
        let index = FrameIntervalIndex([left, right]) { item in
            let range = item.interval(duration: 12)
            return (range.lowerBound, range.upperBound)
        }
        XCTAssertEqual(index.at(1.7).map(\.id), [right.id])
        let decoded = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(decoded.canvasOverlays, project.canvasOverlays)
        XCTAssertEqual(decoded.textTimelineRows, project.textTimelineRows)
        var moved = right
        moved.move(to: 2.7...10, from: 1.7)
        XCTAssertEqual(moved.animationReference, OverlayAnimationReference(start: 2, end: 10))
        XCTAssertNil(moved.applyingTimelineRange(3...10, movingFrom: nil).animationReference)
    }

    func testTextSplitRejectsLockedHiddenStickerAndInvalidTimesWithoutMutation() throws {
        let clip = EditClip(fileName: "a.mp4", sourceDuration: 10, end: 10)
        let item = CanvasOverlay(text: "text", x: 0.5, y: 0.5, visibleFrom: 2, visibleUntil: 7)
        var locked = item; locked.id = UUID(); locked.locked = true
        var hidden = item; hidden.id = UUID(); hidden.hidden = true
        var sticker = item; sticker.id = UUID(); sticker.text = nil
        var project = EditProject(name: "invalid", clips: [clip], overlays: [item, locked, hidden, sticker])
        let before = project.canvasOverlays
        for time in [0, 2, 2.01, 6.99, 7, 8, Double.nan, Double.infinity] {
            XCTAssertNil(project.splitTextOverlay(id: item.id, at: time))
        }
        for id in [locked.id, hidden.id, sticker.id, UUID()] {
            XCTAssertNil(project.splitTextOverlay(id: id, at: 4))
        }
        XCTAssertEqual(project.canvasOverlays, before)
        let right = try XCTUnwrap(project.splitTextOverlay(id: item.id, at: 4))
        let last = try XCTUnwrap(project.splitTextOverlay(id: right.id, at: 5))
        XCTAssertEqual(project.textTimelineRows[item.id], project.textTimelineRows[right.id])
        XCTAssertEqual(project.textTimelineRows[right.id], project.textTimelineRows[last.id])
        XCTAssertEqual(project.canvasOverlays.prefix(3).map { $0.interval(duration: 10) }, [2...4, 4...5, 5...7])
    }

    func testTextDropCreatesNewRowAtRequestedPositionAndPreservesAttributes() throws {
        let clip = EditClip(fileName: "a.mp4", sourceDuration: 12, end: 12)
        var a = CanvasOverlay(text: "A", x: 0.2, y: 0.6, visibleFrom: 1, visibleUntil: 3)
        a.motion = [MotionPoint(time: 2, x: 0.4, y: 0.5, easing: "linear")]
        var b = CanvasOverlay(text: "B", x: 0.4, y: 0.4, visibleFrom: 4, visibleUntil: 6)
        b.textTrackID = a.id
        let c = CanvasOverlay(text: "C", x: 0.5, y: 0.5, visibleFrom: 7, visibleUntil: 9)
        var project = EditProject(name: "rows", clips: [clip], overlays: [a, b, c])
        let first = TrackKind.overlay(a.id).storageID
        let last = TrackKind.overlay(c.id).storageID
        let order = ["music", first, last]
        XCTAssertFalse(project.insertTextTimelineRow(id: a.id, before: "missing", orderedRows: order))
        XCTAssertNil(project.timelineTrackOrder)
        XCTAssertTrue(project.insertTextTimelineRow(id: a.id, before: nil, orderedRows: order))
        let newID = try XCTUnwrap(project.textTimelineRows[a.id])
        XCTAssertNotEqual(newID, a.id)
        XCTAssertEqual(project.textTimelineRows[b.id], a.id)
        let newKey = TrackKind.overlay(newID).storageID
        XCTAssertEqual(project.timelineTrackOrder, order + [newKey])
        let moved = try XCTUnwrap(project.canvasOverlays.first(where: { $0.id == a.id }))
        XCTAssertEqual(moved.x, a.x)
        XCTAssertEqual(moved.y, a.y)
        XCTAssertEqual(moved.motion, a.motion)
        XCTAssertEqual(moved.interval(duration: 12), a.interval(duration: 12))
        XCTAssertEqual(project.canvasOverlays.map(\.id), [a.id, b.id, c.id])
        XCTAssertTrue(project.insertTextTimelineRow(id: a.id, before: first, orderedRows: order + [newKey]))
        let next = try XCTUnwrap(project.textTimelineRows[a.id])
        XCTAssertEqual(project.timelineTrackOrder, ["music", TrackKind.overlay(next).storageID, first, last])
        let decoded = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(decoded.timelineTrackOrder, project.timelineTrackOrder)
        XCTAssertEqual(decoded.textTimelineRows, project.textTimelineRows)
    }

    func testTextDropLayoutDistinguishesRowCentersBoundariesAndNewFooter() {
        let a = TrackKind.overlay(UUID()), b = TrackKind.overlay(UUID()), c = TrackKind.cue(UUID())
        let order = [a, b, c]
        let frames: [TrackKind: CGRect] = [
            a: CGRect(x: 0, y: 56, width: 80, height: 44),
            b: CGRect(x: 0, y: 104, width: 80, height: 44),
            c: CGRect(x: 0, y: 152, width: 80, height: 68)
        ]
        func target(_ y: CGFloat) -> TimelineTextDropTarget? {
            TimelineTextDropLayout.target(y: y, order: order, frames: frames, allowed: [b], spacing: 4)
        }
        XCTAssertNil(target(78))
        XCTAssertEqual(target(126), .existing(b))
        XCTAssertNil(target(180))
        XCTAssertEqual(target(56), .new(before: a))
        XCTAssertEqual(target(102), .new(before: b))
        XCTAssertEqual(target(151), .new(before: c))
        XCTAssertEqual(target(240), .new(before: nil))
        XCTAssertNil(target(300))
    }

    func testFlatToolbarUsesSharedMetrics() {
        XCTAssertEqual(EditorToolbarMetrics.iconSize, EditorPlatformUI.isDesktop ? 20 : 15)
        XCTAssertEqual(EditorToolbarMetrics.labelSize, EditorPlatformUI.isDesktop ? 12 : 9)
        XCTAssertEqual(EditorToolbarMetrics.height, EditorPlatformUI.isDesktop ? 52 : 44)
        XCTAssertEqual(EditorToolbarMetrics.width, EditorPlatformUI.isDesktop ? 80 : 64)
    }

    func testVideoMenusHaveFixedDisjointToolOwnership() {
        let orderedGlobal = EditorVideoMenuCatalog.globalTools.map { $0.1 }
        XCTAssertEqual(orderedGlobal, [.trim, .audio, .text, .sticker, .videoLayer, .filters, .effects, .canvas, .capture, .drawing])
        let global = orderedGlobal.map(\.rawValue)
        let basic = SharedVideoTool.allCases.map(\.rawValue)
        let more = EditorVideoMenuCatalog.moreVisualTabs.map(\.rawValue)
        XCTAssertEqual(Set(global).count, global.count)
        XCTAssertEqual(Set(basic).count, basic.count)
        XCTAssertEqual(Set(more).count, more.count)
        XCTAssertTrue(Set(global).isDisjoint(with: basic))
        XCTAssertTrue(Set(global).isDisjoint(with: more))
        XCTAssertTrue(Set(basic).isDisjoint(with: more))
        XCTAssertEqual(global.filter { $0 == "effects" }.count, 1)
        XCTAssertTrue(basic.contains("animation"))
        XCTAssertTrue(basic.contains("mask"))
        XCTAssertTrue(basic.contains("opacity"))
        XCTAssertEqual(basic.last, "more")
        XCTAssertEqual(more, ["chroma", "cutout"])
    }

    func testStaticVisualAndAnimationDetailsDoNotUseSelectionTimeStrip() {
        for tab in [AdvancedVisualTab.animation, .mask, .chroma, .cutout, .blend] {
            XCTAssertFalse(tab.usesSelectionTimeStrip, tab.rawValue)
        }
        for tab in [AdvancedVisualTab.scale, .position, .opacity, .rotation, .volume, .speed] {
            XCTAssertTrue(tab.usesSelectionTimeStrip, tab.rawValue)
        }
    }

    func testAnimationMenuAndPreviewStartOffsetsDistinguishStartEndRepeatAndPanZoom() {
        let mainPresets = ClipAnimationPreset.menuSections(isLayer: false).flatMap { $0.1 }
        let pipPresets = ClipAnimationPreset.menuSections(isLayer: true).flatMap { $0.1 }
        XCTAssertEqual(Set(mainPresets).count, mainPresets.count)
        XCTAssertEqual(mainPresets.count, 32)
        XCTAssertFalse(mainPresets.contains(.pan))
        XCTAssertTrue(pipPresets.contains(.pan))
        XCTAssertEqual(ClipAnimationPreset.zoomIn.previewStartOffset(duration: 18, length: 2), 0)
        XCTAssertEqual(ClipAnimationPreset.slideRight.previewStartOffset(duration: 18, length: 2), 0)
        XCTAssertEqual(ClipAnimationPreset.fadeOut.previewStartOffset(duration: 18, length: 2), 16)
        XCTAssertEqual(ClipAnimationPreset.fadeOut.previewStartOffset(duration: 1, length: 2), 0)
        XCTAssertEqual(ClipAnimationPreset.pulse.previewStartOffset(duration: 18, length: 2), 0)
        XCTAssertEqual(ClipAnimationPreset.pan.previewStartOffset(duration: 18, length: 2), 0)
        XCTAssertEqual(ClipAnimationPreset.zoomOut.previewStartOffset(duration: 1, length: 2), 0)
        XCTAssertEqual(ClipAnimationPreset.none.previewStartOffset(duration: 18, length: 2), 0)
    }

    func testExpandedMotionPresetCatalogProducesActualTracks() throws {
        let base = VisualMotionValue()
        for preset in ClipAnimationPreset.menuSections(isLayer: false).flatMap({ $0.1 }) {
            let tracks = try XCTUnwrap(preset.tracks(start: 2, end: 8, length: 1))
            XCTAssertFalse(tracks.isEmpty, preset.rawValue)
            XCTAssertTrue((2...8).contains(tracks.times(in: 2...8).last ?? -1))
            let sampled = (0...60).map { tracks.value(at: 2 + Double($0)*0.1, fallback: base) }
            XCTAssertTrue(sampled.contains { $0.position != base.position || abs($0.scale-1) > 0.001 ||
                abs($0.rotation) > 0.001 || $0.opacity < 0.999 || $0.axisScale != base.axisScale }, preset.rawValue)
            if preset.isExit {
                XCTAssertEqual(preset.previewStartOffset(duration: 6, length: 1), 5)
                XCTAssertEqual(tracks.value(at: 8, fallback: base).opacity, 0, accuracy: 0.001)
            }
        }
        let fold = try XCTUnwrap(ClipAnimationPreset.unfoldX.tracks(start: 0, end: 4, length: 1))
        XCTAssertEqual(fold.value(at: 0, fallback: base).scalar(.scaleX), 0.25, accuracy: 0.001)
        XCTAssertEqual(fold.value(at: 1, fallback: base).scalar(.scaleX), 1, accuracy: 0.001)
    }

    func testCurrentMotionValuePasteAndAnchorGeometry() {
        var tracks = VisualMotionTracks()
        let base = VisualMotionValue()
        var copied = base
        copied.position = CGPoint(x: 0.2, y: 0.8)
        copied.scale = 1.5
        copied.colorValues[VisualMotionChannel.anchorX.rawValue] = 0.25
        tracks.pasteValues(copied, at: 3, origin: 0, fallback: base, allowed: [.position,.scale,.anchorX])
        XCTAssertEqual(tracks.value(at: 0, fallback: base).position, base.position)
        XCTAssertEqual(tracks.value(at: 3, fallback: base).position, copied.position)
        XCTAssertEqual(tracks.value(at: 3, fallback: base).scalar(.anchorX), 0.25)
        XCTAssertNil(tracks[.opacity])
        let point = MainVisualMotion.previewAnchor(copied, canvas: CGSize(width: 200, height: 100),
                                                   objectSize: CGSize(width: 80, height: 40))
        XCTAssertEqual(point.x, 20, accuracy: 0.001)
        XCTAssertEqual(point.y, 80, accuracy: 0.001)
    }

    func testEditableBezierMatchesRealPresetAndRejectsNonCubic() throws {
        for id in ["linear","easeIn","easeOut","easeInOut"] {
            let p = try XCTUnwrap(MotionInterpolation.editableBezier(id))
            let encoded = MotionInterpolation.bezier(p[0],p[1],p[2],p[3])
            for i in 0...20 {
                XCTAssertEqual(MotionInterpolation.progress(id, at: Double(i)/20),
                               MotionInterpolation.progress(encoded, at: Double(i)/20), accuracy: 0.00002)
            }
        }
        XCTAssertNil(MotionInterpolation.editableBezier("bounce"))
        XCTAssertNil(MotionInterpolation.editableBezier("elastic"))
        XCTAssertNil(MotionInterpolation.editableBezier("hold"))
        XCTAssertEqual(MotionInterpolation.editableBezier("bezier:0.2,0.3,0.8,1.2"), [0.2,0.3,0.8,1.2])
    }

    func testClipAnimationPresetDoesNotChangeAdjacentTransitionOrOriginal() {
        var first = EditClip(fileName: "first.mov", sourceDuration: 10, end: 10)
        // 프로젝트 전환 정보와 관계없이 모션 데이터만 초안에서 교체합니다.
        let second = EditClip(fileName: "second.mov", sourceDuration: 5, end: 5)
        first.transitionOut = "dissolve"
        first.transitionTarget = second.id
        first.transitionDuration = 0.5
        var draft = AdvancedVisualDraft(clip: first)
        draft.animate(.zoomIn, seconds: 2)
        XCTAssertNotNil(draft.clip.mainMotion)
        XCTAssertNil(first.mainMotion)
        XCTAssertEqual(draft.clip.duration, first.duration)
        XCTAssertEqual(draft.clip.id, first.id)
        let project = EditProject(name: "test", clips: [first, second])
        let applied = draft.applying(to: project)
        XCTAssertEqual(applied.clips[1], second)
        first.mainMotion = draft.clip.mainMotion
        XCTAssertEqual(applied.clips[0], first)
        XCTAssertNil(project.clips[0].mainMotion)
        XCTAssertEqual(applied.clips[0].transitionOut, "dissolve")
        XCTAssertEqual(applied.clips[0].transitionTarget, second.id)
        XCTAssertEqual(applied.clips[0].transitionDuration, 0.5)
    }

    func testMainAnimationPreviewStartsWithPreviousTwoSecondsAndContinuesToProjectEnd() {
        let first = EditClip(fileName: "first.mov", sourceDuration: 20, start: 2, end: 12)
        let second = EditClip(fileName: "second.mov", sourceDuration: 8, end: 8)
        let third = EditClip(fileName: "third.mov", sourceDuration: 4, end: 4)
        let index = MainClipTimeIndex(clips: [first, second, third])
        XCTAssertNil(index.precedingClip(of: first.id))
        XCTAssertEqual(index.precedingClip(of: second.id)?.id, first.id)
        var firstDraft = AdvancedVisualDraft(clip: first)
        firstDraft.animate(.fade, seconds: 0.8)
        XCTAssertEqual(firstDraft.animationPreviewRange(in: index), 0...22)
        var draft = AdvancedVisualDraft(clip: second)
        for preset in ClipAnimationPreset.allCases.filter({ $0.isEntrance }) {
            draft.animate(preset, seconds: 0.8)
            XCTAssertEqual(draft.animationPreviewRange(in: index), 8...22, preset.rawValue)
        }
        draft.animate(.fadeOut, seconds: 2)
        XCTAssertEqual(draft.animationPreviewRange(in: index), 16...22)
        XCTAssertEqual(index.clip(at: 18)?.id, third.id)
        draft.animate(.pulse, seconds: 2)
        XCTAssertEqual(draft.animationPreviewRange(in: index), 10...22)
        draft.animate(.none, seconds: 2)
        XCTAssertEqual(draft.animationPreviewRange(in: index), 10...22)
    }

    func testFadeOutPreviewReachesNextClipOrNaturalProjectEndWithoutChangingComposition() {
        var first = EditClip(fileName: "first.mov", sourceDuration: 10, end: 10)
        let last = EditClip(fileName: "last.mov", sourceDuration: 12, start: 2, end: 12, speed: 2)
        first.transitionOut = "dissolve"
        first.transitionTarget = last.id
        first.transitionDuration = 0.5
        let project = EditProject(name: "test", clips: [first, last])
        let index = MainClipTimeIndex(clips: project.clips)
        var firstDraft = AdvancedVisualDraft(clip: first)
        firstDraft.animate(.fadeOut, seconds: 2)
        XCTAssertEqual(firstDraft.animationPreviewRange(in: index), 8...15)
        XCTAssertEqual(index.clip(at: 10)?.id, last.id)
        let applied = firstDraft.applying(to: project)
        XCTAssertEqual(applied.clips[0].transitionOut, first.transitionOut)
        XCTAssertEqual(applied.clips[0].transitionTarget, last.id)
        XCTAssertEqual(applied.clips[1], last)
        XCTAssertEqual(applied.duration, project.duration)
        var lastDraft = AdvancedVisualDraft(clip: last)
        lastDraft.animate(.fadeOut, seconds: 2)
        XCTAssertEqual(lastDraft.animationPreviewRange(in: index), 13...15)
        XCTAssertEqual(lastDraft.clip.visualMotion(at: last.duration).opacity, 0, accuracy: 0.000001)
        XCTAssertEqual(CanvasBackdrop.parse(lastDraft.clip.backdrop), .solid("000000"))
        XCTAssertNil(index.clip(at: 15))
    }

    func testEntrancePreviewClampsShortRetimedPreviousClipAndNeverUsesEarlierClip() {
        let first = EditClip(fileName: "first.mov", sourceDuration: 10, end: 10)
        let short = EditClip(fileName: "short.mov", sourceDuration: 10, start: 4, end: 6, speed: 4)
        let last = EditClip(fileName: "last.mov", sourceDuration: 1, end: 1, speed: 2)
        let index = MainClipTimeIndex(clips: [first, short, last])
        var draft = AdvancedVisualDraft(clip: last)
        draft.animate(.fade, seconds: 0.8)
        XCTAssertEqual(draft.animationPreviewRange(in: index), 10...11)
    }

    func testPIPAnimationPreviewUsesLayerStartWithoutMainEntranceContext() {
        let main = EditClip(fileName: "main.mov", sourceDuration: 10, end: 10)
        let pip = EditClip(fileName: "pip.mov", sourceDuration: 4, end: 4)
        let index = MainClipTimeIndex(clips: [main])
        var draft = AdvancedVisualDraft(clip: pip, layer: VideoLayer(clip: pip, start: 9.5))
        draft.animate(.fade, seconds: 2)
        XCTAssertEqual(draft.animationPreviewRange(in: index), 9.5...10)
        draft.animate(.fadeOut, seconds: 2)
        XCTAssertEqual(draft.animationPreviewRange(in: index), 9.5...10)
        var middleDraft = AdvancedVisualDraft(clip: pip, layer: VideoLayer(clip: pip, start: 2))
        middleDraft.animate(.fade, seconds: 2)
        XCTAssertEqual(middleDraft.animationPreviewRange(in: index), 2...10)
        middleDraft.animate(.fadeOut, seconds: 2)
        XCTAssertEqual(middleDraft.animationPreviewRange(in: index), 4...10)
    }

    @MainActor
    func testEditorCursorRestorationClampsToProjectLength() {
        XCTAssertEqual(ProjectLibrary.boundedEditorCursor(900, duration: 1200), 900)
        XCTAssertEqual(ProjectLibrary.boundedEditorCursor(900, duration: 80), 80)
        XCTAssertEqual(ProjectLibrary.boundedEditorCursor(-1, duration: 1200), 0)
        XCTAssertEqual(ProjectLibrary.boundedEditorCursor(.nan, duration: 1200), 0)
        XCTAssertEqual(ProjectLibrary.boundedEditorCursor(10, duration: 0), 0)
    }

    func testQA68TrackHeaderLayoutKeepsTimeAxisAndHitTargets() {
        for width: CGFloat in [0, 120, 280, 319, 320, 375, 600, 680, 1024, 1440] {
            for compact in [true, false] {
                for preference: Bool? in [nil, true, false] {
                    let layout = TimelineTrackHeaderLayout(available: width, compact: compact, preference: preference)
                    XCTAssertLessThanOrEqual(layout.width, width)
                    if layout.expanded {
                        XCTAssertGreaterThanOrEqual(width - layout.width, 144)
                        XCTAssertGreaterThanOrEqual(TimelineTrackHeaderLayout.selectionWidth(headerWidth: layout.width), 44)
                        XCTAssertEqual(TimelineTrackHeaderLayout.selectionWidth(headerWidth: layout.width) + 132, layout.width)
                    }
                    if width < 320 || preference == false { XCTAssertFalse(layout.expanded) }
                    if width >= 680 && preference != false { XCTAssertTrue(layout.expanded) }
                }
            }
        }
    }

    func testQA68ManagedTrackAtomicScopeAndProtection() throws {
        let clip = EditClip(fileName: "source.mov", sourceDuration: 10, end: 10)
        let a = CanvasOverlay(text: "A", x: 0.5, y: 0.5)
        let b = CanvasOverlay(text: "B", x: 0.4, y: 0.5)
        let music = AudioCue(file: "music.m4a", label: "independent", start: 0, volume: 0.5)
        let project = EditProject(name: "tracks", clips: [clip], cues: [music], overlays: [a,b])
        let targets: [TimelineManagedTrackTarget] = [.overlay(a.id), .overlay(b.id)]
        let locked = try XCTUnwrap(project.applyingTimelineTrackState(targets, property: .locked, enabled: true))
        XCTAssertEqual(locked.id, project.id)
        XCTAssertTrue(locked.canvasOverlays.allSatisfy { $0.locked == true })
        XCTAssertNil(locked.applyingTimelineTrackState(targets, property: .locked, enabled: true))
        XCTAssertNil(locked.applyingTimelineTrackState(targets, property: .hidden, enabled: true))
        XCTAssertNil(project.applyingTimelineTrackState([.overlay(a.id), .overlay(UUID())], property: .hidden, enabled: true))
        let unlocked = try XCTUnwrap(locked.applyingTimelineTrackState(targets, property: .locked, enabled: false))
        let hidden = try XCTUnwrap(unlocked.applyingTimelineTrackState(targets, property: .hidden, enabled: true))
        XCTAssertTrue(hidden.canvasOverlays.allSatisfy { $0.hidden == true })
        XCTAssertEqual(hidden.clips, project.clips)
        XCTAssertEqual(hidden.cues, project.cues)
        let restored = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(hidden))
        XCTAssertTrue(restored.canvasOverlays.allSatisfy { $0.hidden == true })
        let shown = try XCTUnwrap(restored.applyingTimelineTrackState(targets, property: .hidden, enabled: false))
        XCTAssertEqual(shown.canvasOverlays, project.canvasOverlays)
        XCTAssertEqual(TimelineManagedTrackState(count: 2, lockedCount: 1, hiddenCount: 1).canChangeVisibility, false)
    }

    func testQA68LinkedAndCompoundTrackMutePreservesIndependentAudio() throws {
        let a = EditClip(fileName: "a.mov", sourceDuration: 6, end: 6)
        let b = EditClip(fileName: "b.mov", sourceDuration: 4, end: 4)
        let music = AudioCue(file: "music.m4a", label: "music", start: 0, volume: 0.4)
        var project = EditProject(name: "group", clips: [a,b], cues: [music])
        let group = try XCTUnwrap(project.groupMainClips([a.id,b.id]))
        XCTAssertTrue(project.setCompoundGain(group, gain: 0.5))
        let locked = try XCTUnwrap(project.applyingTimelineTrackState([.cue(b.id)], property: .locked, enabled: true))
        XCTAssertNil(locked.applyingTimelineTrackState([.compoundAudio(group), .cue(music.id)], property: .hidden, enabled: true))
        let muted = try XCTUnwrap(project.applyingTimelineTrackState([.compoundAudio(group)], property: .hidden, enabled: true))
        XCTAssertEqual(muted.id, project.id)
        XCTAssertTrue(muted.clips.allSatisfy { $0.compoundAudioMuted == true })
        XCTAssertNil(muted.applyingTimelineTrackState([.compoundAudio(group)], property: .hidden, enabled: true))
        XCTAssertEqual(muted.clips.map(\.groupGain), project.clips.map(\.groupGain))
        XCTAssertEqual(muted.cues, project.cues)
        let unmuted = try XCTUnwrap(muted.applyingTimelineTrackState([.compoundAudio(group)], property: .hidden, enabled: false))
        XCTAssertEqual(unmuted.clips, project.clips)
        XCTAssertEqual(unmuted.cues, project.cues)
    }

    func testCenteredTransportKeepsPlaybackAtExactCenter() {
        for precision in [false, true] {
            for width: CGFloat in [0, 80, 132, 240, 282, 308, 320, 440, 768] {
                let layout = EditorCenteredTransportLayout(width: width, precision: precision)
                XCTAssertEqual(layout.centerWidth + 2 * layout.sideWidth, width, accuracy: 0.001)
                XCTAssertEqual(layout.sideWidth + layout.centerWidth / 2, width / 2, accuracy: 0.001)
                XCTAssertLessThanOrEqual(layout.historyButtonWidth * 2, layout.sideWidth + 0.001)
                if width >= 308 {
                    XCTAssertEqual(layout.historyButtonWidth, 44, accuracy: 0.001)
                    XCTAssertEqual(layout.transportButtonWidth, 44, accuracy: 0.001)
                }
            }
        }
    }

    func testQA72PlaybackToolbarWidthAndZoomFallback() {
        for preferred: CGFloat in [44, 48] {
            for precision in [false, true] {
                let count: CGFloat = precision ? 3 : 1
                for width in stride(from: 0, through: 1600, by: 1) {
                    let available = CGFloat(width)
                    let layout = EditorCenteredTransportLayout(width: available, precision: precision, preferredButtonWidth: preferred)
                    XCTAssertEqual(layout.sideWidth + layout.centerWidth / 2, available / 2, accuracy: 0.001)
                    XCTAssertEqual(layout.centerWidth + layout.sideWidth * 2, available, accuracy: 0.001)
                    XCTAssertLessThanOrEqual(layout.historyButtonWidth * 2, layout.sideWidth + 0.001)
                    XCTAssertGreaterThanOrEqual(layout.transportButtonWidth, 0)
                    XCTAssertEqual(layout.showsQuickZoom, available >= preferred * (count + 4))
                    if layout.showsQuickZoom {
                        XCTAssertEqual(layout.transportButtonWidth, preferred, accuracy: 0.001)
                        XCTAssertEqual(layout.historyButtonWidth, preferred, accuracy: 0.001)
                    }
                }
            }
        }
        let invalid = EditorCenteredTransportLayout(width: .nan, precision: true)
        XCTAssertEqual(invalid.centerWidth, 0)
        XCTAssertFalse(invalid.showsQuickZoom)
    }

    func testInlineBoundariesDoNotReserveAnExtraTimelineRow() {
        for landscape in [false, true] {
            let withStrip = EditorWorkspaceHeights.streamlined(available: 440, landscape: landscape, quick: true,
                previewFraction: 0.4, workFraction: 0.25, mainLaneHeight: 56, hasTransitions: true)
            let inline = EditorWorkspaceHeights.streamlined(available: 440, landscape: landscape, quick: true,
                previewFraction: 0.4, workFraction: 0.25, mainLaneHeight: 56, hasTransitions: false)
            XCTAssertEqual(withStrip.minTimeline - inline.minTimeline, 40, accuracy: 0.001)
            XCTAssertEqual(inline.work, EditorToolbarMetrics.rowHeight, accuracy: 0.001)
        }
    }

    func testMediaBoundaryGroupsKeepEndpointsAndTransitionsAccessible() {
        var first = EditClip(fileName: "a.mp4", sourceDuration: 1, end: 1)
        let second = EditClip(fileName: "b.mp4", sourceDuration: 1, end: 1)
        first.transitionOut = "dissolve"
        first.transitionTarget = second.id
        first.transitionBefore = 0.2; first.transitionAfter = 0.2
        let clips = [first, second]
        for scale: CGFloat in [5, 10, 40, 80] {
            let groups = TimelineMediaBoundary.groups(in: clips, center: 1, width: 240, pixelsPerSecond: scale)
            let boundaries = groups.flatMap(\.boundaries)
            XCTAssertEqual(boundaries.map(\.id), [0, 1, 2])
            XCTAssertNil(boundaries[0].leftID)
            XCTAssertEqual(boundaries[0].rightID, first.id)
            XCTAssertTrue(boundaries[1].isInterior)
            XCTAssertTrue(boundaries[1].hasTransition)
            XCTAssertEqual(boundaries[1].rightID, second.id)
            XCTAssertNil(boundaries[2].rightID)
            for (a, b) in zip(groups, groups.dropFirst()) {
                XCTAssertGreaterThanOrEqual(b.x - a.x, 40)
            }
        }
        let single = TimelineMediaBoundary.groups(in: [second], center: 0.5, width: 240, pixelsPerSecond: 60)
        XCTAssertEqual(single.flatMap(\.boundaries).map(\.id), [0, 1])
        XCTAssertTrue(TimelineMediaBoundary.groups(in: [], center: 0, width: 240, pixelsPerSecond: 60).isEmpty)
    }

    func testTransitionButtonsKeepSeparateTouchTargetsAtSmallZoom() {
        let clips = (0..<4).map { index in
            EditClip(fileName: "\(index).mp4", sourceDuration: 1, end: 1)
        }
        let compact = TimelineTransitionBoundary.visible(in: clips, center: 2, width: 220, pixelsPerSecond: 10)
        XCTAssertEqual(compact.map(\.x), [100, 110, 120])
        let chosen = TimelineTransitionBoundary.buttonIDs(compact, selected: clips[0].id, width: 220)
        XCTAssertEqual(chosen, Set([clips[0].id]))
        let expanded = TimelineTransitionBoundary.visible(in: clips, center: 2, width: 220, pixelsPerSecond: 60)
        XCTAssertEqual(TimelineTransitionBoundary.buttonIDs(expanded, selected: clips[0].id, width: 220).count, 3)
    }

    @MainActor
    func testDuplicateAndFreezePreserveDecodedFrameOrientation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        var project = EditProject(name: "orientation", clips: [], canvas: "1:1")
        let url = library.projectFile("source.mp4", projectID: project.id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 32, width: 64, height: 32))
        }
        let length = try await StillImageMovieWriter.write(imageData: try XCTUnwrap(image.pngData()), to: url, duration: 1)
        let clip = EditClip(fileName: url.lastPathComponent, sourceDuration: length, end: length)
        let freezeURL = library.projectFile("freeze.mp4", projectID: project.id)
        _ = try await AdvancedMediaProcessor.shared.freeze(url: url, clip: clip, at: 0.5, duration: 0.5, output: freezeURL)

        func sample(_ image: CGImage, y: Int) throws -> [UInt8] {
            let crop = try XCTUnwrap(image.cropping(to: CGRect(x: image.width / 2, y: y, width: 1, height: 1)))
            var rgba = [UInt8](repeating: 0, count: 4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let ctx = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                ctx.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            XCTAssertTrue(ok)
            return rgba
        }
        func assertOrientation(_ image: CGImage) throws {
            let top = try sample(image, y: image.height / 4)
            let bottom = try sample(image, y: image.height * 3 / 4)
            XCTAssertGreaterThan(top[0], 150)
            XCTAssertLessThan(top[2], 100)
            XCTAssertGreaterThan(bottom[2], 150)
            XCTAssertLessThan(bottom[0], 100)
        }

        for file in [url, freezeURL] {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
            generator.appliesPreferredTrackTransform = true
            let (frame, _) = try await generator.image(at: CMTime(seconds: 0.2, preferredTimescale: 600))
            try assertOrientation(frame)
        }
        project.clips = [clip]
        _ = try XCTUnwrap(project.duplicateMainClip(id: clip.id))
        for custom in [false, true] {
            let result = try await CompositionBuilder.make(project: project, library: library, quality: .p480, forceCustomVideoComposition: custom)
            let tracks = try await result.composition.loadTracks(withMediaType: .video)
            XCTAssertEqual(tracks.count, 2)
            let generator = AVAssetImageGenerator(asset: result.composition)
            generator.videoComposition = result.videoComposition
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            for seconds in [length - 1.0 / 30, length, length + 1.0 / 30, length + 0.5] {
                let (image, _) = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
                try assertOrientation(image)
            }
        }
    }

    @MainActor
    func testAdvancedMediaGeneratesReadableDerivedClips() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let original = directory.appendingPathComponent("source.mp4")
        let image = UIGraphicsImageRenderer(size:CGSize(width:64,height:36)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x:0,y:0,width:64,height:36))
        }
        let length = try await StillImageMovieWriter.write(imageData:try XCTUnwrap(image.pngData()),to:original,duration:1)
        let clip = EditClip(fileName:"source.mp4",sourceDuration:length,end:length)
        let processor = AdvancedMediaProcessor.shared
        let curve = try await processor.speedCurve(url:original,clip:clip,curve:SpeedCurve(rates:[2,2,2,2,2]),
            output:directory.appendingPathComponent("curve.mp4"))
        XCTAssertEqual(curve,0.5,accuracy:0.12)
        let reversedURL = directory.appendingPathComponent("reverse.mp4")
        let reverse = try await processor.reverse(url:original,clip:clip,settings:ReverseVideoSettings(frameRate:60),output:reversedURL) { _ in }
        XCTAssertEqual(reverse,1,accuracy:0.12)
        XCTAssertGreaterThanOrEqual(reverse,clip.duration)
        let reversedTracks = try await AVURLAsset(url:reversedURL).loadTracks(withMediaType:.video)
        let rate = try await XCTUnwrap(reversedTracks.first).load(.nominalFrameRate)
        XCTAssertEqual(rate,60,accuracy:0.5)
        let freeze = try await processor.freeze(url:original,clip:clip,at:0.5,duration:1.5,
            output:directory.appendingPathComponent("freeze.mp4"))
        XCTAssertEqual(freeze,1.5,accuracy:0.12)
    }

    @MainActor
    func testAdvancedMaskAndChromaAffectActualCompositionPixels() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let library = ProjectLibrary(documentsDirectory:directory)
        var project = EditProject(name:"advanced pixels",clips:[],canvas:"1:1")
        let url = library.projectFile("source.mp4",projectID:project.id)
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        let image = UIGraphicsImageRenderer(size:CGSize(width:48,height:48)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x:0,y:0,width:48,height:48))
        }
        _ = try await StillImageMovieWriter.write(imageData:try XCTUnwrap(image.pngData()),to:url,duration:1)
        var clip = EditClip(fileName:url.lastPathComponent,sourceDuration:1,end:1)
        clip.backdrop = "solid_00FF00"
        clip.advancedMask = AdvancedMask(shape:"ellipse",scale:0.6)
        project.clips = [clip]
        func pixel(_ image: CGImage, x: Int, y: Int) throws -> [UInt8] {
            let crop = try XCTUnwrap(image.cropping(to:CGRect(x:x,y:y,width:1,height:1)))
            var rgba = [UInt8](repeating:0,count:4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let ctx = CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
                ctx.draw(crop,in:CGRect(x:0,y:0,width:1,height:1))
                return true
            }
            XCTAssertTrue(ok)
            return rgba
        }
        let masked = try await CompositionBuilder.make(project:project,library:library,quality:.p480)
        let frame = try await EditorPausedFrameRenderer.shared.frame(asset:masked.composition,videoComposition:masked.videoComposition,time:0.5)
        let center = try pixel(frame,x:frame.width/2,y:frame.height/2)
        let corner = try pixel(frame,x:5,y:5)
        XCTAssertGreaterThan(center[0],center[1])
        XCTAssertGreaterThan(corner[1],corner[0])
        clip.advancedMask = nil
        clip.advancedChroma = AdvancedChroma(red:1,green:0,blue:0)
        project.clips = [clip]
        let keyed = try await CompositionBuilder.make(project:project,library:library,quality:.p480)
        let keyedFrame = try await EditorPausedFrameRenderer.shared.frame(asset:keyed.composition,videoComposition:keyed.videoComposition,time:0.5)
        let keyedCenter = try pixel(keyedFrame,x:keyedFrame.width/2,y:keyedFrame.height/2)
        XCTAssertGreaterThan(keyedCenter[1],keyedCenter[0])
    }

}

extension ProjectModelTests {
    func testP1CompoundGroupsPreserveSourcesAndRequireAdjacency() throws {
        let a = EditClip(fileName: "a.mov", sourceDuration: 5, end: 5)
        let b = EditClip(fileName: "b.mov", sourceDuration: 4, end: 4)
        let c = EditClip(fileName: "c.mov", sourceDuration: 3, end: 3)
        var project = EditProject(name: "compound", clips: [a,b,c])
        XCTAssertNil(project.groupMainClips([a.id,c.id]))
        let group = try XCTUnwrap(project.groupMainClips([a.id,b.id]))
        XCTAssertEqual(project.duration, 12, accuracy: 0.0001)
        XCTAssertEqual(project.compoundMembers(for: group).map(\.fileName), ["a.mov","b.mov"])
        XCTAssertNil(project.groupMainClips([b.id,c.id]))
        XCTAssertTrue(project.moveCompoundGroup(group, direction: 1))
        XCTAssertEqual(project.clips.map(\.id), [c.id,a.id,b.id])
        let data = try JSONEncoder().encode(project)
        var restored = try JSONDecoder().decode(EditProject.self, from: data)
        restored.ungroupMainClips(group)
        XCTAssertEqual(restored.clips, [c,a,b])
    }

    func testP1MosaicMissingDetectionIsFailClosedAndSourceTimeStable() throws {
        let rect = CGRect(x: 0.1, y: 0.3, width: 0.2, height: 0.15)
        let moved = rect.offsetBy(dx: 0.04, dy: 0)
        let analysis = SubjectMotionAnalysis(sourceFile: "a.mov", samples: [
            .init(time: 5, boxes: [rect]), .init(time: 5.1, boxes: [moved]),
            .init(time: 5.2, boxes: [])
        ], strength: 0.9, padding: 0.35, blur: false)
        XCTAssertNil(analysis.privacyBoxes(at: 4.8))
        XCTAssertNil(analysis.privacyBoxes(at: 5.15))
        XCTAssertTrue(try XCTUnwrap(analysis.privacyBoxes(at: 5.05)).contains(rect.union(moved)))
        var clip = EditClip(fileName: "a.mov", sourceDuration: 10, start: 5, end: 6, speed: 2)
        clip.subjectMosaic = analysis
        let piece = DerivedClipEdit.slice(clip, from: 0.025, to: 0.5, id: UUID())
        XCTAssertEqual(piece.start, 5.05, accuracy: 0.00001)
        XCTAssertEqual(piece.subjectMosaic, analysis)
        XCTAssertTrue(CompositionBuilder.requiresCustomClipRendering(piece))
        var noMosaic = piece; noMosaic.subjectMosaic = nil; noMosaic.start = piece.end; noMosaic.end = 7
        XCTAssertEqual(PreviewClipOptimizer.coalesced([piece, noMosaic]).count, 2)
    }

    func testP1MulticamSwitchPreservesDurationAndAllSourceReferences() throws {
        var clip = EditClip(fileName: "a.mov", sourceDuration: 8, start: 3, end: 6)
        clip.originalAudioDetached = true
        clip.multicam = MulticamClipSettings(id: UUID(), angles: [
            .init(file: "a.mov", start: 2, end: 8, sourceDuration: 9),
            .init(file: "b.mov", start: 5, end: 11, sourceDuration: 14)
        ], active: 0)
        let changed = try XCTUnwrap(clip.multicam?.switching(clip, to: 1))
        XCTAssertEqual(changed.start, 6, accuracy: 0.0001)
        XCTAssertEqual(changed.end, 9, accuracy: 0.0001)
        XCTAssertEqual(changed.duration, clip.duration, accuracy: 0.0001)
        XCTAssertEqual(changed.id, clip.id)
        let project = EditProject(name: "sync", clips: [changed])
        let files = ProjectBackupInput.requiredFiles(project: project, history: EditorHistory())
        XCTAssertTrue(files.isSuperset(of: ["a.mov", "b.mov"]))
    }

    func testP1MulticamAudioSyncRejectsConstantAudio() {
        let waveform = AudioWaveform(start: 0, duration: 6, peaks: Array(repeating: 0.1, count: 300))
        XCTAssertNil(MulticamAudioSync.offset(reference: waveform, other: waveform))
    }
}

extension ProjectModelTests {
    func testQA66WholeCompoundScopeAndAtomicEditing() throws {
        let outside = EditClip(fileName: "outside.mov", sourceDuration: 2, end: 2)
        var a = EditClip(fileName: "a.mov", sourceDuration: 12, end: 10)
        a.start = 2; a.speed = 2
        var b = EditClip(fileName: "b.mov", sourceDuration: 8, end: 6)
        b.start = 2; b.speed = 0.5
        var project = EditProject(name: "Whole", clips: [outside,a,b])
        let group = try XCTUnwrap(project.groupMainClips([a.id,b.id]))
        let scope = try XCTUnwrap(project.compoundEditScope(group))
        XCTAssertEqual(scope.duration, 12, accuracy: 0.000001)
        XCTAssertEqual(scope.segment(at: 4)?.clip.id, b.id)
        XCTAssertEqual(try XCTUnwrap(scope.segment(at: 5)).sourceTime(5), 2.5, accuracy: 0.000001)
        let curve = SpeedCurve(rates: [0.5,1,2,3,4])
        let total = scope.segments.reduce(0.0) { value, segment in
            value + scope.curveSegments(curve, for: segment).reduce(0.0) { $0+$1.length }
        }
        XCTAssertEqual(total,curve.duration(from:0,to:scope.duration),accuracy:0.000001)
        var draft = AdvancedVisualDraft(clip:scope.members[0],compoundScope:scope,compoundTab:.chroma)
        draft.clip.advancedChroma = AdvancedChroma()
        let updated = draft.applying(to:project)
        XCTAssertEqual(updated.clips[0],outside)
        XCTAssertTrue(updated.compoundMembers(for:group).allSatisfy{$0.advancedChroma != nil})
        XCTAssertEqual(updated.clips[1].fileName,a.fileName)
        XCTAssertEqual(updated.clips[2].fileName,b.fileName)
        // First member is already off; an explicit group reset must clear the other.
        var mixed=project; mixed.clips[2].advancedChroma=AdvancedChroma()
        let mixedScope=try XCTUnwrap(mixed.compoundEditScope(group))
        var reset=AdvancedVisualDraft(clip:mixedScope.members[0],compoundScope:mixedScope,compoundTab:.chroma)
        reset.compoundTouched=true
        XCTAssertTrue(reset.applying(to:mixed).compoundMembers(for:group).allSatisfy{$0.advancedChroma==nil})
        let before=project.clips
        XCTAssertTrue(project.editCompound(scope){$0.automaticCutout="person"})
        XCTAssertFalse(project.editCompound(scope){$0.automaticCutout=nil})
        XCTAssertTrue(project.compoundMembers(for:group).allSatisfy{$0.automaticCutout=="person"})
        XCTAssertEqual(project.clips[0],before[0])
        let data=try JSONEncoder().encode(project)
        XCTAssertEqual(try JSONDecoder().decode(EditProject.self,from:data).clips,project.clips)
    }

    func testQA66CompoundMosaicSourceMappingAndSmartReview() throws {
        var a=EditClip(fileName:"a.mov",sourceDuration:10,end:8);a.start=2;a.speed=2
        var b=EditClip(fileName:"b.mov",sourceDuration:10,end:6);b.start=2;b.speed=0.5
        var project=EditProject(name:"Whole",clips:[a,b])
        let id=try XCTUnwrap(project.groupMainClips([a.id,b.id]))
        let scope=try XCTUnwrap(project.compoundEditScope(id))
        let clip=scope.displayClip
        let draft=MosaicWorkspaceDraft(revision:EditorProjectState(project:project),clip:clip,
            url:URL(fileURLWithPath:"/tmp/a.mov"),time:0,compound:scope)
        let sample=MosaicTrackSample(time:4,box:CGRect(x:0.1,y:0.2,width:0.3,height:0.4))
        let track=MosaicTrack(start:3,end:5,samples:[sample])
        let source=MosaicTrackSet(tracks:[track])
        var aggregate=MosaicTrackSet(), owners:[UUID:UUID]=[:]
        draft.append(source,segment:scope.segments[0],to:&aggregate,owners:&owners)
        draft.append(source,segment:scope.segments[1],to:&aggregate,owners:&owners)
        XCTAssertEqual(aggregate.tracks.count,2)
        XCTAssertNotEqual(aggregate.tracks[0].id,aggregate.tracks[1].id)
        XCTAssertEqual(draft.sourceSet(aggregate,owners:owners,segment:scope.segments[0]).tracks,[track])
        XCTAssertEqual(draft.sourceSet(aggregate,owners:owners,segment:scope.segments[1]).tracks[0].samples,[sample])
        let plan=SmartClipEditPlan(original:clip,mode:.transients,ranges:[0..<1,1..<5,5..<scope.duration],compound:scope)
        XCTAssertTrue(project.applySmartClipEdit(plan))
        XCTAssertEqual(project.duration,scope.duration,accuracy:0.000001)
        XCTAssertEqual(project.compoundMembers(for:id).count,4)
        XCTAssertEqual(Set(project.clips.map(\.fileName)),Set(["a.mov","b.mov"]))
    }

    func testP1CompoundScopeBoundariesAndCommonDrafts() throws {
        let outside = EditClip(fileName: "outside.mov", sourceDuration: 2, end: 2)
        var a = EditClip(fileName: "a.mov", sourceDuration: 2, end: 2)
        let b = EditClip(fileName: "b.mov", sourceDuration: 2, end: 2)
        a.transitionOut = "dissolve"; a.transitionTarget = b.id
        a.transitionBefore = 0.2; a.transitionAfter = 0.2
        var project = EditProject(name: "Group", clips: [outside, a, b])
        let group = try XCTUnwrap(project.groupMainClips([a.id, b.id]))
        let exterior = TimelineMediaBoundary.groups(in: project.clips, center: 3, width: 600, pixelsPerSecond: 60)
        XCTAssertEqual(exterior.flatMap(\.boundaries).map(\.id), [0, 1, 3])
        let interior = TimelineMediaBoundary.groups(in: project.clips, center: 4, width: 600, pixelsPerSecond: 60, internalGroup: group)
        XCTAssertEqual(interior.flatMap(\.boundaries).map(\.id), [1, 2, 3])
        XCTAssertTrue(interior.flatMap(\.boundaries)[1].hasTransition)
        let inserted = EditClip(fileName: "insert.mov", sourceDuration: 1, end: 1)
        XCTAssertNil(project.insertMainMedia([inserted], before: b.id))
        XCTAssertNotNil(project.insertMainMedia([inserted], before: b.id, internalGroup: group))
        XCTAssertEqual(project.compoundMembers(for: group).count, 3)
        let first = try XCTUnwrap(project.compoundMembers(for: group).first)
        var effect = VideoEffectDraft(clip: first, compoundGroup: group, compoundDuration: 5)
        let id = effect.choose("blur")
        effect.set(.intensity, value: 0.5, id: id)
        project.clips = effect.applying(to: project.clips)
        XCTAssertNil(project.clips.first?.compoundAppearance)
        XCTAssertTrue(project.compoundMembers(for: group).allSatisfy { $0.compoundAppearance?.effect == "blur" })
        var motion = VisualMotionDraft(target: .main(first.id), label: "Group", timelineStart: 2, duration: 5,
            origin: 0, rate: 0.2, fallback: VisualMotionValue(), tracks: VisualMotionTracks(), storageEnd: 1)
        motion.compoundGroup = group
        XCTAssertTrue(motion.addKeyIfMissing(at: 4.5))
        project = motion.applying(to: project)
        XCTAssertTrue(project.compoundMembers(for: group).allSatisfy { $0.compoundAppearance?.motion.isEmpty == false })
        XCTAssertTrue(project.compoundMembers(for: group).allSatisfy { $0.mainMotion == nil })
        XCTAssertNil(project.clips.first?.compoundAppearance)
    }

    func testP1CompoundIntervalTrimAndGroupedDrag() throws {
        var a = EditClip(fileName: "a.mov", sourceDuration: 6, start: 1, end: 5, speed: 2)
        var b = EditClip(fileName: "b.mov", sourceDuration: 6, end: 4)
        let c = EditClip(fileName: "c.mov", sourceDuration: 3, end: 3)
        let group = UUID()
        a.compoundGroupID = group; b.compoundGroupID = group
        let segments = [TimelineMainSegment(clip: a,start: 0),TimelineMainSegment(clip: b,start: 2),TimelineMainSegment(clip: c,start: 6)]
        let move = try XCTUnwrap(TimelineMainReorderPlan.make(segments: segments, source: 1, delta: 6))
        XCTAssertEqual(move.movingRange, 0...1)
        XCTAssertEqual(move.target, 1)
        XCTAssertEqual(move.offset(index: 0), 6)
        XCTAssertEqual(move.offset(index: 1), 6)
        XCTAssertEqual(move.offset(index: 2), -6)
        var project = EditProject(name: "Trim", clips: [a,b,c])
        XCTAssertTrue(project.trimCompoundGroup(group, keeping: 0.5...4))
        XCTAssertEqual(project.clips.map(\.id), [a.id,b.id,c.id])
        XCTAssertEqual(project.clips[0].start, 2, accuracy: 0.0001)
        XCTAssertEqual(project.clips[1].end, 2, accuracy: 0.0001)
        XCTAssertEqual(project.duration, 6.5, accuracy: 0.0001)
        XCTAssertTrue(project.trimCompoundGroup(group, keeping: 1.5...3.5))
        XCTAssertEqual(project.clips.map(\.id), [b.id,c.id])
        XCTAssertNil(project.clips[0].compoundGroupID)
    }

    func testP1MultipleTargetLossAndTailCorrection() throws {
        let a = CGRect(x: 0.1,y: 0.1,width: 0.1,height: 0.1)
        let b = CGRect(x: 0.6,y: 0.6,width: 0.1,height: 0.1)
        let original = SubjectMotionAnalysis(sourceFile: "a.mov", samples: [
            .init(time: 0, boxes: [a,b]), .init(time: 0.1, boxes: [a,b]),
            .init(time: 0.2, boxes: [a]), .init(time: 0.3, boxes: [])
        ], strength: 0.8, padding: 0.4, blur: false)
        XCTAssertNotNil(original.privacyBoxes(at: 0.05))
        XCTAssertNil(original.privacyBoxes(at: 0.15))
        XCTAssertEqual(original.reviewGaps(in: 0...0.3), [0.1...0.3])
        let correction = SubjectMotionAnalysis(sourceFile: "a.mov", samples: [
            .init(time: 0.15, boxes: [a,b]), .init(time: 0.25, boxes: [a,b]), .init(time: 0.3, boxes: [a,b])
        ], strength: 0.9, padding: 0.35, blur: false)
        let revised = original.replacingTail(with: correction, from: 0.15)
        XCTAssertEqual(revised.samples.count, 5)
        XCTAssertEqual(revised.strength, 0.8)
        XCTAssertEqual(revised.padding, 0.4)
        XCTAssertNotNil(revised.privacyBoxes(at: 0.2))
        XCTAssertTrue(revised.reviewGaps(in: 0...0.3).isEmpty)
    }

    func testP1OptionalRotationIsCompatibleWithOldProjects() throws {
        let legacy = Data(#"{"time":1,"x":0.02,"y":0.01}"#.utf8)
        let sample = try JSONDecoder().decode(CameraMotionSample.self, from: legacy)
        XCTAssertNil(sample.rotation)
        let analysis = CameraMotionAnalysis(sourceFile: "a.mov", samples: [
            sample, .init(time: 1.1,x: 0.04,y: 0.03,rotation: 0.06)
        ], strength: 1, zoom: 1.1)
        XCTAssertEqual(analysis.rotation(at: 1.05), 0.03, accuracy: 0.00001)
        XCTAssertEqual(analysis.rotation(at: 2), 0)
    }

    func testP1MulticamReferenceMetadataRoundTrip() throws {
        let group = UUID()
        let cue = AudioCue(file: "angle.mov",label: AppString.p1MulticamReference.rawValue,start: 1,
                           sourceStart: 3,length: 2,multicamReferenceID: group,multicamReferenceAngle: 1,kind: "extracted")
        let decoded = try JSONDecoder().decode(AudioCue.self, from: JSONEncoder().encode(cue))
        XCTAssertEqual(decoded.multicamReferenceID, group)
        XCTAssertEqual(decoded.multicamReferenceAngle, 1)
        XCTAssertEqual(decoded, cue)
    }
}

extension ProjectModelTests {
    func testCompoundStaticStylePreservesExistingKeysAndRendersWithoutKeys() throws {
        let a = EditClip(fileName: "a.mov", sourceDuration: 4, end: 4)
        let b = EditClip(fileName: "b.mov", sourceDuration: 4, end: 4)
        var project = EditProject(name: "Group", clips: [a, b])
        let group = try XCTUnwrap(project.groupMainClips([a.id, b.id]))
        var draft = VisualMotionDraft(target: .main(a.id), label: "Group", timelineStart: 0,
            duration: 8, origin: 0, rate: 0.125, fallback: VisualMotionValue(), tracks: VisualMotionTracks())
        draft.compoundGroup = group
        draft.setCompoundStatic(.opacity, point: CGPoint(x: 0.5, y: 0), at: 3)
        XCTAssertTrue(draft.hasChanges)
        XCTAssertTrue(draft.tracks.isEmpty)
        project = draft.applying(to: project)
        let span = try XCTUnwrap(CompoundRenderSpan.make(project.clips)[group])
        XCTAssertEqual(span.appearance.value(at: 0.8).opacity, 0.5)
        let bounds = CGRect(x: 0, y: 0, width: 32, height: 32)
        let input = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: bounds)
        let output = FrameRenderPipeline.compoundImage(input, span: span, time: 4, bounds: bounds)
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { bytes in
            if let address = bytes.baseAddress {
                CIContext().render(output, toBitmap: address, rowBytes: 4, bounds: CGRect(x: 16, y: 16, width: 1, height: 1),
                    format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            }
        }
        XCTAssertGreaterThan(pixel[0], 0)
        XCTAssertLessThan(pixel[0], 255)
        var tracks = VisualMotionTracks()
        tracks.scale = [MotionPoint(time: 0, x: 1, y: 0, easing: "linear"), MotionPoint(time: 1, x: 2, y: 0, easing: "linear")]
        var animated = VisualMotionDraft(target: .main(a.id), label: "Group", timelineStart: 0,
            duration: 8, origin: 0, rate: 0.125, fallback: VisualMotionValue(), tracks: tracks)
        animated.compoundGroup = group
        animated.setCompoundStatic(.scale, point: CGPoint(x: 2, y: 0), at: 4)
        XCTAssertEqual(animated.tracks.scale?.map(\.time), tracks.scale?.map(\.time))
        XCTAssertEqual(animated.tracks.scale?.map(\.easing), tracks.scale?.map(\.easing))
        XCTAssertEqual(animated.value(at: 4).scale, 2, accuracy: 0.00001)
        let encoded = try JSONEncoder().encode(project)
        XCTAssertEqual(try JSONDecoder().decode(EditProject.self, from: encoded).clips, project.clips)
    }

    @MainActor
    func testEditorSaveHistoryTransactionRollsBackIndexFailureAndRecoversInterruptedCommit() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ProjectLibrary(documentsDirectory: directory)
        let initial = EditProject(name: "Old", clips: [])
        let first = EditorHistory(undo: [EditorSnapshot(clips: [], name: "Before")])
        XCTAssertTrue(library.save(initial, history: first))
        let oldHistory = library.loadHistory(projectID: initial.id)
        let index = directory.appendingPathComponent("projects.json")
        let indexBytes = try Data(contentsOf: index)
        try FileManager.default.removeItem(at: index)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
        var updated = initial; updated.name = "New"
        let second = EditorHistory(undo: [EditorSnapshot(clips: [], name: "Old")])
        XCTAssertFalse(library.save(updated, history: second))
        XCTAssertEqual(library.projects.first?.name, "Old")
        XCTAssertEqual(library.loadHistory(projectID: initial.id), oldHistory)
        try FileManager.default.removeItem(at: index)
        try indexBytes.write(to: index)
        let root = directory.appendingPathComponent("Projects")
        let history = root.appendingPathComponent("history_" + initial.id.uuidString + ".json")
        let journal = root.appendingPathComponent(".history-journal-" + initial.id.uuidString)
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: false)
        try FileManager.default.copyItem(at: history, to: journal.appendingPathComponent("previous"))
        let pending = UUID()
        try JSONEncoder().encode(pending).write(to: journal.appendingPathComponent("revision"))
        try JSONEncoder().encode(EditorHistory(undo: second.undo, revision: pending)).write(to: history)
        let reopened = ProjectLibrary(documentsDirectory: directory)
        XCTAssertEqual(reopened.loadHistory(projectID: initial.id), oldHistory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
        XCTAssertTrue(reopened.save(updated, history: second))
        XCTAssertEqual(reopened.projects.first?.name, "New")
        XCTAssertEqual(reopened.loadHistory(projectID: initial.id).undo, second.undo)
    }

    func testP1CommercialCompoundStyleContinuityUndoAndRender() throws {
        let a=EditClip(fileName:"a.mov",sourceDuration:4,end:4)
        let b=EditClip(fileName:"b.mov",sourceDuration:6,end:6)
        var project=EditProject(name:"Group",clips:[a,b])
        let group=try XCTUnwrap(project.groupMainClips([a.id,b.id]))
        var style=CompoundAppearance()
        style.addKey(at:0,value:VisualMotionValue(),easing:"linear")
        style.addKey(at:1,value:VisualMotionValue(position:CGPoint(x:0.75,y:0.5),scale:2,rotation:20,opacity:0.5),easing:"linear")
        XCTAssertTrue(project.setCompoundAppearance(group,appearance:style))
        let encoded=try JSONEncoder().encode(project)
        let decoded=try JSONDecoder().decode(EditProject.self,from:encoded)
        XCTAssertEqual(decoded.clips,project.clips)
        let span=try XCTUnwrap(CompoundRenderSpan.make(project.clips)[group])
        XCTAssertEqual(span.duration,10,accuracy:0.00001)
        XCTAssertEqual(span.appearance.value(at:span.progress(at:4)).scale,1.4,accuracy:0.00001)
        let bounds=CGRect(x:0,y:0,width:64,height:64)
        let source=CIImage(color:CIColor(red:1,green:0,blue:0)).cropped(to:bounds)
        let out=FrameRenderPipeline.compoundImage(source,span:span,time:5,bounds:bounds)
        XCTAssertEqual(out.extent,bounds)
        XCTAssertTrue(project.trimCompoundGroup(group,keeping:4...10))
        XCTAssertEqual(project.clips.count,1)
        XCTAssertEqual(project.clips.first?.compoundAppearance,style)
        XCTAssertEqual(project.clips.first?.compoundGroupID,group)
        project.ungroupMainClips(group)
        XCTAssertNil(project.clips.first?.compoundAppearance)
    }

    func testP1CommercialReframeKeysAreSourceTimedAndResettable() throws {
        let rect=CGRect(x:0.2,y:0.2,width:0.2,height:0.2)
        var analysis=SubjectMotionAnalysis(sourceFile:"a.mov",samples:[.init(time:2,boxes:[rect]),.init(time:2.1,boxes:[rect])],strength:0.9,padding:0.35,blur:false)
        analysis.setCenterKey(at:2,point:CGPoint(x:0.1,y:0.5))
        analysis.setCenterKey(at:4,point:CGPoint(x:0.9,y:0.5))
        XCTAssertEqual(try XCTUnwrap(analysis.center(at:3)).x,0.5,accuracy:0.00001)
        let restored=try JSONDecoder().decode(SubjectMotionAnalysis.self,from:JSONEncoder().encode(analysis))
        XCTAssertEqual(restored,analysis)
        analysis.centerKeys=nil
        XCTAssertEqual(try XCTUnwrap(analysis.center(at:2.05)).x,0.3,accuracy:0.00001)
    }

    func testP1CommercialPerspectiveCoverageAndLegacyWarp() throws {
        let shape=CameraWarp(corners:[.init(x:0.02,y:-0.01),.init(x:-0.01,y:0.03),.init(x:0.015,y:0.01),.init(x:-0.015,y:-0.01)],row:.init(x:0.01,y:0))
        let corners=shape.targetCorners
        XCTAssertLessThanOrEqual(corners[0].x,0); XCTAssertLessThanOrEqual(corners[0].y,0)
        XCTAssertGreaterThanOrEqual(corners[2].x,1); XCTAssertGreaterThanOrEqual(corners[2].y,1)
        let mapped=shape.mapped(CGPoint(x:0,y:0))
        XCTAssertEqual(mapped.x,corners[0].x,accuracy:0.000001)
        XCTAssertEqual(mapped.y,corners[0].y,accuracy:0.000001)
        let identity=CameraWarp.zero.mapped(CGPoint(x:0.3,y:0.8))
        XCTAssertEqual(identity.x,0.3,accuracy:0.000001)
        XCTAssertEqual(identity.y,0.8,accuracy:0.000001)
        var analysis=CameraMotionAnalysis(sourceFile:"a.mov",samples:[.init(time:0,x:0,y:0,shape:shape),.init(time:0.1,x:0,y:0,shape:shape)],strength:1,zoom:1)
        XCTAssertNotNil(analysis.warp(at:0.05))
        analysis.perspectiveEnabled=false; analysis.rollingShutterEnabled=false
        XCTAssertNil(analysis.warp(at:0.05))
    }

    func testP1LegacyMulticamReferenceMigrationRequiresExactAlignment() throws {
        var clip=EditClip(fileName:"a.mov",sourceDuration:12,start:2,end:7)
        clip.originalAudioDetached=true
        let settings=MulticamClipSettings(id:UUID(),angles:[
            .init(file:"a.mov",start:2,end:7,sourceDuration:12),
            .init(file:"b.mov",start:4,end:9,sourceDuration:12)],active:0)
        clip.multicam=settings
        let cue=AudioCue(file:"a.mov",label:AppString.p1MulticamReference.rawValue,
                         start:0,sourceStart:2,length:5,kind:"extracted")
        var project=EditProject(name:"legacy",clips:[clip],cues:[cue])
        let reference=try XCTUnwrap(project.resolvedMulticamReferenceCues(for:settings.id).first)
        XCTAssertEqual(reference.multicamReferenceID,settings.id)
        XCTAssertEqual(reference.multicamReferenceAngle,0)
        XCTAssertEqual(project.cues,[cue])
        project.clips=[try XCTUnwrap(settings.switching(clip,to:1))]
        XCTAssertEqual(project.resolvedMulticamReferenceCues(for:settings.id).count,1)
        project.cues?[0].sourceStart=2.2
        XCTAssertTrue(project.resolvedMulticamReferenceCues(for:settings.id).isEmpty)
        project.cues=[cue]
        project.cues?[0].label="Unrelated"
        XCTAssertTrue(project.resolvedMulticamReferenceCues(for:settings.id).isEmpty)
    }

    func testP1CommercialPCMAndTimecodeSync() throws {
        let rate=MulticamPCM.rate, lag=167
        var seed:UInt64=42
        let first=(0..<(rate*4)).map{ _ -> Float in
            seed=seed &* 6364136223846793005 &+ 1
            return Float(Int((seed>>32)&0xffff)-32768)/32768
        }
        let second=Array(repeating:Float(0),count:lag)+first
        let found=try XCTUnwrap(MulticamPCM.refine(reference:.init(values:first),other:.init(values:second),coarse:0.02))
        XCTAssertEqual(found,Double(lag)/Double(rate),accuracy:1/Double(rate))
        XCTAssertEqual(MulticamTimecode.frameCount(bytes:Data([0,0,0,42]),subtype:kCMTimeCodeFormatType_TimeCode32),42)
        XCTAssertEqual(MulticamTimecode.frameCount(bytes:Data([0,0,0,2,0,0,0,0]),subtype:kCMTimeCodeFormatType_TimeCode64),8589934592)
        XCTAssertEqual(MulticamTimecode.frameCount(bytes:Data(repeating:255,count:8),subtype:kCMTimeCodeFormatType_TimeCode64),-1)
        XCTAssertNil(MulticamTimecode.frameCount(bytes:Data([0,1]),subtype:kCMTimeCodeFormatType_TimeCode64))
        let a=MulticamTimecode(clockAtSourceZero:100,frameDuration:1.0/30,flags:0)
        let b=MulticamTimecode(clockAtSourceZero:98,frameDuration:1.0/30,flags:0)
        XCTAssertEqual(a.offset(to:b,referenceStart:0,otherStart:0),2)
        XCTAssertNil(a.offset(to:.init(clockAtSourceZero:98,frameDuration:1.0/25,flags:0),referenceStart:0,otherStart:0))
    }

    func testP1CommercialPQAndHLGReferenceMath() throws {
        XCTAssertEqual(HDRSignalMath.pqNits(0),0,accuracy:0.00001)
        XCTAssertEqual(HDRSignalMath.pqNits(1),10000,accuracy:0.01)
        XCTAssertEqual(HDRSignalMath.pqNits(0.5080784215),100,accuracy:0.01)
        XCTAssertEqual(HDRSignalMath.luminance(y:940,cb:512,cr:512,mode:.hdrPQ),10000,accuracy:0.01)
        XCTAssertEqual(HDRSignalMath.luminance(y:940,cb:512,cr:512,mode:.hdrHLG),1000,accuracy:0.1)
        XCTAssertFalse(ExportVideoSettings(codec:.h264,color:.hdrPQ).isValid)
        XCTAssertTrue(ExportVideoSettings(codec:.hevc,color:.hdrPQ).isValid)
    }
}

extension ProjectModelTests {
    func testP1CompoundSplitPreservesAnimationAndSources() throws {
        let a = EditClip(fileName: "a.mov", sourceDuration: 8, start: 2, end: 8, speed: 2)
        let b = EditClip(fileName: "b.mov", sourceDuration: 5, end: 5)
        var project = EditProject(name: "Group", clips: [a,b])
        let group = try XCTUnwrap(project.groupMainClips([a.id,b.id]))
        var style = CompoundAppearance()
        style.effect = "blur"
        style.addKey(at: 0, value: VisualMotionValue(), easing: "linear")
        style.addKey(at: 1, value: VisualMotionValue(scale: 2), easing: "easeInOut")
        XCTAssertTrue(project.setCompoundAppearance(group, appearance: style))
        XCTAssertTrue(project.setCompoundGain(group, gain: 0.5))
        let before = project.clips
        let right = try XCTUnwrap(project.splitCompoundGroup(group, at: 1.5))
        XCTAssertEqual(project.duration, 8, accuracy: 0.000001)
        XCTAssertEqual(project.clips.count, 3)
        XCTAssertEqual(project.clips[0].id, a.id)
        XCTAssertEqual(project.clips[1].id, right)
        XCTAssertEqual(project.clips[0].end, 5, accuracy: 0.000001)
        XCTAssertEqual(project.clips[1].start, 5, accuracy: 0.000001)
        XCTAssertNotEqual(project.clips[0].compoundGroupID, project.clips[1].compoundGroupID)
        XCTAssertEqual(project.clips[1].compoundGroupID, project.clips[2].compoundGroupID)
        let leftStyle = try XCTUnwrap(project.clips[0].compoundAppearance)
        let rightStyle = try XCTUnwrap(project.clips[1].compoundAppearance)
        XCTAssertEqual(leftStyle.value(at: 0.5).scale, style.value(at: 0.75/8).scale, accuracy: 0.00001)
        XCTAssertEqual(rightStyle.value(at: 0).scale, leftStyle.value(at: 1).scale, accuracy: 0.00001)
        XCTAssertEqual(rightStyle.value(at: 0.5).scale, style.value(at: 4.75/8).scale, accuracy: 0.00001)
        XCTAssertEqual(leftStyle.effectWindow.upperBound, rightStyle.effectWindow.lowerBound)
        XCTAssertTrue(project.clips.allSatisfy { $0.groupGain == 0.5 })
        let decoded = try JSONDecoder().decode(EditProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(decoded.clips, project.clips)
        project.clips = before
        XCTAssertEqual(project.compoundMembers(for: group).count, 2)
        XCTAssertNotNil(project.splitCompoundGroup(group, at: 3))
        XCTAssertEqual(project.clips.count, 2)
    }

    func testP1CompoundRateGainRippleAndLock() throws {
        var a = EditClip(fileName: "a.mov", sourceDuration: 6, end: 6, speed: 2)
        a.volume = 0.8
        var cue = try XCTUnwrap(a.linkedOriginalCue(at: 0, laneID: UUID()))
        cue.setVolumePoint(at: 1, value: 0.7)
        a.originalAudioSettings = LinkedOriginalAudioSettings(cue: cue)
        let b = EditClip(fileName: "b.mov", sourceDuration: 5, end: 5)
        let c = EditClip(fileName: "c.mov", sourceDuration: 3, end: 3)
        var project = EditProject(name: "Group", clips: [a,b,c])
        project.musicStart = 8
        let group = try XCTUnwrap(project.groupMainClips([a.id,b.id]))
        XCTAssertTrue(project.setCompoundRate(group, rate: 2))
        XCTAssertEqual(project.clips.map(\.speed), [4,2,1])
        XCTAssertEqual(project.duration, 7, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(project.musicStart), 4, accuracy: 0.00001)
        XCTAssertFalse(project.setCompoundRate(group, rate: 10))
        XCTAssertTrue(project.setCompoundGain(group, gain: 0.5))
        let member = project.clips[0]
        let linked = try XCTUnwrap(member.linkedOriginalCue(at: 0, laneID: project.id))
        let rendered = member.applyingCompoundGain(to: linked)
        XCTAssertEqual(linked.volume, 0.8, accuracy: 0.00001)
        XCTAssertEqual(rendered.volume, 0.4, accuracy: 0.00001)
        XCTAssertEqual(rendered.volumePoints, linked.volumePoints)
        let timing = try CompositionClipTiming.main(member, available: CMTimeRange(start: .zero, duration: CMTime(seconds: 6, preferredTimescale: 600)))
        let input = try XCTUnwrap(timing.mainAudio(member, cursor: .zero, projectID: project.id, hasAudio: true))
        XCTAssertEqual(input.cue.volume, 0.4, accuracy: 0.00001)
        XCTAssertEqual(input.cue.volumePoints, linked.volumePoints)
        XCTAssertTrue(project.setCompoundRate(group, rate: 1))
        XCTAssertEqual(project.clips.map(\.speed), [2,1,1])
        XCTAssertEqual(try XCTUnwrap(project.musicStart), 8, accuracy: 0.00001)
        project.clips[0].originalAudioSettings?.locked = true
        XCTAssertFalse(project.setCompoundRate(group, rate: 2))
        XCTAssertFalse(project.setCompoundGain(group, gain: 0))
        XCTAssertNil(project.splitCompoundGroup(group, at: 2))
        XCTAssertFalse(project.trimCompoundGroup(group, keeping: 1...7))
        project.clips[0].originalAudioSettings?.locked = nil
        XCTAssertTrue(project.trimCompoundGroup(group, keeping: 3...7))
        XCTAssertEqual(project.compoundMembers(for: group).count, 1)
        XCTAssertEqual(project.clips[0].groupGain, 0.5)
        project.ungroupMainClips(group)
        XCTAssertEqual(try XCTUnwrap(project.clips[0].volume), 0.5, accuracy: 0.00001)
        XCTAssertNil(project.clips[0].compoundAudioGain)
    }
}

private actor FaceMosaicProgressRecorder {
    var phases: [FaceMosaicAnalysisProgress.Phase] = []
    func append(_ status: FaceMosaicAnalysisProgress) { phases.append(status.phase) }
}

extension ProjectModelTests {
    func testP1FaceMosaicSamplingAndCheckpointValidation() throws {
        let start = 2.0, end = 902.0
        let ranges = (0..<46).compactMap { FaceMosaicSampling.range(start: start,end: end,index: $0) }
        XCTAssertEqual(ranges.count, 45)
        XCTAssertEqual(ranges.first?.lowerBound, start)
        XCTAssertEqual(ranges.last?.upperBound, end)
        XCTAssertTrue(zip(ranges,ranges.dropFirst()).allSatisfy { pair in pair.0.upperBound == pair.1.lowerBound })
        XCTAssertTrue(FaceMosaicSampling.mustDetect(elapsed: 0.1,motion: 0,hasTracks: false,reliable: true))
        XCTAssertTrue(FaceMosaicSampling.mustDetect(elapsed: 0.1,motion: 12,hasTracks: true,reliable: true))
        XCTAssertTrue(FaceMosaicSampling.mustDetect(elapsed: 0.1,motion: 0,hasTracks: true,reliable: false))
        XCTAssertTrue(FaceMosaicSampling.mustDetect(elapsed: 0.25,motion: 0,hasTracks: true,reliable: true))
        XCTAssertFalse(FaceMosaicSampling.mustDetect(elapsed: 0.1,motion: 0,hasTracks: true,reliable: true))
        XCTAssertFalse(FaceMosaicSampling.isStalled(lastActivity: 10,now: 39.99))
        XCTAssertTrue(FaceMosaicSampling.isStalled(lastActivity: 10,now: 40.01))
        XCTAssertNotEqual(FaceMosaicSampling.facePixelFormat(attempt:0),FaceMosaicSampling.facePixelFormat(attempt:1))
        XCTAssertTrue(FaceMosaicSampling.cpuVision(attempt:1))
        let job=MosaicChunkJob<[SubjectMotionSample]>(start:2)
        job.noteStage("reader.next")
        XCTAssertEqual(job.currentStage(),"reader.next")
        XCTAssertEqual(try job.performVision([],at:3){42},42)
        XCTAssertEqual(job.snapshot().2,3)
        job.cancel()
        XCTAssertThrowsError(try job.performVision([],at:4){42}){XCTAssertTrue($0 is CancellationError)}
        XCTAssertEqual(FaceMosaicSampling.orientation(.identity), .up)
        XCTAssertEqual(FaceMosaicSampling.orientation(CGAffineTransform(a:0,b:1,c:-1,d:0,tx:1080,ty:0)), .right)
        XCTAssertEqual(FaceMosaicSampling.orientation(CGAffineTransform(a:0,b:1,c:1,d:0,tx:0,ty:0)), .leftMirrored)
        let sample = SubjectMotionSample(time: 2,boxes: [],verifiedEmpty: true)
        let valid = FaceMosaicCheckpoint(start: 2,end: 22,samples: [sample])
        XCTAssertEqual(valid.validated(for: 2..<22), [sample])
        XCTAssertNil(valid.validated(for: 2..<21))
        let corrupt = FaceMosaicCheckpoint(start: 2,end: 22,samples: [sample,sample])
        XCTAssertNil(corrupt.validated(for: 2..<22))
    }

    func testP1FaceMosaicVerifiedAbsenceAndUnknownRender() throws {
        let rect = CGRect(x:0.2,y:0.2,width:0.25,height:0.25)
        let analysis = SubjectMotionAnalysis(sourceFile:"source.mp4",samples:[
            .init(time:0,boxes:[],verifiedEmpty:true),
            .init(time:0.1,boxes:[],verifiedEmpty:true),
            .init(time:0.2,boxes:[]),
            .init(time:0.3,boxes:[rect],discontinuity:true),
            .init(time:0.4,boxes:[rect])
        ],strength:0.9,padding:0.35,blur:false)
        XCTAssertEqual(analysis.privacyBoxes(at: 0.05), [])
        XCTAssertNil(analysis.privacyBoxes(at: 0.15))
        XCTAssertNil(analysis.privacyBoxes(at: 0.25))
        XCTAssertNotNil(analysis.privacyBoxes(at: 0.35))
        XCTAssertEqual(analysis.reviewGaps(in: 0...0.4), [0.1...0.3])
        let decoded = try JSONDecoder().decode(SubjectMotionAnalysis.self,from:JSONEncoder().encode(analysis))
        XCTAssertEqual(decoded, analysis)
        let legacy = try JSONDecoder().decode(SubjectMotionSample.self,from: Data(#"{"time":0,"boxes":[]}"#.utf8))
        XCTAssertNil(legacy.verifiedEmpty)
        let bounds = CGRect(x:0,y:0,width:64,height:64)
        let source = CIFilter(name:"CICheckerboardGenerator",parameters:[
            "inputWidth": 4, "inputSharpness": 1
        ])!.outputImage!.cropped(to:bounds)
        let ctx = CIContext()
        func pixels(_ image: CIImage) throws -> Data {
            let cg = try XCTUnwrap(ctx.createCGImage(image,from:bounds))
            return try XCTUnwrap(cg.dataProvider?.data) as Data
        }
        XCTAssertEqual(try pixels(source),try pixels(FrameRenderPipeline.trackedMosaic(source,analysis:analysis,file:"source.mp4",time:0.05)))
        XCTAssertNotEqual(try pixels(source),try pixels(FrameRenderPipeline.trackedMosaic(source,analysis:analysis,file:"source.mp4",time:0.15)))
    }

    @MainActor
    func testP1FaceMosaicSequentialMediaAndResume() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let url = directory.appendingPathComponent("source.mp4")
        let image = UIGraphicsImageRenderer(size:CGSize(width:64,height:36)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x:0,y:0,width:64,height:36))
        }
        let length = try await StillImageMovieWriter.write(imageData:try XCTUnwrap(image.pngData()),to:url,duration:1.2)
        let clip = EditClip(fileName:url.lastPathComponent,sourceDuration:length,end:length)
        let first = try await AdvancedSubjectAnalyzer().subjects(url:url,clip:clip,facesOnly:true,blur:false,progress:{ _ in })
        XCTAssertGreaterThan(first.samples.count, 3)
        XCTAssertTrue(first.samples.allSatisfy { $0.boxes.isEmpty })
        XCTAssertEqual(first.privacyBoxes(at: 0.5), [])
        let recorder = FaceMosaicProgressRecorder()
        let resumed = try await AdvancedSubjectAnalyzer().subjects(url:url,clip:clip,facesOnly:true,blur:false,
            progress:{ _ in },detail:{ status in await recorder.append(status) })
        XCTAssertEqual(resumed, first)
        let phases = await recorder.phases
        XCTAssertTrue(phases.contains(.resuming))
        XCTAssertTrue(phases.contains(.finishing))
        XCTAssertFalse(phases.contains(.analyzing))
    }
}


extension ProjectModelTests {
    func testMulticamCreationRejectsSplitSourceAndKeepsAnalysisNonDestructive() throws {
        let a = EditClip(fileName: "a.mov", sourceDuration: 20, end: 10)
        let split = EditClip(fileName: "a.mov", sourceDuration: 20, start: 10, end: 20)
        var project = EditProject(name: "multicam", clips: [a, split])
        XCTAssertEqual(project.multicamSelectionIssue([a.id, split.id]), .multicamSameSource)
        XCTAssertNil(MulticamCreationPlan.make(clips: [a, split], offsets: [0,0]))
        let b = EditClip(fileName: "b.mov", sourceDuration: 20, start: 3, end: 13)
        project.clips = [a,b]
        let before = project.clips
        XCTAssertNil(project.multicamSelectionIssue([a.id,b.id]))
        let plan = try XCTUnwrap(MulticamCreationPlan.make(clips: before, offsets: [0,2]))
        XCTAssertEqual(plan.duration, 8, accuracy: 0.00001)
        XCTAssertEqual(plan.angles[1].start, 5, accuracy: 0.00001)
        let negative = try XCTUnwrap(MulticamCreationPlan.make(clips: before, offsets: [0,-2]))
        XCTAssertEqual(negative.angles[0].start, 2, accuracy: 0.00001)
        XCTAssertEqual(negative.duration, 8, accuracy: 0.00001)
        XCTAssertNil(MulticamCreationPlan.make(clips: before, offsets: [0,10]))
        XCTAssertNil(MulticamCreationPlan.make(clips: before, offsets: [0,.nan]))
        XCTAssertEqual(project.clips, before)
    }

    func testCompoundAudioGroupMuteAndExtractionReconnectPreserveSources() throws {
        var a = EditClip(fileName: "a.mov", sourceDuration: 5, end: 5)
        a.volume = 0.4
        let b = EditClip(fileName: "b.mov", sourceDuration: 3, end: 3)
        let independent = AudioCue(file: "music.m4a", label: "music", start: 0)
        var project = EditProject(name: "compound audio", clips: [a,b], cues: [independent])
        let group = try XCTUnwrap(project.groupMainClips([a.id,b.id]))
        XCTAssertTrue(project.setCompoundGain(group, gain: 0.5))
        project.clips[0].compoundAudioMuted = true
        project.clips[1].compoundAudioMuted = true
        let original = try XCTUnwrap(project.linkedOriginalAudioCues.first)
        let rendered = project.clips[0].applyingCompoundGain(to: original)
        XCTAssertEqual(rendered.volume, 0.2, accuracy: 0.0001)
        XCTAssertEqual(rendered.muted, true)
        XCTAssertNil(original.muted)
        project.clips[0].compoundAudioMuted = nil
        project.clips[1].compoundAudioMuted = nil
        XCTAssertNil(project.clips[0].applyingCompoundGain(to: original).muted)
        let source = project.clips
        XCTAssertTrue(project.disconnectOriginalAudio(id: a.id))
        XCTAssertTrue(project.disconnectOriginalAudio(id: b.id))
        let mix = AudioCue(file: "mix.m4a", label: AppString.compoundAudio.rawValue, start: 0, length: 8,
            compoundAudioSourceIDs: [a.id,b.id], compoundAudioGroupID: group,
            compoundAudioGroupMembers: [a.id,b.id], kind: "extracted")
        project.cues = [independent, mix]
        XCTAssertTrue(project.linkedOriginalAudioCues.isEmpty)
        XCTAssertFalse(project.reconnectOriginalAudio(id: a.id))
        var copy = mix; copy.id = UUID()
        project.cues?.append(copy)
        XCTAssertFalse(project.canReconnectCompoundAudio(mix))
        project.cues?.removeAll { $0.id == copy.id }
        let json = try JSONEncoder().encode(project)
        var restored = try JSONDecoder().decode(EditProject.self, from: json)
        XCTAssertTrue(restored.reconnectCompoundAudio(mix))
        XCTAssertEqual(restored.clips, source)
        XCTAssertEqual(restored.cues, [independent])
    }
}

extension ProjectModelTests {
    func testMosaicTrackIdentityRangesSettingsAndLegacyRoundTrip() throws {
        let a=CGRect(x:0.1,y:0.15,width:0.2,height:0.2)
        let b=CGRect(x:0.65,y:0.5,width:0.15,height:0.2)
        let moved=a.offsetBy(dx:0.06,dy:0.03)
        var first=MosaicTrack(start:1,end:1.3,anchors:[.init(time:1,box:a)],
            samples:[.init(time:1,box:a),.init(time:1.1,box:nil),.init(time:1.2,box:moved),.init(time:1.3,box:moved)])
        let second=MosaicTrack(start:1,end:1.3,samples:[.init(time:1,box:b),.init(time:1.1,box:b),
            .init(time:1.2,box:b),.init(time:1.3,box:b)],appearance:.init(blur:true,ellipse:true,strength:0.8,padding:0.5))
        var set=MosaicTrackSet(tracks:[first,second])
        XCTAssertFalse(set.coverage(at:0.4).uncertain)
        XCTAssertTrue(set.coverage(at:0.4).regions.isEmpty)
        XCTAssertTrue(set.coverage(at:1.1).uncertain)
        XCTAssertEqual(set.coverage(at:1.1).regions.first?.box,b)
        XCTAssertEqual(MosaicGeometry.valid(b),b)
        XCTAssertEqual(second.box(at:1.15),b)
        let clippedBox=try XCTUnwrap(MosaicGeometry.valid(CGRect(x:-0.1,y:0.2,width:0.3,height:0.4)))
        XCTAssertEqual(clippedBox.minX,0,accuracy:0.0000001)
        XCTAssertEqual(clippedBox.width,0.2,accuracy:0.0000001)
        XCTAssertFalse(set.coverage(at:1.25).uncertain)
        XCTAssertEqual(set.coverage(at:1.25).regions.count,2)
        XCTAssertTrue(set.coverage(at:1.25).regions[1].appearance.ellipse)
        first.place(moved,at:1.2)
        XCTAssertEqual(first.anchors.count,2)
        XCTAssertEqual(first.id,set.tracks[0].id)
        set.tracks[0]=first
        set.tracks.removeAll{$0.id==first.id}
        XCTAssertEqual(set.coverage(at:1.1).regions.count,1)
        XCTAssertFalse(set.coverage(at:1.1).uncertain)
        XCTAssertEqual(set.coverage(at:1.1).regions.first?.appearance.blur,true)
        let saved=set.analysis(file:"source.mov")
        XCTAssertEqual(try JSONDecoder().decode(SubjectMotionAnalysis.self,from:JSONEncoder().encode(saved)),saved)
        let old=SubjectMotionAnalysis(sourceFile:"source.mov",samples:[.init(time:1,boxes:[a,b]),
            .init(time:1.1,boxes:[b,moved]),.init(time:1.2,boxes:[b,moved])],strength:0.85,padding:0.35,blur:false)
        let migrated=MosaicTrackSet.fromLegacy(old,range:1...1.2)
        XCTAssertEqual(migrated.tracks.count,2)
        XCTAssertEqual(migrated.tracks[0].samples.count,3)
        XCTAssertEqual(migrated.tracks[1].samples.count,3)
        XCTAssertEqual(migrated.appearance.strength,0.85)
        let cropped=migrated.clipped(to:1.05...1.15)
        XCTAssertEqual(cropped.tracks.map(\.id),migrated.tracks.map(\.id))
        XCTAssertEqual(cropped.tracks.first?.start,1.05)
        XCTAssertEqual(cropped.tracks.first?.end,1.15)
        XCTAssertEqual(cropped.coverage(at:1.1).regions.count,2)
        XCTAssertTrue(cropped.coverage(at:1).regions.isEmpty)
        var changedSource=EditClip(fileName:"replacement.mov",sourceDuration:2,end:2)
        changedSource.subjectMosaic=saved
        let quarantined=MosaicTrackSet.forClip(changedSource)
        XCTAssertTrue(quarantined.coverage(at:1.1).uncertain)
        XCTAssertTrue(quarantined.tracks.isEmpty)
        let size=CGSize(width:1920,height:1080)
        for transform in [CGAffineTransform.identity,CGAffineTransform(a:0,b:1,c:-1,d:0,tx:1080,ty:0),
                          CGAffineTransform(a:-1,b:0,c:0,d:1,tx:1920,ty:0)] {
            let display=try XCTUnwrap(MosaicGeometry.display(a,size:size,transform:transform))
            let raw=try XCTUnwrap(MosaicGeometry.raw(display,size:size,transform:transform))
            XCTAssertEqual(raw.minX,a.minX,accuracy:0.00001);XCTAssertEqual(raw.minY,a.minY,accuracy:0.00001)
            XCTAssertEqual(raw.width,a.width,accuracy:0.00001);XCTAssertEqual(raw.height,a.height,accuracy:0.00001)
        }
    }

    func testMosaicTargetRenderShapesAndUncertainProtection() throws {
        let bounds=CGRect(x:0,y:0,width:160,height:100)
        let input=try XCTUnwrap(CIFilter(name:"CICheckerboardGenerator",parameters:["inputWidth":2,"inputSharpness":1])?.outputImage).cropped(to:bounds)
        let box=CGRect(x:0.25,y:0.25,width:0.3,height:0.3)
        let track=MosaicTrack(start:0.1,end:0.3,samples:[.init(time:0.1,box:box),.init(time:0.2,box:box),.init(time:0.3,box:box)])
        var set=MosaicTrackSet(tracks:[track])
        let context=CIContext()
        func pixels(_ image:CIImage,_ rect:CGRect) throws -> Data {
            let cg=try XCTUnwrap(context.createCGImage(image,from:rect))
            return try XCTUnwrap(cg.dataProvider?.data) as Data
        }
        let center=CGRect(x:52,y:36,width:16,height:14),outside=CGRect(x:140,y:80,width:10,height:10)
        let initial=try pixels(input,bounds)
        XCTAssertEqual(try pixels(FrameRenderPipeline.renderMosaic(input,coverage:set.coverage(at:0)),bounds),initial)
        for ellipse in [false,true] {
            for blur in [false,true] {
                set.appearance.ellipse=ellipse;set.appearance.blur=blur
                let output=FrameRenderPipeline.renderMosaic(input,coverage:set.coverage(at:0.15))
                XCTAssertNotEqual(try pixels(output,center),try pixels(input,center))
                XCTAssertEqual(try pixels(output,outside),try pixels(input,outside))
            }
        }
        set.tracks[0].samples[1].box=nil
        let protected=FrameRenderPipeline.renderMosaic(input,coverage:set.coverage(at:0.2))
        XCTAssertNotEqual(try pixels(protected,outside),try pixels(input,outside))
    }

    func testMosaicAutomaticObservationCoverageAndConfirmAction() throws {
        let a=CGRect(x:0.1,y:0.2,width:0.15,height:0.25)
        let b=CGRect(x:0.5,y:0.3,width:0.15,height:0.25)
        let c=CGRect(x:0.8,y:0.4,width:0.12,height:0.2)
        let samples:[SubjectMotionSample]=[
            .init(time:0,boxes:[a]),.init(time:0.06,boxes:[a,b]),
            .init(time:0.12,boxes:[b]),.init(time:0.18,boxes:[],verifiedEmpty:false,discontinuity:true),
            .init(time:0.24,boxes:[],verifiedEmpty:false),.init(time:0.30,boxes:[],verifiedEmpty:true),
            .init(time:0.36,boxes:[c],discontinuity:true),.init(time:0.42,boxes:[c]),
            .init(time:0.48,boxes:[a],discontinuity:true),.init(time:0.54,boxes:[a])]
        let confirmed=FaceMosaicSampling.confirmNegativeRuns(samples,rangeEnd:0.54)
        XCTAssertTrue(confirmed[3...5].allSatisfy{$0.verifiedEmpty==true})
        let analysis=SubjectMotionAnalysis(sourceFile:"faces.mp4",samples:confirmed,strength:0.9,padding:0.35,blur:false)
        let style=MosaicAppearance.manualDefaults.detectedFaceSelection()
        XCTAssertEqual(style.effectivePadding,0)
        let set=MosaicTrackSet.fromDetectedFaces(analysis,range:0...0.54,appearance:style)
        XCTAssertTrue(set.gaps.isEmpty)
        for sample in confirmed {
            let coverage=set.coverage(at:sample.time)
            XCTAssertFalse(coverage.uncertain)
            XCTAssertEqual(coverage.regions.count,sample.boxes.count)
            XCTAssertTrue(sample.boxes.allSatisfy{box in coverage.regions.contains{$0.box==box && $0.footprint==box}})
        }
        XCTAssertEqual(set.coverage(at:0.03).regions.count,2)
        XCTAssertEqual(set.coverage(at:0.45).regions.count,2)
        let saved=try JSONDecoder().decode(MosaicTrackSet.self,from:JSONEncoder().encode(set))
        XCTAssertEqual(saved,set)
        XCTAssertEqual(saved.coverage(at:0.24).regions.count,0)
        var padded=style;padded.padding=0.3;padded.ellipse=true
        let expanded=MosaicTrackSet.fromDetectedFaces(analysis,range:0...0.54,appearance:padded)
        XCTAssertEqual(expanded.coverage(at:0).regions.first?.footprint,a.insetBy(dx:-a.width*0.3,dy:-a.height*0.3))
        XCTAssertEqual(padded.detectedFaceSelection().effectivePadding,0.3)
        var broken=analysis;broken.samples[4].verifiedEmpty=nil
        broken.samples[4].incomplete=true
        broken.samples[4].boxes=[b]
        let unresolved=MosaicTrackSet.fromDetectedFaces(broken,range:0...0.54,appearance:style)
        XCTAssertFalse(unresolved.gaps.isEmpty)
        XCTAssertTrue(unresolved.coverage(at:0.24).uncertain)
        XCTAssertEqual(unresolved.coverage(at:0.24).regions.first?.box,b)
        let two=[SubjectMotionSample(time:0,boxes:[],verifiedEmpty:false),
                 .init(time:0.06,boxes:[],verifiedEmpty:false),.init(time:0.12,boxes:[],verifiedEmpty:false)]
        XCTAssertTrue(FaceMosaicSampling.confirmNegativeRuns(two,rangeEnd:0.12).allSatisfy{$0.verifiedEmpty==false})
        let failed=[two[0],SubjectMotionSample(time:0.06,boxes:[]),two[2]]
        XCTAssertNil(FaceMosaicSampling.confirmNegativeRuns(failed,rangeEnd:nil)[1].verifiedEmpty)
        typealias Policy=MosaicWorkspaceApplyPolicy
        let gaps=unresolved.gaps
        XCTAssertEqual(Policy.confirmation(autoMode:true,automaticResult:false,hasManualWork:false,canAnalyze:false,hasChanges:false,dirty:false,gaps:[]),.automatic)
        XCTAssertEqual(Policy.confirmation(autoMode:false,automaticResult:false,hasManualWork:true,canAnalyze:true,hasChanges:true,dirty:true,gaps:gaps),.manual)
        XCTAssertEqual(Policy.confirmation(autoMode:true,automaticResult:true,hasManualWork:false,canAnalyze:false,hasChanges:true,dirty:false,gaps:[]),.apply)
        XCTAssertEqual(Policy.confirmation(autoMode:true,automaticResult:true,hasManualWork:false,canAnalyze:false,hasChanges:true,dirty:false,gaps:gaps),.automatic)
        XCTAssertEqual(Policy.confirmation(autoMode:false,automaticResult:false,hasManualWork:false,canAnalyze:false,hasChanges:true,dirty:false,gaps:gaps),.review)
        XCTAssertFalse(Policy.canAutoApply(hasTargets:true,dirty:false,gaps:gaps))
    }

    func testMosaicRegionalPreviewAndAutoApplyPolicy() throws {
        let bounds=CGRect(x:0,y:0,width:200,height:120)
        let input=try XCTUnwrap(CIFilter(name:"CICheckerboardGenerator",parameters:["inputWidth":2,"inputSharpness":1])?.outputImage).cropped(to:bounds)
        let region=CGRect(x:0.25,y:0.25,width:0.5,height:0.5)
        let known=MosaicTrack(start:1,end:1.2,samples:[.init(time:1.01,box:region),.init(time:1.18,box:region)])
        let lost=MosaicTrack(start:1,end:1.2,samples:[.init(time:1,box:nil),.init(time:1.2,box:nil)])
        let set=MosaicTrackSet(tracks:[known,lost],appearance:.manualDefaults)
        XCTAssertTrue(known.gaps.isEmpty)
        XCTAssertEqual(known.box(at:1),region)
        XCTAssertEqual(known.box(at:1.2),region)
        let coverage=set.coverage(at:1.1)
        XCTAssertTrue(coverage.uncertain)
        XCTAssertEqual(coverage.regions.count,1)
        let context=CIContext(options:[.useSoftwareRenderer:true])
        func pixels(_ image:CIImage,_ rect:CGRect) throws -> Data {
            let cg=try XCTUnwrap(context.createCGImage(image,from:rect))
            return try XCTUnwrap(cg.dataProvider?.data) as Data
        }
        let center=CGRect(x:88,y:48,width:24,height:24),outside=CGRect(x:10,y:10,width:20,height:20)
        let preview=FrameRenderPipeline.renderMosaic(input,coverage:coverage,protectUncertain:false)
        XCTAssertNotEqual(try pixels(preview,center),try pixels(input,center))
        XCTAssertEqual(try pixels(preview,outside),try pixels(input,outside))
        let protected=FrameRenderPipeline.renderMosaic(input,coverage:coverage)
        XCTAssertNotEqual(try pixels(protected,outside),try pixels(input,outside))
        let pending=MosaicTrack(start:1,end:1.2,anchors:[.init(time:1.1,box:region)])
        let dirty=MosaicTrackSet(tracks:[pending,lost],appearance:.manualDefaults)
        let anchored=dirty.coverage(at:1.1,pendingAnchors:[pending.id])
        XCTAssertEqual(anchored.regions.count,1)
        XCTAssertTrue(anchored.uncertain)
        XCTAssertEqual(try pixels(FrameRenderPipeline.renderMosaic(input,coverage:anchored,protectUncertain:false),outside),try pixels(input,outside))
        let unknown=dirty.coverage(at:1.15,pendingAnchors:[pending.id])
        XCTAssertTrue(unknown.regions.isEmpty)
        XCTAssertEqual(try pixels(FrameRenderPipeline.renderMosaic(input,coverage:unknown,protectUncertain:false),bounds),try pixels(input,bounds))
        XCTAssertTrue(MosaicWorkspaceApplyPolicy.canAutoApply(hasTargets:true,dirty:false,gaps:[]))
        XCTAssertFalse(MosaicWorkspaceApplyPolicy.canAutoApply(hasTargets:true,dirty:true,gaps:[]))
        XCTAssertFalse(MosaicWorkspaceApplyPolicy.canAutoApply(hasTargets:true,dirty:false,gaps:set.gaps))
        XCTAssertFalse(MosaicWorkspaceApplyPolicy.canAutoApply(hasTargets:false,dirty:false,gaps:[]))
        XCTAssertFalse(MosaicWorkspaceApplyPolicy.canApply(hasChanges:true,dirty:false,gaps:set.gaps))
        XCTAssertTrue(MosaicWorkspaceApplyPolicy.canApply(hasChanges:false,dirty:false,gaps:set.gaps))
        XCTAssertTrue(MosaicWorkspaceApplyPolicy.canApply(hasChanges:true,dirty:false,gaps:[]))
        var uncovered=known;uncovered.start=0.9
        XCTAssertFalse(uncovered.gaps.isEmpty)
        XCTAssertNil(uncovered.box(at:0.9))
        var invalid=known;invalid.samples[0].box = .zero
        XCTAssertFalse(invalid.gaps.isEmpty)
        XCTAssertTrue(MosaicTrackSet(tracks:[invalid]).coverage(at:1.01).uncertain)
    }

    func testMosaicOffscreenTrackCoverageAndReviewRoundTrip() throws {
        let edge=CGRect(x:0.88,y:0.3,width:0.12,height:0.24)
        let reentry=CGRect(x:0,y:0.3,width:0.13,height:0.24)
        let style=MosaicAppearance(blur:true,ellipse:true,strength:0.65,padding:0,boundedSelection:true)
        let track=MosaicTrack(start:0,end:0.6,anchors:[.init(time:0,box:edge)],
            samples:[.init(time:0,box:edge),.init(time:0.1,box:edge),.init(time:0.2,box:nil,offscreen:true),
                     .init(time:0.3,box:nil,offscreen:true),.init(time:0.4,box:nil,offscreen:true),
                     .init(time:0.5,box:reentry),.init(time:0.6,box:reentry)],appearance:style)
        let set=MosaicTrackSet(tracks:[track],appearance:.manualDefaults)
        XCTAssertTrue(set.gaps.isEmpty)
        XCTAssertEqual(track.observation(at:0.25),.offscreen)
        XCTAssertNil(track.box(at:0.3))
        XCTAssertFalse(set.coverage(at:0.25).uncertain)
        XCTAssertTrue(set.coverage(at:0.25).regions.isEmpty)
        XCTAssertEqual(set.coverage(at:0.15).regions.first?.box,edge)
        XCTAssertEqual(set.coverage(at:0.45).regions.first?.box,reentry)
        XCTAssertEqual(set.coverage(at:0.55).regions.first?.trackID,track.id)
        XCTAssertEqual(set.coverage(at:0.55).regions.first?.appearance,style)
        XCTAssertTrue(MosaicWorkspaceApplyPolicy.canAutoApply(hasTargets:true,dirty:false,gaps:set.gaps))
        let data=try JSONEncoder().encode(set)
        let restored=try JSONDecoder().decode(MosaicTrackSet.self,from:data)
        XCTAssertEqual(restored,set)
        XCTAssertFalse(restored.coverage(at:0.3).uncertain)
        XCTAssertTrue(restored.clipped(to:0.24...0.38).gaps.isEmpty)
        XCTAssertTrue(restored.clipped(to:0.24...0.38).coverage(at:0.3).regions.isEmpty)
        let pattern=try XCTUnwrap(CIFilter(name:"CICheckerboardGenerator",parameters:["inputWidth":2,"inputSharpness":1])?.outputImage).cropped(to:CGRect(x:0,y:0,width:160,height:100))
        let context=CIContext(options:[.useSoftwareRenderer:true])
        let expected=try XCTUnwrap(context.createCGImage(pattern,from:pattern.extent)?.dataProvider?.data) as Data
        let actual=try XCTUnwrap(context.createCGImage(FrameRenderPipeline.renderMosaic(pattern,coverage:set.coverage(at:0.3)),from:pattern.extent)?.dataProvider?.data) as Data
        XCTAssertEqual(expected,actual)
        // A missing legacy sample is unknown, never implicitly absent.
        let old=try JSONDecoder().decode(MosaicTrackSample.self,from:Data("{\"time\":0.3}".utf8))
        XCTAssertEqual(old.observation,.uncertain)
        var unresolved=track;unresolved.samples[3]=old
        XCTAssertTrue(MosaicTrackSet(tracks:[unresolved]).coverage(at:0.3).uncertain)
        XCTAssertFalse(MosaicWorkspaceApplyPolicy.canAutoApply(hasTargets:true,dirty:false,gaps:MosaicTrackSet(tracks:[unresolved]).gaps))
        XCTAssertTrue(unresolved.markReviewedOffscreen(in:0.2...0.4))
        XCTAssertEqual(unresolved,track)
        XCTAssertFalse(unresolved.markReviewedOffscreen(in:0...0.1))
        var missing=track;missing.samples.removeSubrange(2...4)
        XCTAssertFalse(missing.markReviewedOffscreen(in:0.2...0.4))
        XCTAssertFalse(missing.gaps.isEmpty)
        XCTAssertEqual(missing.observation(at:0.3),.uncertain)
        var ambiguous=track;ambiguous.samples[3].box=edge
        XCTAssertEqual(ambiguous.samples[3].observation,.uncertain)
    }

    func testMosaicReviewNavigationRequiresSelectedExactOriginalFrame() {
        func action(selected:Bool=true,original:Bool=true,playing:Bool=false,scrubbing:Bool=false,
                    requestedInside:Bool=true,frameReady:Bool=true,actualInside:Bool=true,previewFailed:Bool=false)
            -> MosaicReviewNavigationAction {
            .resolve(selected:selected,original:original,playing:playing,scrubbing:scrubbing,
                     requestedInside:requestedInside,frameReady:frameReady,actualInside:actualInside,previewFailed:previewFailed)
        }
        XCTAssertEqual(action(selected:false),.navigate) // 같은 시각의 다른 행은 승인할 수 없습니다.
        XCTAssertEqual(action(frameReady:false),.waiting)
        XCTAssertEqual(action(),.approve)
        XCTAssertEqual(action(actualInside:false),.navigate) // 요청 시각과 실제 PTS가 다를 수 있습니다.
        XCTAssertEqual(action(requestedInside:false),.navigate)
        XCTAssertEqual(action(original:false),.navigate)
        XCTAssertEqual(action(playing:true),.navigate)
        XCTAssertEqual(action(scrubbing:true),.navigate)
        XCTAssertEqual(action(frameReady:false,previewFailed:true),.navigate)
        XCTAssertEqual(action(previewFailed:true),.navigate)
    }

    @MainActor
    func testMosaicPatchScoreKeepsEligibleCandidates() throws {
        let format=UIGraphicsImageRendererFormat();format.scale=1;format.opaque=true
        let image=UIGraphicsImageRenderer(size:CGSize(width:96,height:96),format:format).image{ctx in
            for y in 0..<12 {for x in 0..<12 {
                let level=CGFloat((x*31+y*17)%101)/100
                UIColor(red:level,green:1-level,blue:level*0.8,alpha:1).setFill()
                ctx.fill(CGRect(x:CGFloat(x*8),y:CGFloat(y*8),width:8,height:8))
            }}
        }
        let frame=try XCTUnwrap(MosaicPatchFrame(try XCTUnwrap(image.cgImage)))
        let template=try XCTUnwrap(frame.descriptor(CGRect(x:0.2,y:0.25,width:0.5,height:0.5)))
        XCTAssertTrue(template.textured)
        func oldScore(_ box:CGRect)->Double? {
            var difference=0,count=0,sum=0.0,squares=0.0
            for y in 0..<6 {for x in 0..<6{
                let nx=box.minX+(CGFloat(x)+0.5)/6*box.width,ny=box.maxY-(CGFloat(y)+0.5)/6*box.height
                guard nx>=0,nx<1,ny>0,ny<=1 else{continue}
                let px=min(frame.width-1,Int(nx*CGFloat(frame.width))),py=min(frame.height-1,Int((1-ny)*CGFloat(frame.height)))
                let j=(py*frame.width+px)*4,k=(y*6+x)*3
                let r=Int(template.values[k]),g=Int(template.values[k+1]),b=Int(template.values[k+2])
                difference+=abs(Int(frame.bytes[j])-r)+abs(Int(frame.bytes[j+1])-g)+abs(Int(frame.bytes[j+2])-b)
                let level=Double(r+g+b)/3;sum+=level;squares+=level*level;count+=1
            }}
            guard count>=12 else{return nil}
            let n=Double(count)
            guard max(0,squares/n-(sum/n)*(sum/n))>=49 else{return nil}
            return Double(difference)/(n*765)+(36-n)/36*0.018
        }
        var eligible=0
        for size in [CGFloat(0.3),0.5,0.7] {
            for y in stride(from:CGFloat(-0.25),through:0.8,by:0.05) {
                for x in stride(from:CGFloat(-0.25),through:0.8,by:0.05) {
                    let box=CGRect(x:x,y:y,width:size,height:size)
                    let old=oldScore(box),new=frame.score(template,box:box,threshold:0.22)
                    let a=old.map{$0<0.22} ?? false,b=new.map{$0<0.22} ?? false
                    XCTAssertEqual(a,b,"Candidate eligibility must not change")
                    if a,let old,let new{eligible+=1;XCTAssertEqual(old,new,accuracy:0.000000001)}
                }
            }
        }
        XCTAssertGreaterThan(eligible,0)
    }

    func testMosaicCorrectionEntryPreservesDisplayedPlayhead() {
        let gap=MosaicTimeSpan(start:5.8,end:6.798)
        let frames=(0..<30).map { index -> MosaicCorrectionTiming in
            let pts=CMTime(value:Int64(174+index),timescale:30)
            return .init(timestamp:pts,start:pts.seconds,end:pts.seconds+1.0/30)
        }
        // 구간 이동은 중간 시각을 요청하지만 실제 디코딩한 프레임이 우선입니다.
        let displayed=frames[15].start
        let target=MosaicCorrectionNavigation.entryTime(playhead:6.299,displayed:displayed,gap:gap)
        XCTAssertEqual(target,displayed)
        XCTAssertEqual(MosaicCorrectionNavigation.entryIndex(frames,at:target,gap:gap,preferredPTS:frames[15].pts),15)
        XCTAssertEqual(MosaicCorrectionNavigation.entryIndex(frames,at:6.299,gap:gap,preferredPTS:nil),14)
        XCTAssertNil(MosaicCorrectionNavigation.entryIndex(frames,at:target,gap:gap,preferredPTS:42))
        XCTAssertEqual(MosaicCorrectionNavigation.entryTime(playhead:2,displayed:2,gap:gap),gap.start)
        XCTAssertEqual(MosaicCorrectionNavigation.entryTime(playhead:8,displayed:nil,gap:gap),gap.start)
        XCTAssertEqual(MosaicCorrectionNavigation.entryTime(playhead:6.5,displayed:nil,gap:gap),6.5)
        XCTAssertEqual(MosaicCorrectionNavigation.entryIndex(frames,at:gap.start,gap:gap,preferredPTS:nil),0)
        // 전체 영상 직접 진입과 원본 시간/작업 시간(트림·배속) 분리.
        XCTAssertEqual(MosaicCorrectionNavigation.entryTime(playhead:6.299,displayed:displayed,gap:nil),displayed)
        XCTAssertEqual(MosaicCorrectionNavigation.entryIndex(frames,at:displayed,gap:nil,preferredPTS:frames[15].pts),15)
        let mapped:[MosaicCorrectionTiming]=[
            .init(timestamp:CMTime(value:120,timescale:30),start:10,end:10.04),
            .init(timestamp:CMTime(value:121,timescale:30),start:10.04,end:10.09),
            .init(timestamp:CMTime(value:122,timescale:30),start:10.09,end:10.15)]
        let mappedGap=MosaicTimeSpan(start:10,end:10.14)
        XCTAssertEqual(MosaicCorrectionNavigation.entryIndex(mapped,at:10.05,gap:mappedGap,preferredPTS:mapped[1].pts),1)
        XCTAssertNil(MosaicCorrectionNavigation.entryIndex(mapped,at:10.05,gap:.init(start:10,end:10.03),preferredPTS:mapped[1].pts))
    }

    func testMosaicCorrectionCountsExistingVisibleRegions() {
        let face=CGRect(x:0.2,y:0.3,width:0.25,height:0.3)
        let visible=MosaicTrack(start:0,end:0.1,samples:[.init(time:0,box:face),.init(time:0.1,box:face)],automatic:true)
        let absent=MosaicTrack(start:0,end:0.1,samples:[.init(time:0,box:nil,offscreen:true),.init(time:0.1,box:nil,offscreen:true)],automatic:true)
        var set=MosaicTrackSet(tracks:[visible,absent])
        let coverage=set.coverage(at:0)
        XCTAssertEqual(coverage.trackedRegions(in:set.tracks).map(\.trackID),[visible.id])
        XCTAssertNil(set.frameRepair(at:0))
        let additional=MosaicRepairRegion(box:face.offsetBy(dx:0.3,dy:0))
        XCTAssertTrue(set.replaceFrameRepairs([.init(start:0,end:0.04,regions:[additional])]))
        let repaired=set.coverage(at:0)
        XCTAssertEqual(repaired.regions.count,2)
        XCTAssertEqual(repaired.trackedRegions(in:set.tracks).map(\.trackID),[visible.id])
        XCTAssertEqual(set.coverage(at:0.04).regions.count,1)
    }

    func testMosaicDirectFrameNavigationAndLiveDraftRendering() throws {
        // 이전 저장 및 레거시의 사각형은 그대로, 새 수동/자동 기본만 타원.
        XCTAssertFalse(MosaicAppearance.defaults.ellipse)
        XCTAssertTrue(MosaicAppearance.manualDefaults.ellipse)
        XCTAssertTrue(MosaicAppearance.manualDefaults.detectedFaceSelection().ellipse)
        let legacy=SubjectMotionAnalysis(sourceFile:"legacy.mov",samples:[],strength:0.9,padding:0.35,blur:false)
        XCTAssertFalse(MosaicTrackSet.fromLegacy(legacy,range:0...2).appearance.ellipse)
        var rectangle=MosaicAppearance.manualDefaults;rectangle.ellipse=false
        XCTAssertFalse(try JSONDecoder().decode(MosaicAppearance.self,from:JSONEncoder().encode(rectangle)).ellipse)

        // 전체 클립을 읽지 않는 직접 탐색 창과 실제 PTS의 반열린 프레임 선택.
        XCTAssertEqual(MosaicCorrectionNavigation.window(at:900,domain:0...1800),.init(start:898,end:902))
        XCTAssertEqual(MosaicCorrectionNavigation.window(at:5,domain:5...10),.init(start:5,end:7))
        XCTAssertEqual(MosaicCorrectionNavigation.window(at:10,domain:5...10),.init(start:8,end:10))
        let frames:[MosaicCorrectionTiming]=[
            .init(timestamp:CMTime(value:0,timescale:100),start:0,end:0.04),
            .init(timestamp:CMTime(value:4,timescale:100),start:0.04,end:0.11),
            .init(timestamp:CMTime(value:15,timescale:100),start:0.15,end:0.2)]
        XCTAssertEqual(MosaicCorrectionNavigation.containing(frames,at:0.04),1)
        XCTAssertNil(MosaicCorrectionNavigation.containing(frames,at:0.12))
        XCTAssertEqual(MosaicCorrectionNavigation.initialIndex(frames,at:0.12),2)
        XCTAssertEqual(MosaicCorrectionNavigation.initialIndex(frames,at:0.2,direction:-1,anchor:0.15),1)
        XCTAssertEqual(MosaicCorrectionNavigation.initialIndex(frames,at:0.11,direction:1,anchor:0.04),2)
        XCTAssertNil(MosaicCorrectionNavigation.initialIndex(frames,at:0.2,direction:1,anchor:0.15))

        let clip=EditClip(fileName:"source.mov",sourceDuration:5,end:5)
        let draft=MosaicWorkspaceDraft(revision:EditorProjectState(project:EditProject(name:"Direct repair",clips:[clip])),
            clip:clip,url:URL(fileURLWithPath:"/tmp/source.mov"),time:1)
        let segment=try XCTUnwrap(draft.segment(at:1))
        let existing=MosaicTrack(start:0.95,end:1.05,samples:[.init(time:0.95,box:CGRect(x:0.04,y:0.05,width:0.1,height:0.1)),
                     .init(time:1.05,box:CGRect(x:0.04,y:0.05,width:0.1,height:0.1))])
        let gap=MosaicTimeSpan(start:0.95,end:1.05)
        let set=MosaicTrackSet(tracks:[existing],appearance:.manualDefaults,automaticGaps:[gap])
        let area=CGRect(x:0.25,y:0.25,width:0.45,height:0.5)
        var repair=MosaicFrameRepair(start:1,end:1.04,regions:[.init(box:area)])
        let draftSet=draft.correctionPreviewSet(set,owners:[:],segment:segment,repair:repair,savedConfirmed:nil,changed:true)
        let live=draftSet.coverage(at:1)
        XCTAssertTrue(live.uncertain) // 표시 변경만으로 미확인이 해제되어서는 안 됩니다.
        XCTAssertEqual(live.regions.count,2)
        XCTAssertEqual(live.regions.last?.footprint,area)
        XCTAssertEqual(live.regions.last?.appearance.ellipse,true)
        XCTAssertEqual(draftSet.tracks,set.tracks)
        XCTAssertNil(set.frameRepairs)
        XCTAssertEqual(draftSet.frameRepair(at:1)?.confirmed,false)
        XCTAssertEqual(draftSet.coverage(at:1.04).regions.count,1)

        let bounds=CGRect(x:0,y:0,width:200,height:120)
        let input=try XCTUnwrap(CIFilter(name:"CICheckerboardGenerator",parameters:["inputWidth":2,"inputSharpness":1])?.outputImage).cropped(to:bounds)
        let context=CIContext(options:[.useSoftwareRenderer:true])
        func pixels(_ image:CIImage,_ rect:CGRect) throws -> Data {
            let cg=try XCTUnwrap(context.createCGImage(image,from:rect))
            return try XCTUnwrap(cg.dataProvider?.data) as Data
        }
        let center=CGRect(x:86,y:53,width:16,height:14),outside=CGRect(x:155,y:85,width:12,height:10)
        let first=FrameRenderPipeline.renderMosaic(input,coverage:live,protectUncertain:false)
        XCTAssertNotEqual(try pixels(first,center),try pixels(input,center))
        XCTAssertEqual(try pixels(first,outside),try pixels(input,outside))
        // 영역 이동 후 이전 위치에 가림이 남지 않고 새 위치에만 나타납니다.
        repair.regions[0].box=CGRect(x:0.72,y:0.6,width:0.25,height:0.35)
        let moved=draft.correctionPreviewSet(set,owners:[:],segment:segment,repair:repair,savedConfirmed:nil,changed:true)
        let movedImage=FrameRenderPipeline.renderMosaic(input,coverage:moved.coverage(at:1),protectUncertain:false)
        XCTAssertEqual(try pixels(movedImage,center),try pixels(input,center))
        XCTAssertNotEqual(try pixels(movedImage,outside),try pixels(input,outside))
        repair.regions=[]
        let deleted=draft.correctionPreviewSet(set,owners:[:],segment:segment,repair:repair,savedConfirmed:nil,changed:true)
        XCTAssertEqual(deleted.coverage(at:1).regions.count,1)
        XCTAssertTrue(deleted.coverage(at:1).uncertain)

        // 분석 없는 신규 작업도 프레임만 저장한 뒤 정상적으로 전체 모자이크 초안 확정 가능.
        var direct=MosaicTrackSet(appearance:.manualDefaults)
        XCTAssertTrue(direct.replaceFrameRepairs([.init(start:1,end:1.04,regions:[.init(box:area)])]))
        XCTAssertTrue(direct.hasTargets);XCTAssertTrue(direct.unreviewedGaps.isEmpty)
        XCTAssertEqual(MosaicWorkspaceApplyPolicy.confirmation(autoMode:false,automaticResult:false,
            hasManualWork:false,canAnalyze:false,hasChanges:true,dirty:false,gaps:direct.unreviewedGaps),.apply)
    }

    func testMosaicManualFrameRepairsExactCoverageAndRoundTrip() throws {
        let visible=CGRect(x:0.1,y:0.1,width:0.2,height:0.2)
        let missing=CGRect(x:0.65,y:0.6,width:0.2,height:0.25)
        let track=MosaicTrack(start:1,end:1.2,samples:[.init(time:1,box:visible),.init(time:1.2,box:visible)])
        let gap=MosaicTimeSpan(start:1,end:1.2)
        var set=MosaicTrackSet(tracks:[track],appearance:.manualDefaults,automaticGaps:[gap],automatic:true)
        let old=set
        let frame=MosaicFrameRepair(start:1,end:1.04,regions:[.init(box:missing)])
        XCTAssertTrue(set.replaceFrameRepairs([frame]))
        XCTAssertEqual(set.tracks,old.tracks)
        XCTAssertEqual(set.automaticGaps,old.automaticGaps)
        XCTAssertNil(set.reviewedGaps)
        XCTAssertFalse(set.coverage(at:1).uncertain)
        XCTAssertEqual(set.coverage(at:1.039).regions.map(\.box),[visible,missing])
        XCTAssertTrue(set.coverage(at:1.04).uncertain)
        XCTAssertEqual(set.unreviewedGaps,[.init(start:1.04,end:1.2)])
        XCTAssertTrue(set.coverage(at:1,pendingAnchors:[track.id]).uncertain)
        let empty=MosaicFrameRepair(start:1.04,end:Double(1.2).nextUp,regions:[])
        XCTAssertTrue(set.replaceFrameRepairs([empty]))
        XCTAssertTrue(set.unreviewedGaps.isEmpty)
        XCTAssertEqual(set.coverage(at:1.05).regions.map(\.box),[visible])
        XCTAssertEqual(try JSONDecoder().decode(MosaicTrackSet.self,from:JSONEncoder().encode(set)),set)
        XCTAssertNil(try JSONDecoder().decode(MosaicTrackSet.self,from:JSONEncoder().encode(old)).frameRepairs)
        let trimmed=set.clipped(to:1.02...1.1)
        XCTAssertFalse(trimmed.coverage(at:1.02).uncertain)
        XCTAssertEqual(trimmed.frameRepair(at:1.02)?.regions.map(\.box),[missing])
        XCTAssertTrue(trimmed.unreviewedGaps.isEmpty)
        // Geometry changes retain the mask, but no longer resolve newly uncertain observations.
        set.invalidateFrameRepairs(in:1...1.03)
        XCTAssertTrue(set.coverage(at:1.02).uncertain)
        XCTAssertEqual(set.coverage(at:1.02).regions.map(\.box),[visible,missing])
        XCTAssertFalse(set.coverage(at:1.04).uncertain)
        let prior=set
        set.removeFrameRepair(frame)
        XCTAssertNil(set.frameRepair(at:1.02));XCTAssertEqual(set.frameRepair(at:1.04),empty)
        XCTAssertEqual(prior.frameRepair(at:1.02)?.confirmed,false)
    }

    func testMosaicManualInterpolationAndRetryBatch() throws {
        let id=UUID()
        let a=MosaicFrameRepair(start:0,end:0.04,regions:[.init(id:id,box:CGRect(x:0.1,y:0.1,width:0.2,height:0.2))])
        let b=MosaicFrameRepair(start:0.12,end:0.16,regions:[.init(id:id,box:CGRect(x:0.4,y:0.4,width:0.3,height:0.3))])
        let mid=try XCTUnwrap(MosaicFrameRepair.interpolate(a,b,at:0.06,end:0.09))
        XCTAssertEqual(mid.regions[0].box.minX,0.25,accuracy:0.000001)
        XCTAssertEqual(mid.regions[0].box.width,0.25,accuracy:0.000001)
        var mismatch=b;mismatch.regions[0].id=UUID()
        XCTAssertNil(MosaicFrameRepair.interpolate(a,mismatch,at:0.06,end:0.09))
        var set=MosaicTrackSet(automaticGaps:[.init(start:0,end:Double(0.16).nextDown)])
        XCTAssertTrue(set.replaceFrameRepairs([a,b]))
        XCTAssertTrue(set.coverage(at:0.06).uncertain)
        let intermediate=try XCTUnwrap(MosaicFrameRepair.interpolate(a,b,at:0.04,end:0.12))
        XCTAssertTrue(set.replaceFrameRepairs([intermediate]))
        XCTAssertTrue(set.unreviewedGaps.isEmpty)
        XCTAssertEqual(set.previousFrameRepair(before:b.start),intermediate)
        XCTAssertFalse(set.replaceFrameRepairs([a,.init(start:0.02,end:0.05,regions:[])]))
        XCTAssertEqual(set.frameRepair(at:0.12),b)
        let gaps=[MosaicTimeSpan(start:1,end:1.2),.init(start:1.6,end:1.8),.init(start:4,end:4.4)]
        let batches=MosaicRetryBatch.make(gaps,padding:0.3,domain:0...5)
        XCTAssertEqual(batches.count,2)
        XCTAssertEqual(batches[0].gaps,Array(gaps.prefix(2)))
        XCTAssertEqual(batches[0].window.start,0.7,accuracy:0.000001)
        XCTAssertEqual(batches[0].window.end,2.1,accuracy:0.000001)
        let separate=gaps.reduce(0.0){$0+$1.end-$1.start+0.6}
        let merged=batches.reduce(0.0){$0+$1.window.end-$1.window.start}
        XCTAssertLessThan(merged,separate)
    }

    func testMosaicManualFrameRepairsCompoundSourceMapping() throws {
        var a=EditClip(fileName:"a.mov",sourceDuration:8,end:6);a.start=2;a.speed=2
        var b=EditClip(fileName:"b.mov",sourceDuration:8,end:6);b.start=2;b.speed=0.5
        var project=EditProject(name:"Mosaic frame repairs",clips:[a,b])
        let group=try XCTUnwrap(project.groupMainClips([a.id,b.id]))
        let scope=try XCTUnwrap(project.compoundEditScope(group))
        let draft=MosaicWorkspaceDraft(revision:EditorProjectState(project:project),clip:scope.displayClip,
            url:URL(fileURLWithPath:"/tmp/a.mov"),time:0,compound:scope)
        let r=MosaicRepairRegion(box:CGRect(x:0.2,y:0.2,width:0.4,height:0.4))
        let one=MosaicFrameRepair(start:3,end:3.125,regions:[r])
        var source=MosaicTrackSet(appearance:.manualDefaults,automaticGaps:[.init(start:3,end:Double(3.125).nextDown)])
        XCTAssertTrue(source.replaceFrameRepairs([one]))
        var aggregate=MosaicTrackSet(appearance:.manualDefaults),owners:[UUID:UUID]=[:]
        for segment in scope.segments{draft.append(source,segment:segment,to:&aggregate,owners:&owners)}
        XCTAssertEqual(aggregate.frameRepairs?.count,2)
        for segment in scope.segments {
            let restored=draft.sourceSet(aggregate,owners:owners,segment:segment)
            XCTAssertEqual(restored.frameRepairs,[one])
            XCTAssertFalse(restored.coverage(at:3.0625).uncertain)
        }
    }

    @MainActor
    func testMosaicCorrectionTimingUsesActualFramePTS() async throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:dir)}
        let url=dir.appendingPathComponent("vfr.mp4"),width=64,height=64
        let writer=try AVAssetWriter(outputURL:url,fileType:.mp4)
        let input=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:width,AVVideoHeightKey:height])
        let adaptor=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String:width,kCVPixelBufferHeightKey as String:height,
            kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]])
        guard writer.canAdd(input) else{throw AdvancedMediaError.encoding}
        writer.add(input);guard writer.startWriting() else{throw writer.error ?? AdvancedMediaError.encoding}
        defer{if writer.status == .writing{writer.cancelWriting()}}
        writer.startSession(atSourceTime:.zero)
        let context=CIContext(options:[.useSoftwareRenderer:true])
        let ticks:[Int64]=[0,24,66,90,174]
        for (i,tick) in ticks.enumerated(){
            let pool=try XCTUnwrap(adaptor.pixelBufferPool)
            var buffer:CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault,pool,&buffer),kCVReturnSuccess)
            let pixel=try XCTUnwrap(buffer)
            context.render(CIImage(color:CIColor(red:CGFloat(i)/5,green:0.2,blue:0.3)).cropped(to:CGRect(x:0,y:0,width:CGFloat(width),height:CGFloat(height))),to:pixel)
            let deadline=ProcessInfo.processInfo.systemUptime+15
            while !input.isReadyForMoreMediaData{
                guard writer.status == .writing,ProcessInfo.processInfo.systemUptime<deadline else{throw AdvancedMediaError.encoding}
                try await Task.sleep(for:.milliseconds(10))
            }
            guard adaptor.append(pixel,withPresentationTime:CMTime(value:tick,timescale:600)) else{throw AdvancedMediaError.encoding}
        }
        input.markAsFinished();writer.endSession(atSourceTime:CMTime(value:216,timescale:600));await writer.finishWriting()
        guard writer.status == .completed else{throw writer.error ?? AdvancedMediaError.encoding}
        let duration=try await AVURLAsset(url:url).load(.duration).seconds
        let frames=try await MosaicCorrectionTiming.index(url:url,domain:0...duration,gap:.init(start:0,end:duration))
        XCTAssertEqual(frames.count,ticks.count)
        let preview=MosaicFramePreview(url:url)
        for (frame,tick) in zip(frames,ticks){
            XCTAssertEqual(frame.pts,Double(tick)/600,accuracy:0.000001)
            let image=try await preview.frame(time:frame.pts,set:MosaicTrackSet(),pendingAnchors:[],original:true,
                sourceURL:url,sourceDomain:0...duration,sourceTimestamp:frame.timestamp)
            XCTAssertEqual(image.sourcePTS,frame.pts,accuracy:0.000001)
        }
        XCTAssertTrue(zip(frames,frames.dropFirst()).allSatisfy{$0.0.end<=$0.1.start})
    }

    func testMosaicTargetedRetryRecoveryAndReviewedApproval() throws {
        let a=CGRect(x:0.2,y:0.3,width:0.15,height:0.2),b=a.offsetBy(dx:0.01,dy:0)
        let style=MosaicAppearance(blur:true,ellipse:false,strength:0.7,padding:0,boundedSelection:true)
        var track=MosaicTrack(start:0,end:0.4,anchors:[.init(time:0,box:a)],
            samples:[.init(time:0,box:a),.init(time:0.1,box:nil,recoverable:true),
                     .init(time:0.2,box:b),.init(time:0.3,box:nil),.init(time:0.4,box:b)],appearance:style)
        track.recoverShortMisses()
        XCTAssertEqual(track.samples[1].estimated,true)
        XCTAssertTrue(try XCTUnwrap(track.samples[1].box).contains(a.union(b)))
        XCTAssertEqual(track.samples[3].observation,.uncertain)
        var set=MosaicTrackSet(tracks:[track],appearance:.manualDefaults)
        let gap=try XCTUnwrap(set.unreviewedGaps.first)
        XCTAssertEqual(gap.start,0.2,accuracy:0.000001)
        XCTAssertEqual(gap.end,0.4,accuracy:0.000001)
        XCTAssertFalse(set.approveReview(.init(start:0,end:0.4)))
        XCTAssertTrue(set.coverage(at:0.3).uncertain)
        XCTAssertTrue(set.approveReview(gap))
        XCTAssertFalse(set.gaps.isEmpty)
        XCTAssertTrue(set.unreviewedGaps.isEmpty)
        XCTAssertFalse(set.coverage(at:0.3).uncertain)
        XCTAssertTrue(set.coverage(at:0.3,pendingAnchors:[track.id]).uncertain)
        XCTAssertEqual(set.tracks[0].samples[3].observation,.uncertain)
        let restored=try JSONDecoder().decode(MosaicTrackSet.self,from:JSONEncoder().encode(set))
        XCTAssertEqual(restored,set)
        XCTAssertEqual(restored.clipped(to:0.25...0.35).reviewedGaps,[.init(start:0.25,end:0.35)])
        var other=MosaicTrackSet(tracks:[track],appearance:.manualDefaults,
            automaticGaps:[.init(start:0.7,end:0.9)])
        XCTAssertTrue(other.approveReview(gap))
        XCTAssertTrue(other.coverage(at:0.8).uncertain)
        XCTAssertEqual(other.unreviewedGaps.count,1)
        var retry=try XCTUnwrap(track.retryWindow(for:gap))
        XCTAssertEqual(retry.start,0.2,accuracy:0.000001)
        XCTAssertEqual(retry.end,0.4,accuracy:0.000001)
        retry.samples=[.init(time:0.2,box:a),.init(time:0.3,box:b),.init(time:0.4,box:a)]
        let original=track
        track.mergeRetry(retry,in:gap)
        XCTAssertTrue(track.gaps.isEmpty)
        XCTAssertEqual(track.id,original.id)
        XCTAssertEqual(track.appearance,style)
        XCTAssertEqual(track.samples[0],original.samples[0])
        XCTAssertEqual(track.samples[2],original.samples[2])
        XCTAssertEqual(track.samples[4],original.samples[4])
        let observed:[SubjectMotionSample]=[
            .init(time:0,boxes:[a],sceneCut:false),
            .init(time:0.07,boxes:[],verifiedEmpty:false,sceneCut:false),
            .init(time:0.14,boxes:[b],sceneCut:false)]
        XCTAssertEqual(FaceMosaicSampling.recoverShortMisses(observed)[1].estimated,true)
        var cut=observed;cut[1].sceneCut=true
        XCTAssertTrue(FaceMosaicSampling.recoverShortMisses(cut)[1].boxes.isEmpty)
        var failure=observed;failure[1].incomplete=true
        XCTAssertTrue(FaceMosaicSampling.recoverShortMisses(failure)[1].boxes.isEmpty)
        var distant=observed;distant[2].time=0.5
        XCTAssertTrue(FaceMosaicSampling.recoverShortMisses(distant)[1].boxes.isEmpty)
        var automatic=original
        automatic.automatic=true;automatic.samples=[.init(time:0,box:a),.init(time:0.1,box:a),
            .init(time:0.2,box:nil),.init(time:0.3,box:b),.init(time:0.4,box:b)]
        let untouched=MosaicTrack(start:0,end:0.4,samples:track.samples,appearance:style)
        var autoSet=MosaicTrackSet(tracks:[automatic,untouched],appearance:style,automatic:true)
        let autoGap=try XCTUnwrap(autoSet.gaps.first)
        let newTrack=MosaicTrack(start:0.1,end:0.3,samples:[.init(time:0.1,box:a),
            .init(time:0.2,box:b),.init(time:0.3,box:b)],automatic:true)
        XCTAssertTrue(autoSet.replaceAutomaticGap(autoGap,with:MosaicTrackSet(tracks:[newTrack],appearance:style,automatic:true)))
        XCTAssertTrue(autoSet.gaps.isEmpty)
        XCTAssertEqual(autoSet.tracks.first(where:{$0.id==untouched.id}),untouched)
        XCTAssertEqual(autoSet.coverage(at:0.05).regions.count,2)
        XCTAssertEqual(autoSet.coverage(at:0.35).regions.count,2)
        XCTAssertNotNil(MosaicExitMotion.infer(previous:CGRect(x:0.9765,y:0.3,width:0.021,height:0.2),
            current:CGRect(x:0.979,y:0.3,width:0.021,height:0.2),previousTime:0,time:0.066))
    }

    func testMosaicExitMotionRequiresObservedOutwardBoundaryMovement() throws {
        let previous=CGRect(x:0.80,y:0.3,width:0.17,height:0.24)
        let edge=CGRect(x:0.91,y:0.3,width:0.09,height:0.24)
        var exit=try XCTUnwrap(MosaicExitMotion.infer(previous:previous,current:edge,previousTime:0,time:0.066))
        XCTAssertEqual(exit.edge,.right)
        XCTAssertTrue(exit.valid)
        XCTAssertTrue(exit.supportsLoss(from:edge,at:0.133))
        XCTAssertFalse(exit.supportsLoss(from:previous,at:0.133))
        XCTAssertFalse(exit.supportsLoss(from:edge,at:0.30))
        XCTAssertFalse(exit.supportsLoss(from:edge,at:0.02))
        if case .visible(let region)=exit.noMatch(at:0.133) {
            XCTAssertEqual(region.maxX,1,accuracy:0.000001)
            XCTAssertLessThan(region.width,edge.width)
        }else{XCTFail("The first negative observation cannot confirm departure")}
        XCTAssertEqual(exit.noMatch(at:0.2),.offscreen)
        let resumed=try JSONDecoder().decode(MosaicExitMotion.self,from:JSONEncoder().encode(exit))
        XCTAssertEqual(resumed,exit)
        XCTAssertNil(MosaicExitMotion.infer(previous:edge,current:previous,previousTime:0,time:0.066))
        XCTAssertNil(MosaicExitMotion.infer(previous:edge,current:edge,previousTime:0,time:0.066))
        XCTAssertNil(MosaicExitMotion.infer(previous:previous,current:edge,previousTime:0,time:0.3))
        XCTAssertNil(MosaicExitMotion.infer(previous:previous.offsetBy(dx:-0.5,dy:0),current:edge.offsetBy(dx:-0.5,dy:0),previousTime:0,time:0.066))
        let left=try XCTUnwrap(MosaicExitMotion.infer(previous:CGRect(x:0.03,y:0.3,width:0.17,height:0.24),
            current:CGRect(x:0,y:0.3,width:0.09,height:0.24),previousTime:0,time:0.066))
        XCTAssertEqual(left.edge,.left)
        let top=try XCTUnwrap(MosaicExitMotion.infer(previous:CGRect(x:0.3,y:0.80,width:0.24,height:0.17),
            current:CGRect(x:0.3,y:0.91,width:0.24,height:0.09),previousTime:0,time:0.066))
        XCTAssertEqual(top.edge,.top)
        let bottom=try XCTUnwrap(MosaicExitMotion.infer(previous:CGRect(x:0.3,y:0.03,width:0.24,height:0.17),
            current:CGRect(x:0.3,y:0,width:0.24,height:0.09),previousTime:0,time:0.066))
        XCTAssertEqual(bottom.edge,.bottom)
        // 첫 재등장 직전 짧은 부분 노출은 경계에서만 역방향 보수 마스크를 적용합니다.
        let first=CGRect(x:0,y:0.3,width:0.05,height:0.24)
        let second=CGRect(x:0,y:0.3,width:0.08,height:0.24)
        let samples:[MosaicTrackSample]=[.init(time:0,box:nil,offscreen:true),.init(time:0.1,box:nil,offscreen:true),
            .init(time:0.2,box:nil,offscreen:true),.init(time:0.25,box:first),.init(time:0.30,box:second)]
        let covered=MosaicExitMotion.coveringReentries(samples)
        XCTAssertEqual(covered[0].observation,.offscreen)
        XCTAssertEqual(covered[1].observation,.offscreen)
        XCTAssertNotNil(covered[2].box)
        XCTAssertNil(covered[2].offscreen)
        XCTAssertEqual(covered[3],samples[3])
    }

    func testManualMosaicExactBoundsAndPendingAnchor() throws {
        // A real checker image: compare pixels on every side of a user selection, not just far away.
        let bounds=CGRect(x:0,y:0,width:200,height:120)
        let input=try XCTUnwrap(CIFilter(name:"CICheckerboardGenerator",parameters:["inputWidth":2,"inputSharpness":1])?.outputImage).cropped(to:bounds)
        let box=CGRect(x:0.25,y:0.25,width:0.5,height:0.5)
        let track=MosaicTrack(start:1,end:3,anchors:[.init(time:1.25,box:box)])
        var set=MosaicTrackSet(tracks:[track],appearance:.manualDefaults)
        let context=CIContext(options:[.useSoftwareRenderer:true])
        func pixels(_ image:CIImage,_ rect:CGRect) throws -> Data {
            let cg=try XCTUnwrap(context.createCGImage(image,from:rect))
            return try XCTUnwrap(cg.dataProvider?.data) as Data
        }
        let sides=[CGRect(x:40,y:31,width:9,height:58),CGRect(x:151,y:31,width:9,height:58),
                   CGRect(x:51,y:20,width:98,height:9),CGRect(x:51,y:91,width:98,height:9)]
        let center=CGRect(x:88,y:48,width:24,height:24)
        XCTAssertTrue(set.coverage(at:1.25).uncertain) // pending is never export evidence
        XCTAssertTrue(set.coverage(at:1.4,pendingAnchors:[track.id]).uncertain)
        for blur in [false,true] {
            for ellipse in [false,true] {
                set.appearance.blur=blur;set.appearance.ellipse=ellipse
                for strength in [0.3,0.65,1.0] {
                    set.appearance.strength=strength
                    let coverage=set.coverage(at:1.25,pendingAnchors:[track.id])
                    XCTAssertFalse(coverage.uncertain)
                    XCTAssertEqual(coverage.regions.first?.trackID,track.id)
                    XCTAssertEqual(coverage.regions.first?.footprint,box)
                    let output=FrameRenderPipeline.renderMosaic(input,coverage:coverage)
                    XCTAssertNotEqual(try pixels(output,center),try pixels(input,center))
                    for outside in sides {
                        XCTAssertEqual(try pixels(output,outside),try pixels(input,outside))
                    }
                }
            }
        }
        set.appearance.ellipse=false;set.appearance.padding=0.2
        let footprint=try XCTUnwrap(set.coverage(at:1.25,pendingAnchors:[track.id]).regions.first?.footprint)
        XCTAssertEqual(footprint.minX,0.15,accuracy:0.000001)
        XCTAssertEqual(footprint.width,0.7,accuracy:0.000001)
        // Preserve legacy/automatic protection and decode old records without the new field.
        let legacy=try JSONDecoder().decode(MosaicAppearance.self,from:Data("""
        {"blur":false,"ellipse":true,"strength":0.9,"padding":0}
        """.utf8))
        XCTAssertNil(legacy.boundedSelection)
        XCTAssertEqual(legacy.effectivePadding,0.2)
        let oldRegion=MosaicRenderRegion(box:box,appearance:legacy)
        XCTAssertGreaterThan(try XCTUnwrap(oldRegion.footprint).width,box.width)
        XCTAssertEqual(MosaicAppearance.manualDefaults.automaticSelection().effectivePadding,0.35)
        let newData=try JSONEncoder().encode(MosaicAppearance.manualDefaults)
        XCTAssertEqual(try JSONDecoder().decode(MosaicAppearance.self,from:newData),.manualDefaults)
        // Display and renderer use the same footprint even when rotated/reflected or cut by frame edges.
        let size=CGSize(width:1920,height:1080)
        let edge=CGRect(x:0.02,y:0.05,width:0.2,height:0.25)
        let region=MosaicRenderRegion(box:edge,appearance:set.appearance)
        let raw=try XCTUnwrap(region.footprint)
        for transform in [CGAffineTransform.identity,CGAffineTransform(a:0,b:1,c:-1,d:0,tx:1080,ty:0),
                          CGAffineTransform(a:-1,b:0,c:0,d:1,tx:1920,ty:0)] {
            let whole=try XCTUnwrap(MosaicGeometry.display(raw,size:size,transform:transform,clipped:false))
            let clipped=try XCTUnwrap(MosaicGeometry.display(raw,size:size,transform:transform))
            let intersection=whole.intersection(MosaicGeometry.unit)
            XCTAssertEqual(clipped.minX,intersection.minX,accuracy:0.000001)
            XCTAssertEqual(clipped.minY,intersection.minY,accuracy:0.000001)
            XCTAssertEqual(clipped.width,intersection.width,accuracy:0.000001)
            XCTAssertEqual(clipped.height,intersection.height,accuracy:0.000001)
        }
    }

    @MainActor
    func testMosaicSequentialOffscreenExitAndReentry() async throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:dir)}
        let url=dir.appendingPathComponent("exit-reentry.mp4")
        let width=320,height=192,frames=108
        let writer=try AVAssetWriter(outputURL:url,fileType:.mp4)
        let input=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:width,AVVideoHeightKey:height])
        let adaptor=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String:width,kCVPixelBufferHeightKey as String:height,
            kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]])
        guard writer.canAdd(input) else{throw AdvancedMediaError.encoding}
        writer.add(input);guard writer.startWriting() else{throw writer.error ?? AdvancedMediaError.encoding}
        defer{if writer.status == .writing{writer.cancelWriting()}}
        writer.startSession(atSourceTime:.zero)
        let context=CIContext(options:[.useSoftwareRenderer:true,.cacheIntermediates:false])
        // 비대칭 색상 패치는 내부 가림이 아닌 화면 오른쪽 이탈/왼쪽 재등장입니다.
        let palette:[UIColor]=[.yellow,.red,.cyan,.white,.green,.magenta,.orange,.blue]
        func rect(_ n:Int)->CGRect{
            let x=n<58 ? 100+5*n : -72+5*(n-70)
            return CGRect(x:x,y:64,width:72,height:72)
        }
        func raw(_ r:CGRect)->CGRect{CGRect(x:r.minX/CGFloat(width),y:1-r.maxY/CGFloat(height),width:r.width/CGFloat(width),height:r.height/CGFloat(height))}
        func image(_ n:Int)->CGImage?{
            UIGraphicsImageRenderer(size:CGSize(width:width,height:height),format:{
                let f=UIGraphicsImageRendererFormat();f.scale=1;f.opaque=true;return f
            }()).image{ctx in
                UIColor.black.setFill();ctx.fill(CGRect(x:0,y:0,width:width,height:height))
                let r=rect(n)
                for y in 0..<6{for x in 0..<6{
                    let i=(x*3+y*5+x*y*7+(x+y)%3)%palette.count
                    palette[i].setFill()
                    ctx.fill(CGRect(x:r.minX+CGFloat(x)*12,y:r.minY+CGFloat(y)*12,width:12,height:12))
                }}
            }.cgImage
        }
        let seedFrame=try XCTUnwrap(MosaicPatchFrame(try XCTUnwrap(image(0))))
        let seed=try XCTUnwrap(seedFrame.descriptor(raw(rect(0))))
        let emptyFrame=try XCTUnwrap(MosaicPatchFrame(try XCTUnwrap(image(55))))
        XCTAssertEqual(emptyFrame.reacquire(template:seed,last:raw(rect(40)),referenceSize:raw(rect(0)).size,global:true,excluding:[]),.none)
        let later=try XCTUnwrap(MosaicPatchFrame(try XCTUnwrap(image(88))))
        if case .match(let candidate)=later.reacquire(template:seed,last:raw(rect(40)),referenceSize:raw(rect(0)).size,global:true,excluding:[]){
            XCTAssertGreaterThan(MosaicGeometry.overlap(candidate,raw(rect(88))),0.5)
        }else{XCTFail("The separate re-entry frame should match the same appearance")}
        for n in 0..<frames {
            let cg=try XCTUnwrap(image(n))
            let pool=try XCTUnwrap(adaptor.pixelBufferPool)
            var buffer:CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault,pool,&buffer),kCVReturnSuccess)
            let pixel=try XCTUnwrap(buffer)
            context.render(CIImage(cgImage:cg),to:pixel)
            let deadline=ProcessInfo.processInfo.systemUptime+30
            while !input.isReadyForMoreMediaData{
                try Task.checkCancellation()
                guard writer.status == .writing,ProcessInfo.processInfo.systemUptime<deadline else{throw writer.error ?? AdvancedMediaError.encoding}
                try await Task.sleep(for:.milliseconds(10))
            }
            guard adaptor.append(pixel,withPresentationTime:CMTime(value:Int64(n),timescale:30)) else{throw writer.error ?? AdvancedMediaError.encoding}
        }
        input.markAsFinished();writer.endSession(atSourceTime:CMTime(value:Int64(frames),timescale:30))
        await writer.finishWriting()
        guard writer.status == .completed else{throw writer.error ?? AdvancedMediaError.encoding}
        let duration=try await AVURLAsset(url:url).load(.duration).seconds
        let clip=EditClip(fileName:url.lastPathComponent,sourceDuration:duration,end:duration)
        let appearance=MosaicAppearance(blur:true,ellipse:true,strength:0.65,padding:0,boundedSelection:true)
        let first=MosaicTrack(start:0,end:duration,anchors:[.init(time:0,box:raw(rect(0)))],appearance:appearance)
        let analyzer=ManualMosaicAnalyzer()
        let analyzed=try await analyzer.analyze(url:url,clip:clip,tracks:[first],detail:{_ in})
        let result=try XCTUnwrap(analyzed.first)
        XCTAssertEqual(result.id,first.id);XCTAssertEqual(result.appearance,appearance)
        XCTAssertTrue(result.samples.contains{$0.time>1.75 && $0.time<2.25 && $0.offscreen==true})
        XCTAssertTrue(result.samples.contains{$0.time>2.9 && $0.box != nil})
        // 자동 확정의 실제 gate도 이탈 구간 때문에 막히지 않아야 합니다.
        let set=MosaicTrackSet(tracks:[result],appearance:.manualDefaults)
        XCTAssertTrue(MosaicWorkspaceApplyPolicy.canAutoApply(hasTargets:true,dirty:false,gaps:set.gaps),"Confirmed exit/reentry should not require manual review on the clean fixture")
        XCTAssertFalse(set.coverage(at:2.0).uncertain)
        XCTAssertTrue(set.coverage(at:2.0).regions.isEmpty)
        let reloaded=try await analyzer.analyze(url:url,clip:clip,tracks:[first],detail:{_ in})
        XCTAssertEqual(reloaded,analyzed)
    }

    @MainActor
    func testMosaicSequentialManualTrackingAndCheckpoint() async throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:dir)}
        let url=dir.appendingPathComponent("subjects.mp4")
        let width=320,height=192
        let writer=try AVAssetWriter(outputURL:url,fileType:.mp4)
        let input=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:width,AVVideoHeightKey:height])
        let adaptor=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String:width,kCVPixelBufferHeightKey as String:height,
            kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]])
        guard writer.canAdd(input) else { throw AdvancedMediaError.encoding }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? AdvancedMediaError.encoding }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime:.zero)
        // 작은 테스트 영상은 CPU 렌더링으로 작성하고 인코더의 backpressure를 지킵니다.
        let context=CIContext(options:[.useSoftwareRenderer:true,.cacheIntermediates:false])
        func region(_ frame:Int,_ second:Bool)->CGRect{
            second ? CGRect(x:215-CGFloat(frame)*0.5,y:100,width:58,height:48) :
                CGRect(x:24+CGFloat(frame)*1.2,y:30,width:58,height:48)
        }
        // 움직이는 두 색상 패치, 첫 대상 가려짐과 재등장 및 명시적인 보정 앵커.
        func raw(_ rect:CGRect)->CGRect{CGRect(x:rect.minX/CGFloat(width),y:1-rect.maxY/CGFloat(height),width:rect.width/CGFloat(width),height:rect.height/CGFloat(height))}
        for n in 0..<42{
            let frame=UIGraphicsImageRenderer(size:CGSize(width:width,height:height),format:{
                let f=UIGraphicsImageRendererFormat();f.scale=1;f.opaque=true;return f
            }()).image{ctx in
                UIColor(white:0.12,alpha:1).setFill();ctx.fill(CGRect(x:0,y:0,width:width,height:height))
                for second in [false,true] where second || n<12 || n>=24 {
                    let rect=region(n,second)
                    for row in 0..<4{for col in 0..<4{
                        let even=(row+col)%2==0
                        (second ? (even ? UIColor.cyan:UIColor.blue):(even ? UIColor.yellow:UIColor.red)).setFill()
                        ctx.fill(CGRect(x:rect.minX+CGFloat(col)*rect.width/4,y:rect.minY+CGFloat(row)*rect.height/4,width:rect.width/4,height:rect.height/4))
                    }}
                }
            }
            let cg=try XCTUnwrap(frame.cgImage)
            let pool=try XCTUnwrap(adaptor.pixelBufferPool)
            var buffer:CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault,pool,&buffer),kCVReturnSuccess)
            let pixel=try XCTUnwrap(buffer)
            context.render(CIImage(cgImage:cg),to:pixel)
            let deadline=ProcessInfo.processInfo.systemUptime+30
            while !input.isReadyForMoreMediaData {
                try Task.checkCancellation()
                guard writer.status == .writing else { throw writer.error ?? AdvancedMediaError.encoding }
                guard ProcessInfo.processInfo.systemUptime < deadline else {
                    throw NSError(domain:"MosaicFixtureWriter",code:1,
                        userInfo:[NSLocalizedDescriptionKey:"Encoder did not accept frame \(n) within 30 seconds"]) // l10n-ignore: 테스트 진단
                }
                try await Task.sleep(for:.milliseconds(10))
            }
            guard adaptor.append(pixel,withPresentationTime:CMTime(value:Int64(n),timescale:30)) else {
                throw writer.error ?? AdvancedMediaError.encoding
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime:CMTime(value:42,timescale:30))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? AdvancedMediaError.encoding }
        let duration=try await AVURLAsset(url:url).load(.duration).seconds
        let clip=EditClip(fileName:url.lastPathComponent,sourceDuration:duration,end:duration)
        let first=MosaicTrack(start:0,end:duration,anchors:[.init(time:0,box:raw(region(0,false))),.init(time:0.9,box:raw(region(27,false)))])
        let second=MosaicTrack(start:0,end:duration,anchors:[.init(time:0,box:raw(region(0,true)))])
        let analyzer=ManualMosaicAnalyzer()
        let analyzed=try await analyzer.analyze(url:url,clip:clip,tracks:[first,second],detail:{_ in})
        XCTAssertEqual(analyzed.map(\.id),[first.id,second.id])
        XCTAssertGreaterThan(analyzed[0].samples.count,10)
        XCTAssertGreaterThan(analyzed[1].samples.filter{$0.box != nil}.count,8)
        XCTAssertTrue(analyzed[0].samples.contains{$0.time>0.4 && $0.time<0.8 && $0.box==nil})
        let corrected=try XCTUnwrap(analyzed[0].samples.first(where:{$0.time>=0.875 && $0.time<=0.95 && $0.box != nil})?.box)
        XCTAssertEqual(corrected.midX,raw(region(27,false)).midX,accuracy:0.1)
        let recorder=FaceMosaicProgressRecorder()
        let resumed=try await analyzer.analyze(url:url,clip:clip,tracks:[first,second],detail:{status in await recorder.append(status)})
        XCTAssertEqual(resumed,analyzed)
        let phases=await recorder.phases
        XCTAssertTrue(phases.contains(.resuming));XCTAssertFalse(phases.contains(.analyzing))
    }
}
