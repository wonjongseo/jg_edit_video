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

// 편집 상태는 EditorView가 단일 소유하며 기능별 메서드만 분리합니다.
extension EditorView {
    func beginTextMode(_ existing: CanvasOverlay?, tab: String = "입력") {
        guard project.duration > 0, !overlayDraftMode, existing?.locked != true, existing?.hidden != true else { return }
        pausePlayback()
        textPreviousSelection = (activeTool, overlaySelection, selectedTrack, pipSelection)
        textModeOriginal = project.canvasOverlays
        textModeHistory = history
        textModeRedo = redoHistory
        let start = min(playhead, max(0, project.duration - 0.1))
        let item = existing ?? CanvasOverlay(text: "", x: 0.5, y: 0.5, visibleFrom: start, visibleUntil: min(project.duration, start + 3))
        if existing == nil { project.overlays = project.canvasOverlays + [item] }
        editingOverlay = item.id
        overlaySelection = item.id
        selectedTrack = .overlay(item.id)
        titleDraft = item.text ?? ""
        project.overlays = project.canvasOverlays
        activeTool = "텍스트"
        textTab = tab
        textColorTarget = "글자색"
        animationTab = browseMemory.textAnimationTab
        textAnimationPreviewTime = 0
        pipSelection = nil
        textMode = true
        let range = item.interval(duration: project.duration)
        if !range.contains(playhead) || playhead >= project.duration { seek(to: range.lowerBound) }
        textFocused = tab == "입력"
    }

    func updateTextDraft(_ change: (inout CanvasOverlay) -> Void) {
        guard textMode else { return }
        updateOverlayDraft(change)
    }

    func updateOverlayDraft(_ change: (inout CanvasOverlay) -> Void) {
        guard overlayDraftMode, let id = editingOverlay else { return }
        var overlays = project.canvasOverlays
        guard let index = overlays.firstIndex(where: { $0.id == id }) else { return }
        let previous = overlays[index]
        change(&overlays[index])
        guard overlays[index] != previous else { return }
        project.overlays = overlays
    }

    func finishTextMode(save: Bool) {
        resetOverlayMove()
        textFocused = false
        let value = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !save || value.isEmpty {
            project.overlays = textModeOriginal
            history = textModeHistory
            redoHistory = textModeRedo
            if let previous = textPreviousSelection {
                activeTool = previous.tool; overlaySelection = previous.overlay
                selectedTrack = previous.track; pipSelection = previous.pip
            } else { overlaySelection = nil; selectedTrack = nil }
        } else {
            updateTextDraft { $0.text = value }
            let final = project.canvasOverlays
            project.overlays = textModeOriginal
            history = textModeHistory; redoHistory = textModeRedo
            if final != textModeOriginal { pushUndo() }
            project.overlays = final
        }
        textMode = false; editingOverlay = nil; textPreviousSelection = nil
        persist()
    }

