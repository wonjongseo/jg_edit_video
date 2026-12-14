import SwiftUI
import UIKit
import AVKit
import PhotosUI
import Photos
import UniformTypeIdentifiers
import ImageIO
import Speech
import Translation
import AudioToolbox
import Vision

// 탐색 정보는 편집 세션에서만 유지합니다. 프로젝트 데이터/Undo에는 포함되지 않습니다.
struct EditorBrowseKey: Hashable {
    var page: String
    var category: String = ""
    var search: String = ""
}

struct EditorBrowseFilter: Equatable {
    var category: String
    var query = ""
    var searchVisible = false
}

struct EditorBrowseMemory {
    var effect = EditorBrowseFilter(category: AppString.popular.rawValue)
    var color = EditorBrowseFilter(category: AppString.popular.rawValue)
    var transition = EditorBrowseFilter(category: AppString.popular.rawValue)
    var sticker = EditorBrowseFilter(category: AppString.popular.rawValue)
    var font = EditorBrowseFilter(category: "")
    var audio: [String: EditorBrowseFilter] = [:]
    var audioFavoritesScope = AppString.favorites.rawValue
    var audioSelection: [String: String] = [:]
    var canvasVisited = false
    var textAnimationTab: EditorPanelTab = .entrance
    var stickerAnimationTab: EditorPanelTab = .entrance
    var appliedEffectSelection: [UUID: UUID] = [:]
    var effectAppliedTabs: [UUID: Bool] = [:]
    var transitionTabs: [String: EditorPanelTab] = [:]
    // 항목 위치는 화면 자체를 다시 렌더링할 필요가 없는 정보입니다.
    // 필터/검색은 @State로 갱신하고 스크롤 쓰기는 이 세션의 가벼운 참조 저장소에만 기록합니다.
    private final class AnchorStore {
        var anchors: [EditorBrowseKey: String] = [:]
        var recentKeys: [EditorBrowseKey] = []
        var audioOffsets: [EditorBrowseKey: CGFloat] = [:]
        var recentAudioKeys: [EditorBrowseKey] = []
        var toolOffsets: [String: CGFloat] = [:]
        var recentTrackToolScopes: [String] = []
    }
    private let positions = AnchorStore()
    static let maxContexts = 128
    static let globalToolScope = "global.tools"

    init() {}

    func anchor(for key: EditorBrowseKey, validIDs: [String]? = nil) -> String? {
        guard let id = positions.anchors[key], validIDs?.contains(id) != false else { return nil }
        return id
    }

    // 뷰가 사라지면서 nil을 보내더라도 마지막 유효한 항목을 보존합니다.
    func remember(_ id: String?, for key: EditorBrowseKey, validIDs: [String]? = nil) {
        guard let id, validIDs?.contains(id) != false else { return }
        guard positions.anchors[key] != id else { return }
        positions.anchors[key] = id
        positions.recentKeys.removeAll { $0 == key }
        positions.recentKeys.append(key)
        while positions.recentKeys.count > Self.maxContexts {
            let oldest = positions.recentKeys.removeFirst()
            positions.anchors.removeValue(forKey: oldest)
        }
    }

    // 음악/효과음/즐겨찾기: 검색·카테고리별 실제 세로 오프셋. 화면 크기 보정은 기록하지 않습니다.
    func audioOffset(for key: EditorBrowseKey) -> CGFloat {
        positions.audioOffsets[key] ?? 0
    }

    func rememberAudioOffset(_ value: CGFloat, for key: EditorBrowseKey) {
        guard value.isFinite, value >= 0 else { return }
        positions.audioOffsets[key] = value
        positions.recentAudioKeys.removeAll { $0 == key }
        positions.recentAudioKeys.append(key)
        while positions.recentAudioKeys.count > Self.maxContexts {
            positions.audioOffsets.removeValue(forKey: positions.recentAudioKeys.removeFirst())
        }
    }

    static func clampedAudioOffset(_ value: CGFloat, maximum: CGFloat) -> CGFloat {
        clampedToolOffset(value, maximum: maximum)
    }

    // 전체 도구는 항목 ID가 아니라 가로 스크롤의 실제 좌표를 기억합니다.
    func toolOffset(for scope: String) -> CGFloat {
        positions.toolOffsets[scope] ?? 0
    }

    func rememberToolOffset(_ value: CGFloat, for scope: String) {
        guard value.isFinite, value >= 0 else { return }
        positions.toolOffsets[scope] = value
        if scope.hasPrefix("track.") {
            positions.recentTrackToolScopes.removeAll { $0 == scope }
            positions.recentTrackToolScopes.append(scope)
            while positions.recentTrackToolScopes.count > Self.maxContexts {
                positions.toolOffsets.removeValue(forKey:positions.recentTrackToolScopes.removeFirst())
            }
        }
    }

