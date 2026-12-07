import Foundation
import CoreMedia
import AVFoundation

// 저장 좌표는 이전 프로젝트와 동일(좌상단 0, 중앙 0.5).
// 표시값은 화면 폭/높이 대비 중앙에서 이동한 거리로 통일합니다.
enum EditorPositionCoordinates {
    static let storageRange = -1.0...2.0
    static let offsetRange = -1.5...1.5
    static func offset(_ stored: Double) -> Double { stored - 0.5 }
    static func stored(_ offset: Double) -> Double { offset + 0.5 }
}

// 키프레임 채널은 독립적으로 저장합니다. 메인 영상의 시간은 원본 미디어 시간이며,
// 오버레이/PIP는 기존 프로젝트 시간 규약을 유지합니다.
enum VisualMotionChannel: String, CaseIterable {
    case position, scale, rotation, opacity
    case positionX, positionY
    case scaleX, scaleY, anchorX, anchorY
    case effectIntensity, maskScale, maskX, maskY, maskFeather, chromaStrength
    case textBackgroundOpacity, textFillOpacity
    case brightness, contrast, saturation, exposure, warmth, hue, filterIntensity

    static let transformChannels: [Self] = [.position,.scale,.rotation,.opacity]
    static let colorChannels: [Self] = [.brightness,.contrast,.saturation,.exposure,.warmth,.hue,.filterIntensity]
    static let extraTransformChannels: [Self] = [.scaleX,.scaleY,.anchorX,.anchorY]
    static let maskChannels: [Self] = [.maskScale,.maskX,.maskY,.maskFeather]
    static let clipPropertyChannels: [Self] = [.effectIntensity,.chromaStrength] + maskChannels
    static let textPropertyChannels: [Self] = [.textBackgroundOpacity,.textFillOpacity]
    static let propertyChannels: [Self] = extraTransformChannels + clipPropertyChannels + textPropertyChannels
    var isColor: Bool { Self.colorChannels.contains(self) }
    var defaultScalar: Double {
        switch self {
        case .contrast,.saturation,.filterIntensity,.scaleX,.scaleY,.effectIntensity,.maskScale,.textFillOpacity: return 1
        case .anchorX,.anchorY,.maskX,.maskY,.chromaStrength,.textBackgroundOpacity: return 0.5
        default: return 0
        }
    }
    var keyframeResetValue: Double {
        switch self {
        case .position, .positionX, .positionY: return 0.5
        case .scale, .opacity: return 1
        default: return defaultScalar
        }
    }
    var scalarRange: ClosedRange<Double> {
        switch self {
        case .brightness: return -0.5...0.5
        case .contrast,.saturation: return 0...2
        case .exposure: return -2...2
        case .warmth,.hue: return -1...1
        case .filterIntensity,.opacity: return 0...1
        case .rotation: return -360...360
        case .scale,.scaleX,.scaleY: return 0.25...4
        case .anchorX,.anchorY,.effectIntensity,.maskX,.maskY,.maskFeather,.chromaStrength,.textBackgroundOpacity,.textFillOpacity: return 0...1
        case .maskScale: return 0.1...1
        case .position, .positionX, .positionY: return -1...2
        }
    }
    var title: String {
        switch self {
        case .position: return AppString.positionXY.rawValue
        case .positionX: return AppString.positionX.rawValue
        case .positionY: return AppString.positionY.rawValue
        case .scale: return AppString.overallScale.rawValue
        case .scaleX: return AppString.horizontalScale.rawValue
        case .scaleY: return AppString.verticalScale.rawValue
        case .anchorX: return AppString.anchorX.rawValue
        case .anchorY: return AppString.anchorY.rawValue
        case .effectIntensity: return AppString.effectIntensityMultiplier.rawValue
        case .maskScale: return AppString.maskSize.rawValue
        case .maskX: return AppString.maskX.rawValue
        case .maskY: return AppString.maskY.rawValue
        case .maskFeather: return AppString.maskFeather.rawValue
        case .chromaStrength: return AppString.chromaKeyIntensity.rawValue
        case .textBackgroundOpacity: return AppString.backgroundOpacity.rawValue
        case .textFillOpacity: return AppString.textFillOpacity.rawValue
        case .rotation: return AppString.rotate.rawValue
        case .opacity: return AppString.opacity.rawValue
        case .brightness: return AppString.brightness.rawValue
        case .contrast: return AppString.contrast.rawValue
        case .saturation: return AppString.saturation.rawValue
        case .exposure: return AppString.exposure.rawValue
        case .warmth: return AppString.temperature.rawValue
        case .hue: return AppString.hue.rawValue
        case .filterIntensity: return AppString.filterIntensity.rawValue
        }
    }
    func point(_ value: VisualMotionValue) -> CGPoint {
        switch self {
        case .position: return value.position
        case .positionX: return CGPoint(x: value.position.x, y: 0)
        case .positionY: return CGPoint(x: value.position.y, y: 0)
        case .scale: return CGPoint(x: value.scale, y: 0)
        case .rotation: return CGPoint(x: value.rotation, y: 0)
        case .opacity: return CGPoint(x: value.opacity, y: 0)
        default: return CGPoint(x: value.colorValues[self.rawValue] ?? defaultScalar, y: 0)
        }
    }
}

struct VisualMotionValue: Codable, Equatable {
    var position: CGPoint = CGPoint(x: 0.5, y: 0.5)
    var scale: Double = 1
    var rotation: Double = 0
    var opacity: Double = 1
    // 기존 colorValues 저장/초기화 규약에 선택형 스칼라 속성도 함께 보관합니다.
    var colorValues: [String: Double] = [:]

    func scalar(_ channel: VisualMotionChannel) -> Double {
        let raw = colorValues[channel.rawValue] ?? channel.defaultScalar
        return min(channel.scalarRange.upperBound, max(channel.scalarRange.lowerBound, raw.isFinite ? raw : channel.defaultScalar))
    }
    var anchor: CGPoint { CGPoint(x: scalar(.anchorX), y: scalar(.anchorY)) }
    var axisScale: CGSize { CGSize(width: scalar(.scaleX), height: scalar(.scaleY)) }
}

struct VisualMotionTracks: Codable, Equatable {
    var position: [MotionPoint]? = nil
    var scale: [MotionPoint]? = nil
    var rotation: [MotionPoint]? = nil
    var opacity: [MotionPoint]? = nil
    var colorTracks: [String: [MotionPoint]]? = nil
    // 선택형 필드로 기존 프로젝트 JSON을 그대로 읽습니다. 메인 영상에만 사용합니다.
    var positionX: [MotionPoint]? = nil
    var positionY: [MotionPoint]? = nil

    var hasIndependentPosition: Bool { positionX?.isEmpty == false || positionY?.isEmpty == false }

    // 공간 곡률이 있는 벡터는 축별 스칼라로 정확하게 변환할 수 없으므로 원본을 보호합니다.
    @discardableResult
    mutating func separatePositionAxes(at time: Double, fallback: CGPoint) -> Bool {
        guard !hasIndependentPosition, time.isFinite, fallback.x.isFinite, fallback.y.isFinite else { return false }
        let source = position ?? []
        guard source.allSatisfy({ MotionInterpolation.parts($0.easing).spatial == 0 && MotionInterpolation.handles($0.easing) == nil }) else { return false }
        let points = source.isEmpty ? [MotionPoint(time: time, x: fallback.x, y: fallback.y)] : source
        self[.positionX] = points.map { MotionPoint(time: $0.time, x: $0.x, y: 0, easing: $0.easing) }
        self[.positionY] = points.map { MotionPoint(time: $0.time, x: $0.y, y: 0, easing: $0.easing) }
        position = nil
        return true
    }

    subscript(channel: VisualMotionChannel) -> [MotionPoint]? {
        get {
            switch channel {
            case .position: return position
            case .positionX: return positionX
            case .positionY: return positionY
            case .scale: return scale
            case .rotation: return rotation
            case .opacity: return opacity
            default: return colorTracks?[channel.rawValue]
            }
        }
        set {
            let points = newValue?.filter { $0.time.isFinite && $0.x.isFinite && $0.y.isFinite }.sorted { $0.time < $1.time }
            let unique = points?.reduce(into: [MotionPoint]()) { result, point in
                if let last = result.last, abs(last.time - point.time) < 0.000001 {
                    result[result.count - 1] = point
                } else { result.append(point) }
            }
            let value = unique?.isEmpty == false ? unique : nil
            switch channel {
            case .position: position = value
            case .positionX: positionX = value
            case .positionY: positionY = value
            case .scale: scale = value
            case .rotation: rotation = value
            case .opacity: opacity = value
            default:
                var colors = colorTracks ?? [:]
                colors[channel.rawValue] = value
                colorTracks = colors.isEmpty ? nil : colors
            }
        }
    }