    func textModePanel(scrollOptions: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                EditorHeaderActionButton(.cancel, label: "텍스트 편집 취소") { finishTextMode(save: false) }
                Spacer(minLength: 0)
                VStack(spacing: 2) {
                    Text("텍스트 편집").font(.system(size: 15, weight: .semibold))
                    Text("실시간 미리보기").font(.system(size: 10))
                        .foregroundStyle(AppTheme.secondaryText)
                }
                Spacer(minLength: 0)
                EditorHeaderActionButton(.confirm, label: "텍스트 편집 완료") { finishTextMode(save: true) }
            }.padding(.horizontal, 10).padding(.vertical, 4)
            Divider()
            // 기능 이름을 표시하고 취소·완료를 스크롤 영역 밖에 배치합니다.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach([("입력", "keyboard"), ("스타일", "textformat.alt"),
                             ("색상", "paintpalette"), ("글꼴", "textformat"),
                             ("정렬", "text.alignleft"), ("애니메이션", "circle.lefthalf.filled")], id: \.0) { tab, icon in
                        Button {
                            textTab = tab
                            textFocused = tab == "입력"
                            if tab == "애니메이션" { textAnimationPreviewTime = 0 }
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: icon).font(.system(size: 19, weight: .medium))
                                Text(tab).font(.system(size: 10, weight: .medium)).lineLimit(1)
                            }
                            .frame(minWidth: 47, minHeight: 48)
                            .foregroundStyle(textTab == tab ? AppTheme.accent : AppTheme.secondaryText)
                            .background(textTab == tab ? AppTheme.accent.opacity(0.13) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 10))
                        }.accessibilityLabel(tab)
                            .accessibilityAddTraits(textTab == tab ? .isSelected : []).id(tab)
                    }
                }.scrollTargetLayout().padding(.horizontal, 10).padding(.vertical, 7)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.tabs"), anchor: .leading)
            Divider()
            if textTab == "입력" {
                TextField("여기에 입력", text: Binding(
                    get: { titleDraft },
                    set: { value in
                        titleDraft = value
                        updateTextDraft { $0.text = value }
                    }), axis: .vertical)
                    .lineLimit(1...3).focused($textFocused)
                    .padding(12).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 12))
                    .padding(12)
            } else if let item = project.canvasOverlays.first(where: { $0.id == editingOverlay }) {
                if scrollOptions {
                    ScrollView(.vertical, showsIndicators: true) { textFormatOptions(item) }
                        .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.panel", category: textTab == "애니메이션" ? textTab + ":" + animationTab : textTab))
                } else {
                    textFormatOptions(item)
                }
            }
        }.buttonStyle(.plain)
            .foregroundStyle(AppTheme.primaryText)
            .background(AppTheme.surface)
        .sheet(isPresented: $showTextFontBrowser) {
            if textMode, let item = project.canvasOverlays.first(where: { $0.id == editingOverlay }) {
                TextFontBrowser(choices: [.system] + importedTextFonts + ProjectFont.systemChoices, current: item,
                                onSelect: selectTextFont, search: $browseMemory.font.query, browseMemory: $browseMemory)
            }
        }
        .alert("사용자 지정 색상", isPresented: $showTextHexEditor) {
            TextField("RRGGBB", text: $textHexDraft)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("취소", role: .cancel) {}
            Button("적용") {
                if let hex = OverlayArtwork.normalizedHex(textHexDraft) {
                    applyTextColor(hex, background: textColorTarget == "배경색")
                }
            }.disabled(OverlayArtwork.normalizedHex(textHexDraft) == nil)
        } message: {
            Text("6자리 HEX 색상 코드를 입력하세요. 예: #FF6347")
        }
    }

    func textOption<Content: View>(_ label: String, selected: Bool,
                                           action: @escaping () -> Void,
                                           @ViewBuilder content: () -> Content) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                content()
                Text(label).font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10).frame(minWidth: 58, minHeight: 58)
            .foregroundStyle(selected ? AppTheme.accent : AppTheme.primaryText)
            .background(selected ? AppTheme.accent.opacity(0.12) : AppTheme.elevated,
                        in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 1.5))
        }.buttonStyle(.plain).accessibilityLabel(label)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    func textFormatOptions(_ item: CanvasOverlay) -> some View {
        VStack(spacing: 7) {
            if textTab == "스타일" {
                textStylePanel(item).id("style")
            } else if textTab == "색상" {
                textColorOptions(item).id("colors")
            } else if textTab == "글꼴" {
                textFontOptions(item).id("fonts")
            } else {
                if textTab == "애니메이션" {
                    HStack(spacing: 6) {
                        ForEach([("인", "등장"), ("아웃", "퇴장"), ("루프", "반복")], id: \.0) { value, label in
                            textSegment(label, selected: animationTab == value) {
                                animationTab = value
                                browseMemory.textAnimationTab = value
                                textAnimationPreviewTime = 0
                            }
                        }
                    }.padding(.horizontal, 12).padding(.top, 8).id("animation.tabs")
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        switch textTab {
                        case "정렬": textAlignmentOptions(item)
                        case "애니메이션": textAnimationOptions(item)
                        default: EmptyView()
                        }
                    }.scrollTargetLayout().padding(.horizontal, 12).padding(.vertical, 5)
                }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.options", category: textTab == "애니메이션" ? animationTab : textTab), anchor: .leading).id("options")
                if textTab == "애니메이션" {
                    textAnimationTiming(item).id("timing")
                    Button("저장 후 키프레임 편집",systemImage:"diamond") {
                        let id = item.id
                        finishTextMode(save:true)
                        beginMotionEditor(target:.overlay(id),details:true)
                    }.font(.system(size:12,weight:.semibold)).buttonStyle(.bordered).tint(AppTheme.accent)
                      .disabled(titleDraft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || item.locked == true)
                }
            }
        }.scrollTargetLayout().padding(.bottom, 8)
    }

    func textSegment(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 36)
                .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                .background(selected ? AppTheme.accent.opacity(0.15) : AppTheme.elevated,
                            in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    func textStyleOptions(_ item: CanvasOverlay) -> some View {
        ForEach([("기본", "default"), ("클린", "clean"), ("페이퍼", "paper"),
                 ("바이올렛", "violet"), ("시네마", "cinema")], id: \.1) { label, style in
            textOption(label, selected: (item.style ?? "default") == style, action: {
                updateTextDraft {
                    $0.style = style == "default" ? nil : style
                    $0.textColor = nil
                    $0.textBackground = nil
                    $0.textBackgroundOpacity = nil
                }
            }) {
                let sample = CanvasOverlay(text: "Aa", x: 0.5, y: 0.5, style: style)
                Image(uiImage: OverlayArtwork.previewImage(for: sample, size: CGSize(width: 100, height: 52), fontSize: 32))
                    .resizable().scaledToFit().frame(width: 50, height: 26)
            }.id(style)
        }
    }

    func textStylePanel(_ item: CanvasOverlay) -> some View {
        VStack(spacing: 7) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { textStyleOptions(item) }.scrollTargetLayout()
                    .padding(.horizontal, 12).padding(.vertical, 5)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.styles"), anchor: .leading)
            HStack(spacing: 6) {
                textFormatToggle("외곽선", icon: "textformat.abc", selected: item.outline == true) {
                    updateTextDraft { $0.outline = !($0.outline ?? false) }
                }
                textFormatToggle("밑줄", icon: "underline", selected: item.isUnderlined == true) {
                    updateTextDraft { $0.isUnderlined = !($0.isUnderlined ?? false) }
                }
                textFormatToggle("기울임", icon: "italic", selected: item.isItalic == true) {
                    updateTextDraft { $0.isItalic = !($0.isItalic ?? false) }
                }
                textFormatToggle("그림자", icon: "square.on.square", selected: item.textShadow == true) {
                    updateTextDraft { $0.textShadow = !($0.textShadow ?? false) }
                }
            }.padding(.horizontal, 12)
        }
    }

    func textFormatToggle(_ label: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 16, weight: .medium))
                Text(label).font(.system(size: 10, weight: .medium)).lineLimit(1)
            }.frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondaryText)
                .background(selected ? AppTheme.accent.opacity(0.13) : AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }



    func applyTextColor(_ hex: String, background: Bool) {
        guard let value = OverlayArtwork.normalizedHex(hex) else { return }
        updateTextDraft { item in
            if background {
                item.textBackground = value
                if item.textBackgroundOpacity == nil || item.textBackgroundOpacity == 0 { item.textBackgroundOpacity = 1 }
            } else {
                item.textColor = value
            }
        }
    }

    func textColorOptions(_ item: CanvasOverlay) -> some View {
        let background = textColorTarget == "배경색"
        let current = background ? OverlayArtwork.textBackgroundBaseColor(for: item) : OverlayArtwork.textForegroundColor(for: item)
        let selectedHex = OverlayArtwork.hexString(for: current) ?? "FFFFFF"
        let transparent = background && current.cgColor.alpha == 0
        let isDefault = background ? item.textBackground == nil && item.textBackgroundOpacity == nil : item.textColor == nil
        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                textSegment("글자색", selected: !background) { textColorTarget = "글자색" }
                textSegment("배경색", selected: background) { textColorTarget = "배경색" }
            }.padding(.horizontal, 12).padding(.top, 8)

            textColorControls(background: background, current: current, transparent: transparent, selectedHex: selectedHex, isDefault: isDefault)
            textColorSwatches(background: background, transparent: transparent, selectedHex: selectedHex)

            if background && !transparent {
                HStack(spacing: 10) {
                    Text("배경 불투명도").font(.system(size: 12, weight: .medium))
                    Slider(value: Binding(
                        get: { Double(OverlayArtwork.textBackgroundColor(for: item).cgColor.alpha) },
                        set: { value in updateTextDraft { $0.textBackgroundOpacity = value } }),
                           in: 0...1, step: 0.01).tint(AppTheme.accent)
                    Text("\(Int((Double(OverlayArtwork.textBackgroundColor(for: item).cgColor.alpha) * 100).rounded()))%")
                        .font(.system(size: 11, design: .monospaced)).frame(width: 43, alignment: .trailing)
                }.padding(.horizontal, 12)
            }
        }
    }

    func textColorControls(background: Bool, current: UIColor,
                           transparent: Bool, selectedHex: String, isDefault: Bool) -> some View {
        SharedTextColorControls(current: current, transparent: transparent, selectedHex: selectedHex,
            resetLabel: "기본값", isReset: isDefault, onColor: { applyTextColor($0, background: background) },
            onHex: {
                textHexDraft = selectedHex
                showTextHexEditor = true
            }, onReset: {
                updateTextDraft {
                    if background { $0.textBackground = nil; $0.textBackgroundOpacity = nil }
                    else { $0.textColor = nil }
                }
            })
    }

    func textColorSwatches(background: Bool, transparent: Bool, selectedHex: String) -> some View {
        SharedTextColorSwatches(selectedHex: transparent ? nil : selectedHex, label: textColorTarget,
            allowsTransparent: background, transparent: transparent,
            onColor: { applyTextColor($0, background: background) },
            onTransparent: { updateTextDraft { $0.textBackground = "transparent"; $0.textBackgroundOpacity = nil } })
            .editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.colors", category: textColorTarget), anchor: .leading)
            .frame(height: 83)
    }

    func beginFontImport(for item: CanvasOverlay) {
        guard item.text != nil, item.locked != true, fontImportRequest == nil else { return }
        pausePlayback()
        textFocused = false
        pendingFontImportError = nil
        fontImportError = nil
        fontImportRequest = FontImportRequest(projectID: project.id, overlayID: item.id)
    }

    func importTextFont(_ source: URL, request: FontImportRequest) {
        guard request.projectID == project.id,
              let index = project.canvasOverlays.firstIndex(where: { $0.id == request.overlayID }),
              project.canvasOverlays[index].text != nil,
              project.canvasOverlays[index].locked != true,
              !textMode || editingOverlay == request.overlayID else {
            pendingFontImportError = FontImportError.targetChanged.localizedDescription
            return
        }
        do {
            let directory = library.projectFile("fonts", projectID: request.projectID).deletingLastPathComponent()
            let choice = try ProjectFont.importFile(source, into: directory)

            // 새로 가져온 글꼴이 가로 목록의 맨 앞에 표시되도록 합니다.
            importedTextFonts.removeAll { $0.id == choice.id }
            importedTextFonts.insert(choice, at: 0)
            if textMode && editingOverlay == request.overlayID {
                // 서식 선택은 완료 버튼으로 확정하고 취소 시 기존 서식으로 복원합니다.
                selectTextFont(choice)
            } else {
                var overlays = project.canvasOverlays
                guard let target = overlays.firstIndex(where: { $0.id == request.overlayID }) else {
                    throw FontImportError.targetChanged
                }
                pushUndo()
                overlays[target].fontName = choice.name
                overlays[target].fontFile = choice.file
                project.overlays = overlays
                persist()
            }
        } catch {
            pendingFontImportError = error.localizedDescription
        }
    }

    func selectTextFont(_ choice: TextFontChoice) {
        updateTextDraft { $0.fontName = choice.name; $0.fontFile = choice.file }
    }

    func quickTextFonts(_ item: CanvasOverlay) -> [TextFontChoice] {
        var choices = [TextFontChoice.system] + importedTextFonts + Array(ProjectFont.recommendedChoices.dropFirst())
        if !choices.contains(where: { $0.matches(item) }), let name = item.fontName {
            choices.insert(TextFontChoice(title: name, name: name, file: item.fontFile), at: 1)
        }
        return choices
    }

    func textFontOptions(_ item: CanvasOverlay) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                Button { showTextFontBrowser = true } label: {
                    Label("모든 글꼴", systemImage: "list.bullet").font(.system(size: 12, weight: .semibold))
                        .frame(minHeight: 40)
                }.foregroundStyle(AppTheme.primaryText)
                Spacer()
                Button { beginFontImport(for: item) } label: {
                    Label("글꼴 가져오기", systemImage: "square.and.arrow.down")
                        .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10)
                        .frame(minHeight: 40).foregroundStyle(AppTheme.accent)
                        .background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                }.accessibilityHint("TTF 또는 OTF 파일 선택")
            }.padding(.horizontal, 12).padding(.top, 4)
            if let name = item.fontName, item.fontFile != nil {
                let title = importedTextFonts.first(where: { $0.matches(item) })?.title ?? name
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent)
                    Text("가져온 글꼴 · \(title)").lineLimit(1)
                    Spacer(minLength: 0)
                }.font(.system(size: 11)).foregroundStyle(AppTheme.secondaryText).padding(.horizontal, 12)
                if ProjectFont.hasMissingLetterGlyphs(in: item.text ?? "", fontName: name) {
                    Label("이 글꼴에 없는 문자(예: 한글)는 시스템 글꼴로 표시될 수 있어요.", systemImage: "info.circle")
                        .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(quickTextFonts(item)) { choice in
                        textOption(choice.title, selected: choice.matches(item), action: { selectTextFont(choice) }) {
                            Text("Aa가").font(choice.name.map { Font.custom($0, size: 21) } ?? Font.system(size: 21, weight: .bold))
                                .lineLimit(1)
                        }.frame(maxWidth: 140).id(choice.id)
                    }
                }.scrollTargetLayout().padding(.horizontal, 12).padding(.vertical, 5)
            }.editorBrowsePosition($browseMemory, key: EditorBrowseKey(page: "text.fonts"), validIDs: quickTextFonts(item).map(\.id), anchor: .leading)
        }
    }

    @ViewBuilder
    func textAlignmentOptions(_ item: CanvasOverlay) -> some View {
        ForEach([("왼쪽", "left", "text.alignleft"), ("가운데", "center", "text.aligncenter"),
                 ("오른쪽", "right", "text.alignright")], id: \.1) { label, value, icon in
            textOption(label, selected: (item.textAlignment ?? "center") == value, action: {
                updateTextDraft { $0.textAlignment = value }
            }) { Image(systemName: icon).font(.system(size: 20)) }.id(value)
        }
    }

    @ViewBuilder
    func textAnimationOptions(_ item: CanvasOverlay) -> some View {
        let transitionChoices: [(String, String, String)] = [
            ("없음", "none", "nosign"), ("페이드", "fade", "circle.lefthalf.filled"),
            ("확대", "zoom", "arrow.up.left.and.arrow.down.right"), ("축소", "shrink", "arrow.down.right.and.arrow.up.left"),
            ("줌 페이드", "zoomFade", "sparkles"), ("팝", "pop", "burst"),
            ("왼쪽", "left", "arrow.left"), ("오른쪽", "right", "arrow.right"),
            ("위", "up", "arrow.up"), ("아래", "down", "arrow.down"),
            ("좌상단", "diagonalUp", "arrow.up.left"), ("우하단", "diagonalDown", "arrow.down.right"),
            ("회전", "spin", "arrow.clockwise"), ("기울이기", "tilt", "rotate.right"),
            ("바운스", "bounceIn", "arrow.up.and.down")
        ]
        let loopChoices: [(String, String, String)] = [
            ("없음", "none", "nosign"), ("두근", "pulse", "heart"), ("둥실", "float", "waveform.path"),
            ("깜빡", "blink", "sparkles"), ("흔들기", "shake", "arrow.left.and.right"),
            ("스윙", "swing", "rotate.left"), ("바운스", "bounce", "arrow.up.and.down"),
            ("호흡", "breathe", "circle.dotted"), ("좌우 이동", "drift", "arrow.left.and.right.circle"),
            ("회전", "rotate", "arrow.clockwise"), ("심장박동", "heartbeat", "waveform.path.ecg"),
            ("떨림", "wiggle", "waveform")
        ]
        let current = animationTab == "인" ? item.animationIn : animationTab == "아웃" ? item.animationOut : item.animationLoop
        ForEach(animationTab == "루프" ? loopChoices : transitionChoices, id: \.1) { label, value, icon in
            textOption(label, selected: (current ?? "none") == value, action: {
                let selected = value == "none" ? nil : value
                updateOverlayDraft { overlay in
                    if animationTab == "인" { overlay.animationIn = selected }
                    else if animationTab == "아웃" { overlay.animationOut = selected }
                    else { overlay.animationLoop = selected }
                }
                textAnimationPreviewTime = 0
            }) { Image(systemName: icon).font(.system(size: 19)) }.id(value)
        }
    }

    func textAnimationTiming(_ item: CanvasOverlay) -> some View {
        let loop = animationTab == "루프"
        let entering = animationTab == "인"
        let requested = entering ? item.animationInDuration : item.animationOutDuration
        let current = loop ? item.animationLoop : entering ? item.animationIn : item.animationOut
        let display = loop ? String(format: "%.1f×", OverlayAnimationState.loopSpeed(for: item))
            : String(format: "%.1f초", OverlayAnimationState.span(for: item, duration: project.duration, entering: entering))
        return HStack(spacing: 10) {
            Text(loop ? "반복 속도" : "효과 길이").font(.system(size: 12, weight: .medium))
            Slider(value: Binding(
                get: { loop ? OverlayAnimationState.loopSpeed(for: item) : min(2, max(0.1, requested ?? 0.5)) },
                set: { value in
                    updateOverlayDraft {
                        if loop { $0.animationLoopSpeed = value }
                        else if entering { $0.animationInDuration = value }
                        else { $0.animationOutDuration = value }
                    }
                }), in: (loop ? 0.5...2.0 : 0.1...2.0), step: 0.1).tint(AppTheme.accent)
            Text(display).font(.system(size: 11, design: .monospaced)).frame(width: 48, alignment: .trailing)
        }.padding(.horizontal, 12)
            .disabled(current == nil || current == "none")
            .opacity(current == nil || current == "none" ? 0.45 : 1)
    }

    func textEditorLayout(size: CGSize) -> some View {
        let landscape = size.width > size.height
        // 입력 탭의 포커스 상태는 EditorView가 그대로 소유합니다.
        return EditorResizableSplit(size: size,
            storedFraction: landscape ? textLandscapePanelFraction : textPortraitPanelFraction,
            defaultFraction: landscape ? 0.43 : 0.65, label: "텍스트 편집 패널 크기",
            save: { fraction in
                if landscape { textLandscapePanelFraction = Double(fraction) }
                else { textPortraitPanelFraction = Double(fraction) }
            }, preview: AnyView(preview), panel: AnyView(textModePanel(scrollOptions: true)))
    }

}


