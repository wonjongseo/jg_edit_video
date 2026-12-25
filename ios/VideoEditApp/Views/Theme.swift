import SwiftUI
import ImageIO
import UIKit
import CoreText
import UniformTypeIdentifiers

// 편집 의미와 시간/픽셀 좌표는 공통입니다. 화면에 표시하는 컨트롤만 입력 장치에 맞춥니다.
enum EditorPlatformUI {
    static var isDesktop: Bool {
        #if targetEnvironment(macCatalyst)
        true
        #else
        false
        #endif
    }

    @MainActor static var isTablet: Bool { !isDesktop && UIDevice.current.userInterfaceIdiom == .pad }
    @MainActor static var usesFileMediaPicker: Bool { isDesktop }

    static func control(_ mobile: CGFloat, _ desktop: CGFloat, isDesktop: Bool = EditorPlatformUI.isDesktop) -> CGFloat {
        isDesktop ? desktop : mobile
    }

    static func sample(_ size: CGFloat, isDesktop: Bool = EditorPlatformUI.isDesktop) -> CGFloat {
        isDesktop ? (size * 1.25).rounded() : size
    }

    static func label(_ size: CGFloat, isDesktop: Bool = EditorPlatformUI.isDesktop) -> CGFloat {
        isDesktop ? size + 2 : size
    }

    static func usesSoftwareKeyboardLayout(focused: Bool, keyboardVisible: Bool, isDesktop: Bool = EditorPlatformUI.isDesktop) -> Bool {
        focused && keyboardVisible && !isDesktop
    }
}

// The displayed shortcut and the actual binding share a single descriptor.
enum EditorShortcutHint {
    case playPause, previousFrame, nextFrame, undo, redo, export
    var key: KeyEquivalent {
        switch self {
        case .playPause: return .space
        case .previousFrame: return .leftArrow
        case .nextFrame: return .rightArrow
        case .undo, .redo: return "z"
        case .export: return "e"
        }
    }
    var modifiers: EventModifiers {
        switch self {
        case .undo, .export: return .command
        case .redo: return [.command, .shift]
        default: return []
        }
    }
    var display: String {
        switch self {
        case .playPause: return AppString.macTooltipSpace.localized
        case .previousFrame: return "←"
        case .nextFrame: return "→"
        case .undo: return "⌘Z"
        case .redo: return "⇧⌘Z"
        case .export: return "⌘E"
        }
    }
    var descriptionKey: AppString {
        switch self {
        case .playPause: return .macTooltipPlay
        case .previousFrame: return .macTooltipPreviousFrame
        case .nextFrame: return .macTooltipNextFrame
        case .undo: return .macTooltipUndo
        case .redo: return .macTooltipRedo
        case .export: return .macTooltipExport
        }
    }
    var requiresTimelineFocus: Bool {
        switch self {
        case .playPause, .previousFrame, .nextFrame: return true
        default: return false
        }
    }
}

#if targetEnvironment(macCatalyst)
enum MacWorkspaceLayoutPreference: String, CaseIterable, Identifiable {
    case automatic, desktop, horizontal
    static let key = "editor.mac.workspaceLayout"
    static let defaultValue: Self = .automatic
    var id: String { rawValue }
    var title: AppString {
        switch self {
        case .automatic: return .macWorkspaceAutomatic
        case .desktop: return .macWorkspaceDesktop
        case .horizontal: return .macWorkspaceHorizontal
        }
    }

    func usesDesktop(size: CGSize, textMode: Bool, tutorial: Bool) -> Bool {
        self != .horizontal && size.width >= 1040 && size.height >= 500 && !textMode && !tutorial
    }

    // Explicit horizontal mode never enters the wide inspector.
    // Desktop preference falls back to the common tool strip in narrow windows.
    var allowsWideInspector: Bool { self == .automatic }
}
#endif

enum MacPointerTooltipPreferences {
    static let enabledKey = "editor.mac.tooltips.enabled"
    static let delayKey = "editor.mac.tooltips.delay"
    static let defaultEnabled = true
    static let defaultDelay = 1.5
    static let delays: [Double] = [1.0, 1.5, 2.0, 2.5, 3.0]
    static func normalizedDelay(_ value: Double) -> Double {
        delays.contains(value) ? value : defaultDelay
    }
    static func toolDescription(_ title: String) -> AppString? {
        switch title {
        case AppString.split.rawValue: return .macTooltipSplit
        case AppString.duplicate.rawValue, AppString.duplicateClip.rawValue, AppString.duplicateMainClip.rawValue: return .macTooltipDuplicate
        case AppString.delete.rawValue, AppString.deleteClip.rawValue, AppString.deleteMainClip.rawValue: return .macTooltipDelete
        default: return nil
        }
    }
}

extension View {
    // Keep mobile accessibility and interaction unchanged.
    @ViewBuilder func editorPointerHelp(_ title: String, shortcut: EditorShortcutHint? = nil,
                                        description: AppString? = nil) -> some View {
        #if targetEnvironment(macCatalyst)
        modifier(MacPointerTooltipModifier(title: title, shortcut: shortcut,
            description: description ?? MacPointerTooltipPreferences.toolDescription(title)))
        #else
        self
        #endif
    }
}

#if targetEnvironment(macCatalyst)
private struct MacPointerTooltipModifier: ViewModifier {
    let title: String
    let shortcut: EditorShortcutHint?
    let description: AppString?
    @AppStorage(MacPointerTooltipPreferences.enabledKey) private var enabled = MacPointerTooltipPreferences.defaultEnabled
    @AppStorage(MacPointerTooltipPreferences.delayKey) private var delay = MacPointerTooltipPreferences.defaultDelay
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @State private var hovering = false
    @State private var visible = false

    private struct Request: Equatable {
        let active: Bool
        let delay: Double
        let text: String
    }

    func body(content: Content) -> some View {
        let _ = locale
        let heading = FrameLocalization.text(title)
        let shortcutLabel = shortcut.map { "   " + $0.display } ?? ""
        let detail = (description ?? shortcut?.descriptionKey)?.localized
        let focus = shortcut?.requiresTimelineFocus == true ? AppString.macTooltipTimelineFocus.localized : nil
        let text = ([heading + shortcutLabel] + [detail, focus].compactMap { $0 }).joined(separator: "\n")
        let request = Request(active: hovering && enabled && scenePhase == .active,
                              delay: MacPointerTooltipPreferences.normalizedDelay(delay), text: text)
        return content
            .background {
                MacPointerTooltipAnchor(text: request.active && visible ? text : nil)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .onHover { inside in
                hovering = inside
                if !inside { visible = false }
            }
            .simultaneousGesture(TapGesture().onEnded { _ in
                hovering = false
                visible = false
            })
            .task(id: request) {
                visible = false
                guard request.active else { return }
                do { try await Task.sleep(nanoseconds: UInt64(request.delay * 1_000_000_000)) }
                catch { return }
                guard !Task.isCancelled else { return }
                visible = true
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { hovering = false; visible = false }
            }
            .onDisappear { hovering = false; visible = false }
    }
}

// A non-interactive bubble in the existing window avoids clipping by scroll views.
// It does not become a key window, intercept pointer events, or create a popover.
private struct MacPointerTooltipAnchor: UIViewRepresentable {
    let text: String?
    func makeUIView(context: Context) -> MacPointerTooltipAnchorView {
        let view = MacPointerTooltipAnchorView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }
    func updateUIView(_ uiView: MacPointerTooltipAnchorView, context: Context) {
        uiView.setTooltip(text)
    }
    static func dismantleUIView(_ uiView: MacPointerTooltipAnchorView, coordinator: ()) {
        uiView.setTooltip(nil)
    }
}

private final class MacPointerTooltipBubble: UIView {
    let label = UILabel()
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        backgroundColor = .secondarySystemBackground
        layer.cornerRadius = 8
        layer.borderWidth = 1 / max(1, traitCollection.displayScale)
        layer.borderColor = UIColor.separator.cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 2)
        label.font = .preferredFont(forTextStyle: .caption1)
        label.textColor = .label
        label.numberOfLines = 0
        label.isAccessibilityElement = false
        addSubview(label)
    }
    // The tooltip is created programmatically, never restored from an archive.
    required init?(coder: NSCoder) { return nil }
    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: 10, dy: 7)
    }
}

private final class MacPointerTooltipAnchorView: UIView {
    private var tooltipText: String?
    private var bubble: MacPointerTooltipBubble?
    func setTooltip(_ text: String?) {
        tooltipText = text
        updateBubble()
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        bubble?.removeFromSuperview()
        bubble = nil
        updateBubble()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        updateBubble()
    }
    private func updateBubble() {
        guard let text = tooltipText, let window, !bounds.isEmpty, window.isKeyWindow else {
            bubble?.removeFromSuperview()
            bubble = nil
            return
        }
        let available = window.bounds.insetBy(dx: 8, dy: 8)
        let anchor = convert(bounds, to: window)
        guard available.intersects(anchor), available.width > 40, available.height > 40 else {
            bubble?.removeFromSuperview()
            bubble = nil
            return
        }
        let view = bubble ?? MacPointerTooltipBubble(frame: .zero)
        if view.superview == nil {
            window.subviews.compactMap { $0 as? MacPointerTooltipBubble }.forEach { $0.removeFromSuperview() }
            window.addSubview(view)
        }
        bubble = view
        view.label.text = text
        let labelSize = view.label.sizeThatFits(CGSize(width: min(300, available.width - 20), height: .greatestFiniteMagnitude))
        let width = min(available.width, ceil(labelSize.width) + 20)
        let height = min(available.height, ceil(labelSize.height) + 14)
        let x = max(available.minX, min(anchor.midX - width / 2, available.maxX - width))
        let below = anchor.maxY + 6
        let above = anchor.minY - height - 6
        let y = below + height <= available.maxY ? below : max(available.minY, min(above, available.maxY - height))
        view.frame = CGRect(x: x, y: y, width: width, height: height)
        window.bringSubviewToFront(view)
    }
}
#endif

