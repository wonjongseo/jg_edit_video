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
        ("검정","000000"), ("흰색","FFFFFF"), ("아이보리","FFF0C9"), ("샌드","E2D0B6"),
        ("코랄","FF796B"), ("로즈","F0ADB9"), ("라벤더","D4BBED"), ("하늘","AECDEB"),
        ("민트","AADBC0"), ("옐로","F4CF83"), ("레드","B93B43"), ("네이비","253A56"),
        ("청록","2B817D"), ("올리브","68754B"), ("회색","777777"), ("차콜","25272B"),
        ("모카","926C53"), ("버건디","701D39"), ("보라","7045B8"), ("블루","4773BD"),
        ("피치","FFE1CD"), ("베이지","D6C3AB"), ("파스텔 그린","D9E9D0"), ("연보라","F0E8FF")
    ]
    static let gradients: [(String, String, String)] = [
        ("노을","FF7A5C","8542AD"), ("바다","2961AD","40BFB8"), ("민트","A1DEC2","5996C2"),
        ("라벤더","BFAEF2","F7C4D9"), ("복숭아","FFD3A5","FD6585"), ("골든","F6D365","FDA085"),
        ("오로라","43C6AC","191654"), ("스카이","2193B0","6DD5ED"), ("미드나이트","232526","777777"),
        ("장미","E04B75","F4C6BD"), ("숲","1D604C","B9D6AB"), ("크림","FAF0D7","D1B391")
    ]
    static let patterns: [(String, String, String, String)] = [
        ("grid","모던 그리드","F3EEE7","D8CFC2"), ("stripes","사선","D8E5F2","B9CDE0"),
        ("checker","체크","E8D8CD","CBB4A3"), ("dots","도트","F4E8F5","C8AEDB"),
        ("paper","종이 텍스처","F8EFD9","E9DCC0"), ("darkgrid","다크 그리드","252932","414652")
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
    static func rect(source: CGSize, canvas: CGSize, clip: EditClip) -> CGRect {
        guard source.width > 0, source.height > 0, canvas.width > 0, canvas.height > 0 else { return .zero }
        let fit = min(canvas.width / source.width, canvas.height / source.height)
        let fill = max(canvas.width / source.width, canvas.height / source.height)
        let zoom = clip.canvasScale ?? 1
        let factor = (clip.canvasFill == true ? fill : fit) * CGFloat(zoom.isFinite ? min(3,max(0.3,zoom)) : 1)
        let size = CGSize(width: source.width * factor, height: source.height * factor)
        func origin(_ center: Double?, legacy: Double?, available: CGFloat, content: CGFloat) -> CGFloat {
            if let center, center.isFinite { return CGFloat(min(1,max(0,center))) * available - content / 2 }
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

// 전환 ID는 프로젝트에 저장되므로 기존 10개 ID를 그대로 유지합니다.
enum TransitionCatalog {
    struct Entry: Identifiable, Equatable {
        let id: String
        let title: String
        let detail: String
        let category: String
        let icon: String
        init(_ id: String, _ title: String, _ detail: String, _ category: String, _ icon: String) {
            self.id = id; self.title = title; self.detail = detail; self.category = category; self.icon = icon
        }
    }

    static let entries: [Entry] = [
        .init("dissolve","디졸브","두 화면이 부드럽게 겹쳐요","기본","circle.lefthalf.filled"),
        .init("fade_black","페이드 블랙","검정 화면을 거쳐 전환","기본","circle.fill"),
        .init("fade_white","페이드 화이트","흰 화면을 거쳐 전환","기본","circle"),
        .init("fade_gray","페이드 그레이","회색 화면을 거쳐 전환","기본","circle.lefthalf.filled"),
        .init("flash","화이트 플래시","짧고 강한 빛으로 연결","기본","bolt.fill"),
        .init("soft_flash","소프트 플래시","부드러운 빛과 디졸브","기본","sun.max"),
        .init("slide_left","왼쪽 슬라이드","두 장면이 왼쪽으로 이동","이동","arrow.left"),
        .init("slide_right","오른쪽 슬라이드","두 장면이 오른쪽으로 이동","이동","arrow.right"),
        .init("slide_up","위 슬라이드","두 장면이 위쪽으로 이동","이동","arrow.up"),
        .init("slide_down","아래 슬라이드","두 장면이 아래쪽으로 이동","이동","arrow.down"),
        .init("slide_diagonal","대각선 슬라이드","대각선으로 밀어서 연결","이동","arrow.up.left"),
        .init("cover_left","왼쪽 덮기","새 화면이 오른쪽에서 덮어요","이동","arrow.left.to.line"),
        .init("cover_right","오른쪽 덮기","새 화면이 왼쪽에서 덮어요","이동","arrow.right.to.line"),
        .init("cover_up","위 덮기","새 화면이 아래에서 덮어요","이동","arrow.up.to.line"),
        .init("cover_down","아래 덮기","새 화면이 위에서 덮어요","이동","arrow.down.to.line"),
        .init("reveal_left","왼쪽 걷어내기","앞 화면이 왼쪽으로 사라져요","이동","arrow.left"),
        .init("reveal_right","오른쪽 걷어내기","앞 화면이 오른쪽으로 사라져요","이동","arrow.right"),
        .init("reveal_up","위 걷어내기","앞 화면이 위로 사라져요","이동","arrow.up"),
        .init("reveal_down","아래 걷어내기","앞 화면이 아래로 사라져요","이동","arrow.down"),
        .init("wipe","왼쪽 와이프","왼쪽에서 오른쪽으로 교체","와이프","rectangle.lefthalf.inset.filled"),
        .init("wipe_right","오른쪽 와이프","오른쪽에서 왼쪽으로 교체","와이프","rectangle.righthalf.inset.filled"),
        .init("wipe_up","위 와이프","아래에서 위로 교체","와이프","rectangle.topthird.inset.filled"),
        .init("wipe_down","아래 와이프","위에서 아래로 교체","와이프","rectangle.bottomthird.inset.filled"),
        .init("wipe_soft","소프트 와이프","부드러운 경계로 교체","와이프","drop.halffull"),
        .init("wipe_diagonal","대각선 와이프","대각선 경계가 이동","와이프","line.diagonal"),
        .init("split_horizontal","가로 열기","중앙에서 좌우로 열려요","와이프","rectangle.split.2x1"),
        .init("split_vertical","세로 열기","중앙에서 상하로 열려요","와이프","rectangle.split.1x2"),
        .init("blinds_vertical","세로 블라인드","여러 세로 조각으로 교체","와이프","rectangle.split.3x1"),
        .init("blinds_horizontal","가로 블라인드","여러 가로 조각으로 교체","와이프","rectangle.split.1x2"),
        .init("checker","체크보드","격자 모양으로 화면 교체","와이프","square.grid.3x3"),
        .init("iris_open","아이리스 오픈","원이 커지면서 장면 교체","모양","circle.dotted"),
        .init("iris_close","아이리스 클로즈","원이 닫히며 장면 교체","모양","circle.inset.filled"),
        .init("diamond","다이아몬드","마름모가 커지며 장면 교체","모양","diamond"),
        .init("box_open","사각형 열기","중앙 사각형이 확대돼요","모양","square.dashed"),
        .init("zoom","줌 인","새 화면을 확대하며 연결","줌·회전","arrow.up.left.and.arrow.down.right"),
        .init("zoom_out","줌 아웃","새 화면을 축소하며 연결","줌·회전","arrow.down.right.and.arrow.up.left"),
        .init("zoom_cross","줌 크로스","두 화면의 크기가 교차","줌·회전","plus.magnifyingglass"),
        .init("spin","시계 회전","시계 방향으로 돌며 전환","줌·회전","arrow.clockwise"),
        .init("spin_reverse","반시계 회전","반대 방향으로 돌며 전환","줌·회전","arrow.counterclockwise"),
        .init("spin_zoom","회전 줌","확대와 회전이 함께 적용","줌·회전","arrow.triangle.2.circlepath"),
        .init("blur","블러 디졸브","흐려졌다 선명해져요","효과","drop"),
        .init("motion_blur_x","가로 모션 블러","가로 방향 속도감","효과","wind"),
        .init("motion_blur_y","세로 모션 블러","세로 방향 속도감","효과","wind"),
        .init("pixel","픽셀 전환","픽셀 블록이 커졌다 작아져요","효과","square.grid.3x3"),
        .init("glitch","글리치","색 채널과 화면이 흔들려요","효과","waveform.path"),
        .init("shake","셰이크","짧은 흔들림으로 연결","효과","camera.metering.unknown"),
        .init("ripple","물결","중앙부터 물결 왜곡","효과","water.waves"),
        .init("film_burn","필름 번","따뜻한 필름 빛과 전환","효과","flame")
    ]
    static let categories = ["인기","전체","기본","이동","와이프","모양","줌·회전","효과","즐겨찾기"]
    static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    static let popular = ["dissolve","fade_black","slide_left","wipe_soft","zoom","blur","flash","iris_open","glitch","spin"]
    static func filtered(category: String, search: String, favorites: Set<String>) -> [Entry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            return entries.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query) || $0.detail.localizedCaseInsensitiveContains(query) }
        }
        if category == "인기" { return popular.compactMap { byID[$0] } }
        if category == "전체" { return entries }
        if category == "즐겨찾기" { return entries.filter { favorites.contains($0.id) } }
        return entries.filter { $0.category == category }
    }
}

// 전환은 경계 전후의 영상 구간만 사용하며 프로젝트 길이와 오디오를 변경하지 않습니다.
// 타임라인 경계의 좌표와 버튼 충돌 판정은 표시 배율과 독립적으로 관리합니다.
struct TimelineTransitionBoundary: Identifiable {
    let id: UUID
    let rightID: UUID
    let x: CGFloat
    let kind: String?

    static func visible(in clips: [EditClip], center: Double, width: CGFloat,
                        pixelsPerSecond: CGFloat) -> [Self] {
        guard clips.count > 1, width > 0, pixelsPerSecond > 0 else { return [] }
        var time = 0.0
        var result: [Self] = []
        for index in 0..<(clips.count - 1) {
            let left = clips[index], right = clips[index + 1]
            time += left.duration
            let x = width / 2 + CGFloat(time - center) * pixelsPerSecond
            guard x >= 0, x <= width else { continue }
            result.append(Self(id: left.id, rightID: right.id, x: x,
                               kind: TransitionTiming.raw(left: left, right: right)?.kind))
        }
        return result
    }

    static func buttonIDs(_ boundaries: [Self], selected: UUID?, width: CGFloat) -> Set<UUID> {
        func priority(_ boundary: Self) -> Int {
            if boundary.id == selected || boundary.rightID == selected { return 0 }
            return boundary.kind == nil ? 2 : 1
        }
        let ordered = boundaries.sorted {
            let a = priority($0), b = priority($1)
            if a != b { return a < b }
            let left = abs($0.x - width / 2), right = abs($1.x - width / 2)
            return left == right ? $0.x < $1.x : left < right
        }
        var chosen: [Self] = []
        for boundary in ordered where !chosen.contains(where: { abs($0.x - boundary.x) < 40 }) {
            chosen.append(boundary)
        }
        return Set(chosen.map(\.id))
    }
}

struct TransitionTiming: Equatable {
    let kind: String
    var before: Double
    var after: Double
    var duration: Double { before + after }

    static func safe(_ value: Double, maximum: Double) -> Double {
        guard value.isFinite, maximum.isFinite else { return 0 }
        return max(0, min(maximum, value))
    }

    static func raw(left: EditClip, right: EditClip) -> TransitionTiming? {
        guard left.transitionTarget == right.id, let kind = left.transitionOut, TransitionCatalog.byID[kind] != nil else { return nil }
        let fallback = safe(left.transitionDuration ?? 0.6, maximum: min(left.duration,right.duration)) / 2
        return TransitionTiming(kind: kind,
            before: safe(left.transitionBefore ?? fallback, maximum: left.duration),
            after: safe(left.transitionAfter ?? fallback, maximum: right.duration))
    }

    // 한 클립의 시작/끝 전환이 겹치면 비례 축소하여 항상 한 경계만 활성화됩니다.
    static func resolved(_ clips: [EditClip]) -> [TransitionTiming?] {
        guard clips.count > 1 else { return [] }
        var result = (0..<(clips.count-1)).map { raw(left: clips[$0], right: clips[$0+1]) }
        for index in clips.indices {
            let incoming = index > 0 ? result[index-1]?.after ?? 0 : 0
            let outgoing = index < result.count ? result[index]?.before ?? 0 : 0
            let total = incoming + outgoing
            if total > clips[index].duration, total > 0 {
                let scale = max(0,clips[index].duration) / total
                if index > 0 { result[index-1]?.after = incoming * scale }
                if index < result.count { result[index]?.before = outgoing * scale }
            }
        }
        return result
    }
}

struct TransitionEditDraft: Equatable {
    let leftID: UUID
    let rightID: UUID
    var kind: String?
    var before: Double
    var after: Double
    var allBoundaries = false
    private let initialKind: String?
    private let initialBefore: Double
    private let initialAfter: Double

    init(left: EditClip, right: EditClip, existing: TransitionTiming?) {
        leftID = left.id; rightID = right.id; kind = existing?.kind
        before = existing?.before ?? min(0.3,left.duration)
        after = existing?.after ?? min(0.3,right.duration)
        initialKind = kind; initialBefore = before; initialAfter = after
    }

    func index(in clips: [EditClip]) -> Int? {
        guard let i = clips.firstIndex(where: { $0.id == leftID }), i+1 < clips.count, clips[i+1].id == rightID else { return nil }
        return i
    }

    func applying(to clips: [EditClip]) -> [EditClip] {
        guard let selected = index(in: clips) else { return clips }
        if kind == initialKind, before == initialBefore, after == initialAfter { return clips }
        var edited = clips
        for i in 0..<(clips.count-1) where i == selected || allBoundaries {
            if let kind, TransitionCatalog.byID[kind] != nil {
                let a = TransitionTiming.safe(before, maximum: clips[i].duration)
                let b = TransitionTiming.safe(after, maximum: clips[i+1].duration)
                if a+b > 0.001 {
                    edited[i].transitionOut = kind; edited[i].transitionTarget = clips[i+1].id
                    edited[i].transitionBefore = a; edited[i].transitionAfter = b; edited[i].transitionDuration = a+b
                    continue
                }
            }
            edited[i].transitionOut = nil; edited[i].transitionTarget = nil
            edited[i].transitionBefore = nil; edited[i].transitionAfter = nil; edited[i].transitionDuration = nil
        }
        return edited
    }
}

struct SubtitleCue: Equatable {
    var start: Double
    var end: Double
    var text: String
}

enum SubtitleError: LocalizedError {
    case invalidFile
    case outsideProject
    var errorDescription: String? {
        switch self {
        case .invalidFile: "SRT 자막 형식을 읽을 수 없습니다. UTF-8 파일과 시간 형식을 확인해 주세요."
        case .outsideProject: "자막이 영상 길이를 벗어납니다. 영상 범위에 맞춘 뒤 다시 가져와 주세요."
        }
    }
}

enum SubtitleCodec {
    static func parse(_ data: Data) throws -> [SubtitleCue] {
        guard var value = String(data: data, encoding: .utf8) else { throw SubtitleError.invalidFile }
        if value.hasPrefix("\u{FEFF}") { value.removeFirst() }
        value = value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let blocks = value.components(separatedBy: try NSRegularExpression(pattern: "\\n[ \\t]*\\n+").matches(in: value, range: NSRange(value.startIndex..., in: value)).reversed().map { Range($0.range, in: value)! })
        var cues: [SubtitleCue] = []
        for block in blocks {
            let lines = block.components(separatedBy: "\n")
            if lines.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { continue }
            guard let timeIndex = lines.firstIndex(where: { $0.contains("-->") }), timeIndex <= 1 else { throw SubtitleError.invalidFile }
            let times = lines[timeIndex].components(separatedBy: "-->")
            guard times.count == 2, let start = timestamp(times[0]), let end = timestamp(times[1]), end > start else { throw SubtitleError.invalidFile }
            let text = lines.dropFirst(timeIndex + 1).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw SubtitleError.invalidFile }
            cues.append(SubtitleCue(start: start, end: end, text: text))
        }
        guard !cues.isEmpty else { throw SubtitleError.invalidFile }
        return cues
    }

    private static func timestamp(_ raw: String) -> Double? {
        let parts = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard parts.count == 3, let hour = Int(parts[0]), let minute = Int(parts[1]), let second = Double(parts[2]),
              (0...999).contains(hour), (0..<60).contains(minute), second.isFinite, second >= 0, second < 60 else { return nil }
        return Double(hour * 3600 + minute * 60) + second
    }

    static func encode(_ cues: [SubtitleCue]) -> String {
        cues.enumerated().map { index, cue in
            "\(index + 1)\n\(format(cue.start)) --> \(format(cue.end))\n\(cue.text)"
        }.joined(separator: "\n\n") + "\n"
    }

    private static func format(_ seconds: Double) -> String {
        let milliseconds = Int((max(0, seconds) * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", milliseconds / 3_600_000, (milliseconds / 60_000) % 60, (milliseconds / 1000) % 60, milliseconds % 1000)
    }
}

private extension String {
    func components(separatedBy ranges: [Range<String.Index>]) -> [String] {
        var current = endIndex
        var result: [String] = []
        for range in ranges {
            result.append(String(self[range.upperBound..<current]))
            current = range.lowerBound
        }
        result.append(String(self[startIndex..<current]))
        return result.reversed()
    }
}

struct CanvasOverlay: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String?
    var x: Double
    var y: Double

    var motion: [MotionPoint]? = nil
    var scaleMotion: [MotionPoint]? = nil
    var rotationMotion: [MotionPoint]? = nil
    var opacityMotion: [MotionPoint]? = nil
    var visibleFrom: Double? = nil
    var visibleUntil: Double? = nil
    // 선택형 필드로 기존 프로젝트 JSON을 그대로 읽을 수 있습니다.
    var scale: Double? = nil
    var rotation: Double? = nil
    var opacity: Double? = nil
    var style: String? = nil
    var sticker: String? = nil
    var shape: String? = nil
    // 오리지널 디자인 ID만 저장하여 기존 프로젝트와 호환됩니다.
    var stickerPackID: String? = nil
    var hidden: Bool? = nil
    var locked: Bool? = nil
    var gifFile: String? = nil
    // 스티커 전용 선택형 속성입니다. 기존 도형의 textColor는 채우기 색상으로 유지합니다.
    var stickerStrokeColor: String? = nil
    var stickerStrokeWidth: Double? = nil
    var stickerShadow: Bool? = nil
    var stickerFlipX: Bool? = nil
    var stickerFlipY: Bool? = nil
    var textColor: String? = nil
    // 캔버스 너비에 대한 텍스트 상자의 너비입니다. nil은 기존 기본 너비입니다.
    var textBoxWidth: Double? = nil
    // nil이면 내용에 맞춰 높이를 자동으로 계산합니다.
    var textBoxHeight: Double? = nil
    var fontName: String? = nil
    var fontFile: String? = nil
    var textAlignment: String? = nil
    var letterSpacing: Double? = nil
    var lineSpacing: Double? = nil
    var textShadow: Bool? = nil
    var textBackground: String? = nil
    // nil은 기존 스타일/배경의 기본 투명도를 유지합니다.
    var textBackgroundOpacity: Double? = nil
    var isItalic: Bool? = nil
    var isUnderlined: Bool? = nil
    var outline: Bool? = nil
    var animationIn: String? = nil
    var animationOut: String? = nil
    var animationLoop: String? = nil
    var animationInDuration: Double? = nil
    var animationOutDuration: Double? = nil
    var animationLoopSpeed: Double? = nil

    mutating func applyTextStyle(from source: CanvasOverlay) {
        scale = source.scale; opacity = source.opacity; style = source.style
        textColor = source.textColor; fontName = source.fontName; fontFile = source.fontFile; textAlignment = source.textAlignment
        letterSpacing = source.letterSpacing; lineSpacing = source.lineSpacing
        textShadow = source.textShadow; textBackground = source.textBackground; textBackgroundOpacity = source.textBackgroundOpacity
        isItalic = source.isItalic; isUnderlined = source.isUnderlined; outline = source.outline
    }

    var safeScale: Double { min(2, max(0.35, scale ?? 1)) }
    var safeOpacity: Double { min(1, max(0, opacity ?? 1)) }
    var safeRotation: Double { rotation ?? 0 }
    var label: String {
        if let text { return text }
        if let design = StickerPackLibrary.design(stickerPackID) { return design.motif.title }
        if let gif = StickerGIFLibrary.asset(gifFile) { return gif.title }
        if let sticker { return sticker }
        return gifFile != nil ? "이미지·GIF" : shape == nil ? "반짝이" : "도형"
    }
    var hasBuiltInStickerMotion: Bool { text == nil && gifFile == nil && StickerPackLibrary.design(stickerPackID)?.animated == true }
    var supportsStickerColor: Bool { text == nil && gifFile == nil && (shape != nil || StickerPackLibrary.design(stickerPackID) != nil) }
    var stickerCatalogID: String? {
        guard text == nil else { return nil }
        if let gifFile { return StickerGIFLibrary.asset(gifFile) == nil ? nil : "gif:" + gifFile }
        if let stickerPackID { return "pack:" + stickerPackID }
        if let shape { return "shape:" + shape }
        if let sticker { return "emoji:" + sticker }
        return "sparkle"
    }
    var safeStickerStrokeWidth: Double {
        guard let width = stickerStrokeWidth, width.isFinite else { return 0 }
        return min(0.12, max(0, width))
    }
    func scale(at time: Double) -> Double { min(2, max(0.35, MotionPoint.position(scaleMotion, at: time, fallback: CGPoint(x: safeScale, y: 0)).x)) }
    func rotation(at time: Double) -> Double { MotionPoint.position(rotationMotion, at: time, fallback: CGPoint(x: safeRotation, y: 0)).x }
    func opacity(at time: Double) -> Double { min(1, max(0, MotionPoint.position(opacityMotion, at: time, fallback: CGPoint(x: safeOpacity, y: 0)).x)) }
    // 일반 편집에서는 기존 움직임 전체를 조정하고 새로운 키는 생성하지 않습니다.
    mutating func setStaticPosition(_ value: CGPoint, at time: Double) {
        motion = MotionPoint.offsetting(motion,at:time,to:value,fallback:CGPoint(x:x,y:y),xRange:0...1,yRange:0...1)
        x = value.x; y = value.y
    }
    mutating func setScale(_ value: Double, at time: Double) {
        scaleMotion = MotionPoint.offsetting(scaleMotion,at:time,to:CGPoint(x:value,y:0),fallback:CGPoint(x:safeScale,y:0),xRange:0.35...2)
        scale = value
    }
    mutating func setRotation(_ value: Double, at time: Double) {
        rotationMotion = MotionPoint.offsetting(rotationMotion,at:time,to:CGPoint(x:value,y:0),fallback:CGPoint(x:safeRotation,y:0))
        rotation = value
    }
    mutating func setOpacity(_ value: Double, at time: Double) {
        opacityMotion = MotionPoint.offsetting(opacityMotion,at:time,to:CGPoint(x:value,y:0),fallback:CGPoint(x:safeOpacity,y:0),xRange:0...1)
        opacity = value
    }

    func interval(duration: Double) -> ClosedRange<Double> {
        let lower = min(duration, max(0, visibleFrom ?? 0))
        return lower...max(lower, min(duration, visibleUntil ?? duration))
    }

    // 전체 클립만 이동합니다. 프로젝트 시간 기준의 키프레임도 같은 만큼 옮깁니다.
    mutating func move(to range: ClosedRange<Double>, from previousStart: Double) {
        let delta = range.lowerBound - previousStart
        visibleFrom = range.lowerBound
        visibleUntil = range.upperBound
        func shifted(_ points: [MotionPoint]?) -> [MotionPoint]? {
            points?.map { point in
                var value = point
                value.time += delta
                return value
            }
        }
        motion = shifted(motion)
        scaleMotion = shifted(scaleMotion)
        rotationMotion = shifted(rotationMotion)
        opacityMotion = shifted(opacityMotion)
    }

    // 드래그 미리보기와 최종 저장에 같은 시간 편집 규칙을 적용합니다.
    // 원본은 변경하지 않으며 전체 이동일 때만 키프레임을 이동합니다.
    func applyingTimelineRange(_ range: ClosedRange<Double>, movingFrom previousStart: Double?) -> CanvasOverlay {
        var item = self
        if let previousStart {
            item.move(to: range, from: previousStart)
        } else {
            item.visibleFrom = range.lowerBound
            item.visibleUntil = range.upperBound
        }
        return item
    }

    func size(in canvas: CGSize) -> CGSize {
        let edge = min(canvas.width, canvas.height)
        let w = text == nil ? edge * 0.27 : min(canvas.width * 0.86, edge * 0.84)
        let h = text == nil ? edge * 0.27 : edge * 0.16
        return CGSize(width: min(canvas.width, w * safeScale), height: min(canvas.height, h * safeScale))
    }
}

