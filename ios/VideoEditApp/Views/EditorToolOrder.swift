import SwiftUI

// 저장 키는 언어, 프로젝트 및 선택 항목 ID와 무관하다.
enum EditorToolOrderGroup: String, CaseIterable, Identifiable, Hashable {
    case global, mainVideo, textCreation, text, sticker, audio, videoLayer, pipVideo, drawing
    var id: String { rawValue }

    var title: AppString {
        switch self {
        case .global: return .allTools
        case .mainVideo: return .editVideo
        case .textCreation: return .addText
        case .text: return .editText_023eaa
        case .sticker: return .editSticker
        case .audio: return .editAudio
        case .videoLayer: return .videoLayer
        case .pipVideo: return .editVideoLayer
        case .drawing: return .freehandDrawing
        }
    }
}

enum EditorToolbarExtra: String, Hashable {
    case selectedVideoDelete, photoDuration, multiSelect, editCompoundMembers, compoundDelete, addText, splitText, duplicate, delete, more
    case autoCaptions, translateCaptions, manageTranslationGroups, importSrt, exportSrt, autoCaptionsAndTranslation
    case changeSticker, splitSticker, transformSticker, animateSticker, trackSticker, bringToFront
    case splitDrawing, editDrawing, drawingOrder, drawingKeyframes
    case splitAudio, speedAudio, volumeAudio, fadeAudio, unlink, relink, voiceNoise, alignAudio
    case addPip, layout, manageLayers
}

enum EditorToolbarCommand: Hashable {
    case primary(EditorPrimaryTool)
    case video(SharedVideoTool)
    case text(SharedTextTool)
    case extra(EditorToolbarExtra)

    var storageID: String {
        switch self {
        case .primary(let tool): return "primary." + tool.rawValue
        case .video(let tool): return "video." + tool.rawValue
        case .text(let tool): return "text." + tool.rawValue
        case .extra(let tool): return tool.rawValue
        }
    }
}

struct EditorToolbarItem: Identifiable, Hashable {
    let command: EditorToolbarCommand
    let title: AppString
    let icon: String
    var id: String { command.storageID }
}

enum EditorToolOrderCatalog {
    private static func extra(_ command: EditorToolbarExtra, _ title: AppString, _ icon: String) -> EditorToolbarItem {
        EditorToolbarItem(command: .extra(command), title: title, icon: icon)
    }
    private static let photoDuration = extra(.photoDuration, .photoDuration, "clock")
    private static let addText = extra(.addText, .addText, "text.badge.plus")
    private static let duplicate = extra(.duplicate, .duplicate, "plus.square.on.square")
    private static let delete = extra(.delete, .delete, "trash")
    private static let more = extra(.more, .more_6e50be, "ellipsis")
    private static let video = SharedVideoTool.allCases.map {
        EditorToolbarItem(command: .video($0), title: $0.titleKey, icon: $0.icon)
    }
    private static let textTools = SharedTextTool.allCases.filter { [.input, .style, .font, .color, .background, .animation].contains($0) }.map {
        EditorToolbarItem(command: .text($0), title: $0 == .input ? .edit_3537f0 : $0.titleKey,
                          icon: $0.displayIcon(editingExisting: true))
    }
    static let groups: [EditorToolOrderGroup: [EditorToolbarItem]] = [
        .global: EditorVideoMenuCatalog.globalTools.map { icon, tool in
            EditorToolbarItem(command: .primary(tool), title: tool == .trim ? .edit : tool == .capture ? .frameTools : tool.titleKey, icon: icon)
        } + [extra(.selectedVideoDelete, .deleteMainClip, "trash")],
        .mainVideo: [photoDuration, extra(.editCompoundMembers, .p1EditMembers, "square.stack")] + video.filter { $0.command != .video(.delete) && $0.command != .video(.volume) } + [extra(.multiSelect, .p1MultiSelect, "checkmark.circle"), extra(.compoundDelete, .delete, "trash")],
        .pipVideo: [photoDuration] + video,
        .textCreation: [addText, extra(.autoCaptions, .autoCaptions, "captions.bubble"),
                        extra(.translateCaptions, .autoTranslation, "character.bubble"),
                        extra(.importSrt, .importSrt, "square.and.arrow.down"),
                        extra(.exportSrt, .exportSrt, "square.and.arrow.up")],
        .text: Array(textTools.prefix(1)) + [extra(.splitText, .split, "scissors")] + Array(textTools.dropFirst()) + [duplicate, delete, more],
        .sticker: [extra(.changeSticker, .change, "face.smiling"), extra(.splitSticker, .split, "scissors"),
                   extra(.transformSticker, .transform, "arrow.up.left.and.arrow.down.right"),
                   extra(.animateSticker, .animation, "sparkles"),
                   extra(.trackSticker, .subjectTracking, "viewfinder"), duplicate,
                   delete, more],
        .audio: [extra(.splitAudio, .split, "scissors"), extra(.speedAudio, .speed, "speedometer"),
                 extra(.volumeAudio, .volume, "speaker.wave.2"), extra(.fadeAudio, .fade, "waveform.path"),
                 duplicate, extra(.unlink, .unlink, "link"), extra(.relink, .relink, "link.badge.plus"),
                 extra(.voiceNoise, .voiceNoise, "mic"), delete],
        .videoLayer: [extra(.addPip, .addPip, "plus.rectangle.on.rectangle"),
                      extra(.layout, .layout, "square.grid.2x2"), extra(.manageLayers, .manageLayers, "square.3.layers.3d")],
        .drawing: [extra(.splitDrawing, .split, "scissors"), extra(.editDrawing, .edit_3537f0, "pencil.tip"),
                   extra(.transformSticker, .transform, "arrow.up.left.and.arrow.down.right"),
                   extra(.animateSticker, .animation, "sparkles"), extra(.drawingKeyframes, .keyframes, "diamond"), more]
    ]