// 파일 이름을 함께 보존하여 프로젝트를 다시 열거나 내보낼 때도 가져온 글꼴을 복원합니다.
struct TextFontChoice: Identifiable, Equatable {
    let title: String
    let name: String?
    let file: String?

    var id: String { file.map { "file:" + $0 } ?? name.map { "font:" + $0 } ?? "system" }
    static let system = TextFontChoice(title: AppString.system.rawValue, name: nil, file: nil)

    func matches(_ item: CanvasOverlay) -> Bool {
        name == item.fontName && file == item.fontFile
    }
}

enum FontImportError: LocalizedError {
    case unsupportedFormat
    case invalidFont
    case nameConflict(String)
    case cannotActivate(String)
    case targetChanged

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat:
            return AppString.chooseATtfOrOtfFontFileExtractZipFilesFirst.localized
        case .invalidFont:
            return AppString.fontFileIsUnreadableItMayBeDamagedOrNotARealTtfOtfFile.localized
        case .nameConflict(let name):
            return AppString.anotherFontAlreadyHasTheSameInternalNameValueChooseAnotherVe_d0ba16.format( String(describing: name))
        case .cannotActivate(let name):
            return AppString.couldNotRegisterFontValueChooseAnotherTtfOtfFile.format( String(describing: name))
        case .targetChanged:
            return AppString.theTextToReceiveTheFontChangedSelectTheTextAgain.localized
        }
    }
}

enum ProjectFont {
    // 같은 파일을 다시 열면 CoreText에 반복 등록하지 않습니다.
    @MainActor private static var activatedNames: [URL: String] = [:]
    @MainActor private static var activatedSources: [String: URL] = [:]
    private static let supportedExtensions: Set<String> = ["ttf", "otf"]
    // 사용자 글꼴 등록 전에 시스템 목록을 한 번 읽습니다.
    @MainActor static let systemChoices: [TextFontChoice] = {
        let recommended = Array(recommendedChoices.dropFirst())
        var seen = Set(recommended.compactMap(\.name))
        let installed = UIFont.familyNames.sorted { $0.localizedCompare($1) == .orderedAscending }.flatMap { family in
            UIFont.fontNames(forFamilyName: family).sorted().compactMap { name -> TextFontChoice? in
                guard seen.insert(name).inserted, UIFont(name: name, size: 20) != nil else { return nil }
                return TextFontChoice(title: name.replacingOccurrences(of: "-", with: " "), name: name, file: nil)
            }
        }
        return recommended + installed
    }()

    @MainActor static let recommendedChoices: [TextFontChoice] = {
        let preferred: [(String, String)] = [
            (AppString.koreanSansSerif.rawValue, "AppleSDGothicNeo-Regular"), (AppString.koreanBold.rawValue, "AppleSDGothicNeo-Bold"),
            (AppString.sansSerif.rawValue, "HelveticaNeue"), (AppString.serif_d9bdbf.rawValue, "Georgia"), (AppString.monospace.rawValue, "Menlo"),
            (AppString.boldFont.rawValue, "AvenirNext-Bold"), (AppString.modern.rawValue, "AvenirNext-DemiBold"),
            (AppString.roundedFont.rawValue, "ArialRoundedMTBold"), (AppString.classic.rawValue, "TimesNewRomanPSMT"),
            (AppString.serif_4c066c.rawValue, "Baskerville"), (AppString.handwriting.rawValue, "SnellRoundhand"),
            (AppString.poster.rawValue, "Impact"), (AppString.digital.rawValue, "CourierNewPSMT"),
            (AppString.japaneseSansSerif.rawValue, "HiraginoSans-W3"), (AppString.japaneseMincho.rawValue, "HiraginoMinchoProN-W3")
        ]
        // 설치된 Apple 시스템 글꼴만 표시합니다. 추가 폰트 바이너리/다운로드는 필요하지 않습니다.
        let additional = [
            "AppleSDGothicNeo-Thin", "AppleSDGothicNeo-Light", "AppleSDGothicNeo-Medium",
            "AppleSDGothicNeo-SemiBold", "AppleSDGothicNeo-ExtraBold", "AppleSDGothicNeo-Heavy",
            "HiraginoSans-W0", "HiraginoSans-W1", "HiraginoSans-W6", "HiraginoSans-W8", "HiraginoMinchoProN-W6",
            "PingFangSC-Regular", "PingFangSC-Light", "PingFangSC-Semibold", "PingFangTC-Regular",
            "SongtiSC-Regular", "SongtiSC-Bold", "KaitiSC-Regular", "KohinoorBangla-Regular",
            "HelveticaNeue-Light", "HelveticaNeue-Medium", "HelveticaNeue-Bold", "HelveticaNeue-CondensedBlack",
            "AvenirNext-UltraLight", "AvenirNext-Medium", "AvenirNext-Heavy", "AvenirNextCondensed-DemiBold",
            "AvenirNextCondensed-Heavy", "Futura-Medium", "Futura-CondensedExtraBold", "GillSans", "GillSans-Bold",
            "ArialMT", "Arial-BoldMT", "Verdana", "Verdana-Bold", "TrebuchetMS", "Optima-Regular",
            "Didot", "Didot-Italic", "Baskerville-Italic", "Georgia-Bold", "Palatino-Roman", "AmericanTypewriter-Bold",
            "ChalkboardSE-Regular", "ChalkboardSE-Bold", "MarkerFelt-Wide", "Noteworthy-Bold", "BradleyHandITCTT-Bold",
            "Papyrus", "Copperplate-Bold", "Cochin-Bold", "Menlo-Bold", "CourierNewPS-BoldMT", "Zapfino"
        ]
        var seen = Set<String>()
        let curated = preferred.compactMap { title, name -> TextFontChoice? in
            guard UIFont(name: name, size: 20) != nil, seen.insert(name).inserted else { return nil }
            return TextFontChoice(title: title, name: name, file: nil)
        }
        let more = additional.compactMap { name -> TextFontChoice? in
            guard let font = UIFont(name: name, size: 20), seen.insert(name).inserted else { return nil }
            return TextFontChoice(title: font.fontName.replacingOccurrences(of: "-", with: " "), name: name, file: nil)
        }
        return [.system] + curated + more
    }()

    private static func fontFiles(in directory: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        return urls.filter {
            $0.lastPathComponent.hasPrefix("font_") &&
                supportedExtensions.contains($0.pathExtension.lowercased()) &&
                (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    @MainActor static func importedChoices(in directory: URL) -> [TextFontChoice] {
        fontFiles(in: directory).compactMap { try? importedChoice(at: $0) }
    }

    @MainActor private static func importedChoice(at url: URL) throws -> TextFontChoice {
        let name = try register(url)
        let font = CTFontCreateWithName(name as CFString, 12, nil)
        let title = CTFontCopyFullName(font) as String
        return TextFontChoice(title: title.isEmpty ? name : title, name: name, file: url.lastPathComponent)
    }

    @MainActor static func importFile(_ source: URL, into directory: URL) throws -> TextFontChoice {
        let ext = source.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else { throw FontImportError.unsupportedFormat }

        // 파일 앱의 복사 모드와 보안 범위 URL 모두 지원하며 원본은 변경하지 않습니다.
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }

        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)

        // 동일한 파일을 중복 복사하거나 같은 글꼴을 반복 등록하지 않습니다.
        if let existing = fontFiles(in: directory).first(where: { sameFile($0, source) }) {
            return try importedChoice(at: existing)
        }

        let destination = directory.appendingPathComponent("font_\(UUID().uuidString).\(ext)")
        do {
            try manager.copyItem(at: source, to: destination)
            return try importedChoice(at: destination)
        } catch {
            try? manager.removeItem(at: destination)
            throw error
        }
    }

    private static func sameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        let left = lhs.standardizedFileURL.resolvingSymlinksInPath()
        let right = rhs.standardizedFileURL.resolvingSymlinksInPath()
        return left == right || FileManager.default.contentsEqual(atPath: left.path, andPath: right.path)
    }

    @MainActor static func register(_ url: URL) throws -> String {
        let source = url.standardizedFileURL.resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: source.path) else { throw FontImportError.invalidFont }
        if let cached = activatedNames[source], UIFont(name: cached, size: 12) != nil { return cached }

        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(source as CFURL) as? [CTFontDescriptor],
              let descriptor = descriptors.first,
              let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String,
              !name.isEmpty else {
            throw FontImportError.invalidFont
        }