// 기기 기본 이모지, 도형, 앱 내장 오리지널 벡터를 사용합니다. 별도 다운로드나 서버가 필요하지 않습니다.
struct StickerCatalogEntry: Identifiable, Equatable {
    enum Kind: Equatable { case emoji(String), shape(String), illustration(String), gif(String), sparkle }
    let title: String
    let category: String
    let keywords: String
    let kind: Kind

    var id: String {
        switch kind {
        case .emoji(let value): return "emoji:" + value
        case .shape(let value): return "shape:" + value
        case .illustration(let value): return "pack:" + value
        case .gif(let file): return "gif:" + file
        case .sparkle: return "sparkle"
        }
    }

    var animated: Bool {
        if isGIF { return true }
        if case .illustration(let id) = kind { return StickerPackLibrary.design(id)?.animated == true }
        return false
    }

    var isGIF: Bool { if case .gif = kind { return true }; return false }

    func matches(search: String) -> Bool {
        let terms = search.split(whereSeparator: { $0.isWhitespace })
        let fields = [id, title, category, keywords]
        return terms.allSatisfy { term in fields.contains { $0.localizedCaseInsensitiveContains(String(term)) } }
    }

    func apply(to item: inout CanvasOverlay) {
        let previous = item.stickerCatalogID
        // 원본 디자인을 바꿀 때 이전 디자인의 색상이 새 도안을 덮지 않게 합니다.
        if previous != id && (item.stickerPackID != nil || id.hasPrefix("pack:")) {
            item.textColor = nil; item.stickerStrokeColor = nil; item.stickerStrokeWidth = nil
        }
        item.sticker = nil
        item.shape = nil
        item.stickerPackID = nil
        item.gifFile = nil
        switch kind {
        case .emoji(let value): item.sticker = value
        case .shape(let value): item.shape = value
        case .illustration(let value): item.stickerPackID = value
        case .gif(let file): item.gifFile = file
        case .sparkle: break
        }
    }
}

enum StickerCatalog {
    static let categories: [String] = {
        let tabs = ["인기", "신규", "전체", "최근", "즐겨찾기", "GIF", "움직이는", "도형"]
        let groups = StickerPackLibrary.categories + ["일상"]
        #if JG_LITE_RESOURCES
        let available = Set(entries.map(\.category))
        return tabs + groups.filter { available.contains($0) }
        #else
        return tabs + groups
        #endif
    }()
    static let popular = StickerGIFLibrary.featured + StickerPackLibrary.featured + ["emoji:❤️", "emoji:✨", "emoji:🔥", "emoji:😂", "emoji:🎉", "emoji:👍", "emoji:🌈", "shape:arrow", "shape:bubble", "sparkle"]

    private static func emojis(_ category: String, _ values: [(String, String, String)]) -> [StickerCatalogEntry] {
        values.map { StickerCatalogEntry(title: $0.1, category: category, keywords: $0.2, kind: .emoji($0.0)) }
    }
    static let entries: [StickerCatalogEntry] = {
        var result: [StickerCatalogEntry] = [
            .init(title: "원", category: "도형", keywords: "circle 동그라미", kind: .shape("circle")),
            .init(title: "사각형", category: "도형", keywords: "square 네모", kind: .shape("square")),
            .init(title: "화살표", category: "도형", keywords: "arrow 방향", kind: .shape("arrow")),
            .init(title: "말풍선", category: "도형", keywords: "bubble 대화", kind: .shape("bubble")),
            .init(title: "삼각형", category: "도형", keywords: "triangle 세모", kind: .shape("triangle")),
            .init(title: "별", category: "도형", keywords: "star", kind: .shape("star")),
            .init(title: "하트", category: "도형", keywords: "heart 사랑", kind: .shape("heart")),
            .init(title: "마름모", category: "도형", keywords: "diamond", kind: .shape("diamond")),
            .init(title: "FRAME 반짝이", category: "포인트", keywords: "sparkle 빛 별", kind: .sparkle)
        ]
        result += emojis("감정", [
            ("❤️","하트","love heart"), ("😊","미소","smile happy"), ("😂","웃음","laugh"), ("🥹","감동","tear"),
            ("😍","사랑","love"), ("😎","멋짐","cool"), ("🤩","감탄","wow"), ("🙌","만세","celebrate"), ("🥰","행복","love"), ("💜","보라 하트","heart"),
            ("👍","좋아요","like"), ("😭","울음","cry"), ("😴","졸림","sleep"), ("😮","놀람","surprise")
        ])
        result += emojis("여행", [
            ("✈️","비행기","airplane flight"), ("🌴","야자수","palm beach"), ("🌊","파도","ocean sea"), ("🗼","도쿄타워","tokyo japan"),
            ("🌅","일출","sunrise sunset"), ("📸","카메라","camera photo"), ("⛩️","신사","japan shrine"), ("🍜","라멘","ramen"),
            ("🏕️","캠핑","camp"), ("🚗","자동차","car"), ("🗺️","지도","map"), ("🚆","기차","train"), ("⛰️","산","mountain"), ("🧳","캐리어","luggage")
        ])
        result += emojis("포인트", [
            ("✨","반짝이","sparkle"), ("⭐️","별","star"), ("🔥","불꽃","fire hot"), ("🎉","축하","party"),
            ("🎬","영화","movie"), ("💫","별빛","star"), ("⚡️","번개","lightning"), ("💯","백점","100"),
            ("🎵","음표","music"), ("🌸","벚꽃","flower"), ("🌈","무지개","rainbow"), ("💬","대화","speech"), ("✅","체크","check"), ("❗️","강조","attention")
        ])
        result += emojis("음식", [
            ("🍕","피자","pizza"), ("🍔","햄버거","burger"), ("🍰","케이크","cake"), ("🍦","아이스크림","ice cream"),
            ("🍣","초밥","sushi"), ("🍓","딸기","strawberry"), ("☕️","커피","coffee"), ("🍺","맥주","beer"),
            ("🍩","도넛","donut"), ("🍿","팝콘","popcorn"), ("🍱","도시락","bento"), ("🥐","크루아상","croissant")
        ])
        result += emojis("동물", [
            ("🐶","강아지","dog"), ("🐱","고양이","cat"), ("🐻","곰","bear"), ("🐰","토끼","rabbit"),
            ("🦊","여우","fox"), ("🐼","판다","panda"), ("🐸","개구리","frog"), ("🐯","호랑이","tiger"),
            ("🐧","펭귄","penguin"), ("🦋","나비","butterfly"), ("🐥","병아리","chick"), ("🐬","돌고래","dolphin")
        ])
        result += emojis("일상", [
            ("🎁","선물","gift"), ("🎂","생일","birthday"), ("🎈","풍선","balloon"), ("💐","꽃다발","flowers"),
            ("🏠","집","home"), ("📚","책","book"), ("💪","운동","fitness"), ("⏰","시계","clock"),
            ("☀️","태양","sun"), ("🌙","달","moon"), ("☁️","구름","cloud"), ("🎧","헤드폰","headphones")
        ])
        // 기존 등록 ID와 즐겨찾기는 그대로 유지하며 신규 도안을 앞에 표시합니다.
        return StickerGIFLibrary.entries + StickerPackLibrary.entries + result
    }()
    private static let entriesByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })

    static func filtered(category: String, search: String, recent: [String], favorites: [String]) -> [StickerCatalogEntry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let source: [StickerCatalogEntry]
        func ordered(_ ids: [String]) -> [StickerCatalogEntry] {
            ids.compactMap { entriesByID[$0] }
        }
        switch category {
        case "인기": source = query.isEmpty ? ordered(popular) : entries
        case "전체": source = entries
        case "신규": source = entries.filter { $0.isGIF || $0.id.hasPrefix("pack:extra2-") }
        case "최근": source = ordered(recent)
        case "즐겨찾기": source = ordered(favorites)
        case "움직이는": source = entries.filter(\.animated)
        case "GIF": source = entries.filter(\.isGIF)
        default: source = entries.filter { $0.category == category }
        }
        return source.filter { $0.matches(search: query) }
    }

    static func remembering(_ id: String, in previous: [String], limit: Int = 32) -> [String] {
        Array(([id] + previous.filter { $0 != id }).prefix(limit))
    }
}

// 미리보기와 출력에서 동일한 시간 기반 애니메이션을 사용합니다.
struct OverlayAnimationState {
    enum PreviewPart { case entrance, exit, loop }

    var opacity: Double = 1
    var scale: Double = 1
    var x: Double = 0
    var y: Double = 0
    var rotation: Double = 0

    // 이미 저장된 프로젝트의 기존 0.5초/1배속 애니메이션은 그대로 유지됩니다.
    static func span(for item: CanvasOverlay, duration: Double, entering: Bool) -> Double {
        let range = item.interval(duration: duration)
        let requested = entering ? item.animationInDuration : item.animationOutDuration
        let seconds = requested.flatMap { $0.isFinite ? $0 : nil } ?? 0.5
        return min(min(2, max(0.1, seconds)), max(0.001, range.upperBound - range.lowerBound) / 2)
    }

    static func loopSpeed(for item: CanvasOverlay) -> Double {
        let speed = item.animationLoopSpeed.flatMap { $0.isFinite ? $0 : nil } ?? 1
        return min(2, max(0.5, speed))
    }

    // 화면 위쪽에서 내려와 바닥에 닿고, 점차 작은 높이로 튀도록 합니다.
    // 각 구간의 접점은 연속이며 0...1 범위의 위치만 반환합니다.
    private static func bounceEaseOut(_ progress: Double) -> Double {
        let t = min(1, max(0, progress))
        let n = 7.5625
        let d = 2.75
        let value: Double
        if t < 1 / d {
            value = n * t * t
        } else if t < 2 / d {
            let p = t - 1.5 / d
            value = n * p * p + 0.75
        } else if t < 2.5 / d {
            let p = t - 2.25 / d
            value = n * p * p + 0.9375
        } else {
            let p = t - 2.625 / d
            value = n * p * p + 0.984375
        }
        return min(1, max(0, value))
    }

    // 빠른 두 번의 박동과 휴지기를 만듭니다. 각 박동의 시작·끝은 기본 크기입니다.
    private static func heartbeatPulse(_ clock: Double, start: Double, length: Double) -> Double {
        let progress = (clock - start) / length
        guard progress > 0, progress < 1 else { return 0 }
        let wave = sin(Double.pi * progress)
        return wave * wave
    }

    static func value(for item: CanvasOverlay, time: Double, duration: Double) -> OverlayAnimationState {
        let interval = item.interval(duration: duration)
        let incoming = min(1, max(0, (time - interval.lowerBound) / span(for: item, duration: duration, entering: true)))
        let outgoing = min(1, max(0, (interval.upperBound - time) / span(for: item, duration: duration, entering: false)))
        var result = StickerPackLibrary.motion(for: item, elapsed: time - interval.lowerBound)
        func apply(_ kind: String?, _ progress: Double) {
            let remaining = 1 - progress
            let smooth = progress * progress * (3 - 2 * progress)
            switch kind {
            case "fade": result.opacity *= progress
            case "zoom": result.scale *= 0.3 + 0.7 * progress
            case "left": result.x -= 0.18 * remaining
            case "right": result.x += 0.18 * remaining
            case "up": result.y -= 0.18 * remaining
            case "down": result.y += 0.18 * remaining
            case "zoomFade":
                result.scale *= 0.45 + 0.55 * smooth
                result.opacity *= smooth
            case "shrink":
                result.scale *= 1 + 0.55 * (1 - smooth)
                result.opacity *= smooth
            case "pop":
                let t = progress - 1
                let back = 1 + 2.70158 * t * t * t + 1.70158 * t * t
                result.scale *= max(0.15, 0.2 + 0.8 * back)
                result.opacity *= min(1, progress * 3)
            case "spin":
                result.rotation -= 180 * (1 - smooth)
                result.scale *= 0.6 + 0.4 * smooth
                result.opacity *= smooth
            case "tilt":
                result.rotation += 30 * remaining
                result.opacity *= progress
            case "bounceIn":
                result.y -= 0.18 * (1 - bounceEaseOut(progress))
                result.opacity *= min(1, progress * 4)
            case "diagonalUp":
                result.x -= 0.15 * (1 - smooth); result.y -= 0.15 * (1 - smooth)
                result.opacity *= progress
            case "diagonalDown":
                result.x += 0.15 * (1 - smooth); result.y += 0.15 * (1 - smooth)
                result.opacity *= progress
            default: break
            }
        }
        apply(item.animationIn, incoming)
        apply(item.animationOut, outgoing)
        let elapsed = max(0, time - interval.lowerBound) * loopSpeed(for: item)
        let phase = elapsed * 2 * Double.pi
        switch item.animationLoop {
        // 기본 상태에서 시작하여 크기/밝기가 자연스럽게 복귀합니다.
        case "pulse": result.scale *= 1 + 0.12 * (1 - cos(phase)) / 2
        case "float": result.y += 0.025 * sin(phase)
        case "blink": result.opacity *= 1 - 0.85 * (1 - cos(phase)) / 2
        case "shake": result.x += 0.016 * sin(phase * 4)
        case "swing": result.rotation += 12 * sin(phase)
        case "bounce":
            // 한 주기에 한 번 부드럽게 뛰고, 착지한 위치에서 잠시 머무릅니다.
            let cycle = elapsed.truncatingRemainder(dividingBy: 1)
            let hop = sin(Double.pi * min(1, cycle / 0.68))
            result.y -= 0.065 * hop * hop
        case "breathe": result.scale *= 1 + 0.08 * (1 - cos(phase / 2)) / 2
        case "drift": result.x += 0.045 * sin(phase / 2)
        case "rotate": result.rotation += 360 * (elapsed / 3).truncatingRemainder(dividingBy: 1)
        case "heartbeat":
            let cycle = elapsed.truncatingRemainder(dividingBy: 1)
            let first = heartbeatPulse(cycle, start: 0, length: 0.24)
            let second = heartbeatPulse(cycle, start: 0.28, length: 0.20)
            result.scale *= 1 + 0.16 * first + 0.10 * second
        case "wiggle":
            result.rotation += 5 * sin(phase * 3)
            result.x += 0.008 * sin(phase * 3)
        default: break
        }
        result.opacity = min(1, max(0, result.opacity))
        return result
    }

    // 선택한 등장/퇴장/반복 효과만 단독으로 재생합니다. 짧은 텍스트에서도 확인 가능합니다.
    static func preview(for item: CanvasOverlay, elapsed: Double, duration: Double, part: PreviewPart) -> OverlayAnimationState {
        var sample = item
        let range = item.interval(duration: duration)
        let clock = max(0, elapsed)
        let time: Double
        switch part {
        case .entrance:
            sample.animationOut = nil; sample.animationLoop = nil
            let span = span(for: item, duration: duration, entering: true)
            time = range.lowerBound + min(span, clock.truncatingRemainder(dividingBy: span + 0.7))
        case .exit:
            sample.animationIn = nil; sample.animationLoop = nil
            let span = span(for: item, duration: duration, entering: false)
            let phase = clock.truncatingRemainder(dividingBy: span + 0.7)
            time = range.upperBound - span + min(span, max(0, phase - 0.4))
        case .loop:
            sample.animationIn = nil; sample.animationOut = nil
            time = range.lowerBound + clock
        }
        return value(for: sample, time: time, duration: duration)
    }
}

struct VideoLayer: Codable, Identifiable, Equatable {
    var id: UUID { clip.id }
    var clip: EditClip
    var start: Double
    var motion: [MotionPoint]? = nil
    var scaleMotion: [MotionPoint]? = nil
    var rotationMotion: [MotionPoint]? = nil
    var opacityMotion: [MotionPoint]? = nil
    var greenScreen: Bool? = nil
    var chromaColor: String? = nil
    var chromaStrength: Double? = nil
    var circleMask: Bool? = nil
    var maskShape: String? = nil
    var maskFeather: Double? = nil
    var maskInverted: Bool? = nil
    var maskScale: Double? = nil
    var maskX: Double? = nil
    var maskY: Double? = nil
    var blendMode: String? = nil
    var rotation: Double? = nil
    var x: Double? = nil
    var y: Double? = nil
    var scale: Double? = nil
    var opacity: Double? = nil
    var layoutIndex: Int? = nil
    var hidden: Bool? = nil
    var locked: Bool? = nil

    var safeScale: Double { min(3, max(0.4, scale ?? 1)) }
    var safeOpacity: Double { min(1, max(0, opacity ?? 1)) }