// 텍스트 편집과 자막 번역에서 동일한 색상 컨트롤을 사용합니다.
// 원본 유지/기본값의 의미와 프로젝트 반영 시점은 호출자가 결정합니다.
struct SharedTextColorControls: View {
    let current: UIColor
    let transparent: Bool
    let selectedHex: String
    let resetLabel: String
    let isReset: Bool
    let onColor: (String) -> Void
    let onHex: () -> Void
    let onReset: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ColorPicker("사용자 지정", selection: Binding(
                get: { Color(uiColor: transparent ? UIColor.white : current.withAlphaComponent(1)) },
                set: { color in
                    if let hex = OverlayArtwork.hexString(for: UIColor(color)) { onColor(hex) }
                }), supportsOpacity: false)
                .font(.system(size: 12, weight: .medium))
            Button(action: onHex) {
                Text(transparent ? "HEX" : "#\(selectedHex)").font(.system(size: 11, design: .monospaced))
                    .padding(8).background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain).accessibilityLabel("HEX 색상 코드 입력")
            Button(action: onReset) {
                Text(resetLabel).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isReset ? AppTheme.accent : AppTheme.secondaryText)
                    .frame(minHeight: 36)
            }.buttonStyle(.plain)
                .accessibilityAddTraits(isReset ? .isSelected : [])
        }.padding(.horizontal, 12)
    }
}