        var error: Unmanaged<CFError>?
        let registered = CTFontManagerRegisterFontsForURL(source as CFURL, .process, &error)
        // 실패 시에도 CoreText가 반환한 에러 객체의 소유권을 정리합니다.
        _ = error?.takeRetainedValue()
        guard UIFont(name: name, size: 12) != nil else {
            if registered { CTFontManagerUnregisterFontsForURL(source as CFURL, .process, nil) }
            throw FontImportError.cannotActivate(name)
        }
        if !registered {
            // 같은 PostScript 이름의 시스템 글꼴을 잘못 사용하여 성공으로 표시하지 않습니다.
            // 이전 등록 파일 또는 실제 글꼴 URL과 내용이 동일할 때만 재사용합니다.
            let active = CTFontCreateWithName(name as CFString, 12, nil)
            let activeURL = CTFontCopyAttribute(active, kCTFontURLAttribute) as? URL
            let knownURL = activatedSources[name]
            let sameAsRegistered = [knownURL, activeURL].compactMap { $0 }.contains { sameFile($0, source) }
            guard sameAsRegistered else { throw FontImportError.nameConflict(name) }
        }
        activatedNames[source] = name
        activatedSources[name] = source
        OverlayArtwork.clearLayoutCache()
        return name
    }

    @MainActor static func hasMissingLetterGlyphs(in text: String, fontName: String) -> Bool {
        let font = CTFontCreateWithName(fontName as CFString, 12, nil)
        let characters = CTFontCopyCharacterSet(font) as CharacterSet
        // 공백, 이모지, 구두점에 대한 정상적인 대체 글꼴 사용은 경고하지 않습니다.
        return text.unicodeScalars.contains {
            CharacterSet.letters.contains($0) && !characters.contains($0)
        }
    }
}

enum AppTheme {
    static let background = adaptive(dark: UIColor(red: 0.055, green: 0.051, blue: 0.085, alpha: 1), light: UIColor(red: 0.96, green: 0.97, blue: 0.98, alpha: 1))
    static let surface = adaptive(dark: UIColor(red: 0.10, green: 0.095, blue: 0.15, alpha: 1), light: .white)
    static let elevated = adaptive(dark: UIColor(red: 0.16, green: 0.15, blue: 0.23, alpha: 1), light: UIColor(red: 0.90, green: 0.92, blue: 0.95, alpha: 1))
    static let accent = adaptive(dark: UIColor(red: 0.73, green: 0.66, blue: 1, alpha: 1), light: UIColor(red: 0.38, green: 0.24, blue: 0.77, alpha: 1))
    static let accentForeground = adaptive(dark: UIColor(red: 0.09, green: 0.05, blue: 0.18, alpha: 1), light: .white)
    static let primaryText = adaptive(dark: .white, light: UIColor(red: 0.10, green: 0.11, blue: 0.13, alpha: 1))
    static let secondaryText = adaptive(dark: UIColor(red: 0.60, green: 0.62, blue: 0.67, alpha: 1), light: UIColor(red: 0.36, green: 0.39, blue: 0.44, alpha: 1))

    static let video = Color(red: 0.35, green: 0.65, blue: 1)
    static let text = Color(red: 0.84, green: 0.61, blue: 1)
    static let sticker = Color(red: 1, green: 0.70, blue: 0.42)
    static let audio = Color(red: 0.32, green: 0.85, blue: 0.68)
    static let line = secondaryText.opacity(0.18)

    private static func adaptive(dark: UIColor, light: UIColor) -> Color {
        Color(uiColor: UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light })
    }
}

// 편집 헤더의 확정/취소 버튼은 동일한 아이콘과 터치 영역을 공유합니다.
// 실제 저장, 취소, 비활성화 조건은 호출하는 편집 화면이 결정합니다.
struct EditorHeaderActionButton: View {
    @Environment(\.locale) private var frameDisplayLocale
    enum Kind: Equatable { case confirm, cancel }

    let kind: Kind
    let label: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ kind: Kind, label: String, action: @escaping () -> Void) {
        self.kind = kind
        self.label = label
        self.action = action
    }

    var body: some View {
        let _ = frameDisplayLocale
        Button(action: action) {
            Image(systemName: kind == .confirm ? "checkmark" : "xmark")
                .font(.system(size: EditorPlatformUI.label(18), weight: .semibold))
                .foregroundStyle(kind == .confirm ? AppTheme.accentForeground : AppTheme.secondaryText)
                .frame(width: 40, height: 40)
                .background(kind == .confirm ? AppTheme.accent : Color.clear, in: Circle())
                .opacity(isEnabled ? 1 : 0.4)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(FrameLocalization.text(label)))
        .editorPointerHelp(label)
    }
}

// 전용 편집 화면은 좌측 닫기/뒤로, 중앙 제목, 우측 확정의 공통 규칙을 사용합니다.
struct EditorBackButton: View {
    @Environment(\.locale) private var frameDisplayLocale
    let label: String
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let _ = frameDisplayLocale
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: EditorPlatformUI.label(18), weight: .semibold))
                .foregroundStyle(AppTheme.secondaryText)
                .frame(width: 44, height: 44)
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(Text(FrameLocalization.text(label))).editorPointerHelp(label)
    }
}

struct EditorWorkspaceHeader<Leading: View, Trailing: View>: View {
    @Environment(\.locale) private var frameDisplayLocale
    let title: String
    var subtitle: String? = nil
    var subtitleVerbatim = false
    var sideWidth: CGFloat = 44
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        let _ = frameDisplayLocale
        HStack(spacing: 4) {
            leading().frame(width: sideWidth, height: 44, alignment: .leading)
            VStack(spacing: 2) {
                Text(FrameLocalization.text(title)).font(.system(size: EditorPlatformUI.label(15), weight: .semibold))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1).minimumScaleFactor(0.75)
                if let subtitle, !subtitle.isEmpty {
                    (subtitleVerbatim ? Text(verbatim: subtitle) : Text(FrameLocalization.text(subtitle))).font(.system(size: EditorPlatformUI.label(10)))
                        .foregroundStyle(AppTheme.secondaryText)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
            }.frame(maxWidth: .infinity)
            trailing().frame(width: sideWidth, height: 44, alignment: .trailing)
        }.padding(.horizontal, 8).frame(height: 44)
            .background(AppTheme.surface)
    }
}

// 전체 적용 행은 헤더와 다음 조작 위젯에서 각각 8pt 떨어뜨립니다.
extension View {
    func editorApplyScopeRow() -> some View {
        self.padding(.horizontal, 10)
            .frame(minHeight: 44)
            .background(AppTheme.surface)
            .padding(.vertical, 8)
    }
}

// 모든 편집 패널에서 적용 범위의 모양과 동작을 공유합니다.
struct AllClipsScopeButton: View {
    @Environment(\.locale) private var frameDisplayLocale
    let isOn: Bool
    var title = AppString.applyToAll.rawValue
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(isOn: Bool, title: String = AppString.applyToAll.rawValue, action: @escaping () -> Void) {
        self.isOn = isOn; self.title = title; self.action = action
    }