    mutating func move(to range: ClosedRange<Double>) {
        let visibleLength = range.upperBound - range.lowerBound
        // 기존 프로젝트에서 영상 끝에 가려져 있던 소스 길이가 이동하면서 늘어나지 않게 합니다.
        if clip.duration > visibleLength + 0.000001 {
            clip.end = min(clip.end, clip.start + visibleLength * min(10, max(0.25, clip.speed)))
        }
        start = range.lowerBound
        // PIP의 키프레임은 클립 상대 시간이라 별도의 시간 이동이 필요하지 않습니다.
    }

    func chromaCube() -> Data {
        let strength = min(1, max(0, chromaStrength ?? 0.5))
        let threshold = Float(0.18 - strength * 0.26)
        var values: [Float] = []
        values.reserveCapacity(32 * 32 * 32 * 4)
        for blue in 0..<32 { for green in 0..<32 { for red in 0..<32 {
            let r = Float(red) / 31, g = Float(green) / 31, b = Float(blue) / 31
            let difference: Float
            switch chromaColor {
            case "blue": difference = b - max(r, g)
            case "red": difference = r - max(g, b)
            default: difference = g - max(r, b)
            }
            let alpha = 1 - min(1, max(0, (difference - threshold) / 0.23))
            values.append(contentsOf: [r * alpha, g * alpha, b * alpha, alpha])
        } } }
        return values.withUnsafeBytes { Data($0) }
    }

    func scale(at time: Double) -> Double { min(3, max(0.4, MotionPoint.position(scaleMotion, at: time - start, fallback: CGPoint(x: safeScale, y: 0)).x)) }
    func rotation(at time: Double) -> Double { MotionPoint.position(rotationMotion, at: time - start, fallback: CGPoint(x: rotation ?? 0, y: 0)).x }
    func opacity(at time: Double) -> Double { min(1, max(0, MotionPoint.position(opacityMotion, at: time - start, fallback: CGPoint(x: safeOpacity, y: 0)).x)) }
    mutating func setScale(_ value: Double, at time: Double) {
        scaleMotion = MotionPoint.offsetting(scaleMotion,at:time-start,to:CGPoint(x:value,y:0),fallback:CGPoint(x:safeScale,y:0),xRange:0.4...3)
        scale = value
    }
    mutating func setRotation(_ value: Double, at time: Double) {
        rotationMotion = MotionPoint.offsetting(rotationMotion,at:time-start,to:CGPoint(x:value,y:0),fallback:CGPoint(x:rotation ?? 0,y:0))
        rotation = value
    }
    mutating func setOpacity(_ value: Double, at time: Double) {
        opacityMotion = MotionPoint.offsetting(opacityMotion,at:time-start,to:CGPoint(x:value,y:0),fallback:CGPoint(x:safeOpacity,y:0),xRange:0...1)
        opacity = value
    }
    mutating func sliceMotion(from: Double, to: Double) {
        motion = MotionPoint.slice(motion, from: from, to: to)
        scaleMotion = MotionPoint.slice(scaleMotion, from: from, to: to)
        rotationMotion = MotionPoint.slice(rotationMotion, from: from, to: to)
        opacityMotion = MotionPoint.slice(opacityMotion, from: from, to: to)
    }

    func fittedSize(in canvas: CGSize, source: CGSize) -> CGSize {
        guard source.width > 0, source.height > 0 else { return .zero }
        let factor = min(canvas.width * 0.29 / source.width, canvas.height * 0.26 / source.height) * safeScale
        return CGSize(width: source.width * factor, height: source.height * factor)
    }
    func defaultPosition(index: Int, in canvas: CGSize, size: CGSize) -> CGPoint {
        let slot = max(0, layoutIndex ?? index)
        return CGPoint(x: x ?? (0.04 + Double(slot % 3) * 0.315 + size.width / max(1, canvas.width) / 2),
                       y: y ?? (0.04 + Double((slot / 3) % 3) * 0.29 + size.height / max(1, canvas.height) / 2))
    }
    func position(index: Int, in canvas: CGSize, size: CGSize, at time: Double) -> CGPoint {
        MotionPoint.position(motion, at: time - start, fallback: defaultPosition(index: index, in: canvas, size: size))
    }
}

enum CubeLUTError: LocalizedError {
    case invalidFormat
    var errorDescription: String? { "유효한 3D .cube LUT 파일을 선택하세요. 기본 입력 범위 0~1을 지원합니다." }
}

struct HSLBand: Codable, Equatable {
    var hue: Double = 0
    var saturation: Double = 0
    var lightness: Double = 0
}

struct HSLAdjustments: Codable, Equatable {
    var bands = Array(repeating: HSLBand(), count: 6)

    func cube(dimension: Int = 32) -> Data {
        var result: [Float] = []
        result.reserveCapacity(dimension * dimension * dimension * 4)
        for b in 0..<dimension { for g in 0..<dimension { for r in 0..<dimension {
            let red = Double(r) / Double(dimension - 1), green = Double(g) / Double(dimension - 1), blue = Double(b) / Double(dimension - 1)
            let high = max(red, green, blue), low = min(red, green, blue), delta = high - low
            var hue = 0.0
            let light = (high + low) / 2
            var saturation = delta == 0 ? 0 : delta / (1 - abs(2 * light - 1))
            if delta > 0 {
                if high == red { hue = ((green - blue) / delta).truncatingRemainder(dividingBy: 6) }
                else if high == green { hue = (blue - red) / delta + 2 }
                else { hue = (red - green) / delta + 4 }
                hue = (hue / 6 + 1).truncatingRemainder(dividingBy: 1)
            }
            var dh = 0.0, ds = 0.0, dl = 0.0
            if bands.count == 6 {
                for i in 0..<6 {
                    let distance = abs(hue * 6 - Double(i))
                    let weight = max(0, 1 - min(distance, 6 - distance))
                    let band = bands[i]
                    dh += (band.hue.isFinite ? band.hue : 0) * weight
                    ds += (band.saturation.isFinite ? band.saturation : 0) * weight
                    dl += (band.lightness.isFinite ? band.lightness : 0) * weight
                }
            }
            hue = (hue + dh / 12 + 1).truncatingRemainder(dividingBy: 1)
            saturation = min(1, max(0, saturation * (1 + ds)))
            let l = min(1, max(0, light + dl * 0.5))
            let chroma = (1 - abs(2 * l - 1)) * saturation
            let x = chroma * (1 - abs((hue * 6).truncatingRemainder(dividingBy: 2) - 1))
            let tuple: (Double, Double, Double)
            switch Int(hue * 6) {
            case 0: tuple = (chroma, x, 0)
            case 1: tuple = (x, chroma, 0)
            case 2: tuple = (0, chroma, x)
            case 3: tuple = (0, x, chroma)
            case 4: tuple = (x, 0, chroma)
            default: tuple = (chroma, 0, x)
            }
            let offset = l - chroma / 2
            result.append(contentsOf: [Float(tuple.0 + offset), Float(tuple.1 + offset), Float(tuple.2 + offset), 1])
        } } }
        return result.withUnsafeBytes { Data($0) }
    }
}

struct RGBCurves: Codable, Equatable {
    var master: [Double]? = nil // 이전 프로젝트는 마스터 곡선이 없으면 항등함수입니다.
    var red = [0.0, 0.25, 0.5, 0.75, 1.0]
    var green = [0.0, 0.25, 0.5, 0.75, 1.0]
    var blue = [0.0, 0.25, 0.5, 0.75, 1.0]

    private static func value(_ x: Double, points: [Double]) -> Float {
        guard points.count == 5, points.allSatisfy(\.isFinite) else { return Float(x) }
        let position = min(1, max(0, x)) * 4
        let index = min(3, Int(position))
        let fraction = position - Double(index)
        return Float(min(1, max(0, points[index] * (1 - fraction) + points[index + 1] * fraction)))
    }

    private static func masterValue(_ x: Double, points: [Double]?) -> Double {
        guard let points else { return x }
        return Double(value(x, points: points))
    }

    func cube(dimension: Int = 32) -> Data {
        var values: [Float] = []
        values.reserveCapacity(dimension * dimension * dimension * 4)
        for b in 0..<dimension { for g in 0..<dimension { for r in 0..<dimension {
            values.append(Self.value(Self.masterValue(Double(r) / Double(dimension - 1), points: master), points: red))
            values.append(Self.value(Self.masterValue(Double(g) / Double(dimension - 1), points: master), points: green))
            values.append(Self.value(Self.masterValue(Double(b) / Double(dimension - 1), points: master), points: blue))
            values.append(1)
        } } }
        return values.withUnsafeBytes { Data($0) }
    }
}

struct CubeLUT {
    let dimension: Int
    let data: Data

    static func parse(_ data: Data) throws -> CubeLUT {
        guard let content = String(data: data, encoding: .utf8) else { throw CubeLUTError.invalidFormat }
        var dimension: Int?
        var values: [Float] = []
        for line in content.components(separatedBy: .newlines) {
            let clean = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
            let parts = clean.split(whereSeparator: { $0.isWhitespace })
            guard let first = parts.first else { continue }
            if first == "TITLE" { continue }
            if first == "LUT_3D_SIZE" {
                guard parts.count == 2, let size = Int(parts[1]), (2...64).contains(size), dimension == nil else { throw CubeLUTError.invalidFormat }
                dimension = size
                continue
            }
            if first == "DOMAIN_MIN" || first == "DOMAIN_MAX" {
                let expected: Float = first == "DOMAIN_MIN" ? 0 : 1
                guard parts.count == 4, parts.dropFirst().allSatisfy({ Float($0) == expected }) else { throw CubeLUTError.invalidFormat }
                continue
            }
            guard let size = dimension, parts.count == 3,
                  let r = Float(parts[0]), let g = Float(parts[1]), let b = Float(parts[2]),
                  r.isFinite, g.isFinite, b.isFinite, values.count < size * size * size * 4 else { throw CubeLUTError.invalidFormat }
            values.append(contentsOf: [r, g, b, 1])
        }
        guard let size = dimension, values.count == size * size * size * 4 else { throw CubeLUTError.invalidFormat }
        return CubeLUT(dimension: size, data: values.withUnsafeBytes { Data($0) })
    }
}

// 효과 ID는 프로젝트 파일에 저장되므로 이름/카테고리가 바뀌어도 동일하게 유지합니다.
enum VideoEffectCatalog {
    enum Category: String, CaseIterable {
        case motion = "움직임"
        case film = "필름"
        case light = "빛과 조명"
        case color = "색감"
        case distortion = "왜곡"
        case blur = "블러"
        case digital = "디지털"
        case art = "아트"
        case mirror = "분할과 반사"
        case frame = "프레임과 오버레이"
    }

    struct Entry: Identifiable, Equatable {
        let id: String
        let title: String
        let detail: String
        let icon: String
        let animated: Bool
        let category: Category
    }