    func clearToolOffsets() {
        positions.toolOffsets.removeAll()
        positions.recentTrackToolScopes.removeAll()
    }

    func forgetToolOffset(for scope: String) {
        positions.toolOffsets.removeValue(forKey: scope)
        positions.recentTrackToolScopes.removeAll { $0 == scope }
    }

    static func trackToolScope(_ kind: String, id: UUID) -> String { "track.\(kind).\(id.uuidString)" }

    static func clampedToolOffset(_ value: CGFloat, maximum: CGFloat) -> CGFloat {
        guard value.isFinite, maximum.isFinite else { return 0 }
        return min(max(0, maximum), max(0, value))
    }

    static func validEffectSelection(selected: UUID?, browsing: UUID?, available: [UUID]) -> UUID? {
        [selected, browsing].compactMap { $0 }.first { available.contains($0) }
    }

    func audioFilter(for page: String) -> EditorBrowseFilter {
        audio[page] ?? EditorBrowseFilter(category: AppString.all.rawValue)
    }
}

// 스크롤 ID는 ScrollView의 로컬 상태입니다. 바깥쪽 탐색 저장소는 복원과 기록에만 사용합니다.
extension View {
    @ViewBuilder
    func editorBrowsePosition(_ memory: Binding<EditorBrowseMemory>, key: EditorBrowseKey,
                              validIDs: [String]? = nil, anchor: UnitPoint = .top,
                              preserveViewIdentity: Bool = false) -> some View {
        if preserveViewIdentity {
            modifier(EditorLocalBrowsePosition(memory: memory.wrappedValue, key: key, validIDs: validIDs, anchor: anchor))
        } else {
            modifier(EditorLocalBrowsePosition(memory: memory.wrappedValue, key: key, validIDs: validIDs, anchor: anchor)).id(key)
        }
    }
}

struct EditorLocalBrowsePosition: ViewModifier {
    let memory: EditorBrowseMemory
    let key: EditorBrowseKey
    let validIDs: [String]?
    let anchor: UnitPoint
    @Environment(\.editorPanelResizing) private var resizing
    @State private var position: String?

    init(memory: EditorBrowseMemory, key: EditorBrowseKey, validIDs: [String]?, anchor: UnitPoint) {
        self.memory = memory
        self.key = key
        self.validIDs = validIDs
        self.anchor = anchor
        _position = State(initialValue: memory.anchor(for: key, validIDs: validIDs))
    }

    func body(content: Content) -> some View {
        content.scrollPosition(id: $position, anchor: anchor)
            .onChange(of: key) { _, newKey in
                position = memory.anchor(for: newKey, validIDs: validIDs) ?? validIDs?.first
            }
            .onChange(of: validIDs) { _, ids in
                if let position, ids?.contains(position) == false { self.position = nil }
            }
            .onChange(of: position) { _, id in
                guard !resizing else { return }
                memory.remember(id, for: key, validIDs: validIDs)
            }
            .onChange(of: resizing) { _, active in
                if !active { memory.remember(position, for: key, validIDs: validIDs) }
            }
    }
}


// SwiftUI iOS 17에서도 부분적으로 보이는 버튼까지 같은 위치에 복원합니다.
// UIScrollView의 실제 사용자 스크롤만 저장하며 뷰 제거/초기 레이아웃의 0은 무시합니다.
struct EditorToolScrollMemoryBridge: UIViewRepresentable {
    let memory: EditorBrowseMemory
    let scope: String

    final class Probe: UIView {
        var onLayout: (() -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            onLayout?()
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            onLayout?()
        }
    }

    final class Coordinator {
        var configuration: EditorToolScrollMemoryBridge
        weak var probe: Probe?
        weak var scroll: UIScrollView?
        var offsetObservation: NSKeyValueObservation?
        var sizeObservation: NSKeyValueObservation?
        var restored = false
        var queued = false
        var detached = false

        init(_ configuration: EditorToolScrollMemoryBridge) {
            self.configuration = configuration
        }

        func scheduleRestore() {
            guard !queued, !detached else { return }
            queued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.queued = false
                self.attachAndRestore()
            }
        }