    var body: some View {
        let _ = frameDisplayLocale
        Button(action: action) {
            HStack(spacing: 6) {
                Text(FrameLocalization.text(title)).fixedSize(horizontal: false, vertical: true)
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(isOn ? AppTheme.accent : AppTheme.secondaryText)
            .padding(.horizontal, 9).frame(minHeight: 44)
            .background(isOn ? AppTheme.accent.opacity(0.14) : AppTheme.elevated,
                        in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityLabel(Text(FrameLocalization.text(title)))
        .accessibilityValue(isOn ? AppString.on.localized : AppString.off.localized)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("editor.scope.all")
    }
}

extension Double {
    var timeLabel: String {
        let total = max(0, Int(self))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

// 렌더링에 사용하는 동일한 스티커/텍스트 원본을 미리보기와 내보내기가 공유합니다.
enum OverlayArtwork {
    struct Layout {
        let size: CGSize
        let fontSize: CGFloat?
    }

    private struct LayoutKey: Hashable {
        let text: String
        let fontName: String?
        let style: String?
        let italic: Bool
        let letterSpacing: Double
        let lineSpacing: Double
        let scale: Double
        let boxWidth: Double?
        let boxHeight: Double?
        let design: TextDesign?
        let outline: Bool
        let shadow: Bool
        let canvasWidth: CGFloat
        let canvasHeight: CGFloat
    }
    @MainActor private static var layoutCache: [LayoutKey: Layout] = [:]
    // 현재 서식과 크기만 키에 포함합니다. 이동/재생 중에는 이미지가 재생성되지 않습니다.
    @MainActor private static let previewCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 64
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    @MainActor static func clearLayoutCache() {
        layoutCache.removeAll()
        previewCache.removeAllObjects()
    }

    @MainActor
    static func previewImage(for item: CanvasOverlay, size: CGSize, fontSize: CGFloat?, importedFrame: CGImage? = nil, frameIndex: Int? = nil) -> UIImage {
        if let drawing = item.drawing {
            return DrawingArtworkRenderer.image(drawing,size:size).map { UIImage(cgImage:$0) } ?? UIImage()
        }
        // 배열의 디버그 표현은 개별 값의 경계를 보존합니다.
        let fields: [String?] = [
            item.text, item.style, item.sticker, item.shape, item.gifFile, item.stickerPackID,
            item.stickerStrokeColor, item.stickerStrokeWidth.map { String($0) },
            String(item.stickerShadow ?? false), item.stickerShadowSettings.map { String(reflecting: $0) },
            String(item.stickerFlipX ?? false), String(item.stickerFlipY ?? false),
            frameIndex.map { String($0) },
            item.textColor, item.fontName, item.fontFile, item.textAlignment,
            item.textBackground, item.textBackgroundOpacity.map { String($0) }, item.animatedFillOpacity.map { String($0) }, String(item.isItalic ?? false),
            String(item.isUnderlined ?? false), String(item.outline ?? false),
            String(item.textShadow ?? false), String(item.letterSpacing ?? 0),
            String(item.lineSpacing ?? 0), item.textDesign.map { String(reflecting: $0) }, String(Double(size.width)),
            String(Double(size.height)), fontSize.map { String(Double($0)) }
        ]
        let key = String(reflecting: fields) as NSString
        if let cached = previewCache.object(forKey: key) { return cached }
        let rendered = image(for: item, size: size, fontSize: fontSize, importedFrame: importedFrame)
        let cost = rendered.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        previewCache.setObject(rendered, forKey: key, cost: cost)
        return rendered
    }

    @MainActor
    static func layout(for item: CanvasOverlay, in canvas: CGSize) -> Layout {
        guard let text = item.text else { return Layout(size: item.size(in: canvas), fontSize: nil) }
        let edge = min(canvas.width, canvas.height)
        guard edge > 0, canvas.width > 0, canvas.height > 0 else { return Layout(size: .zero, fontSize: nil) }
        let key = LayoutKey(text: text, fontName: item.fontName, style: item.style, italic: item.isItalic == true,
                            letterSpacing: item.letterSpacing ?? 0, lineSpacing: item.lineSpacing ?? 0,
                            scale: item.safeScale, boxWidth: item.textBoxWidth, boxHeight: item.textBoxHeight,
                            design: item.textDesign, outline: item.outline == true, shadow: item.textShadow == true,
                            canvasWidth: canvas.width, canvasHeight: canvas.height)
        if let cached = layoutCache[key] { return cached }
        let layout = AdvancedTextArtwork.layout(item, design: item.effectiveTextDesign, canvas: canvas)
        if layoutCache.count >= 256 { layoutCache.removeAll(keepingCapacity: true) }
        layoutCache[key] = layout
        return layout
    }

    @MainActor
    static func fixedTextBox(_ item: CanvasOverlay, in canvas: CGSize) -> CanvasOverlay {
        guard item.text != nil, canvas.width > 0, canvas.height > 0 else { return item }
        var result = item
        // 현재 렌더러로 먼저 측정하므로 자동→고정 변경 시 영역이 갑자기 커지지 않습니다.
        let measured = layout(for: item, in: canvas)
        let scale = max(0.001, item.safeScale)
        result.textBoxWidth = TextDesign.bound(Double(measured.size.width / canvas.width / scale), 0.15...1, fallback: 0.84)
        result.textBoxHeight = TextDesign.bound(Double(measured.size.height / canvas.height / scale), 0.05...1, fallback: 0.15)
        result.textDesign?.autoWidth = false
        return result
    }

    // 저장 형식은 기존과 동일한 RRGGBB 문자열입니다. 투명도는 독립적으로 저장합니다.
    static func normalizedHex(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let hex = value.hasPrefix("#") ? String(value.dropFirst()) : value
        guard hex.utf8.count == 6, hex.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }) else { return nil }
        return hex
    }

    static func color(hex: String, alpha: CGFloat = 1) -> UIColor? {
        guard let valid = normalizedHex(hex), let rgb = UInt(valid, radix: 16) else { return nil }
        return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                       green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }

    static func hexString(for color: UIColor) -> String? {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        func component(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        return String(format: "%02X%02X%02X", component(red), component(green), component(blue))
    }

    static func textForegroundColor(for item: CanvasOverlay) -> UIColor {
        let base: UIColor
        if let hex = item.textColor, let value = color(hex: hex) { base = value }
        else { base = item.style == "paper" ? UIColor(white: 0.12, alpha: 1) : .white }
        if let opacity = item.animatedFillOpacity { return base.withAlphaComponent(min(1,max(0,opacity))) }
        return base
    }

    static func textBackgroundBaseColor(for item: CanvasOverlay) -> UIColor {
        if item.textBackground == "transparent" { return .clear }
        if let hex = item.textBackground, let value = color(hex: hex, alpha: 0.85) { return value }
        switch item.style {
        case "clean", "cinema": return .clear
        case "paper": return UIColor(white: 0.98, alpha: 0.95)
        case "violet": return UIColor(red: 0.34, green: 0.19, blue: 0.73, alpha: 0.95)
        default: return UIColor.black.withAlphaComponent(0.65)
        }
    }

    static func textBackgroundColor(for item: CanvasOverlay) -> UIColor {
        let base = textBackgroundBaseColor(for: item)
        guard base.cgColor.alpha > 0, let opacity = item.textBackgroundOpacity, opacity.isFinite else { return base }
        return base.withAlphaComponent(CGFloat(min(1, max(0, opacity))))
    }

    @MainActor
    static func image(for item: CanvasOverlay, size: CGSize, fontSize suppliedFontSize: CGFloat? = nil, importedFrame: CGImage? = nil) -> UIImage {
        let size = CGSize(width: max(1, size.width), height: max(1, size.height))
        if let drawing = item.drawing {
            return DrawingArtworkRenderer.image(drawing,size:size).map { UIImage(cgImage:$0) } ?? UIImage()
        }
        if item.text == nil, let importedFrame,
           let image = LazyGIFArtwork.render(importedFrame, size: size,
               style: .init(flipX: item.stickerFlipX == true, flipY: item.stickerFlipY == true, shadow: item.stickerShadow == true, settings: item.stickerShadowSettings)) {
            return UIImage(cgImage: image)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let rect = CGRect(origin: .zero, size: size)
            if item.text != nil {
                AdvancedTextArtwork.draw(item, design: item.effectiveTextDesign, rect: rect,
                    fontSize: suppliedFontSize ?? min(size.height * 0.43, size.width * 0.14), context: context.cgContext)
            } else {
                drawSticker(item, in: rect, context: context.cgContext, importedFrame: importedFrame)
            }
        }
        guard item.text == nil, let pixels = rendered.cgImage,
              item.stickerFlipX == true || item.stickerFlipY == true else { return rendered }
        let orientation: UIImage.Orientation
        if item.stickerFlipX == true { orientation = item.stickerFlipY == true ? .down : .upMirrored }
        else { orientation = .downMirrored }
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: pixels, scale: 1, orientation: orientation)
                .draw(in: CGRect(origin: .zero, size: size))
        }
    }

    @MainActor
    static func stickerFillColor(for item: CanvasOverlay) -> UIColor {
        if item.textColor == "transparent" { return .clear }
        if let hex = item.textColor, let selected = color(hex: hex) { return selected }
        if let design = StickerPackLibrary.design(item.stickerPackID) { return StickerPackArtwork.primaryColor(design) }
        return .white
    }

    @MainActor
    static func stickerBorderColor(for item: CanvasOverlay) -> UIColor {
        if item.stickerStrokeColor == "transparent" { return .clear }
        if let hex = item.stickerStrokeColor, let selected = color(hex: hex) { return selected }
        if let design = StickerPackLibrary.design(item.stickerPackID) { return StickerPackArtwork.outlineColor(design) }
        return .black
    }

    static func stickerStrokeWidth(for item: CanvasOverlay) -> Double {
        if item.stickerStrokeColor == "transparent" { return 0 }
        if item.stickerStrokeWidth == nil, let design = StickerPackLibrary.design(item.stickerPackID) { return design.style.defaultStroke }
        return item.safeStickerStrokeWidth
    }

    // 미리보기와 출력에서 도형 및 가져온 이미지에 같은 색상/뒤집기/그림자를 사용합니다.
    @MainActor
    private static func drawSticker(_ item: CanvasOverlay, in bounds: CGRect, context: CGContext, importedFrame: CGImage?) {
        let edge = min(bounds.width, bounds.height)
        let shadow = item.stickerShadow == true
        let settings = item.stickerShadowSettings ?? StickerShadowSettings()
        let extra = shadow ? edge * CGFloat(settings.extraInset) : 0
        let rect = bounds.insetBy(dx: extra, dy: extra)
        let artworkEdge = min(rect.width, rect.height)
        context.saveGState()
        if shadow {
            context.setShadow(offset: settings.offset(edge: edge, yUp: false),
                              blur: edge * CGFloat(settings.safeBlur), color: settings.cgColor)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        if let importedFrame {
            let image = UIImage(cgImage: importedFrame)
            let area = shadow ? rect.insetBy(dx: edge * 0.1, dy: edge * 0.1) : rect
            drawFitted(image, in: area)
        } else if item.gifFile != nil {
            // 파일이 아직 로드되지 않았거나 사라진 경우 다른 스티커로 대체하지 않습니다.
        } else if let packID = item.stickerPackID {
            if let design = StickerPackLibrary.design(packID) {
                StickerPackArtwork.draw(design, item: item, in: rect, context: context)
            }
        } else if let shape = item.shape {
            let path = stickerPath(shape, in: rect)
            stickerFillColor(for: item).setFill()
            path.fill()
            if item.safeStickerStrokeWidth > 0 {
                path.lineWidth = artworkEdge * item.safeStickerStrokeWidth
                path.lineJoinStyle = .round
                path.lineCapStyle = .round
                stickerBorderColor(for: item).setStroke()
                path.stroke()
            }
        } else if let sticker = item.sticker {
            let font = UIFont.systemFont(ofSize: artworkEdge * (shadow ? 0.64 : 0.72))
            let attributes: [NSAttributedString.Key: Any] = [.font: font]
            let measured = (sticker as NSString).size(withAttributes: attributes)
            (sticker as NSString).draw(at: CGPoint(x: rect.midX - measured.width / 2, y: rect.midY - measured.height / 2), withAttributes: attributes)
        } else if let image = UIImage(named: "FrameSparkle") {
            drawFitted(image, in: shadow ? rect.insetBy(dx: edge * 0.1, dy: edge * 0.1) : rect)
        }
        if shadow { context.endTransparencyLayer() }
        context.restoreGState()
    }

    @MainActor
    private static func drawFitted(_ image: UIImage, in rect: CGRect) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        let factor = min(rect.width / image.size.width, rect.height / image.size.height)
        let width = image.size.width * factor, height = image.size.height * factor
        image.draw(in: CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height))
    }

    @MainActor
    private static func stickerPath(_ shape: String, in rect: CGRect) -> UIBezierPath {
        let inset = rect.insetBy(dx: rect.width * 0.12, dy: rect.height * 0.12)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y) }
        func polygon(_ points: [CGPoint]) -> UIBezierPath {
            let path = UIBezierPath()
            guard let first = points.first else { return path }
            path.move(to: first)
            for p in points.dropFirst() { path.addLine(to: p) }
            path.close()
            return path
        }
        switch shape {
        case "circle": return UIBezierPath(ovalIn: inset)
        case "square": return UIBezierPath(roundedRect: inset, cornerRadius: rect.width * 0.08)
        case "bubble":
            let path = UIBezierPath(roundedRect: CGRect(x: inset.minX, y: inset.minY, width: inset.width, height: inset.height * 0.78), cornerRadius: rect.width * 0.12)
            path.move(to: point(0.3, 0.69))
            path.addLine(to: point(0.25, 0.88))
            path.addLine(to: point(0.5, 0.69))
            path.close()
            return path
        case "triangle": return polygon([point(0.5, 0.12), point(0.88, 0.88), point(0.12, 0.88)])
        case "diamond": return polygon([point(0.5, 0.12), point(0.88, 0.5), point(0.5, 0.88), point(0.12, 0.5)])
        case "star":
            let points = (0..<10).map { index -> CGPoint in
                let angle = CGFloat(index) * .pi / 5 - .pi / 2
                let radius: CGFloat = index % 2 == 0 ? 0.39 : 0.18
                return point(0.5 + cos(angle) * radius, 0.5 + sin(angle) * radius)
            }
            return polygon(points)
        case "heart":
            let path = UIBezierPath()
            path.move(to: point(0.5, 0.88))
            path.addCurve(to: point(0.12, 0.32), controlPoint1: point(0.04, 0.57), controlPoint2: point(0.05, 0.46))
            path.addCurve(to: point(0.5, 0.28), controlPoint1: point(0.21, 0.06), controlPoint2: point(0.43, 0.13))
            path.addCurve(to: point(0.88, 0.32), controlPoint1: point(0.57, 0.13), controlPoint2: point(0.79, 0.06))
            path.addCurve(to: point(0.5, 0.88), controlPoint1: point(0.95, 0.46), controlPoint2: point(0.96, 0.57))
            path.close()
            return path
        default:
            return polygon([point(0.12, 0.38), point(0.55, 0.38), point(0.55, 0.2),
                            point(0.88, 0.5), point(0.55, 0.8), point(0.55, 0.62), point(0.12, 0.62)])
        }
    }
}

