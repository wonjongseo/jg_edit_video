import Foundation
import CoreMedia
import AVFoundation

// 크롭 영역은 기기와 출력 해상도에 독립적인, 회전/반전 후 영상의 좌상단 기준 좌표입니다.
struct ClipCrop: Codable, Equatable {
    var x: Double = 0
    var y: Double = 0
    var width: Double = 1
    var height: Double = 1
    var straighten: Double = 0
    static let minimumFraction = 0.02
    static let full = ClipCrop()

    var normalized: ClipCrop {
        let w = width.isFinite ? min(1, max(Self.minimumFraction, width)) : 1
        let h = height.isFinite ? min(1, max(Self.minimumFraction, height)) : 1
        return ClipCrop(x: x.isFinite ? min(1-w, max(0,x)) : 0,
                        y: y.isFinite ? min(1-h, max(0,y)) : 0,
                        width: w, height: h,
                        straighten: straighten.isFinite ? min(45,max(-45,straighten)) : 0)
    }

    var isIdentity: Bool {
        let r = normalized
        return abs(r.x) < 0.000001 && abs(r.y) < 0.000001 &&
            abs(r.width-1) < 0.000001 && abs(r.height-1) < 0.000001 && abs(r.straighten) < 0.000001
    }

    func rect(in size: CGSize) -> CGRect {
        let r = normalized
        return CGRect(x: r.x * size.width, y: r.y * size.height,
                      width: r.width * size.width, height: r.height * size.height)
    }

    func moved(dx: Double, dy: Double) -> ClipCrop {
        var r = normalized; r.x += dx; r.y += dy
        return r.normalized
    }

    // 고정 비율은 실제 소스 화면의 픽셀 비율을 정규화 좌표의 비율로 변환해서 적용합니다.
    func fitted(aspect: Double, in size: CGSize) -> ClipCrop {
        guard aspect.isFinite, aspect > 0, size.width > 0, size.height > 0 else { return normalized }
        let ratio = aspect * size.height / size.width
        let w = min(1,ratio), h = min(1,1/ratio)
        let r = normalized
        return ClipCrop(x: r.x + r.width/2-w/2, y: r.y + r.height/2-h/2,
                        width: w, height: h, straighten: r.straighten).normalized
    }

    func resized(horizontal: Int, vertical: Int, dx: Double, dy: Double,
                 aspect: Double?, in size: CGSize) -> ClipCrop {
        guard dx.isFinite, dy.isFinite, size.width > 0, size.height > 0 else { return normalized }
        let r = normalized
        let ax = horizontal < 0 ? r.x+r.width : r.x
        let ay = vertical < 0 ? r.y+r.height : r.y
        let maxW = horizontal < 0 ? ax : 1-ax
        let maxH = vertical < 0 ? ay : 1-ay
        let desiredW = r.width + Double(horizontal)*dx
        let desiredH = r.height + Double(vertical)*dy
        var w = min(maxW,max(Self.minimumFraction,desiredW))
        var h = min(maxH,max(Self.minimumFraction,desiredH))
        if let aspect, aspect.isFinite, aspect > 0 {
            let ratio = aspect * size.height / size.width
            let upper = min(maxW,maxH*ratio)
            let lower = min(upper,max(Self.minimumFraction,Self.minimumFraction*ratio))
            let requested = abs(dx*size.width) >= abs(dy*size.height) ? desiredW : desiredH*ratio
            w = min(upper,max(lower,requested)); h = w/ratio
        }
        return ClipCrop(x: horizontal < 0 ? ax-w : ax, y: vertical < 0 ? ay-h : ay,
                        width: w, height: h, straighten: r.straighten).normalized
    }

    // 두 손가락 확대는 선택 영역을 작게 만들어 결과의 확대 정도를 높입니다.
    func zoomed(by scale: Double) -> ClipCrop {
        guard scale.isFinite, scale > 0 else { return normalized }
        let r = normalized
        let minFactor = max(Self.minimumFraction/r.width, Self.minimumFraction/r.height)
        let factor = min(min(1/r.width,1/r.height), max(minFactor,1/scale))
        let w = r.width*factor, h = r.height*factor
        return ClipCrop(x:r.x+(r.width-w)/2,y:r.y+(r.height-h)/2,
                        width:w,height:h,straighten:r.straighten).normalized
    }

