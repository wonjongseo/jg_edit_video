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

struct TextFontBrowser: View {
    let choices: [TextFontChoice]
    let current: CanvasOverlay
    let onSelect: (TextFontChoice) -> Void
    @Environment(\.dismiss) private var dismiss
    @Binding var search: String
    @Binding var browseMemory: EditorBrowseMemory

    private var visibleChoices: [TextFontChoice] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return choices }
        return choices.filter { $0.title.localizedCaseInsensitiveContains(query) || ($0.name ?? "").localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(visibleChoices) { choice in
                        VStack(spacing: 0) {
                            Button {
                                onSelect(choice)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(choice.title).font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(AppTheme.primaryText)
                                        Text(current.text?.isEmpty == false ? String((current.text ?? "").prefix(22)) : "Aa 한글 日本語")
                                            .font(choice.name.map { Font.custom($0, size: 23) } ?? Font.system(size: 23, weight: .semibold))
                                            .foregroundStyle(AppTheme.primaryText).lineLimit(1)
                                    }
                                    Spacer()
                                    if choice.file != nil {
                                        Image(systemName: "doc").foregroundStyle(AppTheme.secondaryText).accessibilityLabel("가져온 글꼴")
                                    }
                                    if choice.matches(current) { Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent) }
                                }.contentShape(Rectangle()).padding(.vertical, 4)
                            }.buttonStyle(.plain)
                                .accessibilityAddTraits(choice.matches(current) ? .isSelected : [])
                            Divider()
                        }.id(choice.id)
                    }
                }.scrollTargetLayout().padding(.horizontal, 16)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "font.all", search: search),
                                   validIDs: visibleChoices.map(\.id), preserveViewIdentity: true)
                .scrollDismissesKeyboard(.interactively)
            .searchable(text: $search, prompt: "글꼴 검색")
            .navigationTitle("모든 글꼴")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { EditorHeaderActionButton(.cancel, label: "글꼴 목록 닫기") { dismiss() } } }
        }
    }
}
