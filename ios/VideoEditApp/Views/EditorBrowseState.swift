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
    var effect = EditorBrowseFilter(category: "인기")
    var color = EditorBrowseFilter(category: "인기")
    var transition = EditorBrowseFilter(category: "인기")
    var sticker = EditorBrowseFilter(category: "인기")
    var font = EditorBrowseFilter(category: "")
    var audio: [String: EditorBrowseFilter] = [:]
    var audioFavoritesScope = "즐겨찾기"
    var audioSelection: [String: String] = [:]
    var canvasVisited = false
    var textAnimationTab = "인"
    var stickerAnimationTab = "인"
    var appliedEffectSelection: [UUID: UUID] = [:]
    var effectAppliedTabs: [UUID: Bool] = [:]
    var transitionTabs: [String: String] = [:]
    // 항목 위치는 화면 자체를 다시 렌더링할 필요가 없는 정보입니다.
    // 필터/검색은 @State로 갱신하고 스크롤 쓰기는 이 세션의 가벼운 참조 저장소에만 기록합니다.
    private final class AnchorStore {
        var anchors: [EditorBrowseKey: String] = [:]
        var recentKeys: [EditorBrowseKey] = []
    }
    private let positions = AnchorStore()
    static let maxContexts = 128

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

    static func validEffectSelection(selected: UUID?, browsing: UUID?, available: [UUID]) -> UUID? {
        [selected, browsing].compactMap { $0 }.first { available.contains($0) }
    }

    func audioFilter(for page: String) -> EditorBrowseFilter {
        audio[page] ?? EditorBrowseFilter(category: "전체")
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
