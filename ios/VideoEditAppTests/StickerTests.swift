import XCTest
import UIKit
import ImageIO
import AVFoundation
import CoreImage
@testable import VideoEditApp

final class StickerTests: XCTestCase {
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
        XCTAssertEqual(counts["감정"]?.count, 56)
        XCTAssertEqual(counts["감성"]?.count, 66)
        XCTAssertEqual(counts["가족·육아"]?.count, 27)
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
        XCTAssertTrue(StickerCatalog.filtered(category: "GIF", search: "우주", recent: [], favorites: []).contains { $0.title == "로켓" })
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

}