    var isEmpty: Bool { VisualMotionChannel.allCases.allSatisfy { self[$0]?.isEmpty != false } }

    mutating func offsetPosition(at time: Double, to value: CGPoint, fallback: CGPoint, range: ClosedRange<Double>) {
        if hasIndependentPosition {
            for channel in [VisualMotionChannel.positionX,.positionY] {
                let target = CGPoint(x: channel == .positionX ? value.x : value.y, y: 0)
                let initial = CGPoint(x: channel == .positionX ? fallback.x : fallback.y, y: 0)
                self[channel] = MotionPoint.offsetting(self[channel], at: time, to: target, fallback: initial, xRange: range)
                    ?? [MotionPoint(time: time, x: target.x, y: 0)]
            }
        } else {
            position = MotionPoint.offsetting(position, at: time, to: value, fallback: fallback, xRange: range, yRange: range)
        }
    }

    mutating func shiftTimes(by delta: Double) {
        guard delta.isFinite else { return }
        for channel in VisualMotionChannel.allCases {
            self[channel] = self[channel]?.map { point in var copy = point; copy.time += delta; return copy }
        }
    }

    mutating func sliceTimes(from: Double, to: Double) {
        for channel in VisualMotionChannel.allCases {
            self[channel] = MotionPoint.slice(self[channel], from: from, to: to)
        }
    }

    func value(at time: Double, fallback: VisualMotionValue) -> VisualMotionValue {
        let sample = MotionPoint.position(position, at: time, fallback: fallback.position)
        func scalar(_ points: [MotionPoint]?, _ value: Double) -> Double {
            let sample = MotionPoint.position(points, at: time, fallback: CGPoint(x:value,y:0)).x
            return sample.isFinite ? sample : value
        }
        let p = CGPoint(x: scalar(positionX, sample.x.isFinite ? sample.x : fallback.position.x),
                        y: scalar(positionY, sample.y.isFinite ? sample.y : fallback.position.y))
        var colors = fallback.colorValues
        for channel in VisualMotionChannel.colorChannels + VisualMotionChannel.propertyChannels where self[channel] != nil {
            let v = scalar(self[channel], colors[channel.rawValue] ?? channel.defaultScalar)
            colors[channel.rawValue] = min(channel.scalarRange.upperBound,max(channel.scalarRange.lowerBound,v))
        }
        return VisualMotionValue(position:p, scale:scalar(scale,fallback.scale),
                                 rotation:scalar(rotation,fallback.rotation), opacity:scalar(opacity,fallback.opacity), colorValues: colors)
    }

    func times(in range: ClosedRange<Double>) -> [Double] {
        let sorted = VisualMotionChannel.allCases.flatMap { self[$0] ?? [] }.map(\.time)
            .filter { $0.isFinite && range.contains($0) }.sorted()
        return sorted.reduce(into: [Double]()) { result, time in
            if result.last.map({ abs($0-time) > 0.000001 }) ?? true { result.append(time) }
        }
    }

    mutating func set(_ channel: VisualMotionChannel, time: Double, point: CGPoint, anchor: Double, initial: CGPoint) {
        guard time.isFinite, point.x.isFinite, point.y.isFinite, anchor.isFinite else { return }
        if channel == .position, hasIndependentPosition {
            set(.positionX, time: time, point: CGPoint(x: point.x, y: 0), anchor: anchor,
                initial: CGPoint(x: initial.x, y: 0))
            set(.positionY, time: time, point: CGPoint(x: point.y, y: 0), anchor: anchor,
                initial: CGPoint(x: initial.y, y: 0))
            return
        }
        var points = self[channel] ?? []
        // 빈 채널에서 중간에 첫 값을 바꾸면 앞부분의 기존 상태를 보존합니다.
        if points.isEmpty, abs(time-anchor) > 0.000001 {
            points.append(MotionPoint(time:anchor,x:initial.x,y:initial.y))
            self[channel] = points
        }
        setKey(channel, time: time, point: point)
    }

    // 실제 사용자가 지정한 시각만 기록합니다. 기존 키 및 보간은 그대로 유지합니다.
    mutating func setKey(_ channel: VisualMotionChannel, time: Double, point: CGPoint) {
        guard time.isFinite, point.x.isFinite, point.y.isFinite else { return }
        if channel == .position, hasIndependentPosition {
            setKey(.positionX, time: time, point: CGPoint(x: point.x, y: 0))
            setKey(.positionY, time: time, point: CGPoint(x: point.y, y: 0))
            return
        }
        var points = self[channel] ?? []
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
        for channel in VisualMotionChannel.colorChannels + VisualMotionChannel.propertyChannels where self[channel]?.isEmpty == false {
            set(channel, time: time, point: channel.point(value), anchor: anchor, initial: channel.point(fallback))
        }
    }

    // 지원되는 채널의 현재 값만 붙여넣고 새 채널의 앞부분을 유지합니다.
    mutating func pasteValues(_ value: VisualMotionValue, at time: Double, origin: Double,
                              fallback: VisualMotionValue, allowed: [VisualMotionChannel]) {
        let initial = self.value(at: origin, fallback: fallback)
        for channel in allowed {
            set(channel, time: time, point: channel.point(value), anchor: origin, initial: channel.point(initial))
        }
    }

    func times(for channel: VisualMotionChannel, in range: ClosedRange<Double>) -> [Double] {
        (self[channel] ?? []).map(\.time).filter { $0.isFinite && range.contains($0) }
    }
    mutating func remove(_ channel: VisualMotionChannel, at time: Double) {
        self[channel] = self[channel]?.filter { abs($0.time - time) > 0.000001 }
    }
    mutating func setSegment(_ channel: VisualMotionChannel, at time: Double, temporal: String? = nil, spatial: Double? = nil) {
        self[channel] = self[channel]?.map { point in
            guard abs(point.time - time) < 0.000001 else { return point }
            var updated = point
            let previous = MotionInterpolation.parts(point.easing)
            updated.easing = MotionInterpolation.combined(temporal: temporal ?? previous.temporal,
                spatial: channel == .position ? (spatial ?? previous.spatial) : 0,
                handles: channel == .position && spatial == nil ? MotionInterpolation.handles(point.easing) : nil)
            return updated
        }
    }
    mutating func setSpatialHandles(at time: Double, handles: [Double]) {
        guard handles.count == 4, handles.allSatisfy(\.isFinite) else { return }
        position = position?.map { point in
            guard abs(point.time-time)<0.000001 else { return point }
            var copy = point
            copy.easing = MotionInterpolation.combined(temporal:MotionInterpolation.parts(point.easing).temporal,spatial:0,handles:handles)
            return copy
        }
    }

