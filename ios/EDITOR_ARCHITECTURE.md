# FRAME iOS 편집기 구조 및 회귀 검증

기준 커밋: df1cafdaa16525f160ba6c6142af366b262b0837. 사용자 기능이나 프로젝트 스키마를 변경하지 않는 구조 리팩터링이다.

## Phase 1~4: 구조

- EditorView.swift: SwiftUI 상태의 단일 소유권, 환경, 초기화, 화면 생명주기 및 메인 화면.
- EditorTimeline / EditorTimelineLayout: 트랙, 스크럽, 스냅, 핸들, PIP, 트림.
- EditorPreview / EditorPlayback / EditorPlaybackBar: 캔버스, 재생, 미리보기, seek.
- EditorVideoEditing / EditorSpeedPanel: 클립 편집과 값·콜백 기반 독립 배속 패널.
- EditorMotion / EditorTransitions / EditorEffects / EditorText / EditorStickers / EditorColor / EditorCanvas / EditorAudio: 각 도구의 편집 UI와 명령.
- EditorSessionState / EditorBrowseState / EditorCommands / EditorPersistence: 기존 상태 타입과 탐색 상태, Undo/Redo 및 저장 경로. @State 소유권은 EditorView에 유지한다. 독립 ViewModel로의 전면 이동은 이번 변경에서 하지 않는다.
- Models: EditClip, AudioCue, VideoLayer, Project 및 기능별 초안/수학/카탈로그/History 타입. Codable 이름·필드·기본값 유지.
- Media: CompositionBuilder는 영상 트랙과 합성 구성을 담당하며 AudioCompositionBuilder에 음악/효과음/연결 오디오 믹스를 위임한다. FrameCompositionModels, FrameRenderPipeline, FrameCompositor, EditorPausedFrameRenderer, TransitionRenderer, VideoEffectRenderer, CanvasBackgroundRenderer는 기존 렌더 규칙을 공유한다.

파일 간 기능 접근을 위해 이전 파일 전용 선언 일부를 모듈 내부 접근으로 조정했다. 공개 API, 저장 형식, 앱 Bundle ID는 변경하지 않는다.

## Phase 5: 개발 빌드

VideoEditApp-DevelopmentLite: Run/Analyze Development Lite(-O, incremental, ONLY_ACTIVE_ARCH), Test Debug Lite, Profile/Archive Release Lite. 기존 4개 스킴의 설정은 그대로 유지한다.

Mac에서 프로젝트 루트 기준:
```bash
xcodebuild -project ios/VideoEditApp.xcodeproj -list
xcodebuild -project ios/VideoEditApp.xcodeproj -scheme VideoEditApp-DevelopmentLite \
  -destination 'generic/platform=iOS Simulator' -showBuildTimingSummary \
  CODE_SIGNING_ALLOWED=NO build
```

첫 빌드 후 동일한 파일 하나를 변경하고 재빌드하여 Timing Summary 비교. 동일 기기/설정/DerivedData 조건에서 Debug Lite, Development Lite, Release Lite를 비교한다. Clean 반복 금지. 출시 및 성능 검증은 Full Release/Release Lite 사용.

## Phase 6: 회귀 확인 (미실행 — Xcode 필요)

1. 5개 스킴 컴파일 및 기존 ProjectModelTests 전체 실행.
2. 기존 프로젝트 열기/저장/다시 열기 및 Undo/Redo. 원본 및 리소스 ID 유지.
3. 영상 트림 좌우/미리보기/끝 프레임, 복제·정지 프레임·10배속 복귀.
4. 텍스트·스티커/GIF·PIP·키프레임·효과·필터·전환·캔버스.
5. 연결 오디오와 분리 오디오, 속도·페이드·파형·덕킹·녹음.
6. 가로/세로 및 작은 화면, UI 상태 복원, Full/Lite 리소스 검사.
7. 720p/1080p 내보내기 및 미리보기 비교. 이전 프로젝트로 동일 출력 비교.
8. 실제 초기/증분 빌드 시간 기록 후 main 병합.

자동 검증과 실기기 검증은 별도다. 빌드 시간 개선 폭은 실제 측정 전 확정할 수 없다.


## v1.1.43: 편집기 타입 검사 및 미디어 취소

- EditorView의 생명주기 연결은 player → text → tool → lifecycle 순으로 유지한다. v1.1.43에서는 독립 `some View` 속성으로 타입 검사를 분리했으며, v1.1.70부터 실제 `AnyView` 경계로 반환 타입까지 제한한다. 긴 시작/종료·메모리·scenePhase·폰트 복원 콜백은 일반 함수로 분리하고 @State 저장소는 유지한다.
- AVAssetExportSession을 `withTaskCancellationHandler`의 @Sendable 취소 클로저에서 직접 캡처하지 않는다. MainActorAssetExportOperation 및 AdvancedMediaProcessor actor가 세션 시작·완료·취소를 소유한다. 인코딩 자체는 비동기로 진행하고, 취소 전/중/후 경쟁 및 이전 작업과의 격리를 검증한다.
- iPad DevelopmentLite 컴파일 차단 보고에 대한 소스 수정. 실제 Xcode 빌드 및 XCTest 검증은 QA-26a로 기록한다.