enum StickerMediaError: LocalizedError {
    case invalidImage, tooLarge, tooManyFrames
    var errorDescription: String? {
        switch self {
        case .invalidImage: return AppString.chooseAReadableImageOrGifFile.localized
        case .tooLarge: return AppString.chooseAnImageOrGifNoLargerThan50Mb.localized
        case .tooManyFrames: return AppString.gifImportsSupportUpTo300Frames.localized
        }
    }
}

enum StickerMedia {
    static func importFile(_ source: URL, into directory: URL) throws -> String {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let values = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true else { throw StickerMediaError.invalidImage }
        guard (values.fileSize ?? 0) <= 50 * 1024 * 1024 else { throw StickerMediaError.tooLarge }
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
              let type = CGImageSourceGetType(imageSource),
              let contentType = UTType(type as String), contentType.conforms(to: .image),
              CGImageSourceGetCount(imageSource) > 0 else { throw StickerMediaError.invalidImage }
        guard CGImageSourceGetCount(imageSource) <= 300 else { throw StickerMediaError.tooManyFrames }
        guard GIFFrames.thumbnail(imageSource, index: 0, maximumPixelSize: 256) != nil else { throw StickerMediaError.invalidImage }
        let ext = contentType.preferredFilenameExtension ?? "image"
        let name = "sticker_\(UUID().uuidString).\(ext)"
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(name)
        do { try FileManager.default.copyItem(at: source, to: destination) }
        catch { try? FileManager.default.removeItem(at: destination); throw error }
        return name
    }
}

// GIF 프레임과 표시 시간을 프로젝트 시간에 맞춰 반복합니다.
enum GIFFrames {
    // 긴 GIF에서 프레임 전체를 원본 해상도로 디코딩하여 메모리가 폭증하는 것을 방지합니다.
    static func maximumPixelSize(frameCount: Int) -> Int {
        min(2048, max(64, Int(sqrt(12_000_000.0 / Double(max(1, frameCount))))))
    }

    static func thumbnail(_ source: CGImageSource, index: Int, maximumPixelSize: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }

    static func load(_ url: URL) -> [(CGImage, Double)] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return [] }
        let count = CGImageSourceGetCount(source)
        let maxPixelSize = maximumPixelSize(frameCount: count)
        return (0..<count).compactMap { index in
            guard let image = thumbnail(source, index: index, maximumPixelSize: maxPixelSize) else { return nil }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            return (image, delay.isFinite ? max(0.02, delay) : 0.1)
        }
    }

    static func frameIndex(_ frames: [(CGImage, Double)], at time: Double) -> Int? {
        if frames.count == 1 { return 0 }
        let duration = frames.reduce(0) { $0 + $1.1 }
        guard duration > 0 else { return nil }
        var elapsed = (time.isFinite ? max(0, time) : 0).truncatingRemainder(dividingBy: duration)
        for (index, frame) in frames.enumerated() {
            if elapsed < frame.1 { return index }
            elapsed -= frame.1
        }
        return frames.indices.last
    }

    static func frame(_ frames: [(CGImage, Double)], at time: Double) -> CGImage? {
        frameIndex(frames, at: time).map { frames[$0].0 }
    }
}

// 공통 초기화 위치는 패널/섹션 상단 우측이며, 적용 범위는 라벨로 구분합니다.
struct EditorResetLabel: View {
    @Environment(\.locale) private var frameDisplayLocale
    var title: String = AppString.reset.rawValue

    var body: some View {
        let _ = frameDisplayLocale
        Label(FrameLocalization.text(title), systemImage: "arrow.counterclockwise")
            .font(.system(size: EditorPlatformUI.label(12), weight: .semibold))
            .foregroundStyle(AppTheme.accent)
            .padding(.horizontal, 8).frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }
}

struct EditorResetRow: View {
    var title: String = AppString.reset.rawValue
    let action: () -> Void

    var body: some View {
        HStack {
            Spacer(minLength: 0)
            Button(action: action) { EditorResetLabel(title: title) }.buttonStyle(.plain)
        }.padding(.horizontal, EditorInlinePanelMetrics.horizontal)
    }
}

// Shared inline panel spacing.
enum EditorInlinePanelMetrics {
    static let horizontal: CGFloat = 16
    static let contentTop: CGFloat = 12
    static let controlSpacing: CGFloat = 16
    static let buttonSpacing: CGFloat = 8
    static let groupSpacing: CGFloat = 20
    static let touchHeight: CGFloat = 44
}


// TextKit owns shaping, fallback fonts, bidirectional layout and explicit line breaks.
// The same measured text geometry is used by both preview and export.
@MainActor
enum AdvancedTextArtwork {
    private struct Metrics {
        let top: CGFloat
        let bottom: CGFloat
        let left: CGFloat
        let right: CGFloat
        let arc: CGFloat
        let effect: CGFloat
        var horizontal: CGFloat { left + right + 2 * effect }
        var vertical: CGFloat { top + bottom + 2 * effect + 2 * arc }
    }

    private struct Line {
        let rect: CGRect
        let glyphs: NSRange
    }

    @MainActor
    private final class TextLayout {
        let storage: NSTextStorage
        let manager: NSLayoutManager
        let container: NSTextContainer
        let glyphs: NSRange
        let used: CGRect
        let lines: [Line]