    static let entries: [Entry] = [
        Entry(id: "zoom_in", title: "슬로 줌 인", detail: "화면이 천천히 가까워져요", icon: "plus.magnifyingglass", animated: true, category: .motion),
        Entry(id: "zoom_out", title: "슬로 줌 아웃", detail: "화면이 천천히 멀어져요", icon: "minus.magnifyingglass", animated: true, category: .motion),
        Entry(id: "pulse_zoom", title: "비트 줌", detail: "리듬에 맞춰 화면이 튕겨요", icon: "waveform.path", animated: true, category: .motion),
        Entry(id: "shake", title: "흔들림", detail: "카메라가 빠르게 흔들려요", icon: "camera.viewfinder", animated: true, category: .motion),
        Entry(id: "flash", title: "플래시", detail: "주기적으로 밝은 빛이 터져요", icon: "bolt.fill", animated: true, category: .motion),
        Entry(id: "flicker", title: "필름 깜빡임", detail: "낡은 필름처럼 밝기가 변해요", icon: "bolt", animated: true, category: .motion),
        Entry(id: "beat", title: "비트 밝기", detail: "박자처럼 밝기가 맥동해요", icon: "waveform", animated: true, category: .motion),
        Entry(id: "sway", title: "부드러운 흔들림", detail: "화면이 부드럽게 좌우로 기울어요", icon: "wind", animated: true, category: .motion),
        Entry(id: "handheld", title: "핸드헬드", detail: "손에 든 카메라처럼 흔들려요", icon: "hand.raised", animated: true, category: .motion),
        Entry(id: "impact_zoom", title: "임팩트 줌", detail: "순간적으로 강하게 확대돼요", icon: "scope", animated: true, category: .motion),
        Entry(id: "breathing_zoom", title: "호흡 줌", detail: "숨 쉬듯 천천히 확대·축소돼요", icon: "lungs", animated: true, category: .motion),
        Entry(id: "pendulum", title: "좌우 진자", detail: "진자처럼 좌우로 움직여요", icon: "arrow.left.and.right", animated: true, category: .motion),
        Entry(id: "vertical_drift", title: "상하 드리프트", detail: "상하로 부드럽게 이동해요", icon: "arrow.up.and.down", animated: true, category: .motion),
        Entry(id: "orbit", title: "오비트", detail: "중심을 따라 원을 그리며 움직여요", icon: "arrow.triangle.2.circlepath", animated: true, category: .motion),
        Entry(id: "elastic_zoom", title: "탄성 줌", detail: "탄성 있게 확대되고 늘어나요", icon: "arrow.up.left.and.down.right.magnifyingglass", animated: true, category: .motion),
        Entry(id: "noise", title: "필름 그레인", detail: "잔잔한 필름 입자가 생겨요", icon: "circle.grid.3x3.fill", animated: true, category: .film),
        Entry(id: "retro", title: "레트로 DV", detail: "낮은 해상도의 옛 비디오 느낌", icon: "tv", animated: true, category: .film),
        Entry(id: "vhs", title: "VHS", detail: "비디오테이프 노이즈와 줄무늬", icon: "film", animated: true, category: .film),
        Entry(id: "vignette", title: "비네트", detail: "가장자리를 어둡게 강조해요", icon: "circle.dashed", animated: false, category: .film),
        Entry(id: "sepia", title: "세피아", detail: "오래된 사진 같은 갈색 톤", icon: "circle.lefthalf.filled", animated: false, category: .film),
        Entry(id: "mono", title: "흑백", detail: "색을 빼고 흑백으로 표현해요", icon: "circle.lefthalf.filled", animated: false, category: .film),
        Entry(id: "noir", title: "느와르", detail: "강한 대비의 드라마틱한 흑백", icon: "circle.lefthalf.filled", animated: false, category: .film),
        Entry(id: "fade", title: "바랜 필름", detail: "색이 부드럽게 바랜 필름 톤", icon: "circle.lefthalf.filled", animated: false, category: .film),
        Entry(id: "film_dust", title: "필름 먼지", detail: "작은 필름 먼지가 나타나요", icon: "sparkles", animated: true, category: .film),
        Entry(id: "film_scratches", title: "필름 스크래치", detail: "먼지와 세로 긁힘이 지나가요", icon: "line.3.horizontal", animated: true, category: .film),
        Entry(id: "super8", title: "슈퍼 8mm", detail: "빈티지 8mm 필름 질감", icon: "film", animated: true, category: .film),
        Entry(id: "washed_90s", title: "90년대 필름", detail: "빛바랜 90년대 사진의 색감", icon: "camera", animated: false, category: .film),
        Entry(id: "matte_film", title: "매트 필름", detail: "낮은 대비의 무광 필름 느낌", icon: "camera.aperture", animated: false, category: .film),
        Entry(id: "film_burn", title: "필름 번", detail: "필름이 타는 듯 붉은 빛이 번져요", icon: "flame.fill", animated: true, category: .film),
        Entry(id: "dream", title: "드리미", detail: "부드럽고 몽환적인 빛 번짐", icon: "cloud.moon.fill", animated: false, category: .light),
        Entry(id: "bloom", title: "빛 번짐", detail: "밝은 부분이 넓게 빛나요", icon: "sparkles", animated: false, category: .light),
        Entry(id: "light_leak", title: "라이트 리크", detail: "가장자리로 붉은 빛이 스며들어요", icon: "sun.horizon.fill", animated: true, category: .light),
        Entry(id: "golden_flare", title: "골든 플레어", detail: "따뜻한 황금빛 렌즈 플레어", icon: "sun.max.fill", animated: true, category: .light),
        Entry(id: "blue_flare", title: "블루 플레어", detail: "차갑고 푸른 빛이 번져요", icon: "sun.max", animated: true, category: .light),
        Entry(id: "soft_spotlight", title: "스포트라이트", detail: "움직이는 조명으로 한곳을 밝혀요", icon: "flashlight.on.fill", animated: true, category: .light),
        Entry(id: "rainbow_leak", title: "무지개 빛", detail: "무지개빛이 여러 색으로 번져요", icon: "rainbow", animated: true, category: .light),
        Entry(id: "neon_glow", title: "네온 글로우", detail: "강한 색감과 네온처럼 빛나는 광원", icon: "sparkle", animated: true, category: .light),
        Entry(id: "soft_halo", title: "소프트 헤일로", detail: "가운데에 은은한 후광이 생겨요", icon: "circle.circle", animated: false, category: .light),
        Entry(id: "duotone_light", title: "투톤 조명", detail: "분홍빛과 푸른빛이 양쪽을 비춰요", icon: "lightbulb.fill", animated: true, category: .light),
        Entry(id: "light_sweep", title: "빛 스윕", detail: "빛이 화면을 가로질러 지나가요", icon: "arrow.right", animated: true, category: .light),
        Entry(id: "prism_light", title: "프리즘 빛", detail: "빛이 색으로 분리되는 느낌", icon: "triangle", animated: true, category: .light),
        Entry(id: "warm", title: "따뜻한 빛", detail: "따뜻한 주황빛 분위기", icon: "sun.max.fill", animated: false, category: .color),
        Entry(id: "cool", title: "차가운 빛", detail: "차갑고 시원한 색상 분위기", icon: "snowflake", animated: false, category: .color),
        Entry(id: "vivid", title: "선명한 색감", detail: "색이 선명하고 생생해져요", icon: "paintpalette.fill", animated: false, category: .color),
        Entry(id: "teal_orange", title: "시네마틱 청록·주황", detail: "청록·주황으로 영화 같은 색감", icon: "film", animated: false, category: .color),
        Entry(id: "pastel", title: "파스텔", detail: "부드럽고 밝은 파스텔 색조", icon: "paintbrush", animated: false, category: .color),
        Entry(id: "sakura", title: "벚꽃 핑크", detail: "은은한 분홍빛의 벚꽃 색감", icon: "heart", animated: false, category: .color),
        Entry(id: "ocean", title: "오션 블루", detail: "푸른 바다처럼 시원한 색감", icon: "drop.fill", animated: false, category: .color),
        Entry(id: "earth", title: "어스 톤", detail: "자연스럽고 차분한 흙빛 톤", icon: "leaf.fill", animated: false, category: .color),
        Entry(id: "moonlight", title: "달빛", detail: "달빛처럼 푸르고 어두운 색조", icon: "moon.stars.fill", animated: false, category: .color),
        Entry(id: "golden_hour", title: "골든 아워", detail: "해 질 녘 따뜻한 황금빛", icon: "sunset.fill", animated: false, category: .color),
        Entry(id: "lavender", title: "라벤더", detail: "은은한 보랏빛의 감성 색감", icon: "moon", animated: false, category: .color),
        Entry(id: "high_contrast", title: "하이 콘트라스트", detail: "밝은 곳과 어두운 곳의 대비 강화", icon: "circle.lefthalf.filled", animated: false, category: .color),
        Entry(id: "hue_cycle", title: "컬러 사이클", detail: "색상이 계속 순환하며 변해요", icon: "paintpalette", animated: true, category: .color),
        Entry(id: "swirl", title: "회오리 왜곡", detail: "중심이 회오리처럼 비틀려요", icon: "hurricane", animated: true, category: .distortion),
        Entry(id: "crystal", title: "크리스털", detail: "크리스털 조각처럼 분할돼요", icon: "diamond.fill", animated: false, category: .distortion),
        Entry(id: "fisheye", title: "어안 렌즈", detail: "어안렌즈처럼 중앙이 볼록해져요", icon: "eye", animated: false, category: .distortion),
        Entry(id: "pinch", title: "핀치 왜곡", detail: "중앙이 안쪽으로 오목하게 왜곡돼요", icon: "arrow.down.right.and.arrow.up.left", animated: false, category: .distortion),
        Entry(id: "ripple", title: "물결 왜곡", detail: "물결처럼 화면이 출렁여요", icon: "water.waves", animated: true, category: .distortion),
        Entry(id: "vortex", title: "소용돌이", detail: "소용돌이처럼 화면이 돌아가요", icon: "tornado", animated: true, category: .distortion),
        Entry(id: "torus", title: "링 렌즈", detail: "고리 모양 렌즈처럼 굴절돼요", icon: "circle.circle", animated: false, category: .distortion),
        Entry(id: "stretch_h", title: "가로 늘림", detail: "화면이 가로로 늘어나요", icon: "arrow.left.and.right", animated: false, category: .distortion),
        Entry(id: "stretch_v", title: "세로 늘림", detail: "화면이 세로로 늘어나요", icon: "arrow.up.and.down", animated: false, category: .distortion),
        Entry(id: "circular_wrap", title: "원형 왜곡", detail: "원형을 따라 화면을 말아줘요", icon: "circle", animated: false, category: .distortion),
        Entry(id: "glass_blocks", title: "유리 블록", detail: "사각 유리 블록처럼 보이게 해요", icon: "square.grid.3x3", animated: false, category: .distortion),
        Entry(id: "hex_glass", title: "육각 유리", detail: "육각형 조각으로 표현해요", icon: "hexagon", animated: false, category: .distortion),
        Entry(id: "wobble", title: "젤리 렌즈", detail: "젤리처럼 화면이 출렁여요", icon: "waveform.path", animated: true, category: .distortion),
        Entry(id: "blur", title: "소프트 블러", detail: "화면 전체를 부드럽게 흐려요", icon: "aqi.medium", animated: false, category: .blur),
        Entry(id: "motion_blur", title: "모션 블러", detail: "가로로 움직이는 듯한 잔상", icon: "wind", animated: false, category: .blur),
        Entry(id: "zoom_blur", title: "줌 블러", detail: "중앙에서 퍼져나가는 확대 잔상", icon: "scope", animated: false, category: .blur),
        Entry(id: "vertical_blur", title: "세로 블러", detail: "세로 방향으로 길게 흐려요", icon: "arrow.up.and.down", animated: false, category: .blur),
        Entry(id: "diagonal_blur", title: "사선 블러", detail: "대각선 방향으로 잔상이 생겨요", icon: "arrow.up.right", animated: false, category: .blur),
        Entry(id: "disc_blur", title: "렌즈 블러", detail: "초점이 흐려진 렌즈 느낌", icon: "circle.dotted", animated: false, category: .blur),
        Entry(id: "soft_focus", title: "소프트 포커스", detail: "안개처럼 부드러운 초점", icon: "camera.aperture", animated: false, category: .blur),
        Entry(id: "tilt_shift", title: "미니어처", detail: "일부분에만 초점을 맞춰요", icon: "camera.viewfinder", animated: false, category: .blur),
        Entry(id: "radial_focus", title: "중앙 포커스", detail: "중앙은 선명하고 주변은 흐려요", icon: "scope", animated: false, category: .blur),
        Entry(id: "blur_pulse", title: "블러 펄스", detail: "흐려졌다 선명해지기를 반복해요", icon: "waveform.path", animated: true, category: .blur),
        Entry(id: "glitch", title: "글리치", detail: "디지털 오류처럼 순간 화면이 깨져요", icon: "waveform.path.ecg", animated: true, category: .digital),
        Entry(id: "rgb_split", title: "RGB 분리", detail: "빨강과 청록의 색 채널이 어긋나요", icon: "square.on.square", animated: false, category: .digital),
        Entry(id: "mosaic", title: "모자이크", detail: "큰 픽셀로 화면을 분할해요", icon: "square.grid.3x3.fill", animated: false, category: .digital),
        Entry(id: "scanlines", title: "스캔라인", detail: "오래된 모니터 같은 가는 줄무늬", icon: "line.3.horizontal", animated: true, category: .digital),
        Entry(id: "crt_green", title: "그린 CRT", detail: "녹색 CRT 모니터의 색감과 줄무늬", icon: "tv", animated: true, category: .digital),
        Entry(id: "pixel_wave", title: "픽셀 웨이브", detail: "픽셀 크기가 리듬감 있게 변해요", icon: "square.grid.3x3", animated: true, category: .digital),
        Entry(id: "rgb_wave", title: "RGB 웨이브", detail: "색 채널 간격이 움직이며 변해요", icon: "waveform", animated: true, category: .digital),
        Entry(id: "signal_shift", title: "시그널 밀림", detail: "가로 띠가 어긋나며 신호가 밀려요", icon: "rectangle.split.3x1", animated: true, category: .digital),
        Entry(id: "datamosh_style", title: "데이터 블록", detail: "디지털 블록이 불규칙하게 밀려요", icon: "square.stack", animated: true, category: .digital),
        Entry(id: "pixel_sort_style", title: "스트립 글리치", detail: "얇은 영상 조각이 옆으로 밀려요", icon: "rectangle.split.3x1", animated: true, category: .digital),
        Entry(id: "digital_grid", title: "디지털 그리드", detail: "디지털 격자 무늬가 나타나요", icon: "grid", animated: false, category: .digital),
        Entry(id: "blueprint_screen", title: "블루프린트 스크린", detail: "푸른 설계도 같은 화면과 줄무늬", icon: "square.grid.3x3", animated: false, category: .digital),
        Entry(id: "invert", title: "네거티브", detail: "원본 색을 반전해 네거티브로 표현", icon: "circle.righthalf.filled", animated: false, category: .art),
        Entry(id: "poster", title: "포스터", detail: "색의 단계를 줄여 포스터처럼 표현", icon: "rectangle.on.rectangle", animated: false, category: .art),
        Entry(id: "comic", title: "코믹", detail: "만화처럼 윤곽과 색을 강조해요", icon: "bubble.left.fill", animated: false, category: .art),
        Entry(id: "edges", title: "윤곽선", detail: "윤곽선을 밝게 강조해요", icon: "rectangle.dashed", animated: false, category: .art),
        Entry(id: "ink", title: "잉크 드로잉", detail: "흰 종이 위의 검은 잉크 선", icon: "pencil.tip", animated: false, category: .art),
        Entry(id: "pencil", title: "연필 스케치", detail: "연필로 그린 듯한 흑백 스케치", icon: "pencil", animated: false, category: .art),
        Entry(id: "halftone", title: "하프톤", detail: "인쇄물 같은 컬러 점무늬", icon: "circle.grid.3x3.fill", animated: false, category: .art),
        Entry(id: "pointillism", title: "점묘화", detail: "작은 점으로 그린 그림 느낌", icon: "circle.dotted", animated: false, category: .art),
        Entry(id: "woodcut", title: "판화", detail: "판화처럼 빗금과 명암을 표현", icon: "line.3.horizontal", animated: false, category: .art),
        Entry(id: "pop_art", title: "팝 아트", detail: "선명하고 단순화된 팝 아트", icon: "paintpalette.fill", animated: false, category: .art),
        Entry(id: "mirror", title: "좌우 반전", detail: "화면이 좌우로 뒤집혀요", icon: "arrow.left.and.right", animated: false, category: .mirror),
        Entry(id: "mirror_vertical", title: "상하 반전", detail: "화면이 상하로 뒤집혀요", icon: "arrow.up.and.down", animated: false, category: .mirror),
        Entry(id: "mirror_left", title: "왼쪽 대칭", detail: "왼쪽을 기준으로 대칭을 만들어요", icon: "rectangle.split.2x1", animated: false, category: .mirror),
        Entry(id: "mirror_right", title: "오른쪽 대칭", detail: "오른쪽을 기준으로 대칭을 만들어요", icon: "rectangle.split.2x1", animated: false, category: .mirror),
        Entry(id: "mirror_top", title: "위쪽 대칭", detail: "위쪽을 기준으로 대칭을 만들어요", icon: "rectangle.split.1x2", animated: false, category: .mirror),
        Entry(id: "mirror_bottom", title: "아래쪽 대칭", detail: "아래쪽을 기준으로 대칭을 만들어요", icon: "rectangle.split.1x2", animated: false, category: .mirror),
        Entry(id: "split_two", title: "2분할", detail: "동일한 영상이 나란히 두 개로", icon: "rectangle.split.2x1", animated: false, category: .mirror),
        Entry(id: "split_four", title: "4분할", detail: "동일한 영상이 네 칸으로 반복돼요", icon: "square.split.2x2", animated: false, category: .mirror),
        Entry(id: "kaleidoscope", title: "만화경", detail: "회전하는 대칭 만화경", icon: "hexagon", animated: true, category: .mirror),
        Entry(id: "triangle_tile", title: "삼각 타일", detail: "삼각형 패턴이 반복되며 돌아요", icon: "triangle", animated: true, category: .mirror),
        Entry(id: "cinema_bars", title: "시네마 와이드", detail: "상하 검은 띠로 와이드 영화 느낌", icon: "rectangle", animated: false, category: .frame),
        Entry(id: "white_border", title: "화이트 프레임", detail: "깔끔한 흰색 테두리", icon: "rectangle", animated: false, category: .frame),
        Entry(id: "black_border", title: "블랙 프레임", detail: "깔끔한 검은색 테두리", icon: "rectangle", animated: false, category: .frame),
        Entry(id: "film_frame", title: "필름 테두리", detail: "필름 구멍이 있는 빈티지 테두리", icon: "film", animated: false, category: .frame),
        Entry(id: "viewfinder", title: "뷰파인더", detail: "카메라 촬영 가이드 표시", icon: "camera.viewfinder", animated: false, category: .frame),
        Entry(id: "letterbox_pulse", title: "움직이는 레터박스", detail: "상하 검은 띠의 두께가 변해요", icon: "rectangle.split.1x2", animated: true, category: .frame),
        Entry(id: "confetti", title: "컬러 컨페티", detail: "화려한 색종이가 흩날려요", icon: "party.popper", animated: true, category: .frame),
        Entry(id: "snow_overlay", title: "눈 내리는 날", detail: "눈송이가 천천히 내려요", icon: "snowflake", animated: true, category: .frame),
        Entry(id: "rain_overlay", title: "빗줄기", detail: "화면에 빗줄기가 내려요", icon: "cloud.rain", animated: true, category: .frame),
        Entry(id: "floating_bokeh", title: "보케 파티클", detail: "빛나는 원형 입자가 떠다녀요", icon: "circle.hexagongrid.fill", animated: true, category: .frame),
        Entry(id: "sparkle_overlay", title: "반짝이는 별", detail: "작은 별빛이 화면에서 반짝여요", icon: "sparkles", animated: true, category: .frame),
    ]

    static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    static let popularIDs = ["glitch", "shake", "pulse_zoom", "vhs", "bloom", "rgb_split", "dream", "motion_blur",
                             "noise", "light_leak", "teal_orange", "impact_zoom", "kaleidoscope", "floating_bokeh", "cinema_bars"]
    static let categories = ["인기", "전체"] + Category.allCases.map(\.rawValue)

    static func entries(in category: String, search: String = "") -> [Entry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            // 검색은 카테고리와 무관하게 이름, 영문 ID, 카테고리를 모두 대상으로 합니다.
            return entries.filter {
                $0.title.localizedStandardContains(query) || $0.id.replacingOccurrences(of: "_", with: " ").localizedStandardContains(query)
                || $0.id.localizedStandardContains(query) || $0.category.rawValue.localizedStandardContains(query)
            }
        }
        if category == "인기" { return popularIDs.compactMap { byID[$0] } }
        if category == "전체" { return entries }
        return entries.filter { $0.category.rawValue == category }
    }
}

struct ClipEffect: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: String
    var start: Double = 0
    var end: Double
    var intensity: Double = 1

    func slice(_ segment: Range<Double>) -> ClipEffect? {
        let lower = max(start, segment.lowerBound), upper = min(end, segment.upperBound)
        guard upper > lower else { return nil }
        var result = self
        result.start = lower - segment.lowerBound
        result.end = upper - segment.lowerBound
        return result
    }
}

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
    case free = "자유", original = "원본", square = "1:1", portrait = "9:16", landscape = "16:9"
    case photo = "4:3", portraitPhoto = "3:4", classic = "3:2", portraitClassic = "2:3"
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

struct EditClip: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var fileName: String
    var start: Double = 0
    var end: Double
    var speed: Double = 1
    var volume: Float? = nil
    var fadeIn: Bool? = nil
    var visualEffect: String? = nil
    var additionalEffects: [ClipEffect]? = nil
    var effectStart: Double? = nil
    var effectEnd: Double? = nil
    var effectIntensity: Double? = nil
    var backdrop: String? = nil
    var alignment: Double? = nil
    var mainMotion: VisualMotionTracks? = nil
    var mainPanRange: VisualPanRange? = nil
    var canvasScale: Double? = nil
    var canvasFill: Bool? = nil
    var canvasX: Double? = nil
    var canvasY: Double? = nil
    var canvasCenterX: Double? = nil
    var canvasCenterY: Double? = nil
    var backgroundFile: String? = nil
    var tintFilter: String? = nil
    var rgbCurves: RGBCurves? = nil
    var hslAdjustments: HSLAdjustments? = nil
    var lutFile: String? = nil
    var lutIntensity: Double? = nil
    var filterIntensity: Double? = nil
    var brightness: Double? = nil
    var contrast: Double? = nil
    var saturation: Double? = nil
    var exposure: Double? = nil
    var warmth: Double? = nil
    var hue: Double? = nil
    var sharpness: Double? = nil
    var vignetteAmount: Double? = nil
    var advancedColor: AdvancedColorGrade? = nil
    var highlights: Double? = nil
    var shadows: Double? = nil
    var rotationDegrees: Double? = nil
    var mirrored: Bool? = nil
    var crop: ClipCrop? = nil
    var advancedMask: AdvancedMask? = nil
    var advancedChroma: AdvancedChroma? = nil
    var automaticCutout: String? = nil
    var derivedEditLabel: String? = nil
    var transitionOut: String? = nil
    var transitionTarget: UUID? = nil
    var transitionDuration: Double? = nil
    // 클립 경계 앞과 뒤에 적용할 전환 시간입니다.
    var transitionBefore: Double? = nil
    var transitionAfter: Double? = nil

    var duration: Double { max(0, end - start) / min(10, max(speed, 0.25)) }
    var sourceDuration: Double
    var sourceStart: Double? = nil
    // 연결된 원본 소리의 편집값만 저장합니다. 기존 프로젝트에서는 모두 nil입니다.
    var originalAudioSettings: LinkedOriginalAudioSettings? = nil
    var originalAudioDetached: Bool? = nil

    func linkedOriginalCue(at timelineStart: Double, laneID: UUID, label: String = "원본 소리",
                           sourceStart: Double? = nil, sourceEnd: Double? = nil) -> AudioCue? {
        let from = sourceStart ?? start
        let to = sourceEnd ?? end
        guard originalAudioDetached != true, to > from else { return nil }
        var cue = AudioCue(id: id, file: fileName, label: label, start: timelineStart,
                           sourceStart: from, length: to - from, speed: min(10, max(0.25, speed)),
                           volume: volume ?? 1, kind: "original", trackID: laneID)
        originalAudioSettings?.apply(to: &cue)
        return cue
    }

    init(id: UUID = UUID(), fileName: String, sourceDuration: Double, start: Double = 0, end: Double, speed: Double = 1) {
        self.id = id; self.fileName = fileName; self.sourceDuration = sourceDuration
        self.start = start; self.end = end; self.speed = speed; self.sourceStart = start > 0 ? start : nil
    }

    var allEffects: [ClipEffect] {
        var effects: [ClipEffect] = []
        if let kind = visualEffect {
            effects.append(ClipEffect(kind: kind, start: effectStart ?? 0, end: effectEnd ?? duration, intensity: effectIntensity ?? 1))
        }
        effects.append(contentsOf: additionalEffects ?? [])
        return effects
    }

    func effectRange(in segment: Range<Double>) -> ClosedRange<Double>? {
        guard visualEffect != nil, segment.upperBound > segment.lowerBound else { return nil }
        let start = min(duration, max(0, effectStart ?? 0))
        let end = min(duration, max(start, effectEnd ?? duration))
        let lower = max(start, segment.lowerBound)
        let upper = min(end, segment.upperBound)
        guard upper > lower else { return nil }
        return (lower - segment.lowerBound)...(upper - segment.lowerBound)
    }
}

// 논리적인 커서는 끝점에 놓일 수 있지만 디코더에는 유효한 마지막 프레임 시점을 전달합니다.
enum PreviewFrameTime {
    // 반복된 원본의 접점에서는 실제 합성 타임스케일 반올림을 피해 다음 구간 안에서 디코딩합니다.
    // 표시되는 커서 시간 자체는 바꾸지 않습니다.
    static func repeatedSourceBoundary(_ time: Double, clips: [EditClip], frameDuration: Double) -> Double {
        guard clips.count > 1, time.isFinite else { return time }
        let frame = frameDuration.isFinite && frameDuration > 0 ? frameDuration : 1.0 / 30.0
        var boundary = 0.0
        for (left, right) in zip(clips, clips.dropFirst()) {
            boundary += left.duration
            guard abs(time - boundary) < 0.000001, left.fileName == right.fileName,
                  abs(left.end - right.start) > 1.0 / 600.0 else { continue }
            return boundary + min(frame / 2, right.duration / 2)
        }
        return time
    }

    static func decodable(_ time: Double, duration: Double, frameDuration: Double) -> Double {
        guard duration.isFinite, duration > 0 else { return 0 }
        let frame = frameDuration.isFinite && frameDuration > 0 ? frameDuration : 1.0 / 30.0
        let last = max(0, duration - min(frame, duration))
        return min(last, max(0, time.isFinite ? time : 0))
    }
}

// 스크럽 중에는 진행 중인 한 프레임과 최신 대기 프레임만 유지합니다.
struct PreviewScrubQueue: Equatable {
    private(set) var pending: Double?
    private(set) var inFlight: Double?
    private(set) var lastRendered: Double?
    private let minimumDelta = 1.0 / 60.0

    mutating func request(_ time: Double) {
        guard time.isFinite else { return }
        let target = max(0, time)
        // 방향을 되돌려 현재 렌더 중인 프레임으로 돌아왔다면 이전 대기 요청은 버립니다.
        if let inFlight, abs(inFlight - target) < minimumDelta {
            pending = nil
            return
        }
        if inFlight == nil, let lastRendered, abs(lastRendered - target) < minimumDelta {
            pending = nil
            return
        }
        pending = target
    }

    mutating func takeNext() -> Double? {
        guard inFlight == nil, let pending else { return nil }
        inFlight = pending
        self.pending = nil
        return pending
    }

    mutating func finish(rendered: Bool) {
        if rendered { lastRendered = inFlight }
        inFlight = nil
    }
}

// 영상 속도를 미리 계산하고 완료할 때만 실제 프로젝트를 변경합니다.
struct MainClipSpeedDraft: Equatable {
    let original: EditClip
    private(set) var rate: Double
    static let allowedRates: ClosedRange<Double> = 0.25...10
    static let rateStep: Double = 0.05

    // 트랙의 양 끝과 배속의 양 끝을 동일하게 대응시키고 0.05배 단위로 반올림합니다.
    static func rate(atNormalizedPosition position: Double) -> Double {
        let fraction = position.isFinite ? min(1, max(0, position)) : 0
        // 왼쪽 절반은 일반 배속, 오른쪽 절반은 고배속을 조절합니다.
        let raw = fraction <= 0.5 ? 0.25 + fraction * 3.5 : 2 + (fraction - 0.5) * 16
        let value = (raw / rateStep).rounded() * rateStep
        return clamped((value * 100).rounded() / 100)
    }

    static func normalizedPosition(forRate rate: Double) -> Double {
        let value = clamped(rate)
        return value <= 2 ? (value - 0.25) / 3.5 : 0.5 + (value - 2) / 16
    }

    init(clip: EditClip) {
        original = clip
        rate = Self.clamped(clip.speed)
    }

    private static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(allowedRates.upperBound, max(allowedRates.lowerBound, value))
    }

    var originalDuration: Double { original.duration }
    var proposedDuration: Double { max(0, original.end - original.start) / rate }
    var hasChanges: Bool { abs(original.speed - rate) > 0.000001 }

    mutating func selectRate(_ value: Double) {
        guard value.isFinite else { return }
        rate = Self.clamped(value)
    }

    func renderedClip() -> EditClip {
        guard hasChanges else { return original }
        var clip = original
        let factor = Self.clamped(original.speed) / rate
        if let start = clip.effectStart { clip.effectStart = start * factor }
        if let end = clip.effectEnd { clip.effectEnd = end * factor }
        clip.additionalEffects = clip.additionalEffects?.map { effect in
            var result = effect
            result.start *= factor
            result.end *= factor
            return result
        }
        clip.speed = rate
        return clip
    }
}

// 효과 편집 중에는 저장된 EditClip을 변경하지 않습니다.
// 레거시 기본 효과도 한 번만 ID를 부여하여 목록/미리보기/슬라이더가 동일한 항목을 참조합니다.
struct VideoEffectDraft: Equatable {
    enum Parameter: Equatable { case start, end, intensity }