## v1.1.70: 편집기 런타임 메타데이터 과중첩 대응

- iPad Development Lite에서 `swift_getTypeByMangledNameImpl` → `View.task` → `editorPlayerLifecycleContent` EXC_BAD_ACCESS 보고. 스택만으로 근본 원인은 확정할 수 없지만 `some View` 속성의 분리는 컴파일러 타입 검사 경계일 뿐 런타임 제네릭 타입 소거는 아니다.
- 기존 생명주기/프레젠테이션 등록 순서와 단일 상태 소유자를 유지하면서 안정적인 화면 경계만 `AnyView`로 소거한다. 시간/커서/재생 상태에 따른 새로운 뷰 ID는 부여하지 않는다.
- 원본 트랙 메타데이터는 가벼운 `EditorTrackMetadataHost`의 `.task(id:)`로 관리, 비활성 시 요청 ID nil, 작업 취소 후 PIP 읽기 및 게시 제한. 원래 최대 3개 병렬 읽기 및 묶음 게시를 유지한다.
- 사용자 데이터와 독립된 번들 영상/임시 저장소로 실제 앱 호스트에서 편집기 마운트·재진입하는 XCTest 추가. Xcode 최적화 구성 및 실기기에서 QA-26b 실행 전 해결 판정 금지.

## v1.1.101 — iPhone 편집기 CPU 스택 오류 대응 (QA-38)
- `___chkstk_darwin` → `editorScreen.getter [inlined]` → `editorPlayerLifecycleContent.getter`부터 14개의 연쇄 getter가 iPhone Development Lite에서 EXC_BAD_ACCESS(code=2). 기존 v1.1.70 AnyView는 제네릭 깊이를 줄이나 getter 호출의 동시 스택 점유를 줄이지 않는다.
- `makeEditorContent()`에서 화면을 생성하고 player/text/tool/lifecycle/picker/document/audio/media/caption/subtitle/settings/keyboard 및 전체화면 단계 순서 유지, 각 함수는 AnyView 인자만 받으며 `@inline(never)`. GeometryReader 레이아웃 분리. 단일 EditorView 상태 소유권, 원래 task/handler/환경 및 화면/편집 기능 보존.
- QA-38 정적 호출 순서/경계 검사, 기존 `testEditorRuntimeMountAndReopenWithMedia` 반복 레이아웃/원본 확인 강화. 스택 소진 가능성에 대한 대응이며 Apple 최적화 빌드와 기기에서 재현·검증 전 해결 확정 금지.

## v1.1.124 — 타임라인 스크롤 타입 메타데이터 안정화 (QA-58)
- 타임라인 루트도 `makeEditorContent`의 순차 비인라인 AnyView 구성 원칙을 적용. 눈금·기하·메인 행·보조 행·텍스트 드롭 footer 및 좌표 preference를 분리. ScrollViewReader 안에서 스크롤 바디 생성 후 행 변경/선택/모션/오디오 task를 원래 순서대로 붙인다.
- `timelineInteractionBridge`는 실제 UIKit representable을 반환하며 1×1 view를 소거한 뒤 별도 background 단계에 전달. 네이티브 probe 좌표와 등록/해제, 기존 stable row ID와 LazyVStack 유지. 실기기 스택 소진 원인은 전체 로그 없이 확정하지 않음.
- 기존 `testEditorRuntimeMountAndReopenWithMedia`의 실제 호스트/원본 검사에 복합 프로젝트 및 probe/제스처 단일 부착·해제 추가, 전용 원격 CI에서 iPad simulator `-configuration 'Development Lite'` 사용. 다른 Apple 구성 및 실제 기기/제스처는 별도 검증.


## v1.1.128 — 홈/반응형 편집 작업 공간 및 도구 스택 경계 (QA-62)

- 이전 iPad simulator 진입 통과만으로 iPhone 실기기 안전성을 확정하지 않는다. `__chkstk_darwin` / `toolNavigation [inlined]` 신고의 후보 원인인 큰 opaque View 타입과 스택 프레임을 줄이기 위해 HomeEditorDestination, responsiveWorkspace, wide/standardWorkspace, dedicatedTrackWorkspace 및 선택 도구별 비인라인 AnyView 경계 적용.
- 동일 시점에 모든 도구 분기를 합성하는 ViewBuilder 대신 실제 선택 경로만 반환한다. 이전 패널·레이아웃 및 상태/스크롤 위치 유지. 일반 도구는 immutable row 배열과 액션 하나만 독립 View에 전달, ForEach 안에서 EditorView 전체를 캡처하지 않는다. UI 규모 증가 시 기존 경계 내에 작은 실제 타입을 추가하고 상위 getter에 모든 화면을 재중첩하지 않는다.
- 홈 목적지 기반 NavigationStack push/pop 및 native toolbar/track probe 등록·해제 XCTest를 iPhone/iPad Development Lite(-O) 양쪽 CI에 배치, arm64 device SDK 빌드도 수행. 실기기 실행은 별도 검증.