    func quarterTurned(clockwise: Bool) -> ClipCrop {
        let r = normalized
        if clockwise {
            return ClipCrop(x:1-r.y-r.height,y:r.x,width:r.height,height:r.width,straighten:r.straighten).normalized
        }
        return ClipCrop(x:r.y,y:1-r.x-r.width,width:r.height,height:r.width,straighten:r.straighten).normalized
    }

    func reflected() -> ClipCrop {
        let r = normalized
        return ClipCrop(x:1-r.x-r.width,y:r.y,width:r.width,height:r.height,straighten:-r.straighten).normalized
    }
}

enum ClipCropPreset: String, CaseIterable, Identifiable {
    case free, original, square = "1:1", portrait = "9:16", landscape = "16:9"
    case photo = "4:3", portraitPhoto = "3:4", classic = "3:2", portraitClassic = "2:3"
    var displayKey: String {
        switch self {
        case .free: return AppString.free.rawValue
        case .original: return AppString.original.rawValue
        default: return rawValue
        }
    }
    var id: String { rawValue }
    func aspect(in size: CGSize) -> Double? {
        switch self {
        case .free: return nil
        case .original: return size.height > 0 ? size.width / size.height : nil
        case .square: return 1
        case .portrait: return 9.0/16
        case .landscape: return 16.0/9
        case .photo: return 4.0/3
        case .portraitPhoto: return 3.0/4
        case .classic: return 3.0/2
        case .portraitClassic: return 2.0/3
        }
    }
}

// 미리보기와 합성이 같은 방향과 각도, 확대 비율을 사용합니다.
enum ClipCropGeometry {
    static func angle(_ value: Double) -> Double {
        value.isFinite ? value.truncatingRemainder(dividingBy: 360) : 0
    }

    static func rotatedBounds(source: CGSize, degrees: Double) -> CGRect {
        CGRect(origin: .zero,size: source)
            .applying(CGAffineTransform(rotationAngle: angle(degrees) * .pi/180)).standardized
    }

    static func stageSize(source: CGSize, degrees: Double) -> CGSize {
        rotatedBounds(source:source,degrees:degrees).size
    }

    // 각도 보정 시 회전된 이미지 모서리의 빈 영역이 보이지 않는 최소 확대입니다.
    static func straightenScale(size: CGSize, degrees: Double) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 1 }
        let radians = angle(degrees) * .pi/180
        let c = abs(cos(radians)), s = abs(sin(radians))
        return max(1,max(c+s*size.height/size.width,c+s*size.width/size.height))
    }

    static func stageTransform(source: CGSize, degrees: Double, mirrored: Bool, straighten: Double) -> CGAffineTransform {
        let rotated = rotatedBounds(source:source,degrees:degrees)
        let size = rotated.size
        let mirror = mirrored ? CGAffineTransform(scaleX:-1,y:1)
            .concatenating(CGAffineTransform(translationX:size.width,y:0)) : .identity
        let factor = straightenScale(size:size,degrees:straighten)
        let base = CGAffineTransform(rotationAngle:angle(degrees) * .pi / 180)
            .concatenating(CGAffineTransform(translationX:-rotated.minX,y:-rotated.minY))
            .concatenating(mirror)
        guard abs(straighten) > 0.000001 else { return base }
        return base.concatenating(CGAffineTransform(translationX:-size.width/2,y:-size.height/2))
            .concatenating(CGAffineTransform(rotationAngle:angle(straighten) * .pi / 180))
            .concatenating(CGAffineTransform(scaleX:factor,y:factor))
            .concatenating(CGAffineTransform(translationX:size.width/2,y:size.height/2))
    }

    static func contentSize(source: CGSize, clip: EditClip) -> CGSize {
        let stage = stageSize(source:source,degrees:clip.rotationDegrees ?? 0)
        return clip.crop?.rect(in:stage).size ?? stage
    }
}

struct ClipCropDraft: Equatable {
    let original: EditClip
    var region: ClipCrop
    var degrees: Double
    var mirrored: Bool
    var preset: ClipCropPreset = .free

    init(clip: EditClip) {
        original = clip
        region = (clip.crop ?? .full).normalized
        degrees = ClipCropGeometry.angle(clip.rotationDegrees ?? 0)
        mirrored = clip.mirrored == true
    }

    func stageSize(source: CGSize) -> CGSize { ClipCropGeometry.stageSize(source:source,degrees:degrees) }