    @discardableResult
    mutating func moveSelection(_ selection: Set<MotionKeyReference>, delta: Double, in range: ClosedRange<Double>) -> Bool {
        guard delta.isFinite, !selection.isEmpty else { return false }
        var updated = self
        for channel in VisualMotionChannel.allCases {
            let keys = selection.filter { $0.channel == channel }
            guard !keys.isEmpty else { continue }
            let points = self[channel] ?? []
            let selected = points.filter { p in keys.contains(where: { abs($0.time - p.time) < 0.000001 }) }
            guard selected.count == keys.count else { return false }
            let remaining = points.filter { p in !keys.contains(where: { abs($0.time - p.time) < 0.000001 }) }
            let moved = selected.map { p -> MotionPoint in var copy = p; copy.time += delta; return copy }
            guard moved.allSatisfy({ p in range.contains(p.time) && !remaining.contains(where: { abs($0.time - p.time) < 0.000001 }) }) else { return false }
            updated[channel] = remaining + moved
        }
        self = updated
        return true
    }
    mutating func deleteSelection(_ selection: Set<MotionKeyReference>) {
        for key in selection { remove(key.channel, at: key.time) }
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
                if abs(value.time-time) < 0.000001 { value.easing = MotionInterpolation.combined(temporal: easing, spatial: MotionInterpolation.parts(point.easing).spatial, handles: MotionInterpolation.handles(point.easing)) }
                return value
            }
        }
    }

    mutating func replacePan(start: Double, end: Double, first: VisualMotionValue, last: VisualMotionValue,
                             in range: ClosedRange<Double>, preservingOutsideKeys: Bool = false,
                             previousPan: VisualPanRange? = nil, easing: String = "easeInOut") {
        guard start.isFinite, end.isFinite, end > start, range.contains(start), range.contains(end) else { return }
        let channels: [VisualMotionChannel] = hasIndependentPosition ? [.positionX, .positionY, .scale] : [.position, .scale]
        // 저장된 Pan & Zoom의 A/B만 소유한 키로 취급합니다. 잘려 보이지 않는 키나
        // 표시 범위 밖의 수동 키를 이전 모션의 일부라고 추측하여 삭제하지 않습니다.
        let previous = previousPan.flatMap { pan -> VisualPanRange? in
            guard preservingOutsideKeys, pan.end > pan.start,
                  range.contains(pan.start), range.contains(pan.end) else { return nil }
            return pan
        }
        for channel in channels {
            let a = channel.point(first)
            let b = channel.point(last)
            let replaced = preservingOutsideKeys ? start...end : range
            var points = (self[channel] ?? []).filter { point in
                if replaced.contains(point.time) { return false }
                if let previous, range.contains(point.time),
                   (abs(point.time - previous.start) < 0.000001 ||
                    abs(point.time - previous.end) < 0.000001 || point.panZoomSupport == true) {
                    // 이전 A/B 및 명시적으로 기록된 보조 키는 새 구간으로 이동합니다.
                    return false
                }
                return true
            }
            if preservingOutsideKeys, previous == nil {
                // Pan 메타데이터가 사라진 일반 키는 기존 사용자 키로 보존합니다.
                points = points.map { point in
                    guard range.contains(point.time), point.panZoomSupport == true else { return point }
                    var retained = point; retained.panZoomSupport = nil; return retained
                }
            }
            let hasBefore = points.contains { range.contains($0.time) && $0.time < start }
            let hasAfter = points.contains { range.contains($0.time) && $0.time > end }
            let hasHiddenBefore = points.contains { $0.time < range.lowerBound }
            let hasHiddenAfter = points.contains { $0.time > range.upperBound }
            // MotionPoint.position은 첫/마지막 값 바깥을 자동으로 유지합니다.
            // 숨겨진 원본 키가 있을 때에만 그 값의 보간이 현재 트림 구간으로
            // 들어오지 않도록 필요한 쪽에 내부 보호 키를 저장합니다.
            if start > range.lowerBound, !hasBefore, hasHiddenBefore {
                points.append(MotionPoint(time:range.lowerBound,x:a.x,y:a.y,easing:"hold",
                                          panZoomSupport: preservingOutsideKeys ? true : nil))
            }
            points.append(MotionPoint(time:start,x:a.x,y:a.y,easing:easing))
            points.append(MotionPoint(time:end,x:b.x,y:b.y,easing:hasAfter ? "linear" : "hold"))
            if end < range.upperBound, !hasAfter, hasHiddenAfter {
                points.append(MotionPoint(time:range.upperBound,x:b.x,y:b.y,
                                          panZoomSupport: preservingOutsideKeys ? true : nil))
            }
            self[channel] = points
        }
    }
    // 명시적인 제거에서도 저장된 A/B 및 식별 가능한 보조 키만 삭제합니다.
    mutating func removePan(_ pan: VisualPanRange) {
        guard pan.start.isFinite, pan.end.isFinite, pan.end > pan.start else { return }
        for channel in [VisualMotionChannel.position,.positionX,.positionY,.scale] {
            self[channel] = self[channel]?.filter {
                $0.panZoomSupport != true && abs($0.time-pan.start) >= 0.000001 && abs($0.time-pan.end) >= 0.000001
            }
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
enum PanZoomCategory: String, CaseIterable {
    case basic, diagonal, compound, custom
    var title: AppString {
        switch self {
        case .basic: return .basic
        case .diagonal: return .diagonal
        case .compound: return .panZoomCombined
        case .custom: return .custom
        }
    }
}

enum PanZoomIntensity: String, CaseIterable {
    case gentle, normal, strong
    var factor: Double {
        switch self {
        case .gentle: return 0.65
        case .normal: return 1
        case .strong: return 1.35
        }
    }
    var title: AppString {
        switch self {
        case .gentle: return .panZoomGentle
        case .normal: return .panZoomNormal
        case .strong: return .panZoomStrong
        }
    }
}

enum PanZoomCurve: String, Codable, CaseIterable {
    case linear, easeInOut, easeIn, easeOut
    var title: AppString {
        switch self {
        case .linear: return .linear
        case .easeInOut: return .smooth
        case .easeIn: return .easeIn
        case .easeOut: return .easeOut
        }
    }
    var reversed: Self {
        switch self {
        case .easeIn: return .easeOut
        case .easeOut: return .easeIn
        default: return self
        }
    }
}

enum VisualMotionPreset: String, CaseIterable {
    case zoomIn, zoomOut, panLeft, panRight, panUp, panDown
    case panUpLeft, panUpRight, panDownLeft, panDownRight
    case zoomInLeft, zoomInRight, zoomInUp, zoomInDown
    case zoomOutLeft, zoomOutRight, zoomOutUp, zoomOutDown

    var title: String {
        switch self {
        case .zoomIn: return AppString.gradualZoomIn.rawValue
        case .zoomOut: return AppString.gradualZoomOut.rawValue
        case .panLeft: return AppString.moveLeft.rawValue
        case .panRight: return AppString.moveRight.rawValue
        case .panUp: return AppString.moveUp.rawValue
        case .panDown: return AppString.moveDown.rawValue
        case .panUpLeft: return AppString.panZoomUpLeft.rawValue
        case .panUpRight: return AppString.panZoomUpRight.rawValue
        case .panDownLeft: return AppString.panZoomDownLeft.rawValue
        case .panDownRight: return AppString.panZoomDownRight.rawValue
        case .zoomInLeft: return AppString.panZoomZoomInLeft.rawValue
        case .zoomInRight: return AppString.panZoomZoomInRight.rawValue
        case .zoomInUp: return AppString.panZoomZoomInUp.rawValue
        case .zoomInDown: return AppString.panZoomZoomInDown.rawValue
        case .zoomOutLeft: return AppString.panZoomZoomOutLeft.rawValue
        case .zoomOutRight: return AppString.panZoomZoomOutRight.rawValue
        case .zoomOutUp: return AppString.panZoomZoomOutUp.rawValue
        case .zoomOutDown: return AppString.panZoomZoomOutDown.rawValue
        }
    }

    var icon: String {
        switch self {
        case .zoomIn: return "plus.magnifyingglass"
        case .zoomOut: return "minus.magnifyingglass"
        case .panLeft: return "arrow.left"
        case .panRight: return "arrow.right"
        case .panUp: return "arrow.up"
        case .panDown: return "arrow.down"
        case .panUpLeft: return "arrow.up.left"
        case .panUpRight: return "arrow.up.right"
        case .panDownLeft: return "arrow.down.left"
        case .panDownRight: return "arrow.down.right"
        case .zoomInLeft: return "arrow.left"
        case .zoomInRight: return "arrow.right"
        case .zoomInUp: return "arrow.up"
        case .zoomInDown: return "arrow.down"
        case .zoomOutLeft: return "arrow.left"
        case .zoomOutRight: return "arrow.right"
        case .zoomOutUp: return "arrow.up"
        case .zoomOutDown: return "arrow.down"
        }
    }
    var category: PanZoomCategory {
        switch self {
        case .zoomIn, .zoomOut, .panLeft, .panRight, .panUp, .panDown: return .basic
        case .panUpLeft, .panUpRight, .panDownLeft, .panDownRight: return .diagonal
        default: return .compound
        }
    }

    // 이동 방향은 영상 자체가 움직이는 방향입니다. 역방향은 A/B 교환과 일치합니다.
    private var motion: (x: Double, y: Double, zoom: Int) {
        switch self {
        case .zoomIn: return (0, 0, 1)
        case .zoomOut: return (0, 0, -1)
        case .panLeft: return (-1, 0, 0)
        case .panRight: return (1, 0, 0)
        case .panUp: return (0, -1, 0)
        case .panDown: return (0, 1, 0)
        case .panUpLeft: return (-1, -1, 0)
        case .panUpRight: return (1, -1, 0)
        case .panDownLeft: return (-1, 1, 0)
        case .panDownRight: return (1, 1, 0)
        case .zoomInLeft: return (-1, 0, 1)
        case .zoomInRight: return (1, 0, 1)
        case .zoomInUp: return (0, -1, 1)
        case .zoomInDown: return (0, 1, 1)
        case .zoomOutLeft: return (-1, 0, -1)
        case .zoomOutRight: return (1, 0, -1)
        case .zoomOutUp: return (0, -1, -1)
        case .zoomOutDown: return (0, 1, -1)
        }
    }
    var reversed: Self {
        let m = motion
        return Self.allCases.first { $0.motion.x == -m.x && $0.motion.y == -m.y && $0.motion.zoom == -m.zoom } ?? self
    }

    var endpoints: (VisualMotionValue, VisualMotionValue) { endpoints(intensity: .normal) }

    func endpoints(intensity: PanZoomIntensity) -> (VisualMotionValue, VisualMotionValue) {
        let m = motion, factor = intensity.factor
        var first = VisualMotionValue(), last = VisualMotionValue()
        let dx = m.x * 0.25 * factor, dy = m.y * 0.25 * factor
        if m.zoom == 0 {
            first.scale = 1 + 0.5 * factor; last.scale = first.scale
            first.position = CGPoint(x: 0.5 - dx, y: 0.5 - dy)
            last.position = CGPoint(x: 0.5 + dx, y: 0.5 + dy)
        } else if m.zoom > 0 {
            last.scale = 1 + 0.8 * factor
            last.position = CGPoint(x: 0.5 + dx, y: 0.5 + dy)
        } else {
            first.scale = 1 + 0.8 * factor
            first.position = CGPoint(x: 0.5 - dx, y: 0.5 - dy)
        }
        // 위치와 배율은 함께 보간되어 기본 구도의 바깥 영역을 추가 노출하지 않습니다.
        return (first,last)
    }
}

// 사용자 프리셋은 다른 클립에 적용할 수 있는 구도/곡선만 저장합니다.
struct PanZoomUserPreset: Codable, Identifiable, Equatable {
    static let storageKey = "frame.panZoom.userPresets.v1"
    var id = UUID()
    let name: String
    let firstPosition: CGPoint
    let firstScale: Double
    let lastPosition: CGPoint
    let lastScale: Double
    let curve: PanZoomCurve

    init(name: String, settings: PanZoomSettings) {
        self.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(50))
        firstPosition = settings.first.position; firstScale = settings.first.scale
        lastPosition = settings.last.position; lastScale = settings.last.scale
        curve = settings.curve ?? .easeInOut
    }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        name.count <= 50 &&
        [Double(firstPosition.x),Double(firstPosition.y),Double(lastPosition.x),Double(lastPosition.y)].allSatisfy { $0.isFinite && (-1...2).contains($0) } &&
        [firstScale,lastScale].allSatisfy { $0.isFinite && (0.25...4).contains($0) }
    }

    func matches(_ settings: PanZoomSettings) -> Bool {
        !settings.removed && settings.curve == curve &&
        PanZoomSettings.matchesFraming(settings.first, position: firstPosition, scale: firstScale) &&
        PanZoomSettings.matchesFraming(settings.last, position: lastPosition, scale: lastScale)
    }
}