        init(_ string: NSAttributedString, width: CGFloat, wrapping: String) {
            let storage = NSTextStorage(attributedString: string)
            let manager = NSLayoutManager()
            let container = NSTextContainer(size: CGSize(width: max(1, width), height: 100000))
            container.lineFragmentPadding = 0
            container.lineBreakMode = wrapping == "character" ? .byCharWrapping : wrapping == "none" ? .byClipping : .byWordWrapping
            manager.addTextContainer(container)
            storage.addLayoutManager(manager)
            manager.ensureLayout(for: container)
            let glyphs = manager.glyphRange(for: container)
            var rows: [Line] = []
            manager.enumerateLineFragments(forGlyphRange: glyphs) { _, rect, _, range, _ in
                if range.length > 0 && rect.width > 0 { rows.append(Line(rect: rect, glyphs: range)) }
            }
            self.storage = storage; self.manager = manager; self.container = container
            self.glyphs = glyphs; self.used = manager.usedRect(for: container); self.lines = rows
        }
    }

    private static func bound(_ v: Double, _ range: ClosedRange<Double>, fallback: Double = 0) -> CGFloat {
        CGFloat(TextDesign.bound(v, range, fallback: fallback))
    }

    private static func metrics(_ item: CanvasOverlay, _ d: TextDesign, _ font: CGFloat) -> Metrics {
        let arc = d.curveMode == "circle" ? 0 : abs(bound(d.curvature, -1...1)) * font * 1.25
        let stroke = item.outline == true ? (bound(d.outlineWidth, 0...20) +
            (d.secondOutline ? bound(d.secondOutlineWidth, 0...20) : 0)) * font / 100 : 0
        let shadow = item.textShadow == true ? (bound(d.shadowDistance, 0...1.5) + 2 * bound(d.shadowBlur, 0...1)) * font : 0
        // 배경 테두리는 내부 스트로크이므로 텍스트 측정에 포함하지 않습니다.
        let tilt = abs(bound(d.glyphTilt ?? 0, -45...45)) / 45 * font * 0.5
        let paddingUnit = font / max(0.25, bound(d.fontScale, 0.25...3, fallback: 1))
        return Metrics(top: bound(d.paddingTop, 0...3) * paddingUnit, bottom: bound(d.paddingBottom, 0...3) * paddingUnit,
            left: bound(d.paddingLeft, 0...3) * paddingUnit, right: bound(d.paddingRight, 0...3) * paddingUnit,
            arc: arc, effect: max(stroke, shadow, tilt))
    }

    private static func font(_ item: CanvasOverlay, _ d: TextDesign, _ size: CGFloat) -> UIFont {
        let original: UIFont.Weight = item.style == "clean" ? .semibold : item.style == "cinema" ? .regular : .bold
        let weight: UIFont.Weight = d.weight == "regular" ? .regular : d.weight == "medium" ? .medium :
            d.weight == "bold" ? .bold : d.weight == "heavy" ? .heavy : original
        let base = item.fontName.flatMap { UIFont(name: $0, size: size) } ?? UIFont.systemFont(ofSize: size, weight: weight)
        var traits = base.fontDescriptor.symbolicTraits
        if item.isItalic == true { traits.insert(.traitItalic) }
        if item.fontName != nil && (d.weight == "bold" || d.weight == "heavy") { traits.insert(.traitBold) }
        if let descriptor = base.fontDescriptor.withSymbolicTraits(traits) { return UIFont(descriptor: descriptor, size: size) }
        return base
    }

