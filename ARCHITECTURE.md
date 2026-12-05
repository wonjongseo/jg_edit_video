# 아키텍처 및 기술 선정

## 기술 선택

Phase 1은 Swift, SwiftUI, UIKit 브리지, AVFoundation, AVKit, PhotosUI를 사용합니다. iOS 편집/출력에서는 AVFoundation의 AVMutableComposition과 원본 기반 ExportPlan을 사용합니다. 편집 없는 호환 원본은 bounded MP4 복사 또는 AVAssetExportSession passthrough, 나머지는 공통 AVAssetReader/Writer 비트레이트 인코딩으로 처리합니다. 이는 시스템 미디어 디코더/인코더와 연동되고 의존성 및 라이선스 부담이 없으며, 오프라인 편집과 MP4 출력에 적합합니다. 화면과 시스템 권한 처리도 플랫폼 네이티브 API로 구현합니다.

공통 C++ 엔진은 초기 범위에서 제외합니다. AVFoundation/Media3 파이프라인을 C++로 감싸면 하드웨어 미디어 기능과 플랫폼 통합 이점을 잃고 복잡도만 증가합니다. Android 구현은 Kotlin, Jetpack Compose, Media3 Transformer를 우선 검증합니다. 양 플랫폼의 프로젝트 JSON 스키마와 편집 연산 의미만 공유하고 미디어 렌더러는 플랫폼별로 둡니다.

FFmpeg는 현재 사용하지 않습니다. 향후 시스템 API로 구현하기 어려운 코덱/필터가 요구될 때만 배포 형태별 LGPL/GPL, 특허 및 앱스토어 조건을 별도 검토합니다.

## 계층

- Presentation: SwiftUI 홈, 미디어 선택, 편집기, 내보내기 진행 UI
- Domain: 프로젝트, 클립, 편집 액션 및 Undo/Redo 의미
- Media: AVFoundation 프리뷰, 타임라인 구성, 내보내기
- Persistence: 버전이 명시된 JSON 프로젝트와 앱 컨테이너 내 미디어 복사본
- Android: Kotlin, Jetpack Compose, AndroidX Media3 ExoPlayer/Transformer를 사용합니다. 미디어 선택은 Storage Access Framework로 하고 선택한 파일을 앱 전용 프로젝트 폴더에 복사합니다. 미리보기는 ExoPlayer, MP4 렌더링은 Media3 Transformer와 기기 코덱을 사용합니다. C++/FFmpeg는 현재 불필요하므로 포함하지 않습니다.

## 프로젝트 저장 규칙

원본은 변경하지 않습니다. 선택한 영상은 PhotosUI 파일 전송으로 앱 전용 프로젝트 디렉터리에 복사합니다. 사진은 ImageIO로 방향을 보정하고 긴 변을 최대 1920px로 축소한 뒤 AVAssetWriter로 3초 H.264 MP4 클립을 생성합니다. 따라서 원본 사진은 보존되며, 현재 사진 클립의 기본 길이는 3초입니다. 프로젝트 JSON은 미디어 파일명, 원본 구간, 속도와 순서를 기록하고 원자적으로 교체합니다. 최대 50개의 Undo/Redo 스냅샷은 프로젝트별 별도 JSON 파일에 원자적으로 저장합니다. 현재 MVP는 하나의 순차 비디오 트랙과 클립 원본 오디오를 지원합니다. 음악 추가 트랙, SRT 자막 합성은 아직 지원하지 않습니다.

## 출력

AVMutableComposition에 클립/오디오 구간과 재생 속도를 순차 반영합니다. AVMutableVideoComposition은 첫 클립의 화면비를 기준으로 선택 품질(720p/1080p/4K)에 맞는 짝수 픽셀 캔버스를 만들고, 다른 방향/크기의 클립은 검은 배경 중앙에 비율을 유지해 배치합니다. AVAssetExportSession은 해당 프리셋과 MP4 지원 여부를 검사합니다. 사용자 기기에서 코덱, 방향, 오디오와 결과 재생을 검증하기 전에는 실제 지원 품질을 확정하지 않습니다.

## 플랫폼 공통 프로젝트 형식

- iOS와 Android는 동일한 JSON 필드와 의미를 사용합니다: `id`, `schemaVersion`, `name`, `createdAt`, `modifiedAt`, `clips`; 클립은 `id`, `fileName`, `start`, `end`, `speed`, `sourceDuration`을 가집니다.
- 날짜는 ISO-8601 UTC, 식별자는 UUID 문자열, 시간은 초 단위 실수로 직렬화합니다. Android는 플랫폼별 URI 대신 앱 프로젝트 폴더 안의 파일명을 기록합니다.
- Android MVP도 원본을 수정하지 않고 SAF에서 가져온 미디어를 프로젝트 전용 폴더에 보관합니다. 편집 변경은 JSON에 저장합니다.
- Media3 Transformer 버전과 지원하는 변환 효과는 Gradle 의존성/기기 코덱 조합에 종속됩니다. 빌드 및 실기기 검증 전 지원 코덱·속도를 보장한다고 표시하지 않습니다.