// Pan & Zoom은 별도 UI만 사용하되, 기존 모션 키와 원본 시간 저장 규약을 공유합니다.
struct PanZoomSettings: Equatable {
    var startFraction: Double
    var endFraction: Double
    var first: VisualMotionValue
    var last: VisualMotionValue

    var curve: PanZoomCurve? = .easeInOut
    var removed = false

    // 모든 강도의 실제 A/B 구도를 비교하므로 재진입과 직접 조절도 동기화됩니다.
    static func matchesFraming(_ value: VisualMotionValue, position: CGPoint, scale: Double) -> Bool {
        abs(value.position.x - position.x) < 0.000001 &&
        abs(value.position.y - position.y) < 0.000001 &&
        abs(value.scale - scale) < 0.000001
    }
    private var selection: (VisualMotionPreset, PanZoomIntensity)? {
        guard !removed else { return nil }
        for preset in VisualMotionPreset.allCases {
            for intensity in PanZoomIntensity.allCases {
                let (a,b) = preset.endpoints(intensity: intensity)
                if Self.matchesFraming(first,position:a.position,scale:a.scale) &&
                    Self.matchesFraming(last,position:b.position,scale:b.scale) { return (preset,intensity) }
            }
        }
        return nil
    }
    var selectedPreset: VisualMotionPreset? { selection?.0 }
    var selectedIntensity: PanZoomIntensity? { selection?.1 }

    init(draft: VisualMotionDraft) {
        let range = draft.storageRange
        let span = range.upperBound - range.lowerBound
        let saved = draft.panRange
        if let saved, span > 0, saved.start >= range.lowerBound,
           saved.end <= range.upperBound, saved.end > saved.start {
            startFraction = (saved.start-range.lowerBound)/span
            endFraction = (saved.end-range.lowerBound)/span
        } else {
            startFraction = 0; endFraction = 1
        }
        first = draft.tracks.value(at:Self.storageTime(fraction:startFraction,in:range),fallback:draft.fallback)
        last = draft.tracks.value(at:Self.storageTime(fraction:endFraction,in:range),fallback:draft.fallback)
        if !draft.hasPositionScaleKeys { (first,last) = VisualMotionPreset.zoomIn.endpoints }
        else if saved != nil {
            let time = Self.storageTime(fraction:startFraction,in:range)
            let channels: [VisualMotionChannel] = draft.tracks.hasIndependentPosition ? [.positionX,.positionY,.scale] : [.position,.scale]
            let easings = channels.compactMap { channel -> String? in
                guard let point = draft.tracks[channel]?.first(where: { abs($0.time-time) < 0.000001 }),
                      MotionInterpolation.parts(point.easing).spatial == 0,
                      MotionInterpolation.handles(point.easing) == nil else { return nil }
                return MotionInterpolation.parts(point.easing).temporal
            }
            curve = easings.count == channels.count && Set(easings).count == 1
                ? easings.first.flatMap(PanZoomCurve.init(rawValue:)) : nil
        }
    }

    func minimumFraction(duration: Double) -> Double {
        min(0.5,max(0.001,1.0/30.0/max(0.02,duration)))
    }

    private static func storageTime(fraction: Double, in range: ClosedRange<Double>) -> Double {
        // 트림·배속 후 duration*rate를 재계산하면 마지막 원본 시각에서 반올림 오차가 생깁니다.
        if fraction <= 0 { return range.lowerBound }
        if fraction >= 1 { return range.upperBound }
        return min(range.upperBound, max(range.lowerBound,
            range.lowerBound + (range.upperBound - range.lowerBound) * fraction))
    }

    func storageTime(end: Bool, draft: VisualMotionDraft) -> Double {
        Self.storageTime(fraction:end ? endFraction : startFraction,in:draft.storageRange)
    }

    // 전용 시간축의 마름모는 다른 속성/수동 키/렌더러 보호 키가 아니라 A와 B입니다.
    // 저장 전의 기존 키를 보존하는 진입 상태에서도 두 구도 제어점이 같은 위치에 있습니다.
    func endpointTimelineTimes(in draft: VisualMotionDraft) -> [Double] {
        guard !removed else { return [] }
        return [draft.globalTime(storageTime(end:false,draft:draft)),
         draft.globalTime(storageTime(end:true,draft:draft))]
    }

    mutating func choose(_ preset: VisualMotionPreset, intensity: PanZoomIntensity = .normal) {
        let (a,b) = preset.endpoints(intensity: intensity)
        first.position = a.position; first.scale = a.scale
        last.position = b.position; last.scale = b.scale
        removed = false
        if curve == nil { curve = .easeInOut }
    }

    mutating func choose(_ preset: PanZoomUserPreset) {
        guard preset.isValid else { return }
        first.position = preset.firstPosition; first.scale = preset.firstScale
        last.position = preset.lastPosition; last.scale = preset.lastScale
        curve = preset.curve; removed = false
    }

    mutating func exchangeEndpoints() {
        let a = first; first = last; last = a
        curve = curve?.reversed
    }

    mutating func remove(in draft: VisualMotionDraft) {
        removed = true
        let restored = applying(to: draft)
        first = restored.tracks.value(at:storageTime(end:false,draft:restored),fallback:restored.fallback)
        last = restored.tracks.value(at:storageTime(end:true,draft:restored),fallback:restored.fallback)
        curve = nil
    }

    mutating func setFraction(_ value: Double, end: Bool, duration: Double) {
        guard value.isFinite else { return }
        let minimum = minimumFraction(duration:duration)
        if end { endFraction = min(1,max(startFraction+minimum,value)) }
        else { startFraction = max(0,min(endFraction-minimum,value)) }
    }

    func applying(to draft: VisualMotionDraft) -> VisualMotionDraft {
        var updated = draft
        guard case .main = draft.target, draft.duration > 0.02, draft.rate.isFinite,
              draft.rate > 0, startFraction.isFinite, endFraction.isFinite,
              startFraction >= 0, endFraction <= 1, endFraction > startFraction else { return draft }
        let start = storageTime(end:false,draft:draft), end = storageTime(end:true,draft:draft)
        guard end > start, draft.storageRange.contains(start), draft.storageRange.contains(end) else { return draft }
        // 이전 슬라이더 결과가 아니라 진입 원본을 사용하고, 이전 저장 A/B는 이전 위치에 남기지 않습니다.
        updated.tracks = draft.original
        if removed {
            if let previous = draft.originalPan { updated.tracks.removePan(previous) }
            updated.panRange = nil
            return updated
        }
        updated.tracks.replacePan(start:start,end:end,first:first,last:last,in:draft.storageRange,
                                  preservingOutsideKeys:true,previousPan:draft.originalPan,
                                  easing:(curve ?? .easeInOut).rawValue)
        updated.panRange = VisualPanRange(start:start,end:end)
        return updated
    }
}