    private static func string(_ item: CanvasOverlay, _ d: TextDesign, _ size: CGFloat, fill: UIColor,
                               stroke: UIColor? = nil, strokeWidth: CGFloat = 0, shadow: Bool = false,
                               strokeOnly: Bool = false) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.alignment = item.textAlignment == "left" ? .left : item.textAlignment == "right" ? .right : .center
        para.lineBreakMode = d.curveMode == "circle" || d.wrapping == "none" ? .byClipping : d.wrapping == "character" ? .byCharWrapping : .byWordWrapping
        para.lineSpacing = bound(item.lineSpacing ?? 0, 0...30) * size / 20 + 2 * metrics(item, d, size).arc
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font(item, d, size), .foregroundColor: fill, .paragraphStyle: para,
            .kern: bound(item.letterSpacing ?? 0, -10...30) * size / 20
        ]
        if item.isUnderlined == true { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if d.strike { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let stroke, strokeWidth > 0 { attrs[.strokeColor] = stroke; attrs[.strokeWidth] = strokeOnly ? Double(strokeWidth) : -Double(strokeWidth) }
        if shadow && item.textShadow == true {
            let value = NSShadow()
            let distance = bound(d.shadowDistance, 0...1.5) * size
            let angle = bound(d.shadowDirection, -360...360) * .pi / 180
            value.shadowColor = OverlayArtwork.color(hex: d.shadowColor, alpha: bound(d.shadowOpacity, 0...1)) ?? UIColor.black
            value.shadowBlurRadius = bound(d.shadowBlur, 0...1) * size
            value.shadowOffset = CGSize(width: cos(angle) * distance, height: sin(angle) * distance)
            attrs[.shadow] = value
        }
        let text = item.text ?? ""
        return NSAttributedString(string: text.isEmpty ? " " : text, attributes: attrs)
    }

    private static func naturalWidth(_ string: NSAttributedString) -> CGFloat {
        ceil(string.boundingRect(with: CGSize(width: 100000, height: 100000),
            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).width)
    }

    private struct CircleGeometry {
        let radius: CGFloat
        let pitch: CGFloat
        let diameter: CGFloat
    }

    private static func circleGeometry(_ block: TextLayout, font: CGFloat, design: TextDesign) -> CircleGeometry {
        let longest = block.lines.map { $0.rect.width }.max() ?? font
        let radius = max(font * 1.25, longest / (2 * .pi)) * bound(design.circleRadius ?? 1, 1...3, fallback: 1)
        let pitch = font * 1.6 + bound(design.shadowBlur, 0...1) * font * 0.2
        let outer = radius + CGFloat(max(0, block.lines.count - 1)) * pitch
        return CircleGeometry(radius: radius, pitch: pitch, diameter: 2 * (outer + font))
    }

    static func layout(_ item: CanvasOverlay, design d: TextDesign, canvas: CGSize) -> OverlayArtwork.Layout {
        let edge = min(canvas.width, canvas.height)
        // 자동 줄바꿈 상자만 좌우 5%씩 확보합니다. 고정 폭·줄바꿈 없음·원형 디자인은 사용자의 명시적 설정을 유지합니다.
        let safeAutomaticWidth = d.autoWidth && d.wrapping != "none" && d.curveMode != "circle"
        let maxWidth = max(1, canvas.width * (safeAutomaticWidth ? 0.9 : 1)), maxHeight = max(1, canvas.height)
        let defaultWidth = min(canvas.width * 0.86, edge * 0.84)
        let fixedWidth = min(maxWidth, max(1, (item.textBoxWidth.map { bound($0, 0.15...1) * canvas.width } ?? defaultWidth) * item.safeScale))
        let minimumHeight = item.textBoxHeight.map { min(maxHeight, max(1, bound($0, 0.05...1) * canvas.height * item.safeScale)) } ?? 0
        // 지정한 글자 크기는 상자/글자 수/간격에 의해 감소하지 않습니다.
        let preferredSize = max(0.2, edge * 0.0688 * item.safeScale * bound(d.fontScale, 0.25...3, fallback: 1))
        var size = preferredSize
        // Explicit-line translations fit instead of wrapping a punctuation mark onto another line.
        // Ordinary text and manual word/character wrapping keep their existing size policy.
        if d.fitExplicitLines == true && d.wrapping == "none" && d.curveMode != "circle" {
            let budget = max(1, maxWidth - 2)
            func fits(_ candidate: CGFloat) -> Bool {
                naturalWidth(string(item, d, candidate, fill: .white)) + metrics(item, d, candidate).horizontal <= budget
            }
            if !fits(preferredSize) {
                var low: CGFloat = min(0.01, preferredSize)
                var high = preferredSize
                for _ in 0..<18 {
                    let middle = (low + high) / 2
                    if fits(middle) { low = middle } else { high = middle }
                }
                size = low
            }
        }
        let m = metrics(item, d, size)
        let text = string(item, d, size, fill: .white)
        let natural = naturalWidth(text)
        let width: CGFloat
        let height: CGFloat
        if d.curveMode == "circle" {
            let block = TextLayout(text, width: max(1, natural + 2), wrapping: "none")
            let circle = circleGeometry(block, font: size, design: d)
            width = max(d.autoWidth ? 0 : fixedWidth, circle.diameter + m.horizontal)
            height = circle.diameter + m.vertical
        } else {
            // 자동 상자는 내용 폭으로 성장하며 캔버스의 가로 안전 폭에서 줄바꿈합니다.
            // 사용자 지정 폭은 줄바꿈 기준. 줄바꿈 없음은 내용 폭으로 성장합니다.
            width = d.autoWidth || d.wrapping == "none"
                ? max(d.autoWidth ? 0 : fixedWidth, natural + m.horizontal + 2)
                : max(fixedWidth, m.horizontal + size)
            let block = TextLayout(text, width: max(1, min(maxWidth, width) - m.horizontal), wrapping: d.wrapping)
            height = max(size, block.used.height) + m.vertical + 2
        }
        // 캔버스 밖은 출력에서 클리핑합니다. 과도한 래스터 메모리를 만들거나 글자를 축소하지 않습니다.
        return OverlayArtwork.Layout(size: CGSize(width: min(maxWidth, max(1, width)),
            height: min(maxHeight, max(1, minimumHeight, height))), fontSize: size)
    }

    private static func gradient(_ context: CGContext, rect: CGRect, from: UIColor, to: UIColor, angle: Double) {
        guard let colors = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [from.cgColor, to.cgColor] as CFArray,
                                     locations: [0, 1]) else { return }
        let a = bound(angle, -360...360) * .pi / 180
        let dx = cos(a), dy = sin(a)
        let distance = (abs(dx) * rect.width + abs(dy) * rect.height) / 2
        context.drawLinearGradient(colors, start: CGPoint(x: rect.midX - dx * distance, y: rect.midY - dy * distance),
            end: CGPoint(x: rect.midX + dx * distance, y: rect.midY + dy * distance),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    private static func drawGlyphs(_ block: TextLayout, at origin: CGPoint, curvature: CGFloat,
                                   arc: CGFloat, tilt: CGFloat, circle: CircleGeometry? = nil,
                                   circleCenter: CGPoint = .zero, context: CGContext) {
        guard abs(curvature) > 0.001 || abs(tilt) > 0.001 || circle != nil else {
            block.manager.drawGlyphs(forGlyphRange: block.glyphs, at: origin); return
        }
        // TextKit shapes each line before path placement; explicit multiline
        // circle text uses concentric rings, not truncated or flattened strings.
        for (lineIndex, line) in block.lines.enumerated() {
            let width = max(1, line.rect.width)
            for index in line.glyphs.location..<NSMaxRange(line.glyphs) {
                let range = NSRange(location: index, length: 1)
                let glyph = block.manager.boundingRect(forGlyphRange: range, in: block.container)
                guard !glyph.isEmpty else { continue }
                let x = glyph.midX
                let pivot = CGPoint(x: origin.x + x, y: origin.y + line.rect.midY)
                let destination: CGPoint
                let angle: CGFloat
                if let circle {
                    let radius = circle.radius + CGFloat(max(0, block.lines.count - 1 - lineIndex)) * circle.pitch
                    let theta = -.pi / 2 + (x - line.rect.midX) / max(1, radius)
                    destination = CGPoint(x: circleCenter.x + radius * cos(theta), y: circleCenter.y + radius * sin(theta))
                    angle = theta + .pi / 2 + tilt
                } else {
                    let u = min(1, max(-1, (x - line.rect.midX) * 2 / width))
                    let displacement = curvature < 0 ? arc * (1 - u*u) : -arc * (1 - u*u)
                    let slope = (curvature < 0 ? -1.0 : 1.0) * 4 * arc * u / width
                    destination = CGPoint(x: pivot.x, y: pivot.y + displacement)
                    angle = atan(slope) + tilt
                }
                context.saveGState()
                context.translateBy(x: destination.x, y: destination.y)
                context.rotate(by: angle)
                context.translateBy(x: -pivot.x, y: -pivot.y)
                block.manager.drawGlyphs(forGlyphRange: range, at: origin)
                context.restoreGState()
            }
        }
    }

    static func draw(_ item: CanvasOverlay, design d: TextDesign, rect: CGRect, fontSize size: CGFloat, context: CGContext) {
        let m = metrics(item, d, size)
        let foreground = OverlayArtwork.textForegroundColor(for: item).withAlphaComponent(bound(item.animatedFillOpacity ?? d.fillOpacity, 0...1, fallback: 1))
        let background = OverlayArtwork.textBackgroundColor(for: item)
        let plainString = string(item, d, size, fill: foreground)
        let isCircle = d.curveMode == "circle"
        let wrapping = isCircle ? "none" : d.wrapping
        let width = isCircle ? max(1, naturalWidth(plainString) + 2) : max(1, rect.width - m.horizontal)
        let plain = TextLayout(plainString, width: width, wrapping: wrapping)
        let circle = isCircle ? circleGeometry(plain, font: size, design: d) : nil
        let available = max(0, rect.height - m.vertical)
        let blockHeight = circle?.diameter ?? plain.used.height
        let extra = max(0, available - blockHeight)
        let offset = d.verticalAlignment == "top" ? 0 : d.verticalAlignment == "bottom" ? extra : extra / 2
        let origin = CGPoint(x: m.left + m.effect, y: m.top + m.effect + m.arc + offset)
        let horizontalExtra = max(0, rect.width - m.horizontal - (circle?.diameter ?? 0))
        let xOffset = item.textAlignment == "left" ? 0 : item.textAlignment == "right" ? horizontalExtra : horizontalExtra / 2
        let circleCenter = CGPoint(x: origin.x + xOffset + (circle?.diameter ?? 0)/2, y: origin.y + blockHeight/2)
        let curve = bound(d.curvature, -1...1)
        let tilt = bound(d.glyphTilt ?? 0, -45...45) * .pi / 180
        func paint(_ block: TextLayout, in cg: CGContext) {
            drawGlyphs(block, at: origin, curvature: curve, arc: m.arc, tilt: tilt,
                       circle: circle, circleCenter: circleCenter, context: cg)
        }
        let edge = bound(d.borderWidth, 0...0.5) * size
        let radius = bound(d.corner, 0...3) * size
        func rounded(_ area: CGRect) -> UIBezierPath {
            let safe = area.intersection(rect)
            guard !safe.isNull, safe.width > 0, safe.height > 0 else { return UIBezierPath() }
            return UIBezierPath(roundedRect: safe, cornerRadius: min(radius, min(safe.width, safe.height)/2))
        }
        func expanded(_ line: CGRect) -> CGRect {
            CGRect(x: line.minX + origin.x - m.left, y: line.minY + origin.y - m.top - m.arc,
                   width: line.width + m.left + m.right,
                   height: line.height + m.top + m.bottom + 2*m.arc)
        }
        let regions: [CGRect]
        if let circle, d.backgroundRegion != "box" {
            regions = [CGRect(x: circleCenter.x - circle.diameter/2 - m.left,
                              y: circleCenter.y - circle.diameter/2 - m.top,
                              width: circle.diameter + m.left + m.right,
                              height: circle.diameter + m.top + m.bottom)]
        } else if d.backgroundRegion == "lines" {
            regions = plain.lines.map { expanded($0.rect) }
        } else if d.backgroundRegion == "tight", !plain.lines.isEmpty {
            let union = plain.lines.reduce(CGRect.null) { $0.union($1.rect) }
            regions = [expanded(union)]
        } else { regions = [rect] }
        let backdrop = UIBezierPath()
        for region in regions { backdrop.append(rounded(region)) }
        if background.cgColor.alpha > 0 {
            if d.backgroundGradient {
                context.saveGState(); context.addPath(backdrop.cgPath); context.clip()
                gradient(context, rect: rect, from: background,
                    to: OverlayArtwork.color(hex: d.backgroundGradientEnd, alpha: background.cgColor.alpha) ?? background,
                    angle: d.backgroundGradientAngle)
                context.restoreGState()
            } else { background.setFill(); backdrop.fill() }
        }
        if edge > 0 {
            // 배경과 동일한 외곽 경로를 클리핑하고 안쪽 절반만 남깁니다.
            // 둥글기·배경 영역·배경 크기는 두께에 관계없이 동일합니다.
            context.saveGState()
            context.addPath(backdrop.cgPath)
            context.clip()
            let color = OverlayArtwork.color(hex: d.borderColor, alpha: bound(d.borderOpacity, 0...1, fallback: 1)) ?? .white
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(edge * 2)
            context.setLineJoin(.round)
            context.addPath(backdrop.cgPath)
            context.strokePath()
            context.restoreGState()
        }
        let outline = item.outline == true ? bound(d.outlineWidth, 0...20) : 0
        let outlineColor = OverlayArtwork.color(hex: d.outlineColor, alpha: bound(d.outlineOpacity, 0...1, fallback: 1)) ?? .black
        let usesGradient = d.textGradient && foreground.cgColor.alpha > 0
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        // For a gradient, use a full-opacity glyph mask exactly once, so that
        // fill opacity is not doubled by drawing a solid fill beneath it.
        let mask: UIImage? = usesGradient ? UIGraphicsImageRenderer(size: rect.size, format: format).image { renderer in
            let white = TextLayout(string(item, d, size, fill: .white), width: width, wrapping: wrapping)
            paint(white, in: renderer.cgContext)
        } : nil
        if let mask, item.textShadow == true {
            let shadow = UIGraphicsImageRenderer(size: rect.size, format: format).image { renderer in
                let whiteShadow = TextLayout(string(item, d, size, fill: .white, shadow: true), width: width, wrapping: wrapping)
                paint(whiteShadow, in: renderer.cgContext)
                mask.draw(in: rect, blendMode: .destinationOut, alpha: 1)
            }
            shadow.draw(in: rect)
        }
        if outline > 0 && d.secondOutline {
            let second = OverlayArtwork.color(hex: d.secondOutlineColor) ?? .white
            let outer = TextLayout(string(item, d, size, fill: foreground, stroke: second,
                strokeWidth: outline + bound(d.secondOutlineWidth, 0...20), shadow: !usesGradient,
                strokeOnly: usesGradient), width: width, wrapping: wrapping)
            paint(outer, in: context)
        }
        if !usesGradient || outline > 0 {
            let main = TextLayout(string(item, d, size, fill: foreground, stroke: outline > 0 ? outlineColor : nil,
                strokeWidth: outline, shadow: !usesGradient && !(outline > 0 && d.secondOutline),
                strokeOnly: usesGradient), width: width, wrapping: wrapping)
            paint(main, in: context)
        }
        if let mask {
            let colored = UIGraphicsImageRenderer(size: rect.size, format: format).image { renderer in
                mask.draw(in: rect)
                renderer.cgContext.setBlendMode(.sourceIn)
                gradient(renderer.cgContext, rect: rect, from: foreground.withAlphaComponent(1),
                         to: OverlayArtwork.color(hex: d.textGradientEnd) ?? foreground.withAlphaComponent(1),
                         angle: d.textGradientAngle)
            }
            colored.draw(in: rect, blendMode: .normal, alpha: foreground.cgColor.alpha)
        }
    }
}

// 튜토리얼 강조도 공통 화면 modifier에서 제공한다.
struct TutorialTargetAnchor {
    let anchor: Anchor<CGRect>
    let priority: Int
    var viewports: [Anchor<CGRect>] = []
}

struct TutorialTargetPreference: PreferenceKey {
    static var defaultValue: [TutorialTargetAnchor] { [] }
    static func reduce(value: inout [TutorialTargetAnchor], nextValue: () -> [TutorialTargetAnchor]) {
        value.append(contentsOf: nextValue())
    }
}

struct TutorialHighlight: ViewModifier {
    let active: Bool
    let priority: Int
    @Environment(\.isEnabled) private var enabled
    func body(content: Content) -> some View {
        content.transformAnchorPreference(key: TutorialTargetPreference.self, value: .bounds) { values, anchor in
            if active && enabled { values.append(TutorialTargetAnchor(anchor: anchor, priority: priority)) }
        }
    }
}

// 기존 버튼의 ID와 현재 배치를 그대로 사용하며 사용자 입력을 가로채지 않는다.
extension View {
    func tutorialHighlight(_ active: Bool, priority: Int = 0) -> some View {
        modifier(TutorialHighlight(active: active, priority: priority))
    }

    // ScrollView의 콘텐츠 bounds가 아니라 실제 viewport에서 보이는지 검사한다.
    func tutorialTargetViewport() -> some View {
        transformAnchorPreference(key: TutorialTargetPreference.self, value: .bounds) { values, anchor in
            for index in values.indices { values[index].viewports.append(anchor) }
        }
    }
}


// 카탈로그의 빈 목록과 선택된 카테고리를 공통 색상·크기·접근성으로 표시합니다.
struct EditorCatalogEmptyState: View {
    var title: AppString = .noResults
    var icon = "magnifyingglass"
    var clear: () -> Void
    var canClear: Bool
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.title2).accessibilityHidden(true)
            Text(title.localized).font(.subheadline).multilineTextAlignment(.center)
            if canClear {
                Button(AppString.clearSearch_13121d.localized, action: clear).buttonStyle(.bordered)
                    .frame(minHeight: 44)
            }
        }.foregroundStyle(AppTheme.secondaryText).frame(maxWidth:.infinity).padding(16)
    }
}