        func attachAndRestore() {
            guard !detached, let probe, probe.window != nil else { return }
            var ancestor = probe.superview
            var target: UIScrollView?
            while let view = ancestor {
                if let candidate = view as? UIScrollView {
                    target = candidate
                    break
                }
                ancestor = view.superview
            }
            guard let target else { return }
            if scroll !== target {
                offsetObservation = nil
                sizeObservation = nil
                scroll = target
                restored = false
                offsetObservation = target.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                    // UIKit의 스크롤 및 레이아웃 갱신은 메인 스레드에서 발생합니다.
                    self?.recordUserOffset()
                }
                sizeObservation = target.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
                    self?.scheduleRestore()
                }
            }
            guard !target.isTracking, !target.isDragging, !target.isDecelerating, target.bounds.width > 0, target.contentSize.width > 0,
                  probe.bounds.width > 0,
                  target.contentSize.width + 1 >= probe.bounds.width else { return }
            let inset = target.adjustedContentInset
            let maximum = target.contentSize.width + inset.left + inset.right - target.bounds.width
            let value = EditorBrowseMemory.clampedToolOffset(configuration.memory.toolOffset(for: configuration.scope), maximum: maximum)
            // 복원 자체는 사용자 스크롤로 기록하지 않습니다.
            if !restored || abs(target.contentOffset.x + inset.left - value) > 1 {
                target.setContentOffset(CGPoint(x: value - inset.left, y: target.contentOffset.y), animated: false)
            }
            restored = true
        }

        func recordUserOffset() {
            guard !detached, restored, probe?.window != nil, let scroll,
                  scroll.isDragging || scroll.isDecelerating else { return }
            let inset = scroll.adjustedContentInset
            let maximum = scroll.contentSize.width + inset.left + inset.right - scroll.bounds.width
            let value = EditorBrowseMemory.clampedToolOffset(scroll.contentOffset.x + inset.left, maximum: maximum)
            configuration.memory.rememberToolOffset(value, for: configuration.scope)
        }

        func detach() {
            detached = true
            probe?.onLayout = nil
            offsetObservation = nil
            sizeObservation = nil
            scroll = nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Probe {
        let probe = Probe(frame: .zero)
        probe.isUserInteractionEnabled = false
        probe.backgroundColor = .clear
        let coordinator = context.coordinator
        coordinator.probe = probe
        probe.onLayout = { [weak coordinator] in coordinator?.scheduleRestore() }
        coordinator.scheduleRestore()
        return probe
    }

    func updateUIView(_ uiView: Probe, context: Context) {
        if context.coordinator.configuration.scope != scope {
            // UIKit 스크롤 뷰가 재사용되어도 이전 대상의 좌표가 새 ID에 저장되지 않습니다.
            context.coordinator.restored = false
        }
        context.coordinator.configuration = self
        context.coordinator.scheduleRestore()
    }

    static func dismantleUIView(_ uiView: Probe, coordinator: Coordinator) {
        coordinator.detach()
    }
}


// 오디오·스티커 카탈로그: 항목 ID 자동 정렬 대신 실제 UIScrollView의 축별 위치를
// 세션에 기억합니다. 패널 크기 보정과 사용자 스크롤을 분리합니다.
// 기존 오디오 호출은 세로 기본값을 유지하고 스티커 가로 행만 축을 명시합니다.
struct EditorAudioCatalogScrollBridge: UIViewRepresentable {
    let memory: EditorBrowseMemory
    let key: EditorBrowseKey
    var axis: Axis = .vertical
    @Environment(\.editorPanelResizing) private var resizing

    final class Coordinator {
        var memory: EditorBrowseMemory
        var key: EditorBrowseKey
        let axis: Axis
        var resizing: Bool
        weak var probe: EditorToolScrollMemoryBridge.Probe?
        weak var scroll: UIScrollView?
        var offsetObservation: NSKeyValueObservation?
        var boundsObservation: NSKeyValueObservation?
        var sizeObservation: NSKeyValueObservation?
        var desiredOffset: CGFloat
        var viewport: CGSize = .zero
        var pendingRestore = true
        var restoring = false
        var queued = false
        var detached = false

        init(memory: EditorBrowseMemory, key: EditorBrowseKey, resizing: Bool, axis: Axis) {
            self.memory = memory
            self.key = key
            self.axis = axis
            self.resizing = resizing
            desiredOffset = memory.audioOffset(for: key)
        }

        func update(memory: EditorBrowseMemory, key: EditorBrowseKey, resizing: Bool) {
            if self.key != key {
                desiredOffset = memory.audioOffset(for: key)
                pendingRestore = true
            }
            if self.resizing != resizing { pendingRestore = true }
            self.memory = memory
            self.key = key
            self.resizing = resizing
            if pendingRestore || scroll == nil { scheduleRestore() }
        }

        func scheduleRestore() {
            guard !queued, !detached else { return }
            queued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.queued = false
                self.attachAndRestore()
            }
        }

        private func maximum(_ target: UIScrollView) -> CGFloat {
            let inset = target.adjustedContentInset
            if axis == .horizontal {
                return max(0, target.contentSize.width + inset.left + inset.right - target.bounds.width)
            }
            return max(0, target.contentSize.height + inset.top + inset.bottom - target.bounds.height)
        }

