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
        .init("dissolve",AppString.dissolve.rawValue,AppString.scenesGentlyBlendTogether.rawValue,AppString.basic.rawValue,"circle.lefthalf.filled"),
        .init("fade_black",AppString.fadeToBlack.rawValue,AppString.transitionThroughBlack.rawValue,AppString.basic.rawValue,"circle.fill"),
        .init("fade_white",AppString.fadeToWhite.rawValue,AppString.transitionThroughWhite.rawValue,AppString.basic.rawValue,"circle"),
        .init("fade_gray",AppString.fadeToGray.rawValue,AppString.transitionThroughGray.rawValue,AppString.basic.rawValue,"circle.lefthalf.filled"),
        .init("flash",AppString.whiteFlash.rawValue,AppString.connectWithABriefBrightFlash.rawValue,AppString.basic.rawValue,"bolt.fill"),
        .init("soft_flash",AppString.softFlash.rawValue,AppString.softLightAndDissolve.rawValue,AppString.basic.rawValue,"sun.max"),
        .init("slide_left",AppString.slideLeft.rawValue,AppString.bothScenesMoveLeft.rawValue,AppString.move.rawValue,"arrow.left"),
        .init("slide_right",AppString.slideRight.rawValue,AppString.bothScenesMoveRight.rawValue,AppString.move.rawValue,"arrow.right"),
        .init("slide_up",AppString.slideUp.rawValue,AppString.bothScenesMoveUp.rawValue,AppString.move.rawValue,"arrow.up"),
        .init("slide_down",AppString.slideDown.rawValue,AppString.bothScenesMoveDown.rawValue,AppString.move.rawValue,"arrow.down"),
        .init("slide_diagonal",AppString.diagonalSlide.rawValue,AppString.connectBySlidingDiagonally.rawValue,AppString.move.rawValue,"arrow.up.left"),
        .init("cover_left",AppString.coverLeft.rawValue,AppString.newSceneCoversFromTheRight.rawValue,AppString.move.rawValue,"arrow.left.to.line"),
        .init("cover_right",AppString.coverRight.rawValue,AppString.newSceneCoversFromTheLeft.rawValue,AppString.move.rawValue,"arrow.right.to.line"),
        .init("cover_up",AppString.coverUp.rawValue,AppString.newSceneCoversFromBelow.rawValue,AppString.move.rawValue,"arrow.up.to.line"),
        .init("cover_down",AppString.coverDown.rawValue,AppString.newSceneCoversFromAbove.rawValue,AppString.move.rawValue,"arrow.down.to.line"),
        .init("reveal_left",AppString.revealLeft.rawValue,AppString.previousSceneDisappearsToTheLeft.rawValue,AppString.move.rawValue,"arrow.left"),
        .init("reveal_right",AppString.revealRight.rawValue,AppString.previousSceneDisappearsToTheRight.rawValue,AppString.move.rawValue,"arrow.right"),
        .init("reveal_up",AppString.revealUp.rawValue,AppString.previousSceneDisappearsUpwards.rawValue,AppString.move.rawValue,"arrow.up"),
        .init("reveal_down",AppString.revealDown.rawValue,AppString.previousSceneDisappearsDownwards.rawValue,AppString.move.rawValue,"arrow.down"),
        .init("wipe",AppString.wipeFromLeft.rawValue,AppString.replaceFromLeftToRight.rawValue,AppString.wipe.rawValue,"rectangle.lefthalf.inset.filled"),
        .init("wipe_right",AppString.wipeFromRight.rawValue,AppString.replaceFromRightToLeft.rawValue,AppString.wipe.rawValue,"rectangle.righthalf.inset.filled"),
        .init("wipe_up",AppString.wipeUp.rawValue,AppString.replaceFromBottomToTop.rawValue,AppString.wipe.rawValue,"rectangle.topthird.inset.filled"),
        .init("wipe_down",AppString.wipeDown.rawValue,AppString.replaceFromTopToBottom.rawValue,AppString.wipe.rawValue,"rectangle.bottomthird.inset.filled"),
        .init("wipe_soft",AppString.softWipe.rawValue,AppString.replaceWithASoftEdge.rawValue,AppString.wipe.rawValue,"drop.halffull"),
        .init("wipe_diagonal",AppString.diagonalWipe.rawValue,AppString.diagonalBoundaryMoves.rawValue,AppString.wipe.rawValue,"line.diagonal"),
        .init("split_horizontal",AppString.openHorizontally.rawValue,AppString.opensFromTheCenterHorizontally.rawValue,AppString.wipe.rawValue,"rectangle.split.2x1"),
        .init("split_vertical",AppString.openVertically.rawValue,AppString.opensFromTheCenterVertically.rawValue,AppString.wipe.rawValue,"rectangle.split.1x2"),
        .init("blinds_vertical",AppString.verticalBlinds.rawValue,AppString.replaceInVerticalStrips.rawValue,AppString.wipe.rawValue,"rectangle.split.3x1"),
        .init("blinds_horizontal",AppString.horizontalBlinds.rawValue,AppString.replaceInHorizontalStrips.rawValue,AppString.wipe.rawValue,"rectangle.split.1x2"),
        .init("checker",AppString.checkerboard.rawValue,AppString.replaceUsingAGridPattern.rawValue,AppString.wipe.rawValue,"square.grid.3x3"),
        .init("iris_open",AppString.irisOpen.rawValue,AppString.replaceAsACircleExpands.rawValue,AppString.shape.rawValue,"circle.dotted"),
        .init("iris_close",AppString.irisClose.rawValue,AppString.replaceAsACircleCloses.rawValue,AppString.shape.rawValue,"circle.inset.filled"),
        .init("diamond",AppString.diamond_f45ada.rawValue,AppString.replaceAsADiamondExpands.rawValue,AppString.shape.rawValue,"diamond"),
        .init("box_open",AppString.openRectangle.rawValue,AppString.centerRectangleExpands.rawValue,AppString.shape.rawValue,"square.dashed"),
        .init("zoom",AppString.zoomIn_195e42.rawValue,AppString.connectWhileZoomingInOnTheNewScene.rawValue,AppString.zoomRotate.rawValue,"arrow.up.left.and.arrow.down.right"),
        .init("zoom_out",AppString.zoomOut_8160cd.rawValue,AppString.connectWhileZoomingOutOnTheNewScene.rawValue,AppString.zoomRotate.rawValue,"arrow.down.right.and.arrow.up.left"),
        .init("zoom_cross",AppString.crossZoom.rawValue,AppString.theTwoScenesCrossInScale.rawValue,AppString.zoomRotate.rawValue,"plus.magnifyingglass"),
        .init("spin",AppString.clockwiseSpin.rawValue,AppString.transitionWithClockwiseRotation.rawValue,AppString.zoomRotate.rawValue,"arrow.clockwise"),
        .init("spin_reverse",AppString.counterclockwiseSpin.rawValue,AppString.transitionWithCounterclockwiseRotation.rawValue,AppString.zoomRotate.rawValue,"arrow.counterclockwise"),
        .init("spin_zoom",AppString.spinZoom.rawValue,AppString.zoomAndRotationTogether.rawValue,AppString.zoomRotate.rawValue,"arrow.triangle.2.circlepath"),
        .init("blur",AppString.blurDissolve.rawValue,AppString.fromBlurredToSharp.rawValue,AppString.effects.rawValue,"drop"),
        .init("motion_blur_x",AppString.horizontalMotionBlur.rawValue,AppString.horizontalSenseOfSpeed.rawValue,AppString.effects.rawValue,"wind"),
        .init("motion_blur_y",AppString.verticalMotionBlur.rawValue,AppString.verticalSenseOfSpeed.rawValue,AppString.effects.rawValue,"wind"),
        .init("pixel",AppString.pixelTransition.rawValue,AppString.pixelBlocksGrowThenShrink.rawValue,AppString.effects.rawValue,"square.grid.3x3"),
        .init("glitch",AppString.glitch.rawValue,AppString.colorChannelsAndScreenShake.rawValue,AppString.effects.rawValue,"waveform.path"),
        .init("shake",AppString.shake_a1bd65.rawValue,AppString.connectWithAShortShake.rawValue,AppString.effects.rawValue,"camera.metering.unknown"),
        .init("ripple",AppString.ripple.rawValue,AppString.rippleDistortionFromTheCenter.rawValue,AppString.effects.rawValue,"water.waves"),
        .init("film_burn",AppString.filmBurn.rawValue,AppString.warmFilmLightTransition.rawValue,AppString.effects.rawValue,"flame")
    ]
    static let categories = [AppString.popular.rawValue,AppString.recentlyUsed.rawValue,AppString.all.rawValue,AppString.basic.rawValue,AppString.move.rawValue,AppString.wipe.rawValue,AppString.shape.rawValue,AppString.zoomRotate.rawValue,AppString.effects.rawValue,AppString.favorites.rawValue]
    static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    static let popular = ["dissolve","fade_black","slide_left","wipe_soft","zoom","blur","flash","iris_open","glitch","spin"]
    static func filtered(category: String, search: String, favorites: Set<String>, recent: [String] = []) -> [Entry] {
        let category = FrameLocalization.canonicalKey(for: category)
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            return entries.filter { FrameLocalization.catalogMatches(query, fields: [$0.title, $0.id, $0.detail, $0.category]) }
        }
        if category == AppString.recentlyUsed.rawValue { return EditorRecentUsage.ordered(entries, ids: recent, id: \.id) }
        if category == AppString.popular.rawValue { return popular.compactMap { byID[$0] } }
        if category == AppString.all.rawValue { return entries }
        if category == AppString.favorites.rawValue { return entries.filter { favorites.contains($0.id) } }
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
        if leftID == nil { return AppString.atStart.rawValue }
        if rightID == nil { return AppString.atEnd.rawValue }
        return AppString.betweenVideosValueAndValue.format( Int64(id), Int64(id + 1))
    }

    struct Group: Identifiable {
        let x: CGFloat
        var boundaries: [TimelineMediaBoundary]
        var id: Int { boundaries[0].id }
    }

    static func groups(in clips: [EditClip], center: Double, width: CGFloat,
                       pixelsPerSecond: CGFloat, internalGroup: UUID? = nil) -> [Group] {
        guard !clips.isEmpty, center.isFinite, width.isFinite, width >= 40,
              pixelsPerSecond.isFinite, pixelsPerSecond > 0 else { return [] }
        var time = 0.0
        var groups: [Group] = []
        for index in 0...clips.count {
            let rawX = width / 2 + CGFloat(time - center) * pixelsPerSecond
            let left = index > 0 ? clips[index - 1] : nil
            let right = index < clips.count ? clips[index] : nil
            let sameGroup = left?.compoundGroupID != nil && left?.compoundGroupID == right?.compoundGroupID
            let visible = internalGroup.map { left?.compoundGroupID == $0 || right?.compoundGroupID == $0 } ?? !sameGroup
            if visible && rawX >= 0 && rawX <= width {
                let left = internalGroup == nil || left?.compoundGroupID == internalGroup ? left : nil
                let right = internalGroup == nil || right?.compoundGroupID == internalGroup ? right : nil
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
