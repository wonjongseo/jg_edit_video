import XCTest
import UIKit
import ImageIO
import AVFoundation
import CoreImage
@testable import VideoEditApp

final class ColorTests: XCTestCase {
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


}