## iOS 편집기 구조 (2026-11-30)

최신 기능별 파일·상태 소유권·합성 엔진 및 빌드 구성은 [ios/EDITOR_ARCHITECTURE.md](ios/EDITOR_ARCHITECTURE.md)를 참조한다. 기존 프로젝트 데이터/UX 계약은 FRAME_SPEC.md가 우선한다.


## v1.1.73 — 프로젝트 백업 분리

- `ProjectLibrary.backupInput`: 확정 로컬 모델 + revision 일치 Undo/Redo + 커서와 현재/이력 참조 미디어, 사용자 폰트, 내장 GIF URL. 복원은 해시 검증 후 staging에서 안전 설치.
- `ProjectBackupIO`: DATA-002 V1 .frameproject 단일 파일 및 immutable 8MiB SHA256 media chunks. 64비트 byte length, metadata hash, 안전한 경로 검증/취소, 원본 인코더 공유하지 않음.
- `ProjectBackupCloud`: 전용 iCloud ubiquity 저장소 및 NSFileCoordinator/NSMetadataQuery. manifest만으로 완료 판정 금지, 모든 청크 업로드 확인. 공유 청크 삭제는 전체 저장소 명시 삭제에 한정.
- `ProjectBackupCoordinator`/ `ProjectBackupView`: 홈 유휴에서 utility Task, 표본화 진행률·취소·네트워크/열/전원·계정 동의. UI에서는 파일 I/O/해시 루프 실행하지 않음. iCloud 자체 전송은 OS 제어.
- iPhone/iPad/Mac Catalyst Full/Lite 동일 container entitlement. Apple Developer 서명 및 실제 기기 검증 필요. Android 소비 포맷/동등 편집 해석은 후속.

## DATA-003 프로젝트별 선택적 양방향 동기화 (v1.1.74)

- `ProjectSyncRevision/Graph`: 불변 header/부모 DAG, 상태와 시간 분리, incomplete/cycle 거부. `ProjectSyncIO`: FrameSyncV1 별도 root, account token 검증, 기존 SHA256 8MiB 청크/manifest 활용, 미디어 재사용 hard link·다운로드 검증.
- `ProjectSyncCoordinator`: 계정별 명시 동의, 동기화 링크/기준/실제 로컬 콘텐츠/삭제·복원·pending ID의 원자 ledger. header 경량 조회/실제 payload 업로드 후 공개, dirty local 분기 및 명시 merge, 삭제 tombstone/30일 휴지통. 일반 로컬 프로젝트와 백업 루트는 독립.
- `ProjectLibrary.installSyncUpdate`: 준비된 폴더 교체 전 rollback journal 및 원자 index/이력, 초기 실행에서 미완료 journal 복구. Home/ProjectSyncView는 앱 복귀·상태·원격 다운로드/이력·충돌/휴지통 연결. 기존 ProjectBackupCoordinator transfer gate와 취소 공유.
- 클라우드 원격 데이터 물리 GC 및 서버 없는 실시간 공동 편집은 제외; 백업과 동기화 양쪽을 사용할 때 별도 용량. 177분 및 실제 iCloud/Xcode 검증은 QA-26e.

### 원본 기반 내보내기 (v1.1.75)

- ExportSourceAnalyzer: 비동기 중복 제거 메타데이터 및 소스 크기 분석, 무편집 스트림 유지 조건 검증. ExportPlan: 합성 치수/FPS·영상/AAC 목표 평균률·용량/여유분 단일 기준. ExportSheet와 VideoExporter가 공유하며 실제 합성 길이/오디오 유무를 확인 후 확정한다. 원본 복사는 8MiB 청크·취소 가능, 실제 결과 검증 유지.

### 적응형 압축 (v1.1.76)

- ExportBitrateProfile에서 픽셀/FPS의 양방향 비율·압축 모드 배율과 원본/출력 코덱·색상 상대 보정 정의. ExportPlan은 원본 크기를 강제 상한으로 사용하지 않으며 고정 정책/상하한을 별도 표현, 단일 예상 파일 크기 및 실제 평균률을 공유. 명시 FPS는 원본 VFR passthrough 금지. 이전 미사용 용량 계산 제거.

### DATA-003 자동/수동 실행 정책 (v1.1.85)

