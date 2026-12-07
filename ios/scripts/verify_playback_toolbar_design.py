"""QA-72: 재생바 배치, 상태·메뉴 동작, 좁은 창의 접근성 및 실행 회귀 등록."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
views = root / 'VideoEditApp/Views'
playback = (views / 'EditorPlaybackBar.swift').read_text()
layout = (views / 'EditorTimelineLayout.swift').read_text()
timeline = (views / 'EditorTimeline.swift').read_text()
workflow = (root.parent / '.github/workflows/apple-localization.yml').read_text()

section = playback.split('struct WorkspacePlaybackToolbarLayout: View', 1)[1]
assert 'leading.frame(width: layout.sideWidth' in section
assert 'center.frame(width: layout.centerWidth' in section
assert 'trailing.frame(width: layout.sideWidth' in section
assert section.index('time.frame(maxWidth: .infinity, alignment: .center)') > section.index('trailing.frame(')
assert '.frame(height: 16)' in section
assert 'workspaceTransportButtonHeight + 16' in layout and 'workspaceTransportButtonHeight + 18' in layout
assert 'time: AnyView(workspaceTimeDisplay)' in playback
assert 'if !showKeys || layout.sideWidth' not in playback
assert 'accessibilityIdentifier("editor.workspaceTimeDisplay")' in playback
assert 'timelineScopeDuration.timeLabel' in playback and 'playhead - timelineScopeStart' in playback
assert 'emphasized: true' in playback and 'AppTheme.elevated : Color.clear, in: Circle()' in playback
assert 'backward.frame.fill' in playback and 'forward.frame.fill' in playback
assert 'togglePlayback()' in playback and playback.count('followCursorSelection: true') == 2
key = playback.split('func workspaceKeyframeButtons(', 1)[1].split('var hasContextualKeyframeControl', 1)[0]
assert 'WorkspaceKeyframeCurveIcon()' in key and 'Text(AppString.editKeys' not in key
assert 'AppString.detailedKeyframeEditing.localized' in key and '.editorPointerHelp(AppString.detailedKeyframeEditing.rawValue)' in key
assert 'diamond.fill' in key and 'AppTheme.accent' in key and 'Button(action: toggle)' in key and 'Button(action: open)' in key
assert 'guard showWorkspaceKeyframeControl else' in playback
zoom = timeline.split('func timelineZoomMenu(', 1)[1].split('func timelineSettingsMenu(', 1)[0]
assert 'arrow.left.and.right' in zoom and 'magnifyingglass' not in zoom and 'timelineZoomActions()' in zoom
assert 'timelineSettingsMenu(showZoom: !quickZoom,' in playback
assert 'if showZoom { timelineZoomActions() }' in timeline
assert 'layout.showsQuickZoom && trackDrag == nil' in playback
assert 'available / (count + 4)' in layout and 'sideWidth >= preferred * 2' in layout
assert 'fix/playback-toolbar-design' in workflow
for name, case in [('ProjectModelTests', 'testQA72PlaybackToolbarWidthAndZoomFallback'), ('EditorPerformanceTests', 'testQA72PlaybackToolbarRuntimeLayout')]:
    assert 'func ' + case in (root / 'VideoEditAppTests' / (name + '.swift')).read_text()
    assert workflow.count('-only-testing:VideoEditAppTests/' + name + '/' + case) == 2
# 배치 모델과 같은 조건을 6404개의 폭/버튼 크기/프레임 제어 조합에서 독립 산술 검사합니다.
checks = 0
for preferred in (44, 48):
    for count in (1, 3):
        for width in range(1601):
            unit = min(preferred, width / (count + 4))
            center = count * unit
            side = (width - center) / 2
            keys = min(preferred, side / 2) * 2
            quick = side >= preferred * 2
            assert abs(side + center / 2 - width / 2) < 1e-8
            assert keys <= side + 1e-8
            assert quick == (width >= preferred * (count + 4))
            if quick:
                assert unit == preferred and keys == 2 * preferred
            checks += 1
print(f'QA-72 재생바 세 영역·시간·아이콘·줌 대안 및 {checks}개 폭 산술 회귀: OK; 실제 SDK/기기 별도.')