struct EditorCatalogCategory: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(verbatim: title).font(.subheadline.weight(selected ? .semibold : .medium))
                .padding(.horizontal, 12).frame(minHeight: 44)
                .foregroundStyle(selected ? AppTheme.accentForeground : AppTheme.secondaryText)
                .background(selected ? AppTheme.accent : AppTheme.elevated,in:Capsule())
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}


// 네 가지 카탈로그에서 동일한 탐색 행, 카드 강조 및 폭 기준을 사용합니다.
enum EditorCatalogMetrics {
    static let gap: CGFloat = 6
    static let inset: CGFloat = 10
    static func defaultPanelFraction(landscape: Bool) -> Double { landscape ? 0.66 : 0.74 }
    static func columnCount(width: CGFloat, minimum: CGFloat, maximum: Int) -> Int {
        guard width.isFinite, minimum.isFinite, minimum > 0, width > 0 else { return 1 }
        return Int(min(CGFloat(max(1, maximum)), max(1, floor((width + gap) / (minimum + gap)))))
    }
    static func columns(width: CGFloat, sticker: Bool = false, desktop: Bool = EditorPlatformUI.isDesktop) -> [GridItem] {
        // 필터와 영상 효과는 미리보기 가독성을 위해 2열, 스티커는 기존 적응형 그리드를 유지합니다.
        let minimum: CGFloat = sticker ? (desktop ? 90 : 76) : 76
        let count = columnCount(width: width, minimum: minimum, maximum: sticker ? 12 : 2)
        return Array(repeating: GridItem(.flexible(minimum: 1), spacing: gap), count: count)
    }
}

struct EditorCatalogIconButton: View {
    let icon: String
    let title: String
    var active = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(active ? AppTheme.accent : AppTheme.primaryText)
                .frame(width: 44, height: 44)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(Text(FrameLocalization.text(title)))
            .editorPointerHelp(title)
    }
}

struct EditorCatalogFavoriteButton: View {
    let favorite: Bool
    var corner = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: favorite ? "star.fill" : "star")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(favorite ? AppTheme.accent : AppTheme.secondaryText)
                .padding(corner ? 5 : 0)
                .frame(width: 44, height: 44, alignment: corner ? .topTrailing : .center)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(favorite ? AppString.removeFromFavorites.localized : AppString.addToFavorites.localized)
    }
}

enum EditorCatalogRuntimeRoute: String, CaseIterable {
    case color, effect, sticker, music, soundEffects, favorites
}

struct EditorCatalogBar: View {
    let searching: Bool
    let categories: AnyView
    let searchField: AnyView
    let searchAction: () -> Void
    let searchTitle: String
    let expanded: Bool
    let expandAction: () -> Void
    var accessory: AnyView? = nil
    var runtimeAppearance: ((Bool, @escaping () -> Void) -> Void)? = nil
    var body: some View {
        HStack(spacing: 5) {
            if searching { searchField.frame(maxWidth: .infinity) }
            else { categories.frame(maxWidth: .infinity).clipped() }
            if let accessory, !searching { accessory }
            EditorCatalogIconButton(icon: searching ? "xmark" : "magnifyingglass",
                title: searching ? AppString.close.rawValue : searchTitle, active: searching, action: searchAction)
            EditorCatalogIconButton(icon: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                title: expanded ? AppString.catalogRestorePreview.rawValue : AppString.catalogExpandList.rawValue,
                active: expanded, action: expandAction)
        }.padding(.horizontal, EditorCatalogMetrics.inset).padding(.vertical, 3)
            .onAppear { runtimeAppearance?(expanded, expandAction) }
            .onChange(of: expanded) { _, value in runtimeAppearance?(value, expandAction) }
    }
}

struct EditorCatalogCardChrome: ViewModifier {
    let selected: Bool
    var flat = false
    @State private var hovering = false
    func body(content: Content) -> some View {
        content.background(selected ? AppTheme.accent.opacity(0.12) : (flat ? Color.clear : AppTheme.elevated),
                           in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9).strokeBorder(
                    selected ? AppTheme.accent : (hovering ? AppTheme.secondaryText : Color.clear),
                    lineWidth: selected ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
            .onHover { hovering = $0 }
    }
}

extension EditorView {
    func catalogLandscape(size: CGSize) -> Bool {
        #if targetEnvironment(macCatalyst)
        if macWorkspaceLayout == .horizontal && size.height >= 500 { return false }
        #endif
        return EditorAdaptiveLayout.isLandscape(size)
    }
    func catalogExpanded(_ page: String) -> Bool { expandedCatalogPages.contains(page) }
    func toggleCatalogExpansion(_ page: String) {
        if expandedCatalogPages.contains(page) { expandedCatalogPages.remove(page) }
        else { expandedCatalogPages.insert(page) }
    }
    func catalogDefaultFraction(_ page: String?, landscape: Bool) -> Double {
        page == nil ? sharedDetailDefault(landscape: landscape) : EditorCatalogMetrics.defaultPanelFraction(landscape: landscape)
    }
    private func catalogFractionKey(_ page: String, landscape: Bool) -> String {
        page + (landscape ? ".side" : ".stack")
    }
    func catalogSplitFraction(_ page: String?, landscape: Bool) -> Double {
        guard let page else { return sharedDetailFraction(landscape: landscape) }
        if catalogExpanded(page) { return 0.88 }
        return catalogPanelFractions[catalogFractionKey(page, landscape: landscape)]
            ?? catalogDefaultFraction(page, landscape: landscape)
    }
    func saveCatalogSplit(_ value: CGFloat, page: String?, landscape: Bool) {
        guard value.isFinite else { return }
        if let page {
            expandedCatalogPages.remove(page)
            catalogPanelFractions[catalogFractionKey(page, landscape: landscape)] = Double(value)
        } else {
            saveSharedDetailFraction(value, landscape: landscape)
        }
    }
}