    let original: EditClip
    private let initialEffects: [ClipEffect]
    private let legacyPrimaryID: UUID?
    private(set) var effects: [ClipEffect]
    var fadeIn: Bool
    var allClips = false

    init(clip: EditClip) {
        original = clip
        let entries = clip.allEffects
        initialEffects = entries
        effects = entries
        legacyPrimaryID = clip.visualEffect == nil ? nil : entries.first?.id
        fadeIn = clip.fadeIn == true
    }

    var duration: Double { original.duration }
    var hasChanges: Bool { effects != initialEffects || fadeIn != (original.fadeIn == true) }

    func effect(_ id: UUID) -> ClipEffect? {
        guard var effect = effects.first(where: { $0.id == id }) else { return nil }
        effect.start = min(duration, max(0, effect.start))
        effect.end = min(duration, max(effect.start, effect.end))
        effect.intensity = min(1, max(0, effect.intensity))
        return effect
    }

    // 새 카드를 탐색할 때는 같은 후보의 종류만 바꿉니다.
    @discardableResult
    mutating func choose(_ kind: String, replacing id: UUID? = nil) -> UUID {
        if let id, let index = effects.firstIndex(where: { $0.id == id }) {
            effects[index].kind = kind
            return id
        }
        let effect = ClipEffect(kind: kind, end: duration)
        effects.append(effect)
        return effect.id
    }

    mutating func set(_ parameter: Parameter, value: Double, id: UUID) {
        guard value.isFinite, let index = effects.firstIndex(where: { $0.id == id }),
              var entry = effect(id) else { return }
        let gap = min(0.05, duration)
        switch parameter {
        case .intensity:
            // 강도만 수정할 때 원래 시간 범위는 보존합니다.
            effects[index].intensity = min(1, max(0, value))
            return
        case .start:
            entry.end = min(duration, max(gap, entry.end))
            entry.start = min(max(0, value), max(0, entry.end - gap))
        case .end:
            entry.start = min(max(0, entry.start), max(0, duration - gap))
            entry.end = min(duration, max(entry.start + gap, value))
        }
        effects[index] = entry
    }

    mutating func remove(_ id: UUID) { effects.removeAll { $0.id == id } }
    mutating func removeAll() { effects.removeAll() }

    mutating func fullRange(_ id: UUID) {
        guard let index = effects.firstIndex(where: { $0.id == id }) else { return }
        effects[index].start = 0
        effects[index].end = duration
    }

    // 이번 세션에서 추가·수정한 효과만 복제합니다.
    // 서로 다른 길이의 클립에서도 같은 상대 구간에 적용하고, 기존의 다른 효과는 보존합니다.
    func applying(to clips: [EditClip]) -> [EditClip] {
        guard clips.contains(original), hasChanges else { return clips }
        let changed = effects.filter { effect in
            initialEffects.first(where: { $0.id == effect.id }) != effect
        }
        let removed = Set(initialEffects.map(\.id)).subtracting(effects.map(\.id))
        return clips.map { value in
            if value.id == original.id { return renderedClip() }
            guard allClips, value.duration > 0 else { return value }
            var result = value
            var additional = value.additionalEffects ?? []
            // 같은 세션에서 복제된 동일 ID의 효과만 제거합니다. 다른 효과는 삭제하지 않습니다.
            additional.removeAll { removed.contains($0.id) }
            for effect in changed {
                var copy = effect
                let factor = value.duration / max(0.001, duration)
                copy.start = min(value.duration, max(0, effect.start * factor))
                copy.end = min(value.duration, max(copy.start, effect.end * factor))
                guard copy.end > copy.start else { continue }
                if let index = additional.firstIndex(where: { $0.id == copy.id }) {
                    additional[index] = copy
                } else if !value.allEffects.contains(where: {
                    $0.kind == copy.kind && abs($0.start-copy.start) < 0.00001 &&
                    abs($0.end-copy.end) < 0.00001 && abs($0.intensity-copy.intensity) < 0.00001
                }) {
                    additional.append(copy)
                }
            }
            if additional != (value.additionalEffects ?? []) {
                result.additionalEffects = additional.isEmpty ? nil : additional
            }
            if fadeIn != (original.fadeIn == true) { result.fadeIn = fadeIn }
            return result
        }
    }

    // 실제 렌더러와 내보내기가 읽는 기존 필드를 사용합니다. 변경 없이는 기존 파일 형식도 그대로 유지합니다.
    func renderedClip() -> EditClip {
        var clip = original
        if effects != initialEffects {
            clip.visualEffect = nil
            clip.effectStart = nil
            clip.effectEnd = nil
            clip.effectIntensity = nil
            var additional = effects
            if let primary = additional.first, primary.id == legacyPrimaryID {
                clip.visualEffect = primary.kind
                clip.effectStart = primary.start
                clip.effectEnd = primary.end
                clip.effectIntensity = primary.intensity
                additional.removeFirst()
            }
            clip.additionalEffects = additional.isEmpty ? nil : additional
        }
        if fadeIn != (original.fadeIn == true) { clip.fadeIn = fadeIn }
        return clip
    }
}

struct AudioCue: Identifiable, Codable, Equatable {
    var id = UUID()
    var file: String
    var label: String
    var start: Double
    var sourceStart: Double = 0
    var length: Double? = nil
    var speed: Double = 1
    var volume: Float = 1
    var fadeInDuration: Double? = nil
    var duckUnderVoice: Bool? = nil
    var pitchOriginalFile: String? = nil
    var pitchSemitones: Double? = nil
    var noiseReduction: Double? = nil
    var fadeOutDuration: Double? = nil
    var kind: String? = nil
    var volumePoints: [AudioVolumePoint]? = nil
    var muted: Bool? = nil
    var locked: Bool? = nil

    // 기존 프로젝트에서는 클립 ID 자체가 트랙 ID입니다.
    var trackID: UUID? = nil
    // 분리 음원의 시간축에서 원본 영상 시간축으로 되돌릴 때 사용하는 오프셋입니다.
    // 이전 버전의 분리 음원은 nil이며, 실제 오디오 메타데이터에서 추정합니다.
    var originalAudioSourceOffset: Double? = nil
    var laneID: UUID { trackID ?? id }

    func volumeMultiplier(at sourceTime: Double) -> Double {
        let points = (volumePoints ?? []).filter { $0.sourceTime.isFinite && $0.value.isFinite }.sorted { $0.sourceTime < $1.sourceTime }
        guard let first = points.first, let last = points.last else { return 1 }
        if sourceTime <= first.sourceTime { return min(1, max(0, first.value)) }
        for (a, b) in zip(points, points.dropFirst()) where sourceTime <= b.sourceTime {
            let fraction = (sourceTime - a.sourceTime) / max(0.000001, b.sourceTime - a.sourceTime)
            return min(1, max(0, a.value + (b.value - a.value) * fraction))
        }
        return min(1, max(0, last.value))
    }

    mutating func setVolumePoint(at sourceTime: Double, value: Double) {
        guard sourceTime.isFinite, value.isFinite else { return }
        var points = (volumePoints ?? []).filter { abs($0.sourceTime - sourceTime) > 1.0 / 60 }
        points.append(AudioVolumePoint(sourceTime: sourceTime, value: min(1, max(0, value))))
        volumePoints = points.sorted { $0.sourceTime < $1.sourceTime }
    }

    func fadeDurations(for duration: Double) -> (Double, Double) {
        let half = max(0, duration) / 2
        let incoming = fadeInDuration ?? 0
        let outgoing = fadeOutDuration ?? 0
        return (incoming.isFinite ? min(half, max(0, incoming)) : 0,
                outgoing.isFinite ? min(half, max(0, outgoing)) : 0)
    }

    // 이동은 실제 재생 구간을 그대로 보존합니다. 일반적인 음원은 시작 시간만 변경합니다.
    func moved(to target: Double, visible range: AudioEditorRange, sourceEnd: Double?,
               sourceBeginning: Double, projectDuration: Double) -> AudioCue {
        var result = self
        result.start += target - range.start
        if let next = AudioEditorRange.make(cue: result, sourceEnd: sourceEnd,
                                            sourceBeginning: sourceBeginning, projectDuration: projectDuration),
           abs(next.start - target) < 0.000001,
           abs(next.sourceStart - range.sourceStart) < 0.000001,
           abs(next.sourceLength - range.sourceLength) < 0.000001 {
            return result
        }
        // 영상 끝에서 잘려 있었거나 오디오 원본의 시작에 지연이 있으면
        // 화면에 표시되던 실제 음원 구간만 명시해 이동 후 숨은 부분이 갑자기 재생되지 않게 합니다.
        result.start = target
        result.sourceStart = range.sourceStart
        result.length = range.sourceLength
        return result
    }

    // 원본을 보존하면서 타임라인 손잡이의 위치를 오디오 원본 구간으로 변환합니다.
    func trimmed(to range: ClosedRange<Double>, leading: Bool, sourceEnd: Double) -> AudioCue {
        var result = self
        let rate = max(0.25, speed)
        let available = max(0, sourceEnd - sourceStart)
        let originalLength = min(max(0, length ?? available), available)
        if leading {
            let end = sourceStart + originalLength
            let newStart = min(end, max(0, sourceStart + (range.lowerBound - start) * rate))
            result.start = start + (newStart - sourceStart) / rate
            result.sourceStart = newStart
            result.length = end - newStart
        } else {
            result.length = min(available, max(0, (range.upperBound - start) * rate))
        }
        return result
    }

    func split(at time: Double, sourceEnd: Double) -> (AudioCue, AudioCue)? {
        let rate = max(0.25, speed)
        let available = max(0, sourceEnd - sourceStart)
        let originalLength = min(max(0, length ?? available), available)
        let offset = (time - start) * rate
        guard offset > 0.05 * rate, originalLength - offset > 0.05 * rate else { return nil }
        var left = self
        left.trackID = laneID
        left.length = offset
        left.fadeOutDuration = nil
        var right = self
        right.trackID = laneID
        right.id = UUID()
        right.start = time
        right.sourceStart += offset
        right.length = originalLength - offset
        right.fadeInDuration = nil
        return (left, right)
    }
}

// 오디오의 시간 구간은 영상에서 파생하고 음량 조절 정보만 따로 저장합니다.
struct LinkedOriginalAudioSettings: Codable, Equatable {
    var fadeInDuration: Double?
    var fadeOutDuration: Double?
    var volumePoints: [AudioVolumePoint]?
    var muted: Bool?
    var locked: Bool?

    init(cue: AudioCue) {
        fadeInDuration = cue.fadeInDuration
        fadeOutDuration = cue.fadeOutDuration
        volumePoints = cue.volumePoints
        muted = cue.muted == true ? true : nil
        locked = cue.locked == true ? true : nil
    }

    var isEmpty: Bool {
        fadeInDuration == nil && fadeOutDuration == nil && volumePoints?.isEmpty != false &&
        muted != true && locked != true
    }

    func apply(to cue: inout AudioCue) {
        cue.fadeInDuration = fadeInDuration
        cue.fadeOutDuration = fadeOutDuration
        cue.volumePoints = volumePoints
        cue.muted = muted
        cue.locked = locked
    }
}

struct AudioVolumePoint: Codable, Equatable {
    var sourceTime: Double
    var value: Double
}

struct EditProject: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var schemaVersion: Int = 1
    var name: String
    var createdAt: Date = .now
    var modifiedAt: Date = .now
    // 프로젝트와 실행 취소 기록이 같은 저장 시점인지 확인합니다.
    var historyRevision: UUID? = nil
    var clips: [EditClip]
    var canvas: String? = nil
    var titleOverlay: String? = nil
    var sparkleOverlay: Bool? = nil
    var cues: [AudioCue]? = nil
    var musicStart: Double? = nil
    var musicFile: String? = nil
    var overlays: [CanvasOverlay]? = nil
    var videoLayers: [VideoLayer]? = nil
    // 타임라인 표시 순서만 저장합니다. 실제 합성 레이어의 앞뒤 순서는 유지합니다.
    var timelineTrackOrder: [String]? = nil
    // 최근 적용한 스타일의 이름 대신 안정적인 ID를 저장합니다. 기존 프로젝트는 nil입니다.
    var recentTemplateID: String? = nil

    // 메인 클립의 ID를 사용하므로 이동, 분할, 속도 변경에도 같은 오디오 행으로 유지됩니다.
    var linkedOriginalAudioCues: [AudioCue] {
        var cursor = 0.0
        var result: [AudioCue] = []
        for (index, clip) in clips.enumerated() {
            if let cue = clip.linkedOriginalCue(at: cursor, laneID: id, label: "영상 \(index + 1) · 원본 소리") {
                result.append(cue)
            }
            cursor += clip.duration
        }
        return result
    }

    func isLinkedOriginalAudio(_ id: UUID) -> Bool {
        clips.contains { $0.id == id && $0.originalAudioDetached != true }
    }

    func audioCue(id: UUID) -> AudioCue? {
        cues?.first { $0.id == id } ?? linkedOriginalAudioCues.first { $0.id == id }
    }

    mutating func storeAudioCueSettings(_ cue: AudioCue) {
        if let index = cues?.firstIndex(where: { $0.id == cue.id }) {
            cues?[index] = cue
        } else if let index = clips.firstIndex(where: { $0.id == cue.id && $0.originalAudioDetached != true }) {
            clips[index].volume = cue.volume
            let settings = LinkedOriginalAudioSettings(cue: cue)
            clips[index].originalAudioSettings = settings.isEmpty ? nil : settings
        }
    }

    // 연결을 해제하거나 원본 소리만 삭제할 때 합성의 원본 경로를 끕니다.
    @discardableResult
    mutating func disconnectOriginalAudio(id: UUID, replacement: AudioCue? = nil) -> Bool {
        guard let index = clips.firstIndex(where: { $0.id == id && $0.originalAudioDetached != true }),
              clips[index].originalAudioSettings?.locked != true,
              replacement == nil || (replacement?.id == id && replacement?.kind == "originalDetached"),
              cues?.contains(where: { $0.id == id }) != true else { return false }
        clips[index].originalAudioDetached = true
        if let replacement { cues = (cues ?? []) + [replacement] }
        return true
    }

    // 분리/분할/복제된 오디오의 행 ID는 원래 메인 영상의 클립 ID입니다.
    func detachedOriginalAudio(for clipID: UUID) -> [AudioCue] {
        (cues ?? []).filter { $0.kind == "originalDetached" && $0.laneID == clipID }
            .sorted { lhs, rhs in
                lhs.start == rhs.start ? lhs.id.uuidString < rhs.id.uuidString : lhs.start < rhs.start
            }
    }

    func detachedOriginalOwner(for cue: AudioCue) -> UUID? {
        guard cue.kind == "originalDetached",
              clips.contains(where: { $0.id == cue.laneID && $0.originalAudioDetached == true }),
              cues?.contains(where: { $0.id == cue.id && $0.kind == "originalDetached" && $0.laneID == cue.laneID }) == true else { return nil }
        return cue.laneID
    }

    // 분리 여부와 관계없이 현재 영상의 시간/속도에 맞는 원본 소리 후보를 만듭니다.
    func originalAudioCandidate(id clipID: UUID) -> AudioCue? {
        guard let index = clips.firstIndex(where: { $0.id == clipID }) else { return nil }
        var clip = clips[index]
        clip.originalAudioDetached = nil
        let start = clips.prefix(index).reduce(0.0) { $0 + $1.duration }
        return clip.linkedOriginalCue(at: start, laneID: id, label: "영상 \(index + 1) · 원본 소리")
    }

    // 사용자 확인 후 독립 오디오를 한 번에 원본 영상에 연결합니다.
    // 파일은 삭제하지 않아 Undo/Redo에서 다시 참조할 수 있습니다.
    @discardableResult
    mutating func reconnectOriginalAudio(id clipID: UUID, preferredCueID: UUID? = nil,
                                         sourceOffset: Double? = nil) -> Bool {
        guard let index = clips.firstIndex(where: { $0.id == clipID && $0.originalAudioDetached == true }),
              originalAudioCandidate(id: clipID) != nil else { return false }
        let related = detachedOriginalAudio(for: clipID)
        let ids = Set(related.map(\.id))
        guard !related.contains(where: { $0.locked == true }),
              cues?.contains(where: { $0.id == clipID && !ids.contains($0.id) }) != true else { return false }
        let preferred: AudioCue?
        if let preferredCueID {
            guard let cue = related.first(where: { $0.id == preferredCueID }) else { return false }
            preferred = cue
        } else {
            preferred = related.first(where: { $0.id == clipID }) ?? related.first
        }
        if var cue = preferred {
            // 음량·페이드·음소거는 유지하며, 음량 키프레임은 원본 좌표로 변환합니다.
            // 좌표를 알 수 없는 이전 음원의 키프레임은 임의 위치에 적용하지 않습니다.
            if let offset = cue.originalAudioSourceOffset ?? sourceOffset, offset.isFinite {
                cue.volumePoints = cue.volumePoints?.compactMap { point in
                    let time = point.sourceTime - offset
                    guard time.isFinite else { return nil }
                    return AudioVolumePoint(sourceTime: time, value: point.value)
                }
            } else {
                cue.volumePoints = nil
            }
            clips[index].volume = cue.volume
            let settings = LinkedOriginalAudioSettings(cue: cue)
            clips[index].originalAudioSettings = settings.isEmpty ? nil : settings
        }
        clips[index].originalAudioDetached = nil
        if !ids.isEmpty { cues?.removeAll { ids.contains($0.id) } }
        return true
    }

    var canvasOverlays: [CanvasOverlay] {
        if let overlays { return overlays }
        var legacy: [CanvasOverlay] = []
        if let titleOverlay, !titleOverlay.isEmpty { legacy.append(CanvasOverlay(text: titleOverlay, x: 0.5, y: 0.87)) }
        if sparkleOverlay == true { legacy.append(CanvasOverlay(text: nil, x: 0.82, y: 0.17)) }
        return legacy
    }

    // 삭제 구간 이후에 시작하는 레이어는 메인 영상과 같은 시간만큼 당깁니다.
    mutating func shiftLayers(afterRemoving range: Range<Double>, audioSourceEnds: [String: Double] = [:], audioSourceStarts: [String: Double] = [:]) {
        let length = max(0, range.upperBound - range.lowerBound)
        guard length > 0 else { return }
        if let file = musicFile, let sourceEnd = audioSourceEnds[file] {
            let sourceStart = audioSourceStarts[file] ?? 0
            let start = musicStart ?? 0
            let duration = sourceEnd - sourceStart
            if duration.isFinite, duration > 0, start < range.upperBound, start + duration > range.lowerBound {
                let cue = AudioCue(file: file, label: "배경 음악", start: start, sourceStart: sourceStart, length: duration, volume: 0.25, kind: "music")
                cues = (cues ?? []) + [cue]
                musicFile = nil
                musicStart = nil
            }
        }
        if let cues {
            self.cues = cues.flatMap { cue -> [AudioCue] in
                guard cue.locked != true, cue.kind != "originalDetached" else { return [cue] }
                guard cue.speed.isFinite, cue.speed > 0 else { return [cue] }
                let sourceEnd = audioSourceEnds[cue.file] ?? cue.length.map { cue.sourceStart + $0 }
                guard let sourceEnd, sourceEnd.isFinite else { return [cue] }
                let sourceLength = min(cue.length ?? max(0, sourceEnd - cue.sourceStart), max(0, sourceEnd - cue.sourceStart))
                let end = cue.start + sourceLength / cue.speed
                guard cue.start < range.upperBound, end > range.lowerBound else { return [cue] }
                let leftEnd = min(end, range.lowerBound)
                let rightStart = max(cue.start, range.upperBound)
                var parts: [AudioCue] = []
                if leftEnd > cue.start + 0.001 {
                    var left = cue
                    left.trackID = cue.laneID
                    left.length = (leftEnd - cue.start) * cue.speed
                    left.fadeOutDuration = nil
                    parts.append(left)
                }
                if rightStart < end - 0.001 {
                    var right = cue
                    right.trackID = cue.laneID
                    if !parts.isEmpty { right.id = UUID() }
                    right.start = rightStart - length
                    right.sourceStart += (rightStart - cue.start) * cue.speed
                    right.length = (end - rightStart) * cue.speed
                    right.fadeInDuration = nil
                    parts.append(right)
                }
                // 잘린 구간에 완전히 포함된 레이어는 복구할 수 있도록 보존합니다.
                return parts.isEmpty ? [cue] : parts
            }
        }
        if var videoLayers {
            let needsSplit = videoLayers.contains { layer in
                layer.locked != true && layer.start < range.lowerBound - 0.02 && layer.start + layer.clip.duration > range.upperBound + 0.02
            }
            if needsSplit {
                for index in videoLayers.indices where videoLayers[index].layoutIndex == nil {
                    videoLayers[index].layoutIndex = index
                }
            }
            var splitLayers: [VideoLayer] = []
            for index in videoLayers.indices {
                var layer = videoLayers[index]
                if layer.locked == true { splitLayers.append(layer); continue }
                let end = layer.start + layer.clip.duration
                let rate = min(10, max(0.25, layer.clip.speed))
                if layer.start < range.lowerBound - 0.02, end > range.upperBound + 0.02 {
                    let original = layer
                    let leftDuration = range.lowerBound - layer.start
                    let rightOffset = range.upperBound - layer.start
                    layer.clip.end = min(layer.clip.end, layer.clip.start + leftDuration * rate)
                    layer.sliceMotion(from: 0, to: leftDuration)
                    splitLayers.append(layer)
                    var right = original
                    right.clip.id = UUID()
                    right.clip.start += rightOffset * rate
                    right.start = range.lowerBound
                    right.sliceMotion(from: rightOffset, to: original.clip.duration)
                    splitLayers.append(right)
                    continue
                } else if layer.start < range.lowerBound, end > range.lowerBound, end <= range.upperBound {
                    let retained = range.lowerBound - layer.start
                    if retained > 0.02 {
                        layer.clip.end = min(layer.clip.end, layer.clip.start + retained * rate)
                        layer.sliceMotion(from: 0, to: retained)
                    }
                } else if layer.start >= range.lowerBound, layer.start < range.upperBound, end > range.upperBound {
                    let removed = range.upperBound - layer.start
                    let retained = end - range.upperBound
                    if retained > 0.02 {
                        layer.clip.start = min(layer.clip.end, layer.clip.start + removed * rate)
                        layer.start = range.lowerBound
                        layer.sliceMotion(from: removed, to: removed + retained)
                    }
                }
                splitLayers.append(layer)
            }
            self.videoLayers = splitLayers
        }
        if var overlays {
            for index in overlays.indices {
                guard overlays[index].locked != true else { continue }
                let start = overlays[index].visibleFrom ?? 0
                let end = overlays[index].visibleUntil ?? duration
                guard start < range.upperBound, end > range.lowerBound else { continue }
                func mapped(_ time: Double) -> Double {
                    if time <= range.lowerBound { return time }
                    if time < range.upperBound { return range.lowerBound }
                    return time - length
                }
                if overlays[index].visibleFrom != nil { overlays[index].visibleFrom = mapped(start) }
                if overlays[index].visibleUntil != nil { overlays[index].visibleUntil = mapped(end) }
                func mapScalar(_ points: [MotionPoint]?) -> [MotionPoint]? {
                    guard let points, !points.isEmpty else { return points }
                    var result = points.filter { $0.time < range.lowerBound || $0.time > range.upperBound }
                        .map { MotionPoint(time: mapped($0.time), x: $0.x, y: $0.y, easing: $0.easing) }
                    let sample = end > range.upperBound ? range.upperBound : range.lowerBound
                    let value = MotionPoint.position(points, at: sample, fallback: .zero)
                    result = MotionPoint.setting(result, time: range.lowerBound, position: value)
                    return result
                }
                overlays[index].scaleMotion = mapScalar(overlays[index].scaleMotion)
                overlays[index].rotationMotion = mapScalar(overlays[index].rotationMotion)
                overlays[index].opacityMotion = mapScalar(overlays[index].opacityMotion)
                if let points = overlays[index].motion, !points.isEmpty {
                    var mappedPoints = points.filter { $0.time < range.lowerBound || $0.time > range.upperBound }
                        .map { MotionPoint(time: mapped($0.time), x: $0.x, y: $0.y, easing: $0.easing) }
                    if end > range.upperBound {
                        let position = MotionPoint.position(points, at: range.upperBound, fallback: .zero)
                        mappedPoints = MotionPoint.setting(mappedPoints, time: range.lowerBound, position: position)
                    } else if start < range.lowerBound {
                        let position = MotionPoint.position(points, at: range.lowerBound, fallback: .zero)
                        mappedPoints = MotionPoint.setting(mappedPoints, time: range.lowerBound, position: position)
                    }
                    if mappedPoints.isEmpty, let last = points.last {
                        mappedPoints = [MotionPoint(time: range.lowerBound, x: last.x, y: last.y)]
                    }
                    overlays[index].motion = mappedPoints.sorted { $0.time < $1.time }
                }
            }
            self.overlays = overlays
        }
        shiftLayers(startingAt: range.upperBound, by: -length)
    }

    // 원본이 변경되지 않았을 때만 속도를 한 번 적용하고 뒤쪽 레이어를 이동합니다.
    @discardableResult
    mutating func applyMainClipSpeed(_ draft: MainClipSpeedDraft) -> Bool {
        guard draft.hasChanges, draft.proposedDuration.isFinite, draft.proposedDuration > 0,
              let index = clips.firstIndex(where: { $0.id == draft.original.id }),
              clips[index] == draft.original else { return false }
        let boundary = clips.prefix(index).reduce(0.0) { $0 + $1.duration } + draft.originalDuration
        clips[index] = draft.renderedClip()
        shiftLayers(startingAt: boundary, by: clips[index].duration - draft.originalDuration)
        return true
    }

    // 원본은 그대로 참조하고 편집 식별자만 새로 만듭니다.
    // 원래 다음 클립으로 가던 전환은 복제본 뒤의 실제 경계로 이동합니다.
    mutating func duplicateMainClip(id: UUID) -> EditClip? {
        guard let index = clips.firstIndex(where: { $0.id == id }),
              clips[index].duration.isFinite, clips[index].duration > 0 else { return nil }
        let original = clips[index]
        var copy = original
        copy.id = UUID()
        copy.additionalEffects = original.additionalEffects?.map { effect in
            var value = effect
            value.id = UUID()
            return value
        }
        func clearTransition(_ clip: inout EditClip) {
            clip.transitionOut = nil; clip.transitionTarget = nil
            clip.transitionDuration = nil; clip.transitionBefore = nil; clip.transitionAfter = nil
        }
        if index + 1 >= clips.count || TransitionTiming.raw(left: original, right: clips[index + 1]) == nil {
            clearTransition(&copy)
        }
        clearTransition(&clips[index])
        let boundary = clips.prefix(index + 1).reduce(0.0) { $0 + $1.duration }
        shiftLayers(startingAt: boundary, by: copy.duration)
        clips.insert(copy, at: index + 1)
        return copy
    }

    // 편집 경계 뒤에 시작하는 레이어의 영상과의 상대 위치를 유지합니다.
    mutating func shiftLayers(startingAt boundary: Double, by delta: Double) {
        guard boundary.isFinite, delta.isFinite, abs(delta) > 0.000001 else { return }
        if let start = musicStart, start >= boundary { musicStart = max(0, start + delta) }
        if var cues {
            for index in cues.indices where cues[index].locked != true && cues[index].kind != "originalDetached" && cues[index].start >= boundary {
                cues[index].start = max(0, cues[index].start + delta)
            }
            self.cues = cues
        }
        if var videoLayers {
            for index in videoLayers.indices where videoLayers[index].locked != true && videoLayers[index].start >= boundary {
                videoLayers[index].start = max(0, videoLayers[index].start + delta)
            }
            self.videoLayers = videoLayers
        }
        if var overlays {
            for index in overlays.indices {
                guard overlays[index].locked != true else { continue }
                guard let start = overlays[index].visibleFrom, start >= boundary else { continue }
                overlays[index].visibleFrom = max(0, start + delta)
                if let end = overlays[index].visibleUntil { overlays[index].visibleUntil = max(0, end + delta) }
                if let points = overlays[index].motion {
                    overlays[index].motion = points.map { MotionPoint(time: max(0, $0.time + delta), x: $0.x, y: $0.y, easing: $0.easing) }
                }
                func shift(_ points: [MotionPoint]?) -> [MotionPoint]? {
                    points?.map { MotionPoint(time: max(0, $0.time + delta), x: $0.x, y: $0.y, easing: $0.easing) }
                }
                overlays[index].scaleMotion = shift(overlays[index].scaleMotion)
                overlays[index].rotationMotion = shift(overlays[index].rotationMotion)
                overlays[index].opacityMotion = shift(overlays[index].opacityMotion)
            }
            self.overlays = overlays
        }
    }

    var duration: Double { clips.reduce(0) { $0 + $1.duration } }
    static func == (lhs: EditProject, rhs: EditProject) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// 프로젝트 목록과 화면 이동에는 UUID 기반 동일성이 필요하지만,