- 선택적 ledger preferences와 검증 완료 시각을 추가해 이전 데이터 호환을 유지한다. Home의 루트 task가 활성 상태 및 자동 모드일 때 coordinator를 실행하고 수정/연결/네트워크 복귀를 신호로 즉시 스케줄링한다.
- ProjectCloudForegroundGate는 백업 관리, 동기화 관리, 명시적 작업의 잠금을 분리한다. 공유 transfer는 동기화 정책 클로저를 시작/실행/완료에 평가하며, 모드 변경은 epoch 및 작업 취소로 늦은 확정을 막는다. 수동 배치가 pending 업로드를 확인하는 동안 재실행을 요구하지 않고 취소 시 원격/로컬 이력을 보존한다.

## DATA-003 통합 동기화 (v1.1.90, 최신)

- ProjectSyncPreferences의 기존 autoDownload 저장 키는 신규 원격 프로젝트를 미리 보관할지에만 사용; 연결된 로컬 프로젝트는 자동 모드에서 필요한 원본 미디어까지 적용. optional autoConnectNew/ledger localStorageExceptions 및 optional revision deviceKind는 이전 JSON과 호환. 원격 형식 및 기존 pending/DAG 보존.
- ProjectSyncCoordinator는 계정 검증된 advisory 목록 캐시(16 MiB 상한, utility I/O), 변경 시 그래프 갱신, fingerprint 캐시(동일 로컬 stamp+동일 head, 최대 5분) 및 유휴 backoff를 관리. ProjectBackupInputRequest는 immutable snapshot 및 경로만 받아 Undo/파일 검사와 fingerprint를 utility로 준비. 실제 확정은 main actor의 직렬 검증/원자 설치.
- ProjectLibrary.removeSyncedLocalCopy는 기존 sync journal의 rollback/committed 경계를 재사용. 공유 삭제 marker를 기록하지 않으며 원격 manifest·청크 완료 및 재검증 후 실행. 보관 제외 ledger를 먼저 저장; 명시적 재설치 성공 시 해제. 다른 편집 head 복사 및 공유 확정은 검토한 head 집합이 그대로일 때만 진행.

## PERF-001 적응형 타임라인 썸네일 (v1.1.93)

- TimelineThumbnailPolicy는 원본 크기/해상도/FPS/길이와 리소스 상태를 밀도에만 적용. TimelineThumbnailGrid는 v1.1.91의 실제 뷰포트 슬라이스·전체 원본 폭과 별도 밀도 창 폭을 사용한다. 원본 헤더 요청은 utility·공유 ticket·취소, TimelineThumbnailDecoder는 원본별 직렬 게이트/160px generator 재사용 및 유휴 해제를 담당한다.
- TimelineThumbnailCache의 32MiB NSCache→TimelineThumbnailDiskCache의 별도 actor JPEG(64MiB/3000개, 원본 식별/시간 SHA-256, LRU 근사, 원자 기록)→원본 추출. 훼손·삭제·실패 폴백. EditorThumbnailResourceHost 및 작업 defer 환경은 생명주기 타입 경계 유지; 새 생성 억제와 내보내기/배경의 hard suspend를 분리한다.

## PERF-001 썸네일 연속 채우기 (v1.1.94)

- TimelineThumbnailWorkPolicy의 idle/busy/limited 지연 및 단일 디코더 완료 후 휴지 시간. task ID는 원본/셀 및 hard suspend만 포함하며 busy 변경으로 취소하지 않음. 별도 헤더 게이트와 제한 재시도/실패 generator 해제. 캐시 이미지 범위 포함 검사 및 원본별 제한 대표 인덱스는 별도 이미지 소유 없이 메모리 적중만 제공.

## PERF-001 실제 타임라인 장면 복구 (v1.1.95; v1.1.93 공유 decoder 및 표시 경로 대체)

- ClipThumbnailStrip은 기본 정책으로 즉시 셀을 만들고 TimelineThumbnailSource는 헤더 기반 밀도만 제공한다. TimelineThumbnailCache는 URL/셀 기반 세션 메모리·요청 ticket·대표 인덱스를 사용하며, 파일 지문은 utility 프레임 작업에서 별도로 확인한다. 메타데이터 task는 프레임 생성의 선행 조건이 아니다.
- 전역 직렬 게이트 내 요청별 AVAssetImageGenerator(160px)를 사용, 이미지가 준비되면 디스크 기록 완료를 기다리지 않고 반환한다. 캐시 실패 시 직접 디코딩, 배경/내보내기 취소 및 메모리 해제 유지. ClipThumbnailStrip과 셀의 실제 크기를 명시하고 Equatable 래퍼 없는 상태 기반 이미지 렌더링을 사용한다.