        private func offset(_ target: UIScrollView) -> CGFloat {
            let coordinate = axis == .horizontal
                ? target.contentOffset.x + target.adjustedContentInset.left
                : target.contentOffset.y + target.adjustedContentInset.top
            return EditorBrowseMemory.clampedAudioOffset(coordinate, maximum: maximum(target))
        }

        private func userScrolling(_ target: UIScrollView) -> Bool {
            target.isTracking || target.isDragging || target.isDecelerating
        }

        func attachAndRestore() {
            guard !detached, let probe, probe.window != nil else { return }
            var ancestor = probe.superview
            var target: UIScrollView?
            while let view = ancestor {
                if let candidate = view as? UIScrollView {
                    target = candidate
                    break
                }
                ancestor = view.superview
            }
            guard let target else { return }
            if scroll !== target {
                offsetObservation = nil
                boundsObservation = nil
                sizeObservation = nil
                scroll = target
                viewport = .zero
                pendingRestore = true
                offsetObservation = target.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                    self?.recordOffset()
                }
                boundsObservation = target.observe(\.bounds, options: [.old, .new]) { [weak self] _, change in
                    guard change.oldValue?.size != change.newValue?.size else { return }
                    self?.pendingRestore = true
                    self?.scheduleRestore()
                }
                sizeObservation = target.observe(\.contentSize, options: [.old, .new]) { [weak self] view, change in
                    guard let self else { return }
                    if self.userScrolling(view) && !self.resizing { return }
                    // LazyVStack의 최초 추정 높이가 커지면 아직 도달하지 못한 저장 위치를 복원합니다.
                    let inset = view.adjustedContentInset
                    let oldHeight = change.oldValue?.height ?? 0
                    let oldWidth = change.oldValue?.width ?? 0
                    let oldMaximum = self.axis == .horizontal
                        ? max(0, oldWidth + inset.left + inset.right - view.bounds.width)
                        : max(0, oldHeight + inset.top + inset.bottom - view.bounds.height)
                    if self.resizing || self.pendingRestore ||
                        (self.desiredOffset > oldMaximum + 0.5 && self.maximum(view) > oldMaximum + 0.5) {
                        self.pendingRestore = true
                        self.scheduleRestore()
                    }
                }
            }
            guard target.bounds.height > 0, target.contentSize.height > 0,
                  target.bounds.width > 0, target.contentSize.width > 0 else { return }
            guard pendingRestore || viewport != target.bounds.size else { return }
            // 정상 스크롤과 관성 이동을 패널 보정이 가로채지 않습니다.
            if userScrolling(target) && !resizing {
                viewport = target.bounds.size
                pendingRestore = false
                recordOffset()
                return
            }
            let value = EditorBrowseMemory.clampedAudioOffset(desiredOffset, maximum: maximum(target))
            viewport = target.bounds.size
            restoring = true
            if axis == .horizontal {
                if abs(target.contentOffset.x + target.adjustedContentInset.left - value) > 0.5 {
                    target.setContentOffset(CGPoint(x: value - target.adjustedContentInset.left,
                                                   y: target.contentOffset.y), animated: false)
                }
            } else if abs(target.contentOffset.y + target.adjustedContentInset.top - value) > 0.5 {
                target.setContentOffset(CGPoint(x: target.contentOffset.x,
                                               y: value - target.adjustedContentInset.top), animated: false)
            }
            restoring = false
            pendingRestore = false
        }

        func recordOffset() {
            guard !detached, !resizing, !restoring, !pendingRestore,
                  probe?.window != nil, let scroll, viewport == scroll.bounds.size else { return }
            // 높이 변경으로 하단에서 강제 보정된 좌표는 기록하지 않습니다.
            // 실제 드래그/휠/접근성 스크롤은 안정된 viewport에서만 기록합니다.
            desiredOffset = offset(scroll)
            memory.rememberAudioOffset(desiredOffset, for: key)
        }

        func detach() {
            detached = true
            probe?.onLayout = nil
            offsetObservation = nil
            boundsObservation = nil
            sizeObservation = nil
            scroll = nil
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(memory: memory, key: key, resizing: resizing, axis: axis)
    }

    func makeUIView(context: Context) -> EditorToolScrollMemoryBridge.Probe {
        let probe = EditorToolScrollMemoryBridge.Probe(frame: .zero)
        probe.isUserInteractionEnabled = false
        probe.backgroundColor = .clear
        let coordinator = context.coordinator
        coordinator.probe = probe
        probe.onLayout = { [weak coordinator] in coordinator?.scheduleRestore() }
        coordinator.scheduleRestore()
        return probe
    }

    func updateUIView(_ uiView: EditorToolScrollMemoryBridge.Probe, context: Context) {
        context.coordinator.update(memory: memory, key: key, resizing: resizing)
    }

    static func dismantleUIView(_ uiView: EditorToolScrollMemoryBridge.Probe, coordinator: Coordinator) {
        coordinator.detach()
    }
}