    mutating func choosePreset(_ value: ClipCropPreset, source: CGSize) {
        preset = value
        let size = stageSize(source:source)
        if value == .original {
            region = ClipCrop(straighten:region.straighten)
        } else if let aspect = value.aspect(in:size) {
            region = region.fitted(aspect:aspect,in:size)
        }
    }

    mutating func turn(clockwise: Bool) {
        degrees = ClipCropGeometry.angle(degrees + (clockwise ? 90 : -90))
        region = region.quarterTurned(clockwise: mirrored ? !clockwise : clockwise)
        // 회전하면 출력의 가로/세로 비율도 함께 회전하기 때문에 자유 비율로 표시합니다.
        preset = .free
    }

    mutating func flip() {
        mirrored.toggle(); region = region.reflected()
    }

    mutating func reset() {
        region = .full; degrees = 0; mirrored = false; preset = .free
    }

    func renderedClip() -> EditClip {
        var result = original
        result.crop = region.isIdentity ? nil : region.normalized
        if degrees != ClipCropGeometry.angle(original.rotationDegrees ?? 0) { result.rotationDegrees = degrees == 0 ? nil : degrees }
        if mirrored != (original.mirrored == true) { result.mirrored = mirrored ? true : nil }
        return result
    }
}

extension EditClip {
    mutating func turnWithCrop(clockwise: Bool) {
        rotationDegrees = ClipCropGeometry.angle((rotationDegrees ?? 0)+(clockwise ? 90 : -90))
        if let crop { self.crop = crop.quarterTurned(clockwise: mirrored == true ? !clockwise : clockwise) }
    }

    mutating func flipWithCrop() {
        mirrored = mirrored != true
        if let crop { self.crop = crop.reflected() }
    }

    mutating func resetRotationWithCrop() {
        if mirrored == true { flipWithCrop() }
        let turns = Int((ClipCropGeometry.angle(rotationDegrees ?? 0)/90).rounded())
        if abs(ClipCropGeometry.angle(rotationDegrees ?? 0)-Double(turns)*90) < 0.0001 {
            for _ in 0..<abs(turns) { turnWithCrop(clockwise:turns < 0) }
        }
        rotationDegrees = nil; mirrored = nil
    }
}

// 회전·반전 값만 동기화하되 대상 클립의 기존 크롭은 방향에 맞게 보존합니다.
extension EditClip {
    mutating func applyOrientationChange(from original: EditClip, to edited: EditClip) {
        let initialAngle = ClipCropGeometry.angle(original.rotationDegrees ?? 0)
        let finalAngle = ClipCropGeometry.angle(edited.rotationDegrees ?? 0)
        if initialAngle != finalAngle {
            let delta = ClipCropGeometry.angle(finalAngle - (rotationDegrees ?? 0))
            let turns = Int((delta / 90).rounded())
            if abs(delta - Double(turns) * 90) < 0.0001 {
                for _ in 0..<abs(turns) { turnWithCrop(clockwise: turns > 0) }
            }
            rotationDegrees = edited.rotationDegrees
        }
        if (original.mirrored == true) != (edited.mirrored == true),
           (mirrored == true) != (edited.mirrored == true) {
            flipWithCrop()
            mirrored = edited.mirrored
        }
    }
}

struct ClipRotationDraft: Equatable {
    let original: EditClip
    var clip: EditClip
    var allClips = false

    init(clip: EditClip) { original = clip; self.clip = clip }

    func applying(to clips: [EditClip]) -> [EditClip] {
        guard clips.contains(original), clip != original else { return clips }
        return clips.map { value in
            if value.id == original.id { return clip }
            guard allClips else { return value }
            var changed = value
            changed.applyOrientationChange(from: original, to: clip)
            return changed
        }
    }
}

// 크롭의 정규화 좌표만 복사하고 영상의 파일, 길이, 오디오 등은 유지합니다.
enum ClipCropScope {
    static func applying(original: EditClip, edited: EditClip, allClips: Bool, to clips: [EditClip]) -> [EditClip] {
        guard clips.contains(original), edited != original else { return clips }
        return clips.map { value in
            if value.id == original.id { return edited }
            guard allClips else { return value }
            var changed = value
            changed.applyOrientationChange(from: original, to: edited)
            if edited.crop != original.crop { changed.crop = edited.crop }
            return changed
        }
    }
}
