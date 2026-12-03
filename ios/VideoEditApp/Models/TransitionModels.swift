import Foundation
import CoreMedia
import AVFoundation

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
    static let categories = ["인기","최근 사용","전체","기본","이동","와이프","모양","줌·회전","효과","즐겨찾기"]
    static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    static let popular = ["dissolve","fade_black","slide_left","wipe_soft","zoom","blur","flash","iris_open","glitch","spin"]
    static func filtered(category: String, search: String, favorites: Set<String>, recent: [String] = []) -> [Entry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            return entries.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query) || $0.detail.localizedCaseInsensitiveContains(query) }
        }
        if category == "최근 사용" { return EditorRecentUsage.ordered(entries, ids: recent, id: \.id) }
        if category == "인기" { return popular.compactMap { byID[$0] } }
        if category == "전체" { return entries }
        if category == "즐겨찾기" { return entries.filter { favorites.contains($0.id) } }
        return entries.filter { $0.category == category }
    }
}

// 전환은 경계 전후의 영상 구간만 사용하며 프로젝트 길이와 오디오를 변경하지 않습니다.
// 타임라인 경계의 좌표와 버튼 충돌 판정은 표시 배율과 독립적으로 관리합니다.
// 시간축 좌표는 실제 클립 경계와 같고, 확대율이 낮을 때만 겹치는 터치 대상을 한 메뉴로 묶습니다.
struct TimelineMediaBoundary: Identifiable {
    let id: Int
    let leftID: UUID?
    let rightID: UUID?
    let x: CGFloat
    let hasTransition: Bool

    var isInterior: Bool { leftID != nil && rightID != nil }
    var title: String {
        if leftID == nil { return "맨 앞" }
        if rightID == nil { return "맨 끝" }
        return "영상 \(id) · \(id + 1) 사이"
    }

    struct Group: Identifiable {
        let x: CGFloat
        var boundaries: [TimelineMediaBoundary]
        var id: Int { boundaries[0].id }
    }

    static func groups(in clips: [EditClip], center: Double, width: CGFloat,
                       pixelsPerSecond: CGFloat) -> [Group] {
        guard !clips.isEmpty, center.isFinite, width.isFinite, width >= 40,
              pixelsPerSecond.isFinite, pixelsPerSecond > 0 else { return [] }
        var time = 0.0
        var groups: [Group] = []
        for index in 0...clips.count {
            let rawX = width / 2 + CGFloat(time - center) * pixelsPerSecond
            if rawX >= 0 && rawX <= width {
                let left = index > 0 ? clips[index - 1] : nil
                let right = index < clips.count ? clips[index] : nil
                let transition = left.flatMap { l in right.flatMap { r in TransitionTiming.raw(left: l, right: r) } } != nil
                let x = min(width - 20, max(20, rawX))
                let boundary = Self(id: index, leftID: left?.id, rightID: right?.id, x: rawX, hasTransition: transition)
                if let last = groups.last, x - last.x < 40 {
                    groups[groups.count - 1].boundaries.append(boundary)
                } else {
                    groups.append(Group(x: x, boundaries: [boundary]))
                }
            }
            if index < clips.count { time += clips[index].duration }
        }
        return groups
    }
}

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