// 편집 화면은 같은 프로젝트의 내용 변경도 새로운 상태로 인식해야 합니다.
struct EditorProjectState: Equatable {
    let project: EditProject
    private let revision = UUID()

    init(project: EditProject) {
        self.project = project
    }

    static func == (lhs: EditorProjectState, rhs: EditorProjectState) -> Bool {
        lhs.revision == rhs.revision
    }
}

struct EditorSnapshot: Codable, Equatable {
    var clips: [EditClip]
    var canvas: String? = nil
    var titleOverlay: String? = nil
    var sparkleOverlay: Bool? = nil
    var cues: [AudioCue]? = nil
    var musicStart: Double? = nil
    var musicFile: String? = nil
    var overlays: [CanvasOverlay]? = nil
    var videoLayers: [VideoLayer]? = nil
    var timelineTrackOrder: [String]? = nil
    var recentTemplateID: String? = nil
    var name: String
}

// 저장된 전후 스냅샷에서 작업 종류를 판정합니다. 기존 이력 JSON 형식은 변경하지 않습니다.
enum EditorOperationFeedback {
    struct EffectChange: Equatable {
        let subject: String
        let verb: String
        var action: String { "\(subject) \(verb)" }
        var appliedMessage: String { "\(subject)를 \(verb)했습니다." }
    }

    private struct EffectValue: Equatable {
        let kind: String
        let start: Double
        let end: Double
        let intensity: Double
    }

    private static func effects(_ clip: EditClip) -> [EffectValue] {
        // allEffects의 레거시 임시 UUID가 바뀌어도 동일 효과는 같은 것으로 비교합니다.
        clip.allEffects.map { EffectValue(kind: $0.kind, start: $0.start, end: $0.end, intensity: $0.intensity) }
    }

    static func effectChange(before: [EditClip], after: [EditClip]) -> EffectChange? {
        let oldByID = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changedKinds: Set<String> = []
        var increased = false, decreased = false, adjusted = false, fadeChanged = false
        for clip in after {
            guard let old = oldByID[clip.id] else { continue }
            let prior = effects(old), next = effects(clip)
            for kind in Set(prior.map(\.kind) + next.map(\.kind)) {
                let a = prior.filter { $0.kind == kind }, b = next.filter { $0.kind == kind }
                guard a != b else { continue }
                changedKinds.insert(kind)
                if a.count < b.count { increased = true }
                else if a.count > b.count { decreased = true }
                else { adjusted = true }
            }
            if (old.fadeIn == true) != (clip.fadeIn == true) {
                fadeChanged = true
                if clip.fadeIn == true { increased = true } else { decreased = true }
            }
        }
        guard !changedKinds.isEmpty || fadeChanged else { return nil }
        let subject: String
        if changedKinds.isEmpty { subject = "페이드 효과" }
        else if changedKinds.count == 1, !fadeChanged, let kind = changedKinds.first,
                let entry = VideoEffectCatalog.byID[kind] { subject = entry.title + " 효과" }
        else { subject = "영상 효과" }
        let verb = increased && !decreased && !adjusted ? "적용"
            : decreased && !increased && !adjusted ? "삭제"
            : "조절"
        return EffectChange(subject: subject, verb: verb)
    }

    static func action(before: EditorSnapshot, after: EditorSnapshot) -> String {
        if before.recentTemplateID != after.recentTemplateID { return "템플릿 변경" }
        if before.name != after.name { return "프로젝트 이름 변경" }
        let old = before.clips, new = after.clips
        let oldIDs = Set(old.map(\.id)), newIDs = Set(new.map(\.id))
        let pairs = paired(old, new)
        if oldIDs != newIDs {
            let additions = new.filter { !oldIDs.contains($0.id) }
            if additions.contains(where: { added in added.derivedEditLabel == "정지 프레임" && !old.contains(where: { $0.fileName == added.fileName }) }) {
                return "정지 프레임 생성"
            }
            if new.count > old.count {
                // 분할은 기존 클립의 끝과 새 클립의 시작이 이어집니다.
                if additions.contains(where: { added in
                    pairs.contains { pair in pair.0.fileName == added.fileName && pair.1.end == added.start
                        && pair.0.end == added.end && pair.0.end != pair.1.end }
                }) { return "영상 분할" }
                if additions.count == 1, let added = additions.first,
                   old.contains(where: { $0.fileName == added.fileName && $0.start == added.start && $0.end == added.end && $0.speed == added.speed }) {
                    return "영상 복제"
                }
                return "미디어 추가"
            }
            if new.count < old.count { return "영상 삭제" }
            return "영상 편집"
        }
        if old.map(\.id) != new.map(\.id) { return "영상 순서 변경" }
        if let changed = pairs.first(where: { $0.0.fileName != $0.1.fileName }) {
            if let title = changed.1.derivedEditLabel { return title }
            return "영상 교체"
        }
        for pair in pairs where pair.0.originalAudioDetached != pair.1.originalAudioDetached {
            return pair.1.originalAudioDetached == true ? "원본 오디오 연결 해제" : "원본 오디오 재연결"
        }
        if pairs.contains(where: { $0.0.speed != $0.1.speed }) { return "영상 속도 변경" }
        if pairs.contains(where: { $0.0.start != $0.1.start || $0.0.end != $0.1.end }) { return "영상 길이 조절" }
        if let effect = effectChange(before: old, after: new) { return effect.action }
        if pairs.contains(where: { $0.0.transitionOut != $0.1.transitionOut || $0.0.transitionTarget != $0.1.transitionTarget ||
            $0.0.transitionDuration != $0.1.transitionDuration || $0.0.transitionBefore != $0.1.transitionBefore || $0.0.transitionAfter != $0.1.transitionAfter }) { return "화면 전환 편집" }
        if pairs.contains(where: { ClipColorGrade($0.0) != ClipColorGrade($0.1) }) { return "필터·색상 보정" }
        if pairs.contains(where: { $0.0.crop != $0.1.crop }) { return "영상 크롭" }
        if pairs.contains(where: { $0.0.rotationDegrees != $0.1.rotationDegrees || $0.0.mirrored != $0.1.mirrored }) { return "영상 회전·반전" }
        if pairs.contains(where: { $0.0.mainMotion != $0.1.mainMotion || $0.0.mainPanRange != $0.1.mainPanRange }) { return "키프레임 편집" }
        if pairs.contains(where: { $0.0.advancedMask != $0.1.advancedMask }) { return "마스크 편집" }
        if pairs.contains(where: { $0.0.advancedChroma != $0.1.advancedChroma }) { return "크로마키 편집" }
        if pairs.contains(where: { $0.0.automaticCutout != $0.1.automaticCutout }) { return "배경 제거" }
        if before.canvas != after.canvas { return "캔버스 비율 변경" }
        if pairs.contains(where: { $0.0.originalAudioSettings != $0.1.originalAudioSettings || $0.0.volume != $0.1.volume }) { return "원본 오디오 편집" }
        if pairs.contains(where: { $0.0.backdrop != $0.1.backdrop || $0.0.backgroundFile != $0.1.backgroundFile ||
            $0.0.canvasScale != $0.1.canvasScale || $0.0.canvasFill != $0.1.canvasFill || $0.0.alignment != $0.1.alignment ||
            $0.0.canvasX != $0.1.canvasX || $0.0.canvasY != $0.1.canvasY || $0.0.canvasCenterX != $0.1.canvasCenterX || $0.0.canvasCenterY != $0.1.canvasCenterY }) { return "캔버스 편집" }
        let oldCues = before.cues ?? [], newCues = after.cues ?? []
        if oldCues != newCues {
            let audioPairs = paired(oldCues, newCues)
            if newCues.count > oldCues.count {
                let added = newCues.filter { cue in !oldCues.contains(where: { $0.id == cue.id }) }
                if added.count == 1, let item = added.first {
                    if audioPairs.contains(where: { $0.0.file == item.file && $0.0.length != $0.1.length }) {
                        return "오디오 분할"
                    }
                    if oldCues.contains(where: { $0.laneID == item.laneID && $0.file == item.file &&
                        $0.sourceStart == item.sourceStart && $0.speed == item.speed }) {
                        return "오디오 복제"
                    }
                }
                return "오디오 추가"
            }
            if newCues.count < oldCues.count { return "오디오 삭제" }
            if audioPairs.contains(where: { $0.0.speed != $0.1.speed }) { return "오디오 속도 변경" }
            if audioPairs.contains(where: { $0.0.fadeInDuration != $0.1.fadeInDuration || $0.0.fadeOutDuration != $0.1.fadeOutDuration }) { return "오디오 페이드 조절" }
            if audioPairs.contains(where: { $0.0.volume != $0.1.volume || $0.0.muted != $0.1.muted || $0.0.volumePoints != $0.1.volumePoints }) { return "오디오 음량 조절" }
            if audioPairs.contains(where: { $0.0.sourceStart != $0.1.sourceStart || $0.0.length != $0.1.length }) { return "오디오 길이 조절" }
            if audioPairs.contains(where: { $0.0.start != $0.1.start }) { return "오디오 위치 이동" }
            return "오디오 편집"
        }
        if before.musicFile != after.musicFile || before.musicStart != after.musicStart { return "음악 편집" }
        let oldOverlays = before.overlays ?? [], newOverlays = after.overlays ?? []
        if oldOverlays != newOverlays {
            let oldText = oldOverlays.filter { $0.text != nil }, newText = newOverlays.filter { $0.text != nil }
            let oldSticker = oldOverlays.filter { $0.text == nil }, newSticker = newOverlays.filter { $0.text == nil }
            if oldText != newText && oldSticker != newSticker { return "오버레이 편집" }
            let isText = oldText != newText
            let a = isText ? oldText : oldSticker, b = isText ? newText : newSticker
            let name = isText ? "텍스트" : "스티커"
            if a.count < b.count { return name + " 추가" }
            if a.count > b.count { return name + " 삭제" }
            let changes = paired(a, b)
            if changes.contains(where: { $0.0.visibleFrom != $0.1.visibleFrom || $0.0.visibleUntil != $0.1.visibleUntil }) { return name + " 표시 구간 변경" }
            if changes.contains(where: { $0.0.x != $0.1.x || $0.0.y != $0.1.y }) { return name + " 위치 이동" }
            return name + " 편집"
        }
        if before.videoLayers != after.videoLayers {
            let a = before.videoLayers ?? [], b = after.videoLayers ?? []
            if a.count < b.count { return "영상 레이어 추가" }
            if a.count > b.count { return "영상 레이어 삭제" }
            return "영상 레이어 편집"
        }
        if before.timelineTrackOrder != after.timelineTrackOrder { return "트랙 순서 변경" }
        if before.titleOverlay != after.titleOverlay { return "텍스트 편집" }
        if before.sparkleOverlay != after.sparkleOverlay { return "스티커 편집" }
        if old != new { return "영상 편집" }
        return "편집 변경"
    }

    private static func paired<T: Identifiable>(_ before: [T], _ after: [T]) -> [(T, T)] {
        let previous = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return after.compactMap { item in previous[item.id].map { ($0, item) } }
    }

    static func historyMessage(before: EditorSnapshot, after: EditorSnapshot, undo: Bool) -> String {
        guard before != after else { return undo ? "되돌릴 변경 사항이 없습니다." : "다시 실행할 변경 사항이 없습니다." }
        let name = action(before: before, after: after)
        return "\(name) 작업을 \(undo ? "되돌렸습니다." : "다시 실행했습니다.")"
    }
}

struct EditorHistory: Codable, Equatable {
    var undo: [EditorSnapshot] = []
    var redo: [EditorSnapshot] = []
    var revision: UUID? = nil
}

enum ExportQuality: String, CaseIterable, Identifiable {
    case p480, p720, p1080, p2K, p4K
    var id: String { rawValue }
    var title: String {
        switch self { case .p480: "480p"; case .p720: "720p"; case .p1080: "1080p"; case .p2K: "2K"; case .p4K: "4K" }
    }
    var presetName: String {
        switch self {
        case .p480, .p720: AVAssetExportPreset1280x720
        case .p1080: AVAssetExportPreset1920x1080
        case .p2K, .p4K: AVAssetExportPreset3840x2160
        }
    }

    var longEdge: Int {
        switch self {
        case .p480: 854
        case .p720: 1280
        case .p1080: 1920
        case .p2K: 2048
        case .p4K: 3840
        }
    }
}

