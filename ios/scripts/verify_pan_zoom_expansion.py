#!/usr/bin/env python3
"""QA-78: 실제 프리셋 방향 정의 및 normalized A/B coverage, UI/저장/CI 계약."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
model = (root / "VideoEditApp/Models/VisualMotionModels.swift").read_text()
view = (root / "VideoEditApp/Views/EditorMotion.swift").read_text()
workflow = (root.parent / ".github/workflows/apple-localization.yml").read_text()
motion = model.split("private var motion: (x: Double, y: Double, zoom: Int)",1)[1].split("var reversed: Self",1)[0]
directions = {name: (int(x), int(y), int(z)) for name,x,y,z in re.findall(r"case \.(\w+): return \((-?\d+), (-?\d+), (-?\d+)\)", motion)}
assert len(directions) == 18 and len(set(directions.values())) == 18
assert directions["panLeft"] == (-1,0,0) and directions["panUp"] == (0,-1,0)
assert directions["panDownRight"] == (1,1,0)
assert directions["zoomInRight"] == (1,0,1) and directions["zoomOutLeft"] == (-1,0,-1)
factors = [float(v) for v in re.findall(r"case \.(?:gentle|normal|strong): return (\d+(?:\.\d+)?)",model)]
assert factors == [0.65,1.0,1.35]
# 독립 산술 검사(실제 Swift 실행 아님). 저장/보간 XCTest는 CI에서 실행합니다.
def endpoints(direction, f):
    x,y,z = direction
    dx,dy = x*.25*f,y*.25*f
    if z == 0:
        return ((.5-dx,.5-dy,1+.5*f),(.5+dx,.5+dy,1+.5*f))
    if z > 0:
        return ((.5,.5,1),(.5+dx,.5+dy,1+.8*f))
    return ((.5-dx,.5-dy,1+.8*f),(.5,.5,1))
checks=0
for name,d in directions.items():
    reverse = tuple(-v for v in d)
    assert reverse in directions.values()
    for f in factors:
        a,b=endpoints(d,f)
        assert endpoints(reverse,f)==(b,a)
        for j in range(101):
            t=j/100
            for u in [t,t*t*(3-2*t),t*t,1-(1-t)**2]:
                x,y,s=[a[i]+(b[i]-a[i])*u for i in range(3)]
                assert s+1e-9>=1+2*max(abs(x-.5),abs(y-.5)) and 1<=s<=4
                checks+=1
for key in ("case basic, diagonal, compound, custom","case gentle, normal, strong","case linear, easeInOut, easeIn, easeOut","easing:(curve ?? .easeInOut).rawValue","if let previous = draft.originalPan { updated.tracks.removePan(previous) }","struct PanZoomUserPreset: Codable"):
    assert key in model,key
for key in ("PanZoomCategory.allCases","VisualMotionPreset.allCases.filter { $0.category == category }","PanZoomIntensity.allCases","PanZoomCurve.allCases","PanZoomUserPreset.storageKey","current.count < 50","next.remove(in:draft)","next.choose(preset,intensity:intensity)","let stored = UserDefaults.standard.data"):
    assert key in view,key
for name,kind in [("testQA78PanZoomExpandedPresetsCurvesIntensityAndCoverage","ProjectModelTests"),("testQA78PanZoomCustomPresetAndRemovalPreserveOtherKeys","ProjectModelTests"),("testQA78PanZoomPresetBrowserRuntimeMount","EditorPerformanceTests")]:
    tests=(root / f"VideoEditAppTests/{kind}.swift").read_text()
    assert "func "+name in tests
    assert workflow.count(f"-only-testing:VideoEditAppTests/{kind}/{name}")==2
assert "feat/pan-zoom-expanded-presets" in workflow
print(f"QA-78 Pan & Zoom 18 presets × 3 strengths × 4 monotonic curves: {checks} independent normalized coverage samples; source/CI contracts passed.")
