import XCTest
import UIKit
import ImageIO
import AVFoundation
import CoreImage
@testable import VideoEditApp

final class TextTests: XCTestCase {
    func testSharedTextToolOrder() {
        XCTAssertEqual(SharedTextTool.allCases.map(\.rawValue),
                       ["입력", "스타일", "글꼴", "색상", "배경", "간격", "외곽선", "그림자", "배치", "고급", "애니메이션"])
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

    @MainActor
    func testSharedTextAndSubtitlePaletteHasUniqueValidColors() {
        let palette = SharedTextColorSwatches.palette
        XCTAssertEqual(palette.count, 40)
        XCTAssertEqual(Set(palette).count, palette.count)
        XCTAssertTrue(palette.allSatisfy { OverlayArtwork.normalizedHex($0) == $0 })
        XCTAssertEqual(palette.first, "FFFFFF")
        XCTAssertTrue(palette.contains("000000"))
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
        let fontSize = narrow.fontSize ?? 0
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let text = NSAttributedString(string: item.text ?? "", attributes: [.font: UIFont.systemFont(ofSize: fontSize, weight: .bold), .paragraphStyle: paragraph])
        let height = text.boundingRect(with: CGSize(width: narrow.size.width * 0.91, height: 1_000_000), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
        XCTAssertLessThanOrEqual(height, narrow.size.height * 0.88 + 1)
    }

    @MainActor
    func testManualTextBoxHeightIsRespectedAndTextFits() {
        let canvas = CGSize(width: 360, height: 640)
        var item = CanvasOverlay(text: String(repeating: "긴 문장이 잘리지 않아야 합니다. ", count: 8), x: 0.5, y: 0.5)
        item.textBoxWidth = 0.55
        item.textBoxHeight = 0.20
        let layout = OverlayArtwork.layout(for: item, in: canvas)
        XCTAssertEqual(layout.size.height, 128, accuracy: 0.001)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let text = NSAttributedString(string: item.text ?? "", attributes: [.font: UIFont.systemFont(ofSize: layout.fontSize ?? 1, weight: .bold), .paragraphStyle: paragraph])
        let measured = text.boundingRect(with: CGSize(width: layout.size.width * 0.91, height: 1_000_000), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
        XCTAssertLessThanOrEqual(measured, layout.size.height * 0.88 + 1)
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


}