// 상세 편집 전용 이력. 프로젝트 이력과 독립이며 연속 조절은 한 작업으로 묶습니다.
struct DraftEditHistory<Value: Equatable> {
    private(set) var undoStack: [Value] = []
    private(set) var redoStack: [Value] = []
    private var lastGroup: String?
    private var lastTime: Double = 0

    mutating func record(_ previous: Value, next: Value, group: String? = nil,
                         time: Double = ProcessInfo.processInfo.systemUptime) {
        guard previous != next else { return }
        if group == nil || group != lastGroup || time - lastTime > 0.45 || undoStack.isEmpty {
            undoStack.append(previous)
            if undoStack.count > 80 { undoStack.removeFirst() }
        }
        redoStack.removeAll(); lastGroup = group; lastTime = time
    }
    mutating func undo(_ current: Value) -> Value? {
        guard let next = undoStack.popLast() else { return nil }
        redoStack.append(current); lastGroup = nil; return next
    }
    mutating func redo(_ current: Value) -> Value? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current); lastGroup = nil; return next
    }
}

struct VisualMotionDraft: Equatable {
    let target: VisualMotionTarget
    let label: String
    let timelineStart: Double
    let duration: Double
    let origin: Double
    let rate: Double
    var fallback: VisualMotionValue
    let originalFallback: VisualMotionValue
    let original: VisualMotionTracks
    var tracks: VisualMotionTracks
    let originalPan: VisualPanRange?
    let exactStorageEnd: Double?
    var panRange: VisualPanRange?
    // 초안의 완료에서만 프리셋을 제거합니다(취소 시 기존 프로젝트 유지).
    var compoundGroup: UUID? = nil
    var convertsOverlayAnimation = false
    var extendsOverlayScale = false
    var generatedOverlayBaseline: VisualMotionTracks? = nil

    init(target: VisualMotionTarget,label: String,timelineStart: Double,duration: Double,
         origin: Double,rate: Double,fallback: VisualMotionValue,tracks: VisualMotionTracks,panRange: VisualPanRange? = nil,storageEnd: Double? = nil) {
        self.target = target; self.label = label; self.timelineStart = timelineStart
        self.duration = duration; self.origin = origin; self.rate = rate
        self.fallback = fallback; self.originalFallback = fallback; self.original = tracks; self.tracks = tracks
        self.originalPan = panRange; self.panRange = panRange
        self.exactStorageEnd = storageEnd
    }
    var storageRange: ClosedRange<Double> { origin...max(origin,exactStorageEnd ?? (origin+duration*rate)) }
    var timelineRange: ClosedRange<Double> { timelineStart...max(timelineStart,timelineStart+duration) }
    func storageTime(_ global: Double) -> Double {
        if global >= timelineRange.upperBound { return storageRange.upperBound }
        if global <= timelineStart { return origin }
        return min(storageRange.upperBound, origin+min(duration,max(0,global-timelineStart))*rate)
    }
    func globalTime(_ storage: Double) -> Double {
        if storage == storageRange.upperBound { return timelineRange.upperBound }
        return timelineStart+(storage-origin)/rate
    }
    var times: [Double] { tracks.times(in:storageRange) }
    func snappedStorageTime(_ global: Double, frameDuration: Double) -> Double {
        guard frameDuration.isFinite, frameDuration > 0, rate.isFinite, rate > 0 else { return storageTime(global) }
        let relative = min(duration, max(0, global - timelineStart))
        if relative <= 0.000001 || duration - relative <= 0.000001 { return storageTime(global) }
        return storageTime((global / frameDuration).rounded() * frameDuration)
    }

    func value(at global: Double) -> VisualMotionValue { tracks.value(at:storageTime(global),fallback:fallback) }

    func contains(_ global: Double) -> Bool {
        global.isFinite && global >= timelineRange.lowerBound-0.000001 &&
            global <= timelineRange.upperBound+0.000001
    }

    // 화면에 실제 표시된 마름모는 프레임 스냅과 별개로 저장된 키의 정확한 시각을 선택합니다.
    func existingMarkerKey(at global: Double) -> Double? {
        guard contains(global), rate.isFinite, rate > 0 else { return nil }
        let storage = storageTime(global)
        return times.min(by: { abs($0-storage) < abs($1-storage) }).flatMap {
            abs(globalTime($0)-global) <= 0.000001 ? $0 : nil
        }
    }

    // 키는 프로젝트 시간으로 반 프레임 이내에서만 선택합니다. 범위 밖의 커서는 끝점과 혼동하지 않습니다.
    func key(at global: Double, frameDuration: Double = 1.0/30, channel: VisualMotionChannel? = nil) -> Double? {
        guard contains(global) else { return nil }
        let time = storageTime(global)
        let candidates = channel.map { tracks.times(for: $0, in: storageRange) } ?? times
        return candidates.min(by:{abs($0-time)<abs($1-time)}).flatMap {
            abs($0-time)<0.5*frameDuration*rate ? $0 : nil
        }
    }

    // 속성 조절/미리보기 핸들의 자동 키는 커서에만 생성합니다.
    // 첫 키 이전/마지막 키 이후에는 기존 첫/끝 키 유지 보간을 사용합니다.
    @discardableResult
    mutating func setPropertyKey(_ channel: VisualMotionChannel, point: CGPoint, at global: Double,
                                 frameDuration: Double, autoKey: Bool) -> Double? {
        guard contains(global), point.x.isFinite, point.y.isFinite else { return nil }
        let existing: Double?
        if channel == .position, tracks.hasIndependentPosition {
            let x = key(at: global, frameDuration: frameDuration, channel: .positionX)
            let y = key(at: global, frameDuration: frameDuration, channel: .positionY)
            existing = x.flatMap { first in
                y.flatMap { abs(first - $0) < 0.000001 ? first : nil }
            }
        } else {
            existing = key(at: global, frameDuration: frameDuration, channel: channel)
        }
        guard autoKey || existing != nil else { return nil }
        let time = existing ?? snappedStorageTime(global, frameDuration: frameDuration)
        tracks.setKey(channel, time: time, point: point)
        if ([.position, .positionX, .positionY, .scale] + VisualMotionChannel.extraTransformChannels).contains(channel) {
            panRange = nil
        }
        return time
    }

    // 미리보기 옆 버튼은 현재 시간에만 추가/삭제합니다. 다른 시점이나 채널은 변경하지 않습니다.
    @discardableResult
    mutating func toggleKey(at global: Double, frameDuration: Double = 1.0/30) -> Double? {
        guard contains(global) else { return nil }
        panRange = nil
        if let existing = key(at:global, frameDuration: frameDuration) {
            tracks.remove(at:existing)
            return nil
        }
        let time = snappedStorageTime(global, frameDuration: frameDuration)
        let pose = value(at:globalTime(time))
        tracks.add(at:time,value:pose,anchor:time,fallback:pose)
        return time
    }

    @discardableResult
    mutating func addKeyIfMissing(at global: Double, frameDuration: Double = 1.0/30) -> Bool {
        guard contains(global), key(at: global, frameDuration: frameDuration) == nil, panRange == nil else { return false }
        let time = snappedStorageTime(global, frameDuration: frameDuration)
        let pose = value(at: globalTime(time))
        tracks.add(at: time, value: pose, anchor: time, fallback: pose)
        return true
    }

    var hasChanges: Bool { convertsOverlayAnimation || tracks != original || panRange != originalPan || fallback != originalFallback }

    var hasPositionScaleKeys: Bool {
        [VisualMotionChannel.position,.positionX,.positionY,.scale].contains { channel in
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

    // 일반 속성 조절은 키를 생성하지 않고 기존 곡선을 이동합니다.
    mutating func setCompoundStatic(_ channel: VisualMotionChannel, point: CGPoint, at global: Double) {
        guard compoundGroup != nil, point.x.isFinite, point.y.isFinite else { return }
        let time = storageTime(global)
        if channel == .position {
            let range = VisualMotionChannel.position.scalarRange
            tracks.offsetPosition(at: time, to: point, fallback: fallback.position, range: range)
            fallback.position = point
        } else {
            guard [.scale, .rotation, .opacity].contains(channel) else { return }
            let range = channel.scalarRange
            let value = min(range.upperBound, max(range.lowerBound, point.x))
            tracks[channel] = MotionPoint.offsetting(tracks[channel], at: time, to: CGPoint(x: value, y: 0),
                fallback: channel.point(fallback), xRange: range)
            switch channel {
            case .scale: fallback.scale = value
            case .rotation: fallback.rotation = value
            case .opacity: fallback.opacity = value
            default: break
            }
        }
    }

    func applying(to project: EditProject) -> EditProject {
        guard hasChanges else { return project }
        var result = project
        if let group = compoundGroup {
            var style = result.compoundMembers(for: group).first?.compoundAppearance ?? CompoundAppearance()
            style.motion = tracks
            style.panRange = tracks.isEmpty ? nil : panRange
            style.baseMotion = fallback == VisualMotionValue() ? nil : fallback
            _ = result.setCompoundAppearance(group, appearance: style)
            return result
        }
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
                items[i].visualTracks = tracks
                if convertsOverlayAnimation {
                    items[i].animationIn = nil; items[i].animationOut = nil; items[i].animationLoop = nil
                    items[i].animationKeyframeCache = nil
                    items[i].customAnimationKeyframes = true
                    if extendsOverlayScale { items[i].extendedMotionScale = true }
                }
                result.overlays = items
            }
        }
        return result
    }
}

