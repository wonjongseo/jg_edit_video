import Foundation
import CoreMedia
import AVFoundation

enum CanvasAspectRatio {
    static func value(_ text: String?) -> Double? {
        guard let text else { return nil }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let width = Int(parts[0]), let height = Int(parts[1]),
              (1...1000).contains(width), (1...1000).contains(height) else { return nil }
        let ratio = Double(width) / Double(height)
        return (0.1...10).contains(ratio) ? ratio : nil
    }
}

// 기존 backdrop 문자열을 유지하면서 사용자 지정 배경을 안전하게 구문 분석합니다.
enum CanvasBackdrop: Equatable {
    case solid(String)
    case gradient(String, String, Double)
    case blur(Double)
    case pattern(String)
    case image

    static let solids: [(String, String)] = [
        (AppString.black.rawValue,"000000"), (AppString.white.rawValue,"FFFFFF"), (AppString.ivory.rawValue,"FFF0C9"), (AppString.sand.rawValue,"E2D0B6"),
        (AppString.coral.rawValue,"FF796B"), (AppString.rose_14b155.rawValue,"F0ADB9"), (AppString.lavender_c7b3fa.rawValue,"D4BBED"), (AppString.skyBlue.rawValue,"AECDEB"),
        (AppString.mint.rawValue,"AADBC0"), (AppString.yellow_af8a9f.rawValue,"F4CF83"), (AppString.red_e7af17.rawValue,"B93B43"), (AppString.navy.rawValue,"253A56"),
        (AppString.teal.rawValue,"2B817D"), (AppString.olive.rawValue,"68754B"), (AppString.gray.rawValue,"777777"), (AppString.charcoal.rawValue,"25272B"),
        (AppString.mocha.rawValue,"926C53"), (AppString.burgundy.rawValue,"701D39"), (AppString.purple.rawValue,"7045B8"), (AppString.blue_a3e6a0.rawValue,"4773BD"),
        (AppString.peach_477906.rawValue,"FFE1CD"), (AppString.beige.rawValue,"D6C3AB"), (AppString.pastelGreen.rawValue,"D9E9D0"), (AppString.lavender_9e7509.rawValue,"F0E8FF")
    ]
    static let gradients: [(String, String, String)] = [
        (AppString.sunset.rawValue,"FF7A5C","8542AD"), (AppString.ocean.rawValue,"2961AD","40BFB8"), (AppString.mint.rawValue,"A1DEC2","5996C2"),
        (AppString.lavender_c7b3fa.rawValue,"BFAEF2","F7C4D9"), (AppString.peach_c4cd78.rawValue,"FFD3A5","FD6585"), (AppString.golden.rawValue,"F6D365","FDA085"),
        (AppString.aurora.rawValue,"43C6AC","191654"), (AppString.sky.rawValue,"2193B0","6DD5ED"), (AppString.midnight.rawValue,"232526","777777"),
        (AppString.rose_5b91cb.rawValue,"E04B75","F4C6BD"), (AppString.forest.rawValue,"1D604C","B9D6AB"), (AppString.cream.rawValue,"FAF0D7","D1B391")
    ]
    static let patterns: [(String, String, String, String)] = [
        ("grid",AppString.modernGrid.rawValue,"F3EEE7","D8CFC2"), ("stripes",AppString.diagonal.rawValue,"D8E5F2","B9CDE0"),
        ("checker",AppString.check.rawValue,"E8D8CD","CBB4A3"), ("dots",AppString.dots.rawValue,"F4E8F5","C8AEDB"),
        ("paper",AppString.paperTexture.rawValue,"F8EFD9","E9DCC0"), ("darkgrid",AppString.darkGrid.rawValue,"252932","414652")
    ]

    static func hex(_ value: String) -> String? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let clean = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard clean.count == 6, clean.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }) else { return nil }
        return clean
    }

    static func parse(_ raw: String?) -> CanvasBackdrop {
        guard let raw else { return .solid("000000") }
        let legacy: [String: String] = ["black":"000000","white":"FFFFFF","cream":"FFF0C9","blue":"4773BD","pink":"F0ADB9"]
        if let value = legacy[raw] { return .solid(value) }
        switch raw {
        case "blur": return .blur(0.5)
        case "image": return .image
        case "gradient_sunset": return .gradient("FF7A5C","8542AD",315)
        case "gradient_ocean": return .gradient("2961AD","40BFB8",315)
        case "gradient_mint": return .gradient("A1DEC2","5996C2",315)
        case "gradient_lavender": return .gradient("BFAEF2","F7C4D9",315)
        default: break
        }
        let parts = raw.split(separator: "_").map(String.init)
        if parts.count == 2 {
            if parts[0] == "solid", let color = hex(parts[1]) { return .solid(color) }
            if parts[0] == "blur", let amount = Double(parts[1]), amount.isFinite { return .blur(min(1,max(0,amount))) }
            if parts[0] == "pattern", patterns.contains(where: { $0.0 == parts[1] }) { return .pattern(parts[1]) }
        }
        if parts.count == 4, parts[0] == "gradient", let a = hex(parts[1]), let b = hex(parts[2]),
           let angle = Double(parts[3]), angle.isFinite { return .gradient(a,b,min(360,max(0,angle))) }
        return .solid("000000")
    }

    var storage: String {
        switch self {
        case .solid(let color): return "solid_" + (Self.hex(color) ?? "000000")
        case .gradient(let a, let b, let angle):
            return "gradient_\(Self.hex(a) ?? "000000")_\(Self.hex(b) ?? "FFFFFF")_\(Int((angle.isFinite ? min(360,max(0,angle)) : 45).rounded()))"
        case .blur(let amount): return "blur_\(amount.isFinite ? min(1,max(0,amount)) : 0.5)"
        case .pattern(let id): return "pattern_" + id
        case .image: return "image"
        }
    }
}

