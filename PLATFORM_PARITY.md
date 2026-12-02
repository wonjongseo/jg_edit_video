# FRAME 멀티 플랫폼 동등 개발 지침

## 결정과 이유

공통 제품 사양은 `FRAME_SPEC.md` 한 개로 관리한다. iPhone 요구사항은 명시적 플랫폼 예외가 아닌 한 iPad·Mac·Android에도 동일 요구 ID로 등록한다. 기능의 의미/시간/원본 보호/취소/Undo/출력은 같아야 하지만 픽셀 단위 UI 복제는 요구하지 않는다.

- iPhone/iPad/Mac은 Swift 모델, 편집 명령, 합성·미리보기·출력 엔진을 공유한다. iPad 창 크기별 레이아웃, Mac 키보드/마우스/창 크기/파일 선택은 표현 계층과 어댑터로 분리한다.
- Mac은 현재 UIKit 기반 코드 때문에 Mac Catalyst를 초기 적합성 실험으로 선택한다. 부적합 API를 확인한 뒤 필요 시 native macOS 표현 계층을 별도로 결정한다. Catalyst 설정을 켜는 것은 Mac 기능 완성/배포 인증이 아니다.
- Android는 Compose/Media3 기반 별도 구현. Swift 파일을 복사하거나 동작하지 않는 버튼을 표시하지 않는다. Android 기존 모델/미리보기/렌더러 격차를 먼저 해소한다.
- 오프라인 및 서버 비용 없는 기본 편집 원칙, Full/Lite 자산 분리, 사용자 보류 자산 유지.

## Git 운영

| 가지 | 역할 |
|---|---|
| main | 통합 기준, 사용자 병합 |
| feature/ios-layout-motion-presets | 이번 iPhone 공통 엔진/제품 사양 |
| feature/ipad-adaptive-workspace | 공통 Apple 코드 위 iPad 창 적응 |
| feature/mac-catalyst-foundation | iPad 공통 코드 위 Mac Catalyst 초기 적합성 |
| feature/android-editor-parity | 공통 사양 기준 Android 편집/합성 동등성 |
| integration/platform-parity | 각 플랫폼 가지 통합 검토용, 빌드 검증 후 병합 판단 |

장기적으로 위 가지를 영구 분기된 앱으로 두지 않는다. 기능 작업마다 main의 통합 기준으로 동기화하고, 플랫폼별 짧은 작업 가지로 나눈다. 공통 Apple 모델과 엔진 변경은 한 번만 커밋하고 iPad/Mac에서 함께 검증한다. 공통 사양 충돌은 최신 사용자 합의가 우선이며, 이미 승인된 사용자 경험을 다른 플랫폼의 구현 편의 때문에 바꾸지 않는다.

## 요구사항 접수 → 구현 → 검수

1. iPhone 예시로 요청받아도 공통 의미, 예외, 요구사항 ID 및 네 플랫폼 기대 동작을 정리.
2. 엔진/모델 변경을 공통화하고 표시/입력은 화면 가용 크기·기기 능력에 따라 구현.
3. 플랫폼별 단위/통합 테스트 및 실제 빌드에서 검증. 미가용 SDK, 서명, 권한, 기기 검증을 구별한다.
4. 동일 테스트 미디어/편집 조건으로 JSON, 취소, Undo/Redo, 타임라인 시간, 프리뷰·출력 동등성을 비교.
5. 각 작업 가지/커밋·차이·미검증 항목을 보고하고 main 병합은 사용자 판단으로 둔다.

## 플랫폼별 현재 범위

