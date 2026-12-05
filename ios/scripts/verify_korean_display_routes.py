#!/usr/bin/env python3
"""QA-44: registered resources are not proof that runtime UI uses those resources.

Scan all Apple Swift sources as tokens (including multiline calls, comments, raw
strings and interpolations), not only a list of known Korean copy. UI literals
must use the app-language lookup; dynamic Text must opt in to verbatim data.
Source keys in Codable data / catalogs / routing remain stable.
"""
from dataclasses import dataclass
from pathlib import Path
import re

APP = Path(__file__).resolve().parents[1] / "VideoEditApp"
KOREAN = re.compile(r"[가-힣ㄱ-ㅎㅏ-ㅣ]")
UI = set("""Text Button Label Section Toggle Picker TextField SecureField
LabeledContent ProgressView ContentUnavailableView ColorPicker DisclosureGroup
Menu Link NavigationLink alert confirmationDialog navigationTitle
accessibilityLabel accessibilityHint accessibilityValue help""".split())
LOCALIZERS = {"text", "format", "catalogText"}
PAIRS = {"(": ")", "[": "]", "{": "}"}

@dataclass(frozen=True)
class Token:
    value: str
    start: int
    end: int
    string: bool = False

def swift_tokens(source):
    size = len(source)

    def block_comment(i):
        depth = 1
        i += 2
        while i < size and depth:
            if source.startswith("/*", i):
                depth += 1; i += 2
            elif source.startswith("*/", i):
                depth -= 1; i += 2
            else:
                i += 1
        return i

    def string_at(i):
        match = re.match(r'(#+)?("""|")', source[i:i+32])
        if match is None:
            return None
        hashes = match.group(1) or ""
        quote = match.group(2)
        j = i + len(match.group())
        closing = quote + hashes
        escape = "\\" + hashes
        while j < size:
            if source.startswith(closing, j):
                return j + len(closing)
            if source.startswith(escape, j):
                j += len(escape)
                if j < size and source[j] == "(":
                    j = interpolation(j + 1)
                else:
                    j += 1
            else:
                j += 1
        return size

    def interpolation(i):
        depth = 1
        while i < size and depth:
            if source.startswith("//", i):
                end = source.find("\n", i)
                i = size if end == -1 else end + 1
                continue
            if source.startswith("/*", i):
                i = block_comment(i); continue
            end = string_at(i) if source[i] in '#"' else None
            if end is not None:
                i = end; continue
            if source[i] == "(": depth += 1
            if source[i] == ")": depth -= 1
            i += 1
        return i

    i = 0
    while i < size:
        if source[i].isspace():
            i += 1; continue
        if source.startswith("//", i):
            end = source.find("\n", i)
            i = size if end == -1 else end + 1
            continue
        if source.startswith("/*", i):
            i = block_comment(i); continue
        end = string_at(i) if source[i] in '#"' else None
        if end is not None:
            yield Token(source[i:end], i, end, True)
            i = end; continue
        word = re.match(r"[A-Za-z_][A-Za-z_0-9]*|==|!=|\?\?|<=|>=", source[i:i+128])
        end = i + (len(word.group()) if word else 1)
        yield Token(source[i:end], i, end)
        i = end

def scan(source):
    tokens = list(swift_tokens(source))
    values = [token.value for token in tokens]
    issues = []
    def error(i, message):
        line = source.count("\n", 0, tokens[i].start) + 1
        issues.append(f"line {line}: {message} ({tokens[i].value[:100]})")

    def argument(opening):
        stack = []
        for j in range(opening + 1, len(tokens)):
            value = values[j]
            if tokens[j].string:
                continue
            if not stack and value in {",", ")"}:
                return range(opening + 1, j)
            if value in PAIRS: stack.append(PAIRS[value])
            elif stack and value == stack[-1]: stack.pop()
        return range(opening + 1, len(tokens))

    # Only the actual localization-key argument is permitted to contain Korean
    # UI copy. Other arguments are data, not automatically translated.
    translated = set()
    for i in range(len(tokens) - 3):
        if values[i] == "FrameLocalization" and values[i+1] == "." and values[i+2] in LOCALIZERS and values[i+3] == "(":
            translated.update(argument(i+3))

    def check_literal(i):
        if tokens[i].string and KOREAN.search(tokens[i].value) and i not in translated:
            before = values[i-1] if i else ""
            after = values[i+1] if i+1 < len(values) else ""
            if before not in {"==", "!="} and after not in {"==", "!="}:
                error(i, "Korean display literal bypasses explicit app-language localization")

    for i, token in enumerate(tokens):
        if token.string: continue
        if token.value == "LocalizedStringKey":
            error(i, "use FrameLocalization instead of implicit SwiftUI bundle lookup")
        if token.value == "Locale" and values[i:i+5] == ["Locale", ".", "current", ".", "localizedString"]:
            error(i, "UI language name must use the selected app locale")
        if token.value in {"NSLocalizedDescriptionKey", "prompt"} and values[i+1:i+2] == [":"] and i+2 < len(tokens):
            check_literal(i+2)
        if token.value not in UI or values[i+1:i+2] != ["("]: continue
        arg = argument(i+1)
        for j in arg: check_literal(j)
        if token.value == "Text" and len(arg):
            first = arg.start
            explicit = values[first:first+2] == ["verbatim", ":"] or values[first:first+2] == ["FrameLocalization", "."]
            # Neutral numeric/brand/technical SwiftUI literals and interpolation
            # remain valid, but raw computed strings must declare their data route.
            if not tokens[first].string and not explicit:
                error(first, "dynamic Text requires explicit localization or verbatim reviewed data")
    return issues, sum(t.string and bool(KOREAN.search(t.value)) for t in tokens), len(tokens)