// 키프레임 채널은 독립적으로 저장합니다. 메인 영상의 시간은 원본 미디어 시간이며,
// 오버레이/PIP는 기존 프로젝트 시간 규약을 유지합니다.
enum VisualMotionChannel: String, CaseIterable {
    case position, scale, rotation, opacity
}

struct VisualMotionValue: Equatable {
    var position: CGPoint = CGPoint(x: 0.5, y: 0.5)
    var scale: Double = 1
    var rotation: Double = 0
    var opacity: Double = 1
}

struct VisualMotionTracks: Codable, Equatable {
    var position: [MotionPoint]? = nil
    var scale: [MotionPoint]? = nil
    var rotation: [MotionPoint]? = nil
    var opacity: [MotionPoint]? = nil

    subscript(channel: VisualMotionChannel) -> [MotionPoint]? {
        get {
            switch channel {
            case .position: return position
            case .scale: return scale
            case .rotation: return rotation
            case .opacity: return opacity
            }
        }
        set {
            let points = newValue?.filter { $0.time.isFinite && $0.x.isFinite && $0.y.isFinite }.sorted { $0.time < $1.time }
            let value = points?.isEmpty == false ? points : nil
            switch channel {
            case .position: position = value
            case .scale: scale = value
            case .rotation: rotation = value
            case .opacity: opacity = value
            }
        }
    }

    var isEmpty: Bool { VisualMotionChannel.allCases.allSatisfy { self[$0]?.isEmpty != false } }

    func value(at time: Double, fallback: VisualMotionValue) -> VisualMotionValue {
        let sample = MotionPoint.position(position, at: time, fallback: fallback.position)
        let p = CGPoint(x:sample.x.isFinite ? sample.x : fallback.position.x,y:sample.y.isFinite ? sample.y : fallback.position.y)
        func scalar(_ points: [MotionPoint]?, _ value: Double) -> Double {
            let sample = MotionPoint.position(points, at: time, fallback: CGPoint(x:value,y:0)).x
            return sample.isFinite ? sample : value
        }
        return VisualMotionValue(position:p, scale:scalar(scale,fallback.scale),
                                 rotation:scalar(rotation,fallback.rotation), opacity:scalar(opacity,fallback.opacity))
    }

    func times(in range: ClosedRange<Double>) -> [Double] {
        let sorted = VisualMotionChannel.allCases.flatMap { self[$0] ?? [] }.map(\.time)
            .filter { $0.isFinite && range.contains($0) }.sorted()
        return sorted.reduce(into: [Double]()) { result, time in
            if result.last.map({ abs($0-time) > 0.000001 }) ?? true { result.append(time) }
        }
    }

    mutating func set(_ channel: VisualMotionChannel, time: Double, point: CGPoint, anchor: Double, initial: CGPoint) {
        guard time.isFinite, point.x.isFinite, point.y.isFinite else { return }
        var points = self[channel] ?? []
        // 빈 채널에서 중간에 첫 값을 바꾸면 앞부분의 기존 상태를 보존합니다.
        if points.isEmpty, abs(time-anchor) > 0.000001 {
            points.append(MotionPoint(time:anchor,x:initial.x,y:initial.y))
        }
        let previous = points.first { abs($0.time-time) < 0.000001 }
        points.removeAll { abs($0.time-time) < 0.000001 }
        points.append(MotionPoint(time:time,x:point.x,y:point.y,easing:previous?.easing ?? "linear"))
        self[channel] = points
    }

    mutating func add(at time: Double, value: VisualMotionValue, anchor: Double, fallback: VisualMotionValue) {
        set(.position,time:time,point:value.position,anchor:anchor,initial:fallback.position)
        set(.scale,time:time,point:CGPoint(x:value.scale,y:0),anchor:anchor,initial:CGPoint(x:fallback.scale,y:0))
        set(.rotation,time:time,point:CGPoint(x:value.rotation,y:0),anchor:anchor,initial:CGPoint(x:fallback.rotation,y:0))
        set(.opacity,time:time,point:CGPoint(x:value.opacity,y:0),anchor:anchor,initial:CGPoint(x:fallback.opacity,y:0))
    }

    mutating func remove(at time: Double) {
        for channel in VisualMotionChannel.allCases { self[channel] = self[channel]?.filter { abs($0.time-time) > 0.000001 } }
    }

    // 같은 시각의 채널만 옮깁니다. 다른 키와 충돌하면 원래 데이터를 유지합니다.
    @discardableResult
    mutating func move(from: Double, to: Double, in range: ClosedRange<Double>) -> Bool {
        guard range.contains(to), !times(in:range).contains(where:{ abs($0-to) < 0.000001 && abs($0-from) > 0.000001 }) else { return false }
        for channel in VisualMotionChannel.allCases {
            self[channel] = self[channel]?.map { point in
                var p = point
                if abs(p.time-from) < 0.000001 { p.time = to }
                return p
            }
        }
        return true
    }

    mutating func setEasing(_ easing: String, at time: Double) {
        for channel in VisualMotionChannel.allCases {
            guard let points = self[channel] else { continue }
            self[channel] = points.map { point in
                var value = point
                if abs(value.time-time) < 0.000001 { value.easing = easing }
                return value
            }
        }
    }

    mutating func replacePan(start: Double, end: Double, first: VisualMotionValue, last: VisualMotionValue, in range: ClosedRange<Double>) {
        guard end > start, range.contains(start), range.contains(end) else { return }
        for channel in [VisualMotionChannel.position,.scale] {
            let a = channel == .position ? first.position : CGPoint(x:first.scale,y:0)
            let b = channel == .position ? last.position : CGPoint(x:last.scale,y:0)
            var points = (self[channel] ?? []).filter { !range.contains($0.time) }
            // 지정 범위 바깥쪽은 A/B 프레임을 유지합니다.
            if start > range.lowerBound { points.append(MotionPoint(time:range.lowerBound,x:a.x,y:a.y,easing:"hold")) }
            points.append(MotionPoint(time:start,x:a.x,y:a.y,easing:"easeInOut"))
            points.append(MotionPoint(time:end,x:b.x,y:b.y,easing:"hold"))
            if end < range.upperBound { points.append(MotionPoint(time:range.upperBound,x:b.x,y:b.y)) }
            self[channel] = points
        }
    }
}

struct VisualPanRange: Codable, Equatable {
    var start: Double
    var end: Double
}

enum VisualMotionTarget: Equatable {
    case main(UUID), pip(UUID), overlay(UUID)
}

// 일반 키프레임으로 저장되는 빠른 팬 앤 줌 프리셋입니다.
enum VisualMotionPreset: String, CaseIterable {
    case zoomIn, zoomOut, panLeft, panRight

    var title: String {
        switch self {
        case .zoomIn: return "서서히 확대"
        case .zoomOut: return "서서히 축소"
        case .panLeft: return "왼쪽으로 이동"
        case .panRight: return "오른쪽으로 이동"
        }
    }

    var icon: String {
        switch self {
        case .zoomIn: return "plus.magnifyingglass"
        case .zoomOut: return "minus.magnifyingglass"
        case .panLeft: return "arrow.left"
        case .panRight: return "arrow.right"
        }
    }

    var endpoints: (VisualMotionValue, VisualMotionValue) {
        var first = VisualMotionValue(), last = VisualMotionValue()
        switch self {
        case .zoomIn: last.scale = 1.8
        case .zoomOut: first.scale = 1.8
        case .panLeft:
            first.scale = 1.5; last.scale = 1.5
            first.position.x = 0.75; last.position.x = 0.25
        case .panRight:
            first.scale = 1.5; last.scale = 1.5
            first.position.x = 0.25; last.position.x = 0.75
        }
        return (first,last)
    }
}

struct VisualMotionDraft: Equatable {
    let target: VisualMotionTarget
    let label: String
    let timelineStart: Double
    let duration: Double
    let origin: Double
    let rate: Double
    let fallback: VisualMotionValue
    let original: VisualMotionTracks
    var tracks: VisualMotionTracks
    let originalPan: VisualPanRange?
    var panRange: VisualPanRange?

    init(target: VisualMotionTarget,label: String,timelineStart: Double,duration: Double,
         origin: Double,rate: Double,fallback: VisualMotionValue,tracks: VisualMotionTracks,panRange: VisualPanRange? = nil) {
        self.target = target; self.label = label; self.timelineStart = timelineStart
        self.duration = duration; self.origin = origin; self.rate = rate
        self.fallback = fallback; self.original = tracks; self.tracks = tracks
        self.originalPan = panRange; self.panRange = panRange
    }
    var storageRange: ClosedRange<Double> { origin...max(origin,origin+duration*rate) }
    var timelineRange: ClosedRange<Double> { timelineStart...max(timelineStart,timelineStart+duration) }
    func storageTime(_ global: Double) -> Double {
        origin+min(duration,max(0,global-timelineStart))*rate
    }
    func globalTime(_ storage: Double) -> Double { timelineStart+(storage-origin)/rate }
    var times: [Double] { tracks.times(in:storageRange) }
    func value(at global: Double) -> VisualMotionValue { tracks.value(at:storageTime(global),fallback:fallback) }

    func contains(_ global: Double) -> Bool {
        global.isFinite && global >= timelineRange.lowerBound-0.000001 &&
            global <= timelineRange.upperBound+0.000001
    }

    // 키는 프로젝트 시간으로 반 프레임 이내에서만 선택합니다. 범위 밖의 커서는 끝점과 혼동하지 않습니다.
    func key(at global: Double) -> Double? {
        guard contains(global) else { return nil }
        let time = storageTime(global)
        return times.min(by:{abs($0-time)<abs($1-time)}).flatMap {
            abs($0-time)<0.5/30*rate ? $0 : nil
        }
    }

    // 미리보기 옆 버튼은 현재 시간에만 추가/삭제합니다. 다른 시점이나 채널은 변경하지 않습니다.
    @discardableResult
    mutating func toggleKey(at global: Double) -> Double? {
        guard contains(global) else { return nil }
        panRange = nil
        if let existing = key(at:global) {
            tracks.remove(at:existing)
            return nil
        }
        let time = storageTime(global)
        let pose = value(at:global)
        tracks.add(at:time,value:pose,anchor:time,fallback:pose)
        return time
    }

    var hasChanges: Bool { tracks != original || panRange != originalPan }

    var hasPositionScaleKeys: Bool {
        [VisualMotionChannel.position,.scale].contains { channel in
            tracks[channel]?.contains(where: { storageRange.contains($0.time) }) == true
        }
    }

    // 선택한 유효 구간의 위치/크기만 교체하고 회전·투명도 및 잘려 보이지 않는 키는 유지합니다.
    @discardableResult
    mutating func applyPreset(_ preset: VisualMotionPreset) -> Bool {
        guard case .main = target, duration > 0.02, rate.isFinite, rate > 0 else { return false }
        let (first,last) = preset.endpoints
        let range = storageRange
        tracks.replacePan(start:range.lowerBound,end:range.upperBound,first:first,last:last,in:range)
        panRange = nil
        return true
    }

    func applying(to project: EditProject) -> EditProject {
        guard hasChanges else { return project }
        var result = project
        switch target {
        case .main(let id):
            if let i = result.clips.firstIndex(where:{$0.id == id}) {
                result.clips[i].mainMotion = tracks.isEmpty ? nil : tracks
                result.clips[i].mainPanRange = tracks.isEmpty ? nil : panRange
            }
        case .pip(let id):
            if let i = result.videoLayers?.firstIndex(where:{$0.id == id}) {
                result.videoLayers?[i].visualTracks = tracks
            }
        case .overlay(let id):
            var items = result.canvasOverlays
            if let i = items.firstIndex(where:{$0.id == id}) {
                items[i].visualTracks = tracks; result.overlays = items
            }
        }
        return result
    }
}

extension EditClip {
    // 메인 영상은 정적 캔버스 배치 이후 모션을 적용합니다. 트림/속도/분할 후에도
    // 같은 원본 프레임에 같은 키가 대응하도록 편집 시간을 원본 시간으로 변환합니다.
    func visualMotion(at localTime: Double) -> VisualMotionValue {
        let time = start + min(duration,max(0,localTime)) * min(10, max(0.25, speed))
        return mainMotion?.value(at: time, fallback: VisualMotionValue()) ?? VisualMotionValue()
    }
}

extension VideoLayer {
    var visualTracks: VisualMotionTracks {
        get { VisualMotionTracks(position:motion,scale:scaleMotion,rotation:rotationMotion,opacity:opacityMotion) }
        set { motion = newValue.position; scaleMotion = newValue.scale; rotationMotion = newValue.rotation; opacityMotion = newValue.opacity }
    }
}
extension CanvasOverlay {
    var visualTracks: VisualMotionTracks {
        get { VisualMotionTracks(position:motion,scale:scaleMotion,rotation:rotationMotion,opacity:opacityMotion) }
        set { motion = newValue.position; scaleMotion = newValue.scale; rotationMotion = newValue.rotation; opacityMotion = newValue.opacity }
    }
}

// 메인 영상의 변형은 영상 프레임 좌표에 적용합니다. SwiftUI는 y가 아래로,
// Core Image는 y가 위로 증가하므로 여기서 한 번만 방향을 바꿉니다.
enum MainVisualMotion {
    static func transform(_ value: VisualMotionValue, in bounds: CGRect) -> CGAffineTransform {
        let scale = value.scale.isFinite ? min(4,max(0.25,value.scale)) : 1
        let x = value.position.x.isFinite ? min(2,max(-1,value.position.x)) : 0.5
        let y = value.position.y.isFinite ? min(2,max(-1,value.position.y)) : 0.5
        let rotation = value.rotation.isFinite ? value.rotation.truncatingRemainder(dividingBy:360) : 0
        return CGAffineTransform(translationX:-bounds.midX,y:-bounds.midY)
            .concatenating(CGAffineTransform(scaleX:scale,y:scale))
            .concatenating(CGAffineTransform(rotationAngle:-rotation * .pi/180))
            .concatenating(CGAffineTransform(translationX:bounds.midX+(x-0.5)*bounds.width,
                                             y:bounds.midY-(y-0.5)*bounds.height))
    }

    static func panPosition(_ point: CGPoint, scale: Double) -> CGPoint {
        let edge = min(1.5,max(0,(scale-1)/2))
        return CGPoint(x:min(0.5+edge,max(0.5-edge,point.x)),y:min(0.5+edge,max(0.5-edge,point.y)))
    }
}

struct MotionPoint: Codable, Equatable {
    var time: Double
    var x: Double
    var y: Double
    // 이 지점에서 다음 키프레임으로 이동할 때 적용합니다.
    var easing: String? = nil

    static func position(_ points: [MotionPoint]?, at time: Double, fallback: CGPoint) -> CGPoint {
        guard let points, let first = points.first, let last = points.last else { return fallback }
        if time <= first.time { return CGPoint(x: first.x, y: first.y) }
        for (a, b) in zip(points, points.dropFirst()) where time <= b.time {
            if time == b.time { return CGPoint(x:b.x,y:b.y) }
            let raw = min(1, max(0, (time - a.time) / max(0.00001, b.time - a.time)))
            let t: Double
            switch a.easing {
            case "easeIn": t = raw * raw
            case "easeOut": t = 1 - (1 - raw) * (1 - raw)
            case "easeInOut": t = raw * raw * (3 - 2 * raw)
            case "hold": t = 0
            default: t = raw
            }
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        return CGPoint(x: last.x, y: last.y)
    }

    // 자동 키가 꺼진 일반 편집은 경로를 평행 이동하고 키의 시간·곡선을 보존합니다.
    static func offsetting(_ points: [MotionPoint]?, at time: Double, to value: CGPoint,
                           fallback: CGPoint, xRange: ClosedRange<Double>? = nil,
                           yRange: ClosedRange<Double>? = nil) -> [MotionPoint]? {
        guard let points, !points.isEmpty, value.x.isFinite, value.y.isFinite else { return points }
        let current = position(points,at:time,fallback:fallback)
        let dx = Double(value.x-current.x), dy = Double(value.y-current.y)
        func bounded(_ x: Double, _ range: ClosedRange<Double>?) -> Double {
            guard let range else { return x }
            return min(range.upperBound,max(range.lowerBound,x))
        }
        return points.map { point in
            var updated = point
            updated.x = bounded(point.x+dx,xRange)
            updated.y = bounded(point.y+dy,yRange)
            return updated
        }
    }

    static func setting(_ points: [MotionPoint]?, time: Double, position: CGPoint) -> [MotionPoint] {
        let existing = (points ?? []).first { abs($0.time - time) <= 1.0 / 60 }
        var result = (points ?? []).filter { abs($0.time - time) > 1.0 / 60 }
        result.append(MotionPoint(time: time, x: position.x, y: position.y, easing: existing?.easing))
        return result.sorted { $0.time < $1.time }
    }

    // PIP의 키프레임은 레이어 시작을 기준으로 하므로 자른 뒤 0부터 다시 배치합니다.
    static func slice(_ points: [MotionPoint]?, from start: Double, to end: Double) -> [MotionPoint]? {
        guard let points, !points.isEmpty, end > start else { return points }
        let first = position(points, at: start, fallback: .zero)
        let last = position(points, at: end, fallback: first)
        var result = [MotionPoint(time: 0, x: first.x, y: first.y)]
        result += points.filter { $0.time > start && $0.time < end }
            .map { MotionPoint(time: $0.time - start, x: $0.x, y: $0.y, easing: $0.easing) }
        result.append(MotionPoint(time: end - start, x: last.x, y: last.y))
        return result
    }
}

// 타임라인 이동 시 길이는 유지하고 프로젝트 범위를 벗어나지 않습니다.
// 합성 결과가 달라질 수 있는 경계는 미리보기에서도 보존합니다.
enum PreviewClipOptimizer {
    static func coalesced(_ clips: [EditClip]) -> [EditClip] {
        clips.reduce(into: []) { result, clip in
            if let previous = result.last,
               !(result.count > 1 && result[result.count - 2].transitionOut != nil && result[result.count - 2].transitionTarget == previous.id),
               previous.fileName == clip.fileName,
               previous.end == clip.start,
               previous.speed == clip.speed,
               previous.transitionOut == nil, clip.transitionOut == nil,
               previous.visualEffect == nil, clip.visualEffect == nil,
               previous.mainMotion?.isEmpty != false, clip.mainMotion?.isEmpty != false,
               previous.additionalEffects?.isEmpty != false, clip.additionalEffects?.isEmpty != false,
               previous.backdrop == clip.backdrop, previous.alignment == clip.alignment,
               previous.rotationDegrees == clip.rotationDegrees, previous.mirrored == clip.mirrored, previous.crop == clip.crop,
               previous.advancedMask == clip.advancedMask, previous.advancedChroma == clip.advancedChroma,
               previous.automaticCutout == clip.automaticCutout,
               previous.canvasScale == clip.canvasScale, previous.canvasFill == clip.canvasFill, previous.canvasX == clip.canvasX,
               previous.canvasY == clip.canvasY, previous.canvasCenterX == clip.canvasCenterX,
               previous.canvasCenterY == clip.canvasCenterY, previous.backgroundFile == clip.backgroundFile,
               previous.originalAudioSettings == nil, clip.originalAudioSettings == nil,
               (previous.originalAudioDetached == true) == (clip.originalAudioDetached == true),
               previous.volume == clip.volume, previous.tintFilter == clip.tintFilter, previous.filterIntensity == clip.filterIntensity,
               previous.lutFile == clip.lutFile, previous.lutIntensity == clip.lutIntensity, previous.rgbCurves == clip.rgbCurves, previous.hslAdjustments == clip.hslAdjustments,
               previous.brightness == clip.brightness, previous.contrast == clip.contrast, previous.saturation == clip.saturation,
               previous.exposure == clip.exposure, previous.warmth == clip.warmth, previous.hue == clip.hue,
               previous.sharpness == clip.sharpness, previous.vignetteAmount == clip.vignetteAmount,
               previous.highlights == clip.highlights, previous.shadows == clip.shadows, previous.advancedColor == clip.advancedColor,
               previous.fadeIn != true, clip.fadeIn != true {
                result[result.count - 1].end = clip.end
            } else {
                result.append(clip)
            }
        }
    }
}

enum TimelineMath {
    // 클립의 양쪽 경계를 같은 시간만큼 이동하고, 같은 행의 인접 클립 또는 프로젝트 끝을 넘지 않습니다.
    static func movedRange(start: Double, end: Double, delta: Double, within bounds: ClosedRange<Double>) -> ClosedRange<Double> {
        guard start.isFinite, end.isFinite, end >= start else { return bounds }
        guard delta.isFinite, bounds.lowerBound.isFinite, bounds.upperBound.isFinite else { return start...end }
        let length = end - start
        let room = bounds.upperBound - bounds.lowerBound
        guard length <= room + 0.000001 else { return start...end }
        let lastStart = max(bounds.lowerBound, bounds.upperBound - length)
        let moved = max(bounds.lowerBound, min(lastStart, start + delta))
        return moved...(moved + length)
    }