struct SharedTextColorSwatches: View {
    static let palette = [
        "FFFFFF", "FAFAFA", "E7E7E7", "B9B9B9", "808080", "414141", "1F1F1F", "000000",
        "FF334F", "FF5E75", "C9184A", "8B1538", "FF8C42", "FFB36B",
        "FFCD38", "FFE88A", "9ACD32", "D9F99D", "73DC82", "1D9A58",
        "2DD4BF", "0D9488", "64D9FF", "0891B2", "58A6FF", "2563EB",
        "1E3A8A", "7190FF", "B48BFF", "7C3AED", "5835BC", "5730BA", "A855C7", "05668D",
        "FF8BD4", "DB2777", "F5D3BD", "D6A678", "885B42", "4B3126"
    ]
    let selectedHex: String?
    let label: String
    var allowsTransparent = false
    var transparent = false
    let onColor: (String) -> Void
    var onTransparent: () -> Void = {}

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHGrid(rows: [GridItem(.fixed(38), spacing: 5), GridItem(.fixed(38), spacing: 5)], spacing: 7) {
                if allowsTransparent {
                    Button(action: onTransparent) {
                        ZStack {
                            Circle().fill(AppTheme.elevated)
                            Image(systemName: "nosign").font(.system(size: 18, weight: .medium)).foregroundStyle(AppTheme.primaryText)
                        }.frame(width: 34, height: 34)
                            .overlay(Circle().strokeBorder(transparent ? AppTheme.accent : AppTheme.line, lineWidth: transparent ? 2 : 1))
                    }.buttonStyle(.plain).accessibilityLabel("배경 없음")
                        .accessibilityAddTraits(transparent ? .isSelected : []).id("transparent")
                }
                ForEach(Self.palette, id: \.self) { hex in
                    let selected = !transparent && selectedHex == hex
                    Button { onColor(hex) } label: {
                        Circle().fill(Color(uiColor: OverlayArtwork.color(hex: hex) ?? .white))
                            .frame(width: 31, height: 31)
                            .overlay(Circle().strokeBorder(AppTheme.secondaryText.opacity(0.4), lineWidth: 1))
                            .padding(3)
                            .overlay(Circle().strokeBorder(selected ? AppTheme.accent : .clear, lineWidth: 2))
                    }.buttonStyle(.plain).accessibilityLabel("\(label) #\(hex)")
                        .accessibilityAddTraits(selected ? .isSelected : []).id(hex)
                }
            }.scrollTargetLayout().padding(.horizontal, 12)
        }
    }
}
