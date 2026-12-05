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