| 요구 ID | iPhone | iPad | Mac | Android |
|---|---|---|---|---|
| LAYOUT-001 | 사용자 UI와 합성 구현, 미빌드 | 공통 엔진, 960×560pt 기준 전폭 타임라인, 창 QA 필요 | Catalyst 대상 설정, Apple 공통 코드 상속, API/빌드 적합성 확인 필요 | 배치·크롭·시간 모델 구현, 독립 레이어·다중 입력 합성 및 프리뷰가 선행되어야 함 |
| MOTION-003 | A/B 전용 편집과 기존 키프레임 저장 연결, 미빌드 | 공통 기능, 전체 앱 설정 iPad 지원, 화면 적응 미검증 | 공통 기능, Cmd+Z/Shift+Cmd+Z, 마우스/키보드 적합성 미검증 | A/B 시간·좌표·보간 모델, 렌더/프리뷰 및 저장 UI는 별도 검증 |
| PERF-001 | 성능 작업 코드 반영, 미실측 | 대형 화면/분할 창 스트레스 | 지속 GPU/메모리·창 변화 테스트 | Media3 합성 및 타임라인 엔진 최적화 필요 |
| AUDIO-002 / PERF-001 파형 범위 | Swift 교집합 API 수정, 빌드/실기기 전 | 공통 코드 수정 상속, 미빌드 | 공통 코드 수정 상속, Catalyst 미빌드 | Apple API 전용 수정, Android 변경 없음 |
| TL-001~005 / MOTION-001~002 / LAYER-001 / AUDIO-001~003 — 키프레임/스냅/썸네일/오디오 | 추가·삭제 및 상세 버튼 분리, 스냅 ON/OFF, 썸네일 격자 및 합성/녹음 보강, 미빌드 | 공통 코드 상속, 좁은/넓은 창 검증 필요 | 공통 코드 상속, Catalyst 및 포인터 검증 필요 | 실제 썸네일 LazyRow(API 27+), 키프레임·다중 트랙 오디오/녹음·페이드 엔진 선행 필요, 미빌드 |
| QA-26 | 회귀/동등성 테스트 | 창 320~1366pt, 회전, Stage Manager, 키보드/트랙패드 | 창 최소/최대/전체화면, Cmd 단축키, 드래그, 파일/권한 | 폰/태블릿, 회전/멀티윈도우, 다양한 SoC/코덱 |

상태는 코드/빌드/실기기 측정/검증 완료를 구분한다. 한 플랫폼이 구현되었다고 다른 플랫폼을 자동 완료 처리하지 않는다. 필요한 기능이 아직 미구현이면 그 플랫폼에서 메뉴만 노출하거나 성공 표시하지 않는다.


### iPad 시작점
- Debug/Release/Debug Lite/Release Lite/Development Lite 및 테스트 타깃의 기기 설정을 universal로 통일. iPad 네 방향 지원.
- 실제 가용 창이 960×560pt 이상이면 재생 헤드·도구·타임라인을 전체 폭에 두고 높이를 리사이즈한다. 좁은 창 및 iPhone 가로는 기존 흐름. 전용 상세 편집 화면의 좌우 분할을 유지한다.
- Xcode/실기기 미검증, Stage Manager·분할 창·포인터/드래그·파일 권한은 후속 검수.


### Mac 시작점 (Catalyst 실험 가지)
- Universal iPad 기반의 앱/테스트 설정으로 Catalyst 대상을 추가하고 Mac Catalyst 번들 ID 파생을 사용한다. iPad 앱을 그대로 Mac에서 실행하는 옵션과 중복하지 않는다.
- 넓은 창 전폭 타임라인을 상속, 앱 전역 편집 Undo/Redo 단축키 Cmd+Z / Shift+Cmd+Z 추가. 기존 버튼 비활성화 조건 유지.
- macOS에서 대상 실행 확인 전에는 배포 지원을 표시하지 않는다. Xcode에서 Catalyst 빌드 및 UIKit/AVFoundation/Photos/Speech/Translation 가용성 확인, 미디어 파일 드래그앤드롭/열기, 권한·윈도우 크기, 마우스/트랙패드 정밀 조작, 음성 인식·코덱은 별도 QA. 사용할 수 없는 기능은 대체 구현 또는 명시적 지원 조건.

### Android 시작점
- LAYOUT-001/MOTION-003 순수 Kotlin 모델과 3개 JUnit 테스트를 추가한다. Apple과 같은 정규화 좌표, 배치 순서, 공통 소스 길이, A/B 원본 시간 및 smoothstep 보간을 사용한다.
- Android 기존 Media3 엔진은 단일 메인 영상 시퀀스와 배속 중심이다. 다중 입력 VideoCompositor, 동기화된 미리보기·오디오 및 타임라인, 전체 프로젝트 저장/Redo·Undo 이후에 레이아웃 UI를 연결한다. Pan & Zoom도 효과/시간 매핑·프리뷰/출력 동등성 확보 전에는 저장/메뉴를 표시하지 않는다.
- Android SDK/Gradle/Kotlin 컴파일러 부재: 빌드와 테스트는 미실행. 모델만 구현된 것을 전체 기능 구현이라고 하지 않는다.
