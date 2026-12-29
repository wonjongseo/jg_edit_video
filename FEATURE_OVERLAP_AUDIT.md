# FRAME 기능 및 진입점 중복 검토

2026-12-28, main 0a193f80c6d8877f59f32916d4a4409dab2f453b 기준 소스/메뉴/렌더 경로 검토. 화면 실측이나 전수 픽셀 비교는 수행하지 않았다.

## 실제 중복 및 통합 후보

| 항목 | 확인한 중복 | 권장 조치 |
| --- | --- | --- |
| 속도 곡선 (Apple) | EditorVideoEditing.swift의 mainClipSpeedControls와 mainClipMoreControls 모두 beginAdvancedTime(.curve)로 연결 | 속도 메뉴를 대표 진입점으로. 더보기는 필요시 바로가기만 유지 |
| 일반 속도/곡선 (Android) | MainActivity의 일반 속도 조절과 SpeedCurveWorkspace의 constant 모드 모두 고정 배속을 설정 | 속도 메뉴 안의 일반/곡선 탭으로 통합, 기존 배속·곡선 저장 방식 유지 |
| 필터/효과 (Android) | EditorToolOrder.kt GLOBAL FILTER/EFFECTS와 AdvancedEditorTools.kt 영상 더보기의 필터/효과가 동일 route | 글로벌 메뉴에 남기고 더보기 중복 항목 정리 |
| 정적 색상 필터/영상 효과 (Apple) | ColorFilters.swift와 VideoEffectModels.swift의 mono/noir/fade/warm/cool, VideoEffectRenderer.swift의 동일 Core Image 연산 확인 | 필터를 대표 색감 카탈로그로, 효과의 시간 범위·강도·다중 중첩 기능은 유지. 기존 저장 ID는 제거하지 말 것 |
| 정지 프레임/프레임 캡처 (Apple/Android) | 원본 프레임을 메인에 삽입하면 비슷한 결과. freeze는 원본 효과/변환과 시간 연장, capture는 원본/합성·외부 저장·PIP가 다름 | 공통 프레임 작업공간, 정지 삽입/캡처 저장·레이어 선택은 유지 |
| Pan & Zoom/애니메이션/키프레임/줌 효과 | 움직임 결과가 일부 유사. 프리셋, 수동 키 및 시간 범위 효과는 저장/합성 방식이 다름 | 모션 기능 아래 프리셋과 고급 조절을 정리하되 기존 결과 보존 |

## 혼동 가능하나 삭제하면 안 되는 기능

- 화면비율의 크기·위치(EditorCanvas의 canvasScale/center)와 편집의 배율·위치(VisualMotion): 캔버스 프레이밍과 영상 모션은 별개. 이름/메뉴 설명을 구분.
- 오디오 가져오기에서 외부 영상 소리 추출(EditorAudio.audioImportPanel)과 프로젝트 내 원본 오디오 연결 해제(detachOriginalAudio): 외부 파일 가져오기와 기존 영상 오디오 소유권 변경은 다름.
- 배경 제거/크로마키/마스크: 자동 인물 분리, 색상 기반 제거, 도형 기반 가림은 각각 별개.
- 필터/영상 효과 전체, 애니메이션/화면 전환, 원본/합성 캡처: 적용 시간과 대상 및 저장 결과가 다르므로 일괄 삭제하지 않음.
- 자동 자막/번역/SRT 가져오기·내보내기: 각각 생성/변환/파일 입출력 작업이다.

## 적용 방침

이번 브랜치는 트림 자석을 수정하고 중복 조사만 기록한다. 통합 시 도구 순서 저장 ID, 기존 프로젝트의 필터/효과 ID, Undo/Redo, 모든 언어와 iOS/iPadOS/Mac/Android UI 회귀를 확인한다. 확정된 UI 통합 승인 전 기존 기능을 삭제하지 않는다.

## 2026-12-29 — 편집 기능 통합 및 자석 후속

후속 구현: P0 중복 메뉴 제거 및 구간 색감 분리(기존 ID 유지), P1 일반 속도·곡선과 프레임 통합 및 명칭 구분, P2 영상 모션 대표 진입점. 튜토리얼과 복합 클립 등 별도 의미가 있는 경로는 유지. Android 고해상도 캡처/복합 트림/가이드, Mac Option 코드 반영. 검증 대기: 최종 CI 및 실제 기기에서 상호작용, GPU, 레이어 리플 동등성. 기존 프로젝트의 효과를 자동 삭제하지 않는다.