## Apple 장시간 편집 성능 (v1.1.98)
- EditorProjectState에서 활성 레이어 시간 색인 및 키 시각/ID/메타데이터 키 공유; 타임라인 보조 뷰포트 슬라이스와 마커 이진 탐색. 파생 파형/정지 이미지 cache와 원본 및 모델을 분리.
- TimelineWaveformDiskCache는 파일 지문+창, 64MiB/512개·원자 기록 및 검증, 완전 분석분만 보존. EditorPausedFrameRenderer는 actor 재진입 단일 작업 및 취소·최대 generator 수 제한. CompositionPreparationCadence는 메인 액터 조립의 제어 양보/진행 표시 묶음; 합성 순서 및 AVFoundation 취소 계약 유지.

## v1.1.99 QA-36
- FrameLocalization은 언어별 Bundle 조회 캐시, 동적 포맷 및 모델별 displayLabel로 표시와 저장값을 분리한다. UI 키 2,842개/언어, strict 부채 0.
- ProjectLibrary는 인덱스 후보 배열을 먼저 원자 저장한 다음 목록 게시; 실패 시 원본 보존. 신규 import/duplicate의 UUID 폴더 정리, editor persist 실패 시 화면 유지. 기존 별도 history revision 계약은 유지한다.

## v1.1.100 SUB-001/QA-37
SubtitleModels의 SubtitleContextWindow는 문맥 묶음 계획 및 엄격한 UUID 응답 매핑, SubtitleTranslationGroup/SubtitleGroupPolicy는 그룹 발견·원문 연결·잠금·재번역·SRT를 모델로 유지. EditorSubtitleViews는 on-device TranslationSession 요청/실패 시 기존 개별 경로와 그룹 UI, EditorLayerTools는 단일 커밋/Undo/저장 실패 원복. 선택형 출처 UUID로 기존 JSON 호환, 미확정 원문 추정 금지.

## v1.1.101 HOME-001/QA-38
- 이전 HomeView UI만 복원하고 데이터/미디어/백업·동기화 계층과 이후 QA-35/36/37 동작은 보존한다.
- EditorView 생명주기·프레젠테이션 AnyView getter 연쇄를 `makeEditorContent()`의 명시적 순차 함수 호출로 대체한다. 비인라인 경계로 프레임 중첩을 제한하고 화면 레이아웃도 별도 함수로 평가한다. 상태/기존 modifier 순서·metadata host 및 알림/시트 연결 유지. 실제 Apple SDK 및 스택 측정 대기.


## 2026-12-05 — v1.1.102 QA-39 (TL-001, EDIT-002, HOME-001, UX-012)
- EditorTimelineZoomPreference는 UserDefaults 프로젝트 UUID key로 저장하고 EditorView State 초기화에서 복원한다. VideoSpeedCursorMapping은 메인 리플/PIP 비리플/속도 곡선 구간 시간 매핑을 공통화한다.
- ProjectThumbnailRequest는 시각 값 SHA256·캔버스/파일을 기준으로 요청 및 캐시를 분리한다. 240px AVAssetImageGenerator raw frame → 공유 mainFrameGeometry/FrameRenderPipeline.coverImage → CIContext 래스터. EditorResetRow/EditorResetLabel은 고정 패널 및 섹션 보조 컨트롤.


## 2026-12-05 — v1.1.103 QA-40 (HOME-001, PREVIEW-001, TEXT-001, UX-012)
- ProjectThumbnailRenderPolicy는 분리 시 작업 최대 768px, 캐시 240px. ProjectThumbnailRasterizer actor / AutomaticCutoutRenderer.Outcome은 고품질+기존 재생 분석 fallback 및 실패 비캐시/카드 재시도를 분리, 실제 첫 프레임/일반 미리보기 성능 유지.
- BuiltInTextStyle 모델은 25개 안정 ID와 실제 TextDesign/색/서식, UI 샘플·저장/출력 공통. ProjectFont 전체 설치 시스템/추천 후보/사용자 파일 ID 유지. EditorCanvasViewport는 CanvasOverlay 렌더/터치 경계만 제한, SharedTextTool의 입력 라우팅 ID와 표시 문구 분리.

## v1.1.106 — 광고 계층 (QA-43)
- `FrameAds.swift`가 모드/단위 ID, UMP, SDK 로딩, 화면 연결, 단일 전면 광고 선로드, UIKit 광고 뷰 및 크기를 격리한다. 홈/일반 편집은 독립 광고 컨테이너, `ExportSheet`의 결과 UUID와 전달 성공으로 전면 광고를 최대 1회 소비한다. 편집·렌더 엔진/프로젝트 모델/원본 파일 불변.
- SDK는 iOS 링크, Catalyst는 조건부 제외. [AdMob 사양](ios/ADMOB.md). 출시 서명 및 Apple SDK 빌드/기기 검증 별도.