def self_test():
    rejected = [
        'Text("확인")',
        'Text(\n   "확인"\n)',
        'Text(verbatim: "확인")',
        'Text(verbatim: active ? "확인" : FrameLocalization.text("취소"))',
        'Text(verbatim: #"확인"#)',
        'Text(title)',
        'Button("확인", role: .cancel) {}',
        '.accessibilityLabel("확인")',
        '.searchable(text: $query, prompt: "확인")',
        'let e = NSError(domain: "app", code: 1, userInfo: [NSLocalizedDescriptionKey: "확인"])',
        'Text(LocalizedStringKey(title))',
        'Text(verbatim: Locale.current.localizedString(forIdentifier: id) ?? id)',
        'Text(FrameLocalization.format("%@", "확인"))',
    ]
    for sample in rejected:
        assert scan(sample)[0], sample
    accepted = [
        '// Text("확인")\n/* Text("확인") */ Text(FrameLocalization.text("확인"))',
        'Text(FrameLocalization.format("%lld개", Int64(count)))',
        'Text(verbatim: name)',
        'Text(verbatim: selected == "확인" ? FrameLocalization.text("확인") : name)',
        'Button(FrameLocalization.text("확인")) {}',
        'let savedID = "확인"; Text(FrameLocalization.text(savedID))',
        r'Text("\(count)")',
        'Text("FPS")',
    ]
    for sample in accepted:
        assert not scan(sample)[0], (sample, scan(sample)[0])
    return len(rejected) + len(accepted)

def verify_indirect_routes():
    # These previously leaked despite complete .strings files. Keep the
    # producer/consumer contracts, not only a check for direct UI literals.
    routes = {
        "Views/EditorTimeline.swift": [
            'timelineTrackName("main", fallback: FrameLocalization.text("메인 영상"))',
            'clip.displayDerivedEditLabel(language: editorLocale.identifier)',
        ],
        "Models/EditClip.swift": [
            'derivedEditLabel.map { FrameLocalization.text($0, language: language) }',
        ],
        "Views/EditorEffects.swift": [
            'VideoEffectCatalog.byID[id].map { FrameLocalization.text($0.title) }',
        ],
        "Views/EditorText.swift": [
            'FrameLocalization.text(textDictation.preparationStatus)',
            'titleDraft.isEmpty ? FrameLocalization.text("여기에 입력") : titleDraft',
        ],
        "Views/EditorAudio.swift": [
            'warnings = [FrameLocalization.text("오디오의 위치·길이·속도가 현재 영상에 맞춰집니다.")]',
            'warnings.append(FrameLocalization.text("음량과 페이드는 유지합니다."))',
            'detached.label = cue.label + " · 분리됨"',
        ],
        "Models/AudioCue.swift": [
            'Self.detachedLabelSuffixes.first(where:',
            'title + FrameLocalization.text(detached, language: requested)',
        ],
        "Media/AudioCompositionBuilder.swift": [
            'FrameLocalization.format("오디오 합성 실패: %@", cue.displayLabel())',
        ],
        "Media/VideoExporter.swift": [
            'case .preparing(let detail): return FrameLocalization.text(detail)',
            'FrameLocalization.text("측정 불가")',
        ],
    }
    for file, checks in routes.items():
        source = (APP / file).read_text(encoding="utf-8")
        for check in checks:
            assert check in source, f"indirect display route regressed: {file}: {check}"
    tests = (APP.parent / "VideoEditAppTests/ProjectModelTests.swift").read_text(encoding="utf-8")
    for test in ("testLocalizedDerivedLabelsAndLanguageSwitchingPreserveStorage",
                 "testDetachedAudioLegacyLocalizedSuffixDisplaysInCurrentLanguage"):
        assert f"func {test}(" in tests, f"missing XCTest: {test}"
    return sum(map(len, routes.values()))

def main():
    fixtures = self_test()
    indirect = verify_indirect_routes()
    total_files = total_lines = total_literals = total_tokens = 0
    violations = []
    for path in sorted(APP.rglob("*.swift")):
        source = path.read_text(encoding="utf-8")
        issues, literals, tokens = scan(source)
        total_files += 1; total_lines += len(source.splitlines())
        total_literals += literals; total_tokens += tokens
        violations.extend(f"{path.relative_to(APP)}:{issue}" for issue in issues)
    assert not violations, "\n".join(violations)
    print(f"QA-44 UI display routes: {total_files} Swift files, {total_lines} source lines, "
          f"{total_literals} Korean-bearing string tokens, {total_tokens} tokens, {fixtures} adversarial fixtures, {indirect} indirect routes passed.")

if __name__ == "__main__":
    main()