    static func items(_ group: EditorToolOrderGroup) -> [EditorToolbarItem] { groups[group] ?? [] }
}

// 정규화는 저장값 변경 시에만 수행한다. 재생/스크럽마다 JSON을 읽거나 정렬하지 않는다.
struct EditorToolOrder {
    static let preferenceKey = "editor.tools.customOrder.v1"
    private let saved: [String: [String]]
    private let resolved: [EditorToolOrderGroup: [EditorToolbarItem]]

    init(data: Data = Data()) {
        let decoded = (try? JSONDecoder().decode([String: [String]].self, from: data)) ?? [:]
        saved = decoded
        resolved = Dictionary(uniqueKeysWithValues: EditorToolOrderGroup.allCases.map { group in
            (group, Self.normalized(decoded[group.rawValue] ?? [], catalog: EditorToolOrderCatalog.items(group)))
        })
    }
    static func normalized(_ stored: [String], catalog: [EditorToolbarItem]) -> [EditorToolbarItem] {
        let byID = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) })
        var seen = Set<String>()
        let ordered = stored.compactMap { id -> EditorToolbarItem? in
            guard let item = byID[id], seen.insert(id).inserted else { return nil }
            return item
        }
        return ordered + catalog.filter { seen.insert($0.id).inserted }
    }

    func items(_ group: EditorToolOrderGroup) -> [EditorToolbarItem] { resolved[group] ?? [] }
    func data(replacing group: EditorToolOrderGroup, with ids: [String]?) -> Data? {
        var updated = saved
        updated[group.rawValue] = ids.map { Self.normalized($0, catalog: EditorToolOrderCatalog.items(group)).map(\.id) }
        return try? JSONEncoder().encode(updated)
    }
}

struct EditorToolOrderSettingsView: View {
    @AppStorage(EditorToolOrder.preferenceKey) private var stored = Data()
    @Environment(\.locale) private var displayLocale

    var body: some View {
        let _ = displayLocale
        Form {
            Section {
                ForEach(EditorToolOrderGroup.allCases) { group in
                    NavigationLink {
                        EditorToolOrderGroupView(group: group)
                    } label: { Text(group.title.localized) }
                }
            } footer: { Text(AppString.toolOrderHint.localized) }
            Section {
                Button(AppString.resetAll.localized) { stored = Data() }
            }
        }
        .frameSettingsPage(.toolOrder)
    }
}

private struct EditorToolOrderGroupView: View {
    let group: EditorToolOrderGroup
    @AppStorage(EditorToolOrder.preferenceKey) private var stored = Data()
    @Environment(\.locale) private var displayLocale

    var body: some View {
        let _ = displayLocale
        let order = EditorToolOrder(data: stored)
        let items = order.items(group)
        List {
            Section {
                ForEach(items) { item in
                    FrameSettingsLabel(item.title, icon: item.icon)
                        .accessibilityAction(named: Text(AppString.moveUp.localized)) { move(item, by: -1) }
                        .accessibilityAction(named: Text(AppString.moveDown.localized)) { move(item, by: 1) }
                }.onMove { from, to in
                    var updated = items
                    updated.move(fromOffsets: from, toOffset: to)
                    save(updated)
                }
            } footer: { Text(AppString.toolOrderHint.localized) }
            Section {
                Button(AppString.resetToolOrder.localized) {
                    if let data = order.data(replacing: group, with: nil) { stored = data }
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .frameSettingsPage(group.title)
    }

    private func move(_ item: EditorToolbarItem, by delta: Int) {
        var items = EditorToolOrder(data: stored).items(group)
        guard let from = items.firstIndex(where: { $0.id == item.id }), items.indices.contains(from + delta) else { return }
        items.swapAt(from, from + delta)
        save(items)
    }
    private func save(_ items: [EditorToolbarItem]) {
        if let data = EditorToolOrder(data: stored).data(replacing: group, with: items.map(\.id)) { stored = data }
    }
}