// 속성 그래프는 실제 편집 좌표와 같은 단위를 사용합니다. 결합 위치는 두 축을 모두 제공합니다.
struct MotionGraphSeries: Equatable {
    let title: String
    let unit: String
    let values: [Double]

    static func samples(channel: VisualMotionChannel, from a: MotionPoint, to b: MotionPoint,
                        rate: Double, speed: Bool, steps: Int = 60) -> [Self] {
        guard steps > 1, rate.isFinite, rate > 0, b.time > a.time else { return [] }
        let points = (0...steps).map { MotionInterpolation.sample(from: a, to: b, progress: Double($0)/Double(steps)) }
        func series(_ title: String, _ unit: String, _ values: [Double]) -> Self {
            let interval = (b.time-a.time)/rate/Double(steps)
            let result = speed ? zip(values.dropFirst(),values).map { ($0.0-$0.1)/interval } : values
            return Self(title:title,unit:speed ? unit + AppString.s.localized : unit,values:result)
        }
        if channel == .position {
            return [series(AppString.positionX.rawValue,"%",points.map { EditorPositionCoordinates.offset(Double($0.x))*100 }),
                    series(AppString.positionY.rawValue,"%",points.map { EditorPositionCoordinates.offset(Double($0.y))*100 })]
        }
        if channel == .positionX || channel == .positionY {
            return [series(channel.title,"%",points.map { EditorPositionCoordinates.offset(Double($0.x))*100 })]
        }
        if [.scale,.scaleX,.scaleY,.anchorX,.anchorY,.opacity].contains(channel) {
            return [series(channel.title,"%",points.map { Double($0.x)*100 })]
        }
        return [series(channel.title,channel == .rotation ? "°" : "",points.map { Double($0.x) })]
    }
}

// 재생 커서와 무관한 읽기 전용 경로. 실제 트림 범위에서 위치 채널만 평가합니다.
struct MotionPathSamples: Equatable {
    let points: [CGPoint]
    let markers: [CGPoint]

    init(draft: VisualMotionDraft) {
        let tracks = draft.tracks, range = draft.storageRange
        let channels: [VisualMotionChannel] = tracks.hasIndependentPosition ? [.positionX,.positionY] : [.position]
        let keyTimes = channels.flatMap { tracks[$0] ?? [] }.map(\.time).filter { $0.isFinite }
        guard !keyTimes.isEmpty, range.upperBound > range.lowerBound else {
            points = []; markers = []; return
        }
        let keys = Array(Set(keyTimes.filter { range.contains($0) })).sorted()
        let times = Array(Set(keys + [range.lowerBound,range.upperBound])).sorted()
        func position(_ time: Double) -> CGPoint {
            let coupled = MotionPoint.position(tracks.position, at:time, fallback:draft.fallback.position)
            return CGPoint(x:MotionPoint.position(tracks.positionX,at:time,fallback:CGPoint(x:coupled.x,y:0)).x,
                           y:MotionPoint.position(tracks.positionY,at:time,fallback:CGPoint(x:coupled.y,y:0)).x)
        }
        // 많은 키에서도 각 구간에 최소 시작/끝을 보존하고 불필요한 중간 샘플을 제한합니다.
        let steps = max(1,min(24,2048/max(1,times.count-1)))
        var result = [position(times[0])]
        for (a,b) in zip(times,times.dropFirst()) {
            for i in 1...steps { result.append(position(a+(b-a)*Double(i)/Double(steps))) }
        }
        points = result
        markers = keys.map(position)
    }
}

extension EditClip {
    // 메인 영상은 정적 캔버스 배치 이후 모션을 적용합니다. 트림/속도/분할 후에도
    // 같은 원본 프레임에 같은 키가 대응하도록 편집 시간을 원본 시간으로 변환합니다.
    func visualMotion(at localTime: Double) -> VisualMotionValue {
        let time = start + min(duration,max(0,localTime)) * min(10, max(0.25, speed))
        let fallback = VisualMotionValue(colorValues: motionPropertyFallback)
        return mainMotion?.value(at: time, fallback: fallback) ?? fallback
    }
}

extension VideoLayer {
    var visualTracks: VisualMotionTracks {
        get {
            var tracks = motionExtras ?? VisualMotionTracks()
            tracks.position = motion; tracks.scale = scaleMotion; tracks.rotation = rotationMotion; tracks.opacity = opacityMotion
            return tracks
        }
        set {
            motion = newValue.position; scaleMotion = newValue.scale; rotationMotion = newValue.rotation; opacityMotion = newValue.opacity
            var extras = newValue
            extras.position = nil; extras.scale = nil; extras.rotation = nil; extras.opacity = nil
            motionExtras = extras.isEmpty ? nil : extras
        }
    }

    var motionPropertyFallback: [String: Double] {
        var result = clip.motionPropertyFallback
        result["scaleX"] = axisScaleX ?? 1
        result["scaleY"] = axisScaleY ?? 1
        result["maskScale"] = clip.advancedMask?.scale ?? maskScale ?? 1
        result["maskX"] = clip.advancedMask?.x ?? maskX ?? 0.5
        result["maskY"] = clip.advancedMask?.y ?? maskY ?? 0.5
        result["maskFeather"] = clip.advancedMask?.feather ?? maskFeather ?? 0
        result["chromaStrength"] = clip.advancedChroma?.tolerance ?? chromaStrength ?? 0.5
        return result
    }

    func motionValue(at time: Double, position fallback: CGPoint) -> VisualMotionValue {
        var value = visualTracks.value(at: time-start, fallback: VisualMotionValue(position: fallback, scale: safeScale,
            rotation: rotation ?? 0, opacity: safeOpacity, colorValues: motionPropertyFallback))
        value.scale = min(3, max(0.4, value.scale)); value.opacity = min(1, max(0, value.opacity))
        return value
    }

    mutating func setDirectAxisScale(_ value: Double, horizontal: Bool, at time: Double) {
        let channel: VisualMotionChannel = horizontal ? .scaleX : .scaleY
        let bounded = min(4, max(0.25, value))
        var tracks = visualTracks
        tracks[channel] = MotionPoint.offsetting(tracks[channel], at: time-start,
            to: CGPoint(x: bounded, y: 0),
            fallback: CGPoint(x: (horizontal ? axisScaleX : axisScaleY) ?? 1, y: 0), xRange: 0.25...4)
        visualTracks = tracks
        if horizontal { axisScaleX = bounded } else { axisScaleY = bounded }
    }

    mutating func setMotionPosition(_ value: CGPoint, at time: Double, fallback: CGPoint) {
        var tracks = visualTracks
        tracks.offsetPosition(at: time - start, to: value, fallback: fallback, range: EditorPositionCoordinates.storageRange)
        visualTracks = tracks
        x = value.x; y = value.y
    }
}
extension CanvasOverlay {
    var visualTracks: VisualMotionTracks {
        get {
            var tracks = motionExtras ?? VisualMotionTracks()
            tracks.position = motion; tracks.scale = scaleMotion; tracks.rotation = rotationMotion; tracks.opacity = opacityMotion
            return tracks
        }
        set {
            motion = newValue.position; scaleMotion = newValue.scale; rotationMotion = newValue.rotation; opacityMotion = newValue.opacity
            var extras = newValue
            extras.position = nil; extras.scale = nil; extras.rotation = nil; extras.opacity = nil
            motionExtras = extras.isEmpty ? nil : extras
        }
    }

    var motionPropertyFallback: [String: Double] {
        ["scaleX": axisScaleX ?? 1, "scaleY": axisScaleY ?? 1,
         "textBackgroundOpacity": textBackgroundOpacity ?? Double(OverlayArtwork.textBackgroundBaseColor(for: self).cgColor.alpha),
         "textFillOpacity": animatedFillOpacity ?? textDesign?.fillOpacity ?? 1]
    }

    func motionValue(at time: Double) -> VisualMotionValue {
        var value = visualTracks.value(at: time, fallback: VisualMotionValue(position: CGPoint(x:x,y:y), scale: safeScale,
            rotation: safeRotation, opacity: safeOpacity, colorValues: motionPropertyFallback))
        value.scale = min(overlayScaleRange.upperBound, max(overlayScaleRange.lowerBound, value.scale)); value.opacity = min(1, max(0, value.opacity))
        return value
    }