// 새 중심 좌표는 캔버스 자체의 비율입니다. 이전 프로젝트의 정렬 좌표는 그대로 해석합니다.
enum CanvasPlacement {
    static func center(source: CGSize, canvas: CGSize, clip: EditClip) -> CGPoint {
        guard source.width > 0, source.height > 0, canvas.width > 0, canvas.height > 0 else {
            return CGPoint(x: clip.canvasCenterX ?? 0.5, y: clip.canvasCenterY ?? 0.5)
        }
        let box = rect(source: source, canvas: canvas, clip: clip)
        return CGPoint(x: box.midX / canvas.width, y: box.midY / canvas.height)
    }

    static func setCenter(_ clip: inout EditClip, x: Double?, y: Double?, current: CGPoint) {
        if let x, x.isFinite { clip.canvasCenterX = min(2, max(-1, x)) }
        else if clip.canvasCenterX == nil { clip.canvasCenterX = min(2, max(-1, Double(current.x))) }
        if let y, y.isFinite { clip.canvasCenterY = min(2, max(-1, y)) }
        else if clip.canvasCenterY == nil { clip.canvasCenterY = min(2, max(-1, Double(current.y))) }
        clip.canvasX = nil; clip.canvasY = nil; clip.alignment = nil
    }

    static func rect(source: CGSize, canvas: CGSize, clip: EditClip) -> CGRect {
        guard source.width > 0, source.height > 0, canvas.width > 0, canvas.height > 0 else { return .zero }
        let fit = min(canvas.width / source.width, canvas.height / source.height)
        let fill = max(canvas.width / source.width, canvas.height / source.height)
        let zoom = clip.canvasScale ?? 1
        let factor = (clip.canvasFill == true ? fill : fit) * CGFloat(zoom.isFinite ? min(3,max(0.3,zoom)) : 1)
        let size = CGSize(width: source.width * factor, height: source.height * factor)
        func origin(_ center: Double?, legacy: Double?, available: CGFloat, content: CGFloat) -> CGFloat {
            if let center, center.isFinite { return CGFloat(min(2,max(-1,center))) * available - content / 2 }
            let alignment = legacy ?? 0.5
            return (available - content) * CGFloat(alignment.isFinite ? alignment : 0.5)
        }
        return CGRect(x: origin(clip.canvasCenterX, legacy: clip.canvasX ?? clip.alignment, available: canvas.width, content: size.width),
                      y: origin(clip.canvasCenterY, legacy: clip.canvasY ?? clip.alignment, available: canvas.height, content: size.height),
                      width: size.width, height: size.height)
    }
}

// 비율은 프로젝트 전체, 배치와 배경은 선택한 클립에만 적용합니다.
struct CanvasEditDraft: Equatable {
    let original: EditClip
    let originalRatio: String?
    var ratio: String?
    var clip: EditClip
    var allClips = false
    var additionalClipIDs: Set<UUID> = []
    var copyPlacement = false
    var copyBackground = false

    init(clip: EditClip, ratio: String?) {
        original = clip; self.clip = clip; originalRatio = ratio; self.ratio = ratio
    }

    var placementChanged: Bool {
        clip.canvasScale != original.canvasScale || clip.canvasFill != original.canvasFill ||
        clip.canvasX != original.canvasX || clip.canvasY != original.canvasY ||
        clip.canvasCenterX != original.canvasCenterX || clip.canvasCenterY != original.canvasCenterY ||
        clip.alignment != original.alignment
    }

    var backgroundChanged: Bool { clip.backdrop != original.backdrop || clip.backgroundFile != original.backgroundFile }
    func affects(_ value: EditClip) -> Bool { allClips || value.id == original.id || additionalClipIDs.contains(value.id) }

    func applying(to clips: [EditClip]) -> [EditClip] {
        clips.map { value in
            guard affects(value) else { return value }
            var updated = value
            if copyPlacement || clip.canvasScale != original.canvasScale { updated.canvasScale = clip.canvasScale }
            if copyPlacement || clip.canvasFill != original.canvasFill { updated.canvasFill = clip.canvasFill }
            if copyPlacement || clip.canvasX != original.canvasX || clip.canvasY != original.canvasY ||
                clip.canvasCenterX != original.canvasCenterX || clip.canvasCenterY != original.canvasCenterY ||
                clip.alignment != original.alignment {
                // 서로 다른 좌표 방식이 섞이지 않도록 위치는 하나의 단위로 적용합니다.
                updated.canvasX = clip.canvasX; updated.canvasY = clip.canvasY; updated.alignment = clip.alignment
                updated.canvasCenterX = clip.canvasCenterX; updated.canvasCenterY = clip.canvasCenterY
            }
            if backgroundChanged || copyBackground { updated.backdrop = clip.backdrop; updated.backgroundFile = clip.backgroundFile }
            return updated
        }
    }
}