    static func moved(start: Double, length: Double, delta: Double, duration: Double) -> Double {
        min(max(0, duration - max(0, length)), max(0, start + delta))
    }
    static func trimmed(start: Double, end: Double, delta: Double, leading: Bool, duration: Double) -> ClosedRange<Double> {
        let low = min(max(0, start), max(0, duration))
        let high = min(max(low, end), max(0, duration))
        let gap = min(0.1, high - low)
        if leading { return min(high - gap, max(0, low + delta))...high }
        return low...max(low + gap, min(duration, high + delta))
    }
}

// 정규화 좌표(0...1)의 중앙을 미리보기 화면 포인트 기준으로 스냅합니다.
// 진입/이탈 문턱을 다르게 두어 중앙 근처에서 가이드가 깜빡이지 않게 합니다.
enum CanvasCenterSnap {
    struct Axes: Equatable {
        var x = false
        var y = false
    }
    struct Result: Equatable {
        var point: CGPoint
        var axes: Axes
    }

    static func resolve(raw: CGPoint, canvas: CGSize, inset: CGPoint = .zero,
                        previous: Axes = Axes(), enter: CGFloat = 8, release: CGFloat = 15) -> Result {
        func axis(_ value: CGFloat, dimension: CGFloat, margin: CGFloat, latched: Bool) -> (CGFloat, Bool) {
            guard value.isFinite, dimension.isFinite, dimension > 0 else { return (0.5, false) }
            let safeInset = min(0.5, max(0, margin.isFinite ? margin : 0))
            let threshold = latched ? release : enter
            if abs(value - 0.5) * dimension <= threshold { return (0.5, true) }
            return (min(1 - safeInset, max(safeInset, value)), false)
        }
        let x = axis(raw.x, dimension: canvas.width, margin: inset.x, latched: previous.x)
        let y = axis(raw.y, dimension: canvas.height, margin: inset.y, latched: previous.y)
        return Result(point: CGPoint(x: x.0, y: y.0), axes: Axes(x: x.1, y: y.1))
    }
}

// 메인 영상(V1)은 이 목록에 포함하지 않습니다. 삭제된 ID는 무시하고 새 트랙은 끝에 추가합니다.
enum TimelineTrackOrder {
    static func resolved(stored: [String]?, available: [String]) -> [String] {
        let valid = Set(available)
        var seen = Set<String>()
        return ((stored ?? []) + available).filter { valid.contains($0) && seen.insert($0).inserted }
    }

    // 연결 해제로 행 ID가 변경되어도 기존 표시 순서를 기준으로 같은 위치를 유지합니다.
    // 다른 연결 클립이 남아 있으면 새 독립 행만 바로 아래에 삽입합니다.
    static func detaching(_ detachedID: String, from originalID: String,
                          keepingOriginal: Bool, in order: [String]) -> [String] {
        guard detachedID != originalID else { return order }
        var result = order.filter { $0 != detachedID }
        guard let index = result.firstIndex(of: originalID) else {
            return result + [detachedID]
        }
        if keepingOriginal {
            result.insert(detachedID, at: index + 1)
        } else {
            result[index] = detachedID
        }
        return result
    }

    // 이미 연결된 원본 행이 있으면 그대로 유지합니다. 없다면 분리된 행 자리에서 되살립니다.
    // 다른 행의 상대적인 위아래 순서를 변경하지 않습니다.
    static func reconnecting(_ detachedID: String, to originalID: String, in order: [String]) -> [String] {
        guard detachedID != originalID else { return order }
        if order.contains(originalID) { return order.filter { $0 != detachedID } }
        if order.contains(detachedID) { return order.map { $0 == detachedID ? originalID : $0 } }
        return [originalID] + order
    }

    static func moving(_ id: String, to destination: Int, in order: [String]) -> [String] {
        guard let source = order.firstIndex(of: id) else { return order }
        let target = min(order.count - 1, max(0, destination))
        guard source != target else { return order }
        var result = order
        result.remove(at: source)
        result.insert(id, at: target)
        return result
    }

    // 높이가 다른 행 사이에서도 화면상의 실제 행 중심을 기준으로 순서를 이동합니다.
    static func targetIndex(start: Int, translation: CGFloat, rowPitches: [CGFloat]) -> Int {
        guard !rowPitches.isEmpty else { return 0 }
        let safeStart = min(rowPitches.count - 1, max(0, start))
        guard translation.isFinite, rowPitches.allSatisfy({ $0.isFinite && $0 > 0 }) else { return safeStart }
        var cursor: CGFloat = 0
        let centers = rowPitches.map { pitch -> CGFloat in
            let center = cursor + pitch / 2
            cursor += pitch
            return center
        }
        let target = centers[safeStart] + translation
        return centers.indices.min(by: { abs(centers[$0] - target) < abs(centers[$1] - target) }) ?? safeStart
    }

    static func targetIndex(start: Int, translation: CGFloat, rowPitch: CGFloat, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let safeStart = min(count - 1, max(0, start))
        guard translation.isFinite, rowPitch.isFinite, rowPitch > 0 else { return safeStart }
        let proposed = CGFloat(safeStart) + (translation / rowPitch).rounded()
        return Int(min(CGFloat(count - 1), max(0, proposed)))
    }
}


// 음원 이름과 생성 번호를 한 곳에서 관리하여 기존 파일명 및 즐겨찾기 ID를 유지합니다.
struct AudioCatalogEntry: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable { case music, effect }
    let kind: Kind
    let index: Int
    let title: String
    let category: String

    var id: String { kind == .music ? "music-\(index)" : "sfx-\(title)" }
    var fileName: String { kind == .music ? "frame_bgm_v2_\(index).caf" : "frame_sfx_\(index).caf" }
    var bpm: Double? {
        guard kind == .music else { return nil }
        return [90.0, 104, 120, 76, 110, 128, 96, 84, 116, 100, 140, 72][index % 12] + Double(index / 12) * 2
    }
    var duration: Double {
        if let bpm { return 32 * 60 / bpm }
        return index < 8 ? [0.16,0.8,0.05,0.55,0.45,0.32,0.65,0.42][index] : 0.12 + Double(index % 6) * 0.08
    }
    func matches(_ search: String) -> Bool {
        let fields = [title, category, kind == .music ? "음악 music BGM" : "효과음 sound sfx"]
        return search.split(whereSeparator: { $0.isWhitespace }).allSatisfy { term in
            fields.contains { $0.localizedCaseInsensitiveContains(String(term)) }
        }
    }
}

enum AudioCatalog {
    private static let fullMusicCategories: [(String, [String])] =
        [("밝은", ["햇살 산책", "가벼운 발걸음", "반짝이는 하루", "맑은 아침", "행복한 순간"]),
         ("편안한", ["작은 카페", "느린 구름", "고요한 밤", "따뜻한 오후", "포근한 휴식"]),
         ("활기찬", ["오늘의 순간", "도시의 오후", "신나는 여행", "달려가는 길", "에너지 업"]),
         ("감성적인", ["우리의 기록", "별빛 아래", "그날의 기억", "저녁 노을", "마음의 편지"]),
         ("여행", ["새로운 길", "바다로", "기차 창밖", "낯선 거리", "여행의 시작"]),
         ("브이로그", ["일상의 한 장면", "주말 기록", "나의 하루", "소소한 이야기", "오늘의 장면"]),
         ("로맨틱", ["두 사람", "설레는 오후", "첫 만남", "너와 함께", "사랑의 순간"]),
         ("집중", ["차분한 생각", "작은 작업실", "깊은 몰입", "새벽 공부", "고요한 책상"]),
         ("신나는", ["댄스 타임", "반짝이는 밤", "즐거운 축제", "리듬을 따라", "기분 좋은 출발"]),
         ("몽환적인", ["꿈의 조각", "달빛 여행", "푸른 새벽", "별들의 춤", "구름 너머"])]

    private static let fullSoundCategories: [(String, [String])] =
        [("기본", ["팝","차임","클릭","스윕","띵","통통","알림","카운트"]),
         ("클릭", ["버튼 톡", "메뉴 선택", "토글 켜기", "토글 끄기", "확인 클릭"]),
         ("종소리", ["맑은 종", "작은 종", "유리 종", "반짝 차임", "두 번 울림"]),
         ("전환", ["빠른 이동", "부드러운 이동", "상승 바람", "하강 바람", "짧은 스침"]),
         ("팝", ["통통 공", "가벼운 팝", "거품 팝", "높은 팝", "낮은 팝"]),
         ("알림", ["새 알림", "메시지", "주의 알림", "도착 알림", "완료 알림"]),
         ("게임", ["게임 시작", "점수 획득", "성공", "실패", "레벨 상승"]),
         ("긴장", ["심장 박동", "긴장 신호", "낮은 울림", "미스터리", "서스펜스"]),
         ("축하", ["밝은 축하", "축포", "기쁨", "반짝임", "환호 신호"]),
         ("카운트", ["카운트 하나", "카운트 둘", "카운트 셋", "준비", "출발"]),
         ("전자음", ["로봇 신호", "디지털 펄스", "전자음", "레이저", "우주 신호"])]


    private static func entries(_ categories: [(String, [String])], kind: AudioCatalogEntry.Kind) -> [AudioCatalogEntry] {
        categories.flatMap { category, titles in titles.map { ($0, category) } }.enumerated().map { index, value in
            AudioCatalogEntry(kind: kind, index: index, title: value.0, category: value.1)
        }
    }
    static let music = entries(fullMusicCategories, kind: .music)
    static let effects = entries(fullSoundCategories, kind: .effect)
    static let all = music + effects

    // 합성 음원의 원본 번호를 재할당하지 않습니다. Lite에서는 탐색 목록만 줄입니다.
    #if JG_LITE_RESOURCES
    static let libraryMusic = music.filter { [0, 5, 10, 15, 20].contains($0.index) }
    static let libraryEffects = effects.filter { [0, 1, 2, 3, 8, 13, 18, 23, 28, 33].contains($0.index) }
    #else
    static let libraryMusic = music
    static let libraryEffects = effects
    #endif
    private static let libraryEntries = libraryMusic + libraryEffects

    private static func visibleCategories(_ categories: [(String, [String])], entries: [AudioCatalogEntry]) -> [(String, [String])] {
        categories.compactMap { category, _ in
            let titles = entries.filter { $0.category == category }.map(\.title)
            return titles.isEmpty ? nil : (category, titles)
        }
    }
    static let musicCategories = visibleCategories(fullMusicCategories, entries: libraryMusic)
    static let soundCategories = visibleCategories(fullSoundCategories, entries: libraryEffects)

    static func filtered(kind: AudioCatalogEntry.Kind?, category: String, search: String, ids: [String]? = nil) -> [AudioCatalogEntry] {
        let source = ids.map { ordered -> [AudioCatalogEntry] in
            var seen = Set<String>()
            return ordered.filter { seen.insert($0).inserted }.compactMap { id in libraryEntries.first { $0.id == id } }
        } ?? libraryEntries
        return source.filter { (kind == nil || $0.kind == kind) && (category == "전체" || $0.category == category) && $0.matches(search) }
    }
}

// 미리보기와 파형 표시에서 사용할 원본 오디오 및 프로젝트 구간의 대응입니다.
struct AudioEditorRange: Equatable {
    let start: Double
    let duration: Double
    let sourceStart: Double
    let sourceLength: Double
    var end: Double { start + duration }

    static func make(cue: AudioCue, sourceEnd: Double?, sourceBeginning: Double = 0, projectDuration: Double) -> AudioEditorRange? {
        guard cue.start.isFinite, cue.start >= 0, cue.sourceStart.isFinite, cue.sourceStart >= 0,
              cue.speed.isFinite, cue.speed > 0, sourceBeginning.isFinite, sourceEnd?.isFinite != false,
              cue.length?.isFinite != false, projectDuration.isFinite, projectDuration > 0 else { return nil }
        let rate = cue.speed
        let from = max(sourceBeginning, cue.sourceStart)
        let delay = max(0, from - cue.sourceStart) / rate
        let start = max(0, cue.start + delay)
        let available = sourceEnd.map { max(0, $0 - from) } ?? cue.length.map { max(0, $0 - (from - cue.sourceStart)) } ?? 0
        let requested = cue.length.map { max(0, $0 - (from - cue.sourceStart)) } ?? available
        let length = min(min(available, requested), max(0, projectDuration - start) * rate)
        guard start.isFinite, length.isFinite, length > 0 else { return nil }
        return AudioEditorRange(start: start, duration: length / rate, sourceStart: from, sourceLength: length)
    }

    func fraction(at time: Double) -> Double {
        guard duration > 0, time.isFinite else { return 0 }
        return min(1, max(0, (time - start) / duration))
    }

    func time(at fraction: Double) -> Double {
        start + duration * min(1, max(0, fraction.isFinite ? fraction : 0))
    }
}


// 같은 오디오 트랙 내 클립의 실제 재생 범위입니다. 다른 트랙과의 혼합은 허용합니다.
struct AudioLaneSpan: Equatable {
    let id: UUID
    let laneID: UUID
    let start: Double
    let end: Double
}

enum AudioLaneLayout {
    static let tolerance = 0.000001

    // 이동/트림은 현재 클립 양쪽의 인접한 클립 사이에서만 허용합니다.
    static func bounds(for clip: AudioLaneSpan, in spans: [AudioLaneSpan], duration: Double) -> ClosedRange<Double>? {
        var lower = 0.0
        var upper = duration
        for other in spans where other.laneID == clip.laneID && other.id != clip.id {
            if other.end <= clip.start + tolerance {
                lower = max(lower, other.end)
            } else if other.start >= clip.end - tolerance {
                upper = min(upper, other.start)
            } else {
                // 기존 프로젝트의 겹침을 자동으로 수정하거나 삭제하지 않습니다.
                return nil
            }
        }
        guard lower <= upper, lower <= clip.start + tolerance, upper >= clip.end - tolerance else { return nil }
        return lower...upper
    }

    // 선택한 클립 뒤에서 전체 길이가 들어가는 첫 빈 구간을 찾습니다.
    static func firstFreeStart(after time: Double, length: Double, laneID: UUID,
                               in spans: [AudioLaneSpan], duration: Double) -> Double? {
        guard length.isFinite, length > 0, time.isFinite, duration.isFinite else { return nil }
        var candidate = max(0, time)
        for other in spans.filter({ $0.laneID == laneID }).sorted(by: { $0.start < $1.start }) {
            if other.end <= candidate { continue }
            if candidate + length <= other.start + tolerance { break }
            candidate = max(candidate, other.end)
        }
        return candidate + length <= duration + tolerance ? candidate : nil
    }
}


// 속도 설정을 열었을 때의 소스 구간과 재생 길이를 완료할 때까지 유지합니다.
struct AudioSpeedDraft: Equatable {
    let cueID: UUID
    let originalRate: Double
    let originalRange: AudioEditorRange
    private(set) var rate: Double

    init(cue: AudioCue, range: AudioEditorRange) {
        cueID = cue.id
        originalRate = cue.speed
        originalRange = range
        rate = min(2, max(0.25, cue.speed))
    }

    var originalDuration: Double { originalRange.duration }
    var proposedDuration: Double { originalRange.sourceLength / rate }
    var hasChanges: Bool { abs(rate - originalRate) > 0.000001 }

    mutating func selectRate(_ value: Double) {
        guard value.isFinite else { return }
        rate = min(2, max(0.25, value))
    }

    func fits(maximumDuration: Double) -> Bool {
        !hasChanges || proposedDuration <= maximumDuration + AudioLaneLayout.tolerance
    }

    func matches(cue: AudioCue, range: AudioEditorRange) -> Bool {
        cue.id == cueID && abs(cue.speed - originalRate) <= AudioLaneLayout.tolerance &&
        abs(range.start - originalRange.start) <= AudioLaneLayout.tolerance &&
        abs(range.sourceStart - originalRange.sourceStart) <= AudioLaneLayout.tolerance &&
        abs(range.sourceLength - originalRange.sourceLength) <= AudioLaneLayout.tolerance
    }
}


// 오디오 타임라인은 화면에 보이는 부분만 그립니다. 원본 구간 매핑은 전체 클립 기준입니다.
struct TimelineAudioSlice: Equatable {
    let x: CGFloat
    let width: CGFloat
    let startFraction: Double
    let endFraction: Double
    let showsStart: Bool
    let showsEnd: Bool

    static func make(start: Double, end: Double, center: Double, pixelsPerSecond: CGFloat, viewportWidth: CGFloat) -> TimelineAudioSlice? {
        guard start.isFinite, end.isFinite, center.isFinite, end > start,
              pixelsPerSecond.isFinite, pixelsPerSecond > 0, viewportWidth.isFinite, viewportWidth > 0 else { return nil }
        let origin = viewportWidth / 2 + CGFloat(start - center) * pixelsPerSecond
        let fullWidth = CGFloat(end - start) * pixelsPerSecond
        guard fullWidth.isFinite, fullWidth > 0, origin.isFinite else { return nil }
        let right = origin + fullWidth
        let leftVisible = max(0, origin)
        let rightVisible = min(viewportWidth, right)
        guard rightVisible > leftVisible else { return nil }
        return TimelineAudioSlice(x: leftVisible, width: rightVisible - leftVisible,
                                  startFraction: min(1, max(0, Double((leftVisible - origin) / fullWidth))),
                                  endFraction: min(1, max(0, Double((rightVisible - origin) / fullWidth))),
                                  showsStart: origin >= 0, showsEnd: right <= viewportWidth)
    }

    func fraction(at localX: CGFloat) -> Double {
        startFraction + (endFraction - startFraction) * Double(min(1, max(0, localX / width)))
    }

    // 렌더링과 터치 판정에 동일한 좌표를 사용합니다. 보이는 구간만 기준으로 계산합니다.
    func markerCenter(_ marker: TimelineAudioMarker, in size: CGSize) -> CGPoint {
        let span = max(Double.leastNonzeroMagnitude, endFraction - startFraction)
        let x = size.width * CGFloat((marker.fraction - startFraction) / span)
        let top: CGFloat = 4
        let bottom = max(top, size.height - 4)
        return CGPoint(x: min(max(0, size.width - 4), max(4, x)),
                       y: bottom - CGFloat(marker.value) * (bottom - top))
    }
}

struct TimelineAudioMarker: Equatable {
    let fraction: Double
    let value: Double
}

struct TimelineAudioAnnotations {
    let fadeInFraction: Double
    let fadeOutFraction: Double
    let keyframes: [TimelineAudioMarker]

    init(cue: AudioCue?, range: AudioEditorRange) {
        let fades = cue?.fadeDurations(for: range.duration) ?? (0, 0)
        fadeInFraction = range.duration > 0 ? fades.0 / range.duration : 0
        fadeOutFraction = range.duration > 0 ? fades.1 / range.duration : 0
        keyframes = (cue?.volumePoints ?? []).compactMap { point -> TimelineAudioMarker? in
            guard range.sourceLength > 0, point.sourceTime.isFinite, point.value.isFinite else { return nil }
            let fraction = (point.sourceTime - range.sourceStart) / range.sourceLength
            guard fraction >= -AudioLaneLayout.tolerance, fraction <= 1 + AudioLaneLayout.tolerance else { return nil }
            return TimelineAudioMarker(fraction: min(1, max(0, fraction)), value: min(1, max(0, point.value)))
        }.sorted { $0.fraction < $1.fraction }
    }

    // 표식 근처(9pt)만 명시적인 키프레임 선택으로 인정합니다.
    func keyframe(at location: CGPoint, in slice: TimelineAudioSlice, size: CGSize) -> TimelineAudioMarker? {
        guard slice.endFraction > slice.startFraction, size.width > 0, size.height > 0 else { return nil }
        func distanceSquared(_ marker: TimelineAudioMarker) -> CGFloat {
            let center = slice.markerCenter(marker, in: size)
            let dx = center.x - location.x, dy = center.y - location.y
            return dx * dx + dy * dy
        }
        return keyframes
            .filter { $0.fraction >= slice.startFraction && $0.fraction <= slice.endFraction }
            .filter { distanceSquared($0) <= 81 }
            .min { distanceSquared($0) < distanceSquared($1) }
    }

    func fadeLevel(at fraction: Double) -> Double {
        let position = min(1, max(0, fraction))
        let incoming = fadeInFraction > 0 ? min(1, position / fadeInFraction) : 1
        let outgoing = fadeOutFraction > 0 ? min(1, (1 - position) / fadeOutFraction) : 1
        return max(0, min(incoming, outgoing))
    }
}