    mutating func setDirectAxisScale(_ value: Double, horizontal: Bool, at time: Double) {
        let channel: VisualMotionChannel = horizontal ? .scaleX : .scaleY
        let bounded = min(4, max(0.25, value))
        var tracks = visualTracks
        tracks[channel] = MotionPoint.offsetting(tracks[channel], at: time,
            to: CGPoint(x: bounded, y: 0),
            fallback: CGPoint(x: (horizontal ? axisScaleX : axisScaleY) ?? 1, y: 0), xRange: 0.25...4)
        visualTracks = tracks
        if horizontal { axisScaleX = bounded } else { axisScaleY = bounded }
    }

    func animatedText(at time: Double) -> CanvasOverlay {
        guard text != nil else { return self }
        var copy = self
        let value = motionValue(at: time)
        if visualTracks[.textBackgroundOpacity]?.isEmpty == false { copy.textBackgroundOpacity = value.scalar(.textBackgroundOpacity) }
        if visualTracks[.textFillOpacity]?.isEmpty == false {
            copy.animatedFillOpacity = value.scalar(.textFillOpacity)
        }
        return copy
    }
}

// 메인 영상의 변형은 영상 프레임 좌표에 적용합니다. SwiftUI는 y가 아래로,
// Core Image는 y가 위로 증가하므로 여기서 한 번만 방향을 바꿉니다.
enum MainVisualMotion {
    static func previewAnchor(_ value: VisualMotionValue, canvas: CGSize, objectSize: CGSize) -> CGPoint {
        CGPoint(x: value.position.x*canvas.width + (value.anchor.x-0.5)*objectSize.width,
                y: value.position.y*canvas.height + (value.anchor.y-0.5)*objectSize.height)
    }
    static func transform(_ value: VisualMotionValue, in bounds: CGRect) -> CGAffineTransform {
        let scale = value.scale.isFinite ? min(4,max(0.25,value.scale)) : 1
        let x = value.position.x.isFinite ? min(2,max(-1,value.position.x)) : 0.5
        let y = value.position.y.isFinite ? min(2,max(-1,value.position.y)) : 0.5
        let rotation = value.rotation.isFinite ? value.rotation.truncatingRemainder(dividingBy:360) : 0
        let anchor = CGPoint(x: bounds.minX + bounds.width*value.anchor.x, y: bounds.minY + bounds.height*(1-value.anchor.y))
        return CGAffineTransform(translationX:-anchor.x,y:-anchor.y)
            .concatenating(CGAffineTransform(scaleX:scale*value.axisScale.width,y:scale*value.axisScale.height))
            .concatenating(CGAffineTransform(rotationAngle:-rotation * .pi/180))
            .concatenating(CGAffineTransform(translationX:anchor.x+(x-0.5)*bounds.width,
                                             y:anchor.y-(y-0.5)*bounds.height))
    }

    // PIP/텍스트의 앵커는 객체 내부 정규화 좌표입니다. 위치 키는 중심 기준으로 유지합니다.
    static func objectTransform(_ value: VisualMotionValue, box: CGRect, center: CGPoint,
                                baseScale: Double, animationScale: Double = 1, animationRotation: Double = 0) -> CGAffineTransform {
        let pivot = CGPoint(x: box.minX + box.width*value.anchor.x, y: box.minY + box.height*(1-value.anchor.y))
        let scale = value.scale / max(0.001, baseScale) * animationScale
        return CGAffineTransform(translationX: -pivot.x, y: -pivot.y)
            .concatenating(CGAffineTransform(scaleX: scale*value.axisScale.width, y: scale*value.axisScale.height))
            .concatenating(CGAffineTransform(rotationAngle: -(value.rotation+animationRotation) * .pi/180))
            .concatenating(CGAffineTransform(translationX: center.x+pivot.x-box.midX, y: center.y+pivot.y-box.midY))
    }

    static func panPosition(_ point: CGPoint, scale: Double) -> CGPoint {
        let edge = min(1.5,max(0,(scale-1)/2))
        return CGPoint(x:min(0.5+edge,max(0.5-edge,point.x)),y:min(0.5+edge,max(0.5-edge,point.y)))
    }
}

struct MotionPoint: Codable, Equatable, Sendable {
    var time: Double
    var x: Double
    var y: Double
    // 이 지점에서 다음 키프레임으로 이동할 때 적용합니다.
    var easing: String? = nil
    // 이전 프로젝트 JSON에는 없을 수 있습니다. 트림 밖의 보간을 막는 내부 키만 표기합니다.
    var panZoomSupport: Bool? = nil

    static func position(_ points: [MotionPoint]?, at time: Double, fallback: CGPoint) -> CGPoint {
        guard time.isFinite, let points, let first = points.first, let last = points.last else { return fallback }
        if time <= first.time { return CGPoint(x: first.x, y: first.y) }
        if time >= last.time { return CGPoint(x: last.x, y: last.y) }
        var low = 0, high = points.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if points[mid].time < time { low = mid } else { high = mid }
        }
        let a = points[low], b = points[high]
        if time == b.time { return CGPoint(x: b.x, y: b.y) }
        let raw = min(1, max(0, (time - a.time) / max(0.00001, b.time - a.time)))
        return MotionInterpolation.sample(from: a, to: b, progress: raw)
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


struct MotionKeyReference: Hashable {
    let channel: VisualMotionChannel
    let time: Double
}

// 기존 easing 문자열을 확장해 기존 시간 재배치 코드와 JSON 호환성을 유지합니다.
enum MotionInterpolation {
    // 단일 cubic으로 정확하게 표현되는 기본 곡선 및 저장된 사용자 곡선만 변환합니다.
    static func editableBezier(_ value: String?) -> [Double]? {
        let temporal = parts(value).temporal
        switch temporal {
        case "linear": return [1.0/3, 1.0/3, 2.0/3, 2.0/3]
        case "easeIn": return [1.0/3, 0, 2.0/3, 1.0/3]
        case "easeOut": return [1.0/3, 2.0/3, 2.0/3, 1]
        case "easeInOut": return [1.0/3, 0, 2.0/3, 1]
        default:
            guard temporal.hasPrefix("bezier:") else { return nil }
            let p = temporal.dropFirst(7).split(separator: ",").compactMap { Double($0) }
            guard p.count == 4, p.allSatisfy(\.isFinite) else { return nil }
            return p.enumerated().map { i, v in i % 2 == 0 ? min(1,max(0,v)) : min(2,max(-1,v)) }
        }
    }
    static func parts(_ value: String?) -> (temporal: String, spatial: Double) {
        let tokens = (value ?? "linear").split(separator: "|", omittingEmptySubsequences: false)
        let temporal = tokens.first.map(String.init) ?? "linear"
        let spatial = tokens.count > 1 ? (Double(tokens[1]) ?? 0) : 0
        return (temporal, spatial.isFinite ? min(1, max(-1, spatial)) : 0)
    }
    static func handles(_ value: String?) -> [Double]? {
        let tokens = (value ?? "").split(separator:"|",omittingEmptySubsequences:false)
        guard tokens.count >= 3 else { return nil }
        let values = tokens[2].split(separator:",").compactMap { Double($0) }
        guard values.count == 4,values.allSatisfy(\.isFinite) else { return nil }
        return values.map { min(3,max(-3,$0)) }
    }

    static func combined(temporal: String, spatial: Double, handles: [Double]? = nil) -> String {
        if let handles,handles.count == 4,handles.allSatisfy(\.isFinite) {
            return temporal+"|0|"+handles.map { String(min(3,max(-3,$0))) }.joined(separator:",")
        }
        return spatial == 0 ? temporal : temporal + "|" + String(spatial)
    }

    static func spatialControls(from a: MotionPoint,to b: MotionPoint) -> [CGPoint] {
        let bend = parts(a.easing).spatial
        let h = handles(a.easing) ?? [1.0/3,2*bend/3,2.0/3,2*bend/3]
        let dx = b.x-a.x,dy = b.y-a.y
        return [CGPoint(x:a.x+dx*h[0]-dy*h[1],y:a.y+dy*h[0]+dx*h[1]),
                CGPoint(x:a.x+dx*h[2]-dy*h[3],y:a.y+dy*h[2]+dx*h[3])]
    }

    static func spatialCoefficients(_ point: CGPoint,from a: MotionPoint,to b: MotionPoint) -> (Double,Double)? {
        let dx=b.x-a.x,dy=b.y-a.y, norm=dx*dx+dy*dy
        guard norm>0.00000001 else { return nil }
        let x=Double(point.x)-a.x,y=Double(point.y)-a.y
        return (min(3,max(-3,(x*dx+y*dy)/norm)),min(3,max(-3,(-x*dy+y*dx)/norm)))
    }
    static func bezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> String {
        "bezier:" + [x1,y1,x2,y2].map { String($0) }.joined(separator: ",")
    }
    static func progress(_ value: String?, at raw: Double) -> Double {
        let t = min(1, max(0, raw))
        if t == 0 || t == 1 { return t }
        let id = parts(value).temporal
        if id.hasPrefix("reverse:") {
            // 중첩된 반전 문자열도 재귀 없이 처리합니다.
            var base = id[...]
            var reversed = false
            while base.hasPrefix("reverse:") { base = base.dropFirst(8); reversed.toggle() }
            return reversed ? 1 - progress(String(base), at: 1 - t) : progress(String(base), at: t)
        }
        if id.hasPrefix("bezier:") {
            let p = id.dropFirst(7).split(separator: ",").compactMap { Double($0) }
            if p.count == 4, p.allSatisfy(\.isFinite) {
                let x1 = min(1,max(0,p[0])), x2 = min(1,max(0,p[2]))
                func cubic(_ u: Double, _ a: Double, _ b: Double) -> Double {
                    let v = 1-u
                    return 3*v*v*u*a + 3*v*u*u*b + u*u*u
                }
                var lo = 0.0, hi = 1.0
                for _ in 0..<18 {
                    let mid = (lo+hi)/2
                    if cubic(mid,x1,x2) < t { lo = mid } else { hi = mid }
                }
                return cubic((lo+hi)/2,min(2,max(-1,p[1])),min(2,max(-1,p[3])))
            }
        }
        switch id {
        case "easeIn": return t*t
        case "easeOut": return 1-(1-t)*(1-t)
        case "easeInOut": return t*t*(3-2*t)
        case "hold": return 0
        case "overshoot": let u = t-1; return 1+2.70158*u*u*u+1.70158*u*u
        case "elastic": return pow(2,-10*t)*sin((t*10-0.75)*2*Double.pi/3)+1
        case "bounce":
            let n = 7.5625, d = 2.75
            if t < 1/d { return n*t*t }
            if t < 2/d { let u=t-1.5/d; return n*u*u+0.75 }
            if t < 2.5/d { let u=t-2.25/d; return n*u*u+0.9375 }
            let u=t-2.625/d; return n*u*u+0.984375
        default: return t
        }
    }
    static func sample(from a: MotionPoint, to b: MotionPoint, progress raw: Double) -> CGPoint {
        let t = progress(a.easing, at: raw)
        if handles(a.easing) != nil {
            let control = spatialControls(from:a,to:b), u=1-t
            let x = u*u*u*a.x+3*u*u*t*control[0].x+3*u*t*t*control[1].x+t*t*t*b.x
            let y = u*u*u*a.y+3*u*u*t*control[0].y+3*u*t*t*control[1].y+t*t*t*b.y
            return CGPoint(x:x,y:y)
        }
        let bend = parts(a.easing).spatial
        let dx = b.x-a.x, dy = b.y-a.y
        let spatial = 2*(1-t)*t*bend
        return CGPoint(x: a.x+dx*t-dy*spatial, y: a.y+dy*t+dx*spatial)
    }
}


extension EditClip {
    var motionColorFallback: [String: Double] {
        ["brightness": brightness ?? 0, "contrast": contrast ?? 1, "saturation": saturation ?? 1,
         "exposure": exposure ?? 0, "warmth": warmth ?? 0, "hue": hue ?? 0, "filterIntensity": filterIntensity ?? 1]
    }

    var motionPropertyFallback: [String: Double] {
        var values = motionColorFallback
        values["effectIntensity"] = 1
        values["maskScale"] = advancedMask?.scale ?? 1
        values["maskX"] = advancedMask?.x ?? 0.5
        values["maskY"] = advancedMask?.y ?? 0.5
        values["maskFeather"] = advancedMask?.feather ?? 0
        values["chromaStrength"] = advancedChroma?.tolerance ?? 0.36
        return values
    }

    func applyingMotionColor(_ values: [String: Double], tracks: VisualMotionTracks) -> EditClip {
        var result = self
        for channel in VisualMotionChannel.colorChannels where tracks[channel]?.isEmpty == false {
            let value = values[channel.rawValue]
            switch channel {
            case .brightness: result.brightness = value
            case .contrast: result.contrast = value
            case .saturation: result.saturation = value
            case .exposure: result.exposure = value
            case .warmth: result.warmth = value
            case .hue: result.hue = value
            case .filterIntensity: result.filterIntensity = value
            default: break
            }
        }
        return result
    }

    func animatedColor(at localTime: Double) -> EditClip {
        guard let tracks = mainMotion, tracks.colorTracks?.isEmpty == false else { return self }
        let storage = start + min(duration,max(0,localTime))*min(10,max(0.25,speed))
        let values = tracks.value(at: storage, fallback: VisualMotionValue(colorValues: motionColorFallback)).colorValues
        var result = self
        for channel in VisualMotionChannel.colorChannels where tracks[channel]?.isEmpty == false {
            let value = values[channel.rawValue]
            switch channel {
            case .brightness: result.brightness = value
            case .contrast: result.contrast = value
            case .saturation: result.saturation = value
            case .exposure: result.exposure = value
            case .warmth: result.warmth = value
            case .hue: result.hue = value
            case .filterIntensity: result.filterIntensity = value
            default: break
            }
        }
        return result
    }
}


// 복사 데이터는 프로젝트 초 단위로 저장해 배속이 다른 클립에도 같은 재생 길이로 붙여넣습니다.
struct MotionKeyClipboard: Codable, Equatable {
    var channels: [String: [MotionPoint]]
    var duration: Double

    init?(tracks: VisualMotionTracks, selection: Set<MotionKeyReference>, rate: Double) {
        guard rate.isFinite, rate > 0, let first = selection.map(\.time).min(),
              let last = selection.map(\.time).max(), first.isFinite, last.isFinite else { return nil }
        var channels: [String: [MotionPoint]] = [:]
        for channel in VisualMotionChannel.allCases {
            let points = (tracks[channel] ?? []).filter { selection.contains(MotionKeyReference(channel: channel, time: $0.time)) }
            if !points.isEmpty {
                channels[channel.rawValue] = points.map { p in var copy = p; copy.time = (p.time-first)/rate; return copy }
            }
        }
        guard !channels.isEmpty else { return nil }
        self.channels = channels
        self.duration = (last-first)/rate
    }

    func reversed() -> Self {
        var result = self
        for (channel, points) in channels {
            let ordered = points.sorted { $0.time < $1.time }
            result.channels[channel] = ordered.indices.reversed().map { i in
                var p = ordered[i]
                p.time = duration-p.time
                if i > 0 {
                    let curve = MotionInterpolation.parts(ordered[i-1].easing)
                    let reversed = curve.temporal.hasPrefix("reverse:") ? String(curve.temporal.dropFirst(8)) : "reverse:" + curve.temporal
                    let handles = MotionInterpolation.handles(ordered[i-1].easing).map { [1-$0[2],-$0[3],1-$0[0],-$0[1]] }
                    p.easing = MotionInterpolation.combined(temporal: reversed, spatial: -curve.spatial, handles: handles)
                } else { p.easing = nil }
                return p
            }
        }
        return result
    }
}

struct MotionUserPreset: Codable, Identifiable {
    var id = UUID()
    var name: String
    var clipboard: MotionKeyClipboard
}

extension VisualMotionTracks {
    // 선택 전체를 먼저 검증하고, 경계를 넘거나 기존 키와 충돌할 경우 아무것도 적용하지 않습니다.
    mutating func paste(_ clipboard: MotionKeyClipboard, at start: Double, rate: Double,
                        in range: ClosedRange<Double>, allowed: [VisualMotionChannel],
                        scale: Double = 1, replacing selection: Set<MotionKeyReference> = []) -> Set<MotionKeyReference>? {
        guard start.isFinite, rate.isFinite, rate > 0, scale.isFinite, scale > 0 else { return nil }
        var result = self
        result.deleteSelection(selection)
        var inserted = Set<MotionKeyReference>()
        for (name, points) in clipboard.channels {
            guard let channel = VisualMotionChannel(rawValue: name), allowed.contains(channel) else { return nil }
            var next = result[channel] ?? []
            for point in points {
                var copy = point
                copy.time = start + point.time * rate * scale
                guard copy.time.isFinite, copy.x.isFinite, copy.y.isFinite, range.contains(copy.time),
                      !next.contains(where: { abs($0.time-copy.time) < 0.000001 }) else { return nil }
                next.append(copy)
                inserted.insert(MotionKeyReference(channel: channel, time: copy.time))
            }
            result[channel] = next
        }
        guard !inserted.isEmpty else { return nil }
        self = result
        return inserted
    }
}
