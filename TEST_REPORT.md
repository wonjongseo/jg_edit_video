# 테스트 보고서

## 2026-12-27 — 원본 영상 삭제 및 분할 미리보기 검증 상태

- Apple 및 Android 모델 회귀 테스트 추가, Apple iPhone/iPad 테스트 및 Mac Catalyst 빌드 CI 대상 연결.
- 현재 변경 코드와 테스트를 저장소에 반영한 상태. 전체 SDK 빌드, 자동 회귀 실행 결과, 사진첩 실제 삭제 및 실기기 영상 프리뷰는 미확인. 실행하지 않은 테스트를 통과로 기록하지 않는다.
- Android 레거시 영상의 원본 식별 불가/권한 거부 등은 삭제하지 않는 안전 정책으로 처리한다.

## 2026-12-27 — 통합 백업 회귀 검사

2026-12-27 통합 검증: 7726a2d Android 컴파일·단위 테스트, 7개 언어 및 GPU 정적 검사 통과. Apple 정적 검사 51982688922에서 DATA-002 파일 선택기의 이전 [.frameProject] 단독 조건이 실패. 새 [.frameProject, .zip] 조건, 기존 복원 경로·ZIP 검증 라우팅 및 ZIP/ZIP64 테스트 존재를 함께 검사하도록 수정. 파일 선택기와 실제 복원 구현은 변경하지 않음. 통합 AAB/에뮬레이터 및 수정 후 Apple CI, 실기기 검증은 미확정.


## 2026-12-27 — Android PIP 배치 키프레임 (ANDROID-PARITY-18, QA-15/QA-17)

- 기준 main 5577f28. 사용자 지정 로컬 android/IOS_PARITY_CHECKLIST.md 원문은 원격 main에서 404, Project/Library에서도 미확인. 저장소의 RELEASE_PARITY_LEDGER.md P1-14 기준으로 진행하며 사용자 로컬 파일은 덮어쓰거나 새로 생성하지 않는다. 클라우드 동기화만 제외.
- PIP 자유 배치 X/Y/균일 크기/불투명도를 독립 원본 시간 키로 편집. 공통 재생바 마름모 추가/삭제 및 상세 진입, 속성별 키·자동 키·곡선·키 탐색, 실제 합성 미리보기, 확인 1회/취소 불변. 기존 키가 있는 속성의 일반 조절은 현재 시각 키를 수정; 없는 채널은 기존 정적 속성 수정. 잠금/숨김 및 고정 레이아웃에서는 키 편집 제한, 고정 레이아웃 동안 자유 배치 키 보존. 원본/기존 내부 클립 변형과 구분.
- 배속/트림/분할/복제 및 Undo에서 원본 시간 키 유지. 선택 시간 범위만 표시. JSON/백업/복원에 선택형 placementKeys 저장, 기존 데이터 기본 빈 배열. 공통 Media3 compositor에서 좌표·크기·불투명도 평가, 기존 내부 모션과 곱셈 유지.
- QA 추가: 2배속·트림된 PIP의 키 시간 및 독립 채널/분할, 실제 red PIP/blue 배경 MP4 100/900ms 색상 비교, 그룹 저장/백업 복원. 최신 main 5577f28 Android compile/JVM/AAB 및 emulator GPU/MP4 통과(51958434324). 새 PIP 변경의 CI/실기기 및 Apple 비교는 미확정; Apple 앱 소스 불변.
- 남은 PIP 차이: 독립 축/회전/앵커의 배치 키, 직접 조작/피사체 추적, 고급 마스크/블렌딩, 고정 레이아웃 키 UX, Apple와 실제 화면/출력 비교. READY 변경 금지.


## 2026-12-26 — Android 번역 그룹 및 출시 차단 회귀 (ANDROID-PARITY-17)

- 기준 main bffc088. Android 클라우드 동기화만 사용자 제외. 나머지 기능/출력/UI/안정성 동등성 유지. Apple 앱 소스 변경 없음.
- 번역: 원문 유지/대체, 원문 ID·그룹 ID·언어·숨김·잠금 JSON, 원문 행별 별도 번역 행, 선택/전체 번역, 고정 적용 버튼, 원문과 결과 검토, 그룹 표시/숨김·잠금/해제·해제/삭제 및 전용 SRT. 재번역은 동일 원문 ID 및 시간·1:1 연결 검증 후 기존 ID/행/서식/키프레임 보존. 레거시 연결 추측 금지.
- ML Kit on-device 언어 감지 및 문맥 번역, 동일 행/언어/연속 구간 최대 6개·3600 UTF-8 바이트, 마커 순서·유일성/개행·빈 줄 검증 및 개별 번역 fallback, 모델 다운로드/취소/실패 처리, 프로젝트별 언어·문맥 설정. 7개 언어 문자열. Apple 번역 엔진과 문장 결과 동일성 및 실제 모델 동작은 미검증.
- 전환: 기존 MP4 길이 오류 이후 wipe 실제 색상 실패(51955016850, 51955484710). Media3 1.11.1 합성 offset 기준으로 전환 창 이동, 전환/PIP 마스크 RGB의 알파 이중 곱 방지. 950/1050ms 경계 양쪽 실제 RGB 단언 유지. 원인 수정 후 최신 에뮬레이터 결과 미확정.
- 재생: EOS 재시작 분기 우선, 이전 그래프 콜백 세대 차단, PlayerView 키 분리; 일반 텍스트 미리보기 탭은 선택만, 튜토리얼 예외. 기존 재생 실패의 최신 재현 여부 미확정.
- 증거: ea2b4ef Android compile/JVM/AAB 성공(51955484710), runtime wipe 실패; 1717944 compile/JVM/AAB 성공(51956145890), runtime 진행 중. 7f19114 그룹/문맥 JVM 테스트 추가, Apple 정적 검사 성공(51956768860), Apple SDK skipped; Android 최신 통합 CI 51956768825 결과 미확정. QA 시트 10개 항목 수정 및 readback 완료; 상태 미검증 보존.
- 출시 보류: 실제 Android/Apple 비교, 최종 런타임 및 실제 모델 검증, 고급 마스크/추적, AI 음성 분리/일반 객체 분리, 광학 흐름/고급 손떨림, HDR/CFR, 복합/멀티캠, 도구 UI 등 ledger 잔여. READY 표시 및 테스트 기준 완화 금지.


## 2026-12-26 — 전환 및 PIP 편집 동등성 (ANDROID-PARITY-16)

ANDROID-PARITY-16 (2026-12-26, main 183b665): 클라우드 동기화만 사용자 제외. Apple TransitionCatalog 48개 ID/이름/설명/카테고리(7개 언어), GPU 전환(공통 preview/export), 경계 전/후 시간 및 인접 ID 바인딩, 겹침 비례 축소, 개별/전체 적용, 검색/즐겨찾기/최근, 타임라인 실제 경계와 작은 간격 그룹 메뉴. 기존 black 데이터 및 one-sided dissolve 호환. 반대편 소스는 양쪽 가용 시간 이하로 제한; Apple의 경계 프레임 샘플링·Core Image 픽셀 정확도/카드 실제 애니메이션/탐색 상태·실기기 차이 남음. PIP: 분할/복제/사진 시간/배속/회전/크롭/크기·독립 축/위치/불투명도/애니메이션/마스크/필터/크로마/인물 제거 상세, 소스/레이아웃/관리 분리, 레이아웃 프리셋 및 20~80% 분할 비율 초안, 단일 확정, 합성 프리뷰, PIP 음량 실제 원본 오디오 믹스(구형 및 신규 기본 무음, 활성 시 원본 유지), 원/사각 투명 마스크. PIP 고급 블렌딩/피사체 추적/고급 마스크/키프레임·사용자 도구 순서 등 남음. PIP 원본 오디오 동시 총 입력 상한 8, 기존 미디어 보호. 180ms 초안 디바운스, 사진 생성 길이를 표시 소스 범위로 명시, 출력 검증 허용치 완화 없음. 
검증: main 183b665 Android build/JVM/AAB 성공(51952329006), emulator 캔버스 적용 버튼 2개 매치 실패 1/21. 수정 후 1f2398a(51953379022) 빌드/JVM/AAB·Apple 정적 성공, 에뮬레이터 캔버스 및 GPU 검사는 통과했으나 새 wipe MP4 포함 복합 출력 테스트 1건 실패(출력 치수/FPS/길이 불일치 중 어떤 값인지는 기존 로그 없음). d7af0b2 사진 표시 길이·진단 보강, 최신 런타임 미확정. 560613c 문자열 정적 실패(PIP 하드코딩) 현 커밋 리소스 전환. 실제 기기/SDK 및 전체 기능 동등성 미검증.


## 2026-12-26 — Android 캔버스 배경 (ANDROID-PARITY-15)

ANDROID-PARITY-15 캔버스 추가: iOS의 24 단색·12 그라데이션·6 패턴 및 사용자 HEX/각도, 강도 조절 블러, 배경 이미지, 현재 클립/모든 클립 적용, 초기화·취소·단일 Undo. 프로젝트 JSON 및 ZIP 배경 이미지 포함, 임시 이미지 취소 정리, 미리보기/출력 공통 GPU 효과. 기존 검정 배경은 기존 Presentation 경로 유지. 블러는 25탭 샘플 기반(Apple Core Image와 픽셀 동일성 미검증); 이미지 텍스처는 출력/기기 GPU 제한 및 4096px 상한 내 디코딩, HDR 합성 미지원(기존 정책). 각도·강도는 슬라이더 조작 완료 후 그래프 갱신. 5종 GPU 픽셀·이미지 배경 백업/복원·MP4 검사 추가; 최신 CI 및 실기기 미검증.


## 2026-12-26 — Android 상세 기능 동등성 (ANDROID-PARITY-15)

ANDROID-PARITY-15 (2026-12-26): 사진 표시 시간 입력(메인/PIP, 0.1~3600초, PIP는 남은 프로젝트 시간 이하), 원본 비변경·메인 후속 비잠금 레이어 이동/Undo, 텍스트 배경 그라데이션/테두리 모델·JSON·공통 미리보기/출력, 번역 언어 기억·대상 선택·잠금/숨김 제외·30개 초과 전체 결과 편집(LazyColumn), 새 설치 메인 클립 탭 기본 선택만(기존 설정 보존). 음성 더킹: 녹음/음성 생성 자동 분류, 가져온 오디오 수동 음성 지정, 음량 패널에서 활성화, 음성 동안 25%, 시작 0.2초/종료 0.3초 램프, 공통 PCM 믹서 및 JSON 저장. 음성/더킹 지정된 독립 오디오는 재연결 전 설정 해제 필요. 7개 언어. 기존 클라우드 제외 유지. 사진·더킹 JVM 테스트 및 배경 픽셀/저장 instrumentation 추가. 최초 사진/번역 커밋 8f043da Android 컴파일 및 JVM 성공; Apple 정적 검사 두 건이 이전 도구 순서 및 스크롤 방식 고정값 때문에 실패하여 새로운 계약으로 수정. 최신 통합 CI/실기기 검증 미완료. 48종 전환, 캔버스 배경, PIP 고급 도구, 번역 그룹/재번역, AI 음성 분리/일반 물체/Optical Flow·HDR·튜토리얼 동등성은 아직 미완료.


## 2026-12-26 — Android 성능 최적화 (PERFORMANCE-14)

사용자 확정(2026-12-26): Android 프로젝트 클라우드 동기화는 필수 구현 및 출시 동등성 판정 대상에서 제외한다. Android 로컬 자동 저장, ZIP 백업/복원, 원본 데이터 안전성 및 Apple(iOS/iPadOS/Mac Catalyst) iCloud 동기화는 기존 사양대로 유지한다. 명시적 새 요청 없이는 Android 클라우드 동기화를 구현하지 않는다.

Android PERFORMANCE-14: visible filmstrip cells share a decoder batch (existing 2-decoder gate/cache retained); cached sorted text keys with binary lookup; export overlay boundary sweep preserves layer order and seek behavior; no text layout for images/drawings; fixed-volume PCM fast path and precomputed gate coefficients; reuse preview clip index and waveform peak. No resolution/FPS reduction or export quality policy change. Added 3 JVM regression tests; CI and real-device profiling not yet verified.


## 2026-12-26 — Android export validation (EXPORT-VALIDATION-13)

Android EXPORT-VALIDATION-13 (2026-12-26): finalized MP4 container duration is required for export success; bounded duration tolerance, FPS ceiling validation, overflow-safe free-space check, per-export callback identity and localized HDR rejection reasons (7 locales). Added 3 JVM regression cases. Apple app source unchanged; exact CFR, full HDR composition, process-death resume and real-device parity remain unresolved. New CI not yet verified.


## 2026-12-26 — Android canvas preview runtime (CANVAS-RUNTIME-12)

- 통합 선행 브랜치 9983b0e의 Android CI 51944641174: 빌드/JVM/AAB 및 7언어 검사 성공, 에뮬레이터 `canvasRatioDraftPreviewAppliesOnlyOnConfirmation` 1건 실패(Preview error), Apple CI 51944641100 성공. 이번 변경은 공통 그래프/표면 준비 경로를 수정하고 회귀 테스트 및 상세 원인 로그를 추가한 것임. 새 커밋 CI 및 물리기기 검증은 아직 미확정. 실패의 정확한 Media3 하위 원인은 기존 로그에서 확인되지 않음.


## 2026-12-26 — Integrated Android regression (INTEGRATION-11)

- main b2bf48d and integration 0c2bd5f Android CI both completed successfully; 18 emulator tests passed on integration (51943675666), Android debug/JVM/AAB verified, 1304 keys in seven locales and Apple static passed (51943675654). New canvas/service regression cases authored after this verified commit; final head not verified at time of recording. No physical phone/tablet or Apple device execution here. Full parity ledger still unresolved; no claim of complete release readiness.

## 2026-12-26 — Android preview playback regression (PLAYBACK-10)

- 기준 main 64d940a Android CI 51940399984: android 및 android-runtime 성공. 기존 자동화가 메인 재생만 다뤄 상세 모드에서 위치 초기화하는 문제를 검출하지 못함. 신규 실제 터치/필터/오디오 테스트 추가. 중간 커밋 587ae1c에서 testTag import 누락으로 컴파일 실패, 0bce9de에서 수정. 기존 Apple 공유 정적 검사 단일 편집기 호스트 계약 불일치도 수정. 최신 커밋의 CI와 실제 기기 결과 미확정.

## 2026-12-26 — Android localization audit (L10N-09)

- Base main d080f09 Android CI failed for missing filter sample helpers and resources; Apple source-contract failures after editor host refactor. Added helpers and resource references; updated contract checks. Intermediate localization build 7b63320 failed due to ProjectRepository constructor context scope, fixed in a40f3d3. 301 resource keys authored in seven locales. New static and instrumented tests added; final CI, all actual screens and complete indirect catalog verification not yet confirmed. No Apple app source change.

## 2026-12-25 — P0–P2 release parity audit (RELEASE-PARITY-06)

기준 main 9770603: Android debug/JUnit, 15개 에뮬레이터 테스트, unsigned AAB/600개 공유 오디오 및 네이티브 ELF 정렬 검사 통과 (run 51793111096). Apple static 통과, SDK별 작업 일부 진행 중. 이번 새 브랜치의 28행 ledger 구조 및 7언어 49키 일치를 원격 소스 조회로 검사 통과. 신규 JUnit/계측 테스트 실행 및 Android SDK/기기 검증은 미완료. ledger PENDING 6, PARTIAL 18, OPEN 4; 완전 동등 판정 금지. Apple 앱 소스 변경 없음. 이전 main 통과 결과를 새 브랜치 검증 결과로 기록하지 않음.

## 2026-12-25 — Android 고급 편집 동등성 (ADVANCED-PARITY-05)

기준 main 41e94ec. 이전 EDITOR-PARITY-04 Android/Apple CI 통과. 이번 브랜치 Apple 앱(iOS/iPadOS/Mac Catalyst) 소스 유지. 이번 브랜치 중간 빌드에서 track label fallback Unit? 타입 오류, 미작성 문자열 리소스 등 컴파일 오류 확인. Unit 명시 및 해당 리소스 추가. 최신 전체 코드의 Android CI/계측 및 Apple 정적 회귀는 대기 중이며 실제 Android SDK/물리기기 실행 불가. 신규 모델 테스트 5개 작성했으나 최종 실행 미확인. 배경 제거 SDK 통합, GPU 알파, 프레임 혼합 A/V, 장시간 성능, Apple 세부 동등성 등 실기기 결과 미확정. main 병합 보류.

## 2026-12-25 — Android 전체 편집 기능 대조 및 회귀 복구 (EDITOR-PARITY-04)

- 기준 main 9def38b Android 빌드·JUnit 성공; runtime 14개 중 2개 실패(종료 후 재시작 cursor=3.0, tapSelectsWithoutSeekingAndSwipeSeeksWithoutReorder). 수정 브랜치 중간 CI(7a7ec63)는 abs/import 및 리소스 미작성 때문에 compile 실패; 이후 qualified math/7언어 리소스 추가. 34fab7a Apple 정적 회귀 성공, Android 대기. 최종 브랜치의 최신 Android 빌드·JUnit/계측, Apple 정적 회귀와 실기기 비교 결과는 미확정. 신규 모델 5개 및 실제 트림 테스트 작성; 실행 결과를 합격으로 기록하지 않음. main 병합 보류.

## 2026-12-25 — Android 편집기 제어 UI Apple 비교 (EDITOR-CONTROLS-03)

- 기준 main 5b42dca Android 빌드·단위 테스트 성공, Android 런타임 실패 1건(종료 후 재생 cursor=3.0). 새 브랜치 중간 정적 회귀에서 도구 순서 및 튜토리얼 버튼 폭 관련 기대값 불일치 확인 후 실제 새 사양과 검사 갱신. 최신 Gradle/CI/실기기 회귀 결과 미확정. TimelineClipEditingTest 3개 작성(반 프레임, 트림 원본 시간, 줌 맞춤), 실행 결과 미확정. Apple 앱 코드 변경 없음, Apple 기기 검증 미실행. main 병합 보류.

## 2026-12-25 — Android 타임라인·텍스트·오디오 Apple 비교 (EDITOR-PARITY-02)

- 중간 커밋 cd6a50a Android 빌드/단위 테스트 작업 성공, Android 에뮬레이터 14개 중 13개 성공·1개 실패(`AndroidEditorPlaybackTest.playPauseFrameStepCrossClipEndAndReplay`, 종료 후 재시작 커서 3.0). 08febb3 Apple 정적/현지화 회귀 workflow 성공. 이후 마름모 탭 탐색, 원본 오디오 배지·투영 모델/테스트 추가되어 최신 커밋 CI 결과는 미확정이다. 실기기 및 전체 화면의 픽셀/동작 동등성 미검증. main 병합 보류.

## 2026-12-25 — Android 타임라인 썸네일 동등성 (TIMELINE-THUMB-ANDROID)

- Android: 동일 Git blob의 순수 Kotlin 격자를 kotlinc/JVM 로컬 하네스로 컴파일하여 4개 시나리오(스크롤 표본 고정, 경계/클리핑, 짧고 긴 원본/비정상 입력, 확대와 dp 밀도) 통과. 저장소 JUnit 4개 작성. 전체 Gradle/Compose/Media3 빌드, JUnit runner 및 실기기 비교/프레임 디코드/성능 회귀 미실행. Apple 소스 변경 없음, Apple SDK 및 기기 회귀 미실행.

## 2026-12-25 — 신규 프로젝트 뒤로가기 (HOME-NAV-01)

- Apple: HomeView의 신규 생성 직접 표시 경로 및 템플릿/미디어 화면의 상위 toolbar 숨김 구조를 정적 검토하고, 콘텐츠 내 헤더로 뒤로가기 및 기존 파일 메뉴를 연결했다. 기존 편집기 모달의 toolbar는 유지한다. 실제 버튼 노출·Escape·프로젝트 생성 회귀, Xcode 빌드/XCTest는 미실행.
- Android: MainActivity의 OpenMultipleDocuments 빈 URI 가드와 비율 템플릿 닫기 코드 정적 확인. 코드 변경 없음. Android 빌드/실기기 시스템 뒤로가기 검증 미실행.

## 2026-12-21 — Android 통합 출시 준비

- 이전 1117faf Android CI: APK/단위 테스트, 실제 에뮬레이터 계측 테스트(121 GPU 효과, 음원 600개, 저장·복원, MP4) 모두 성공. 통합 브랜치의 추가 SRT/저장 안전성 테스트는 결과 확인 전. 물리 기기 및 전체 iOS 기능 동등성 미확인.


## 2026-12-21 — Android 실제 실행 검증 추가

- main c7babf3 공통 정적 회귀 검사 통과 확인. Android 이전 병합 b8becb6의 APK/단위 테스트 성공 확인.
- 새 emulator CI: 실제 GLES2 렌더 경로 121종(뷰파인더는 Canvas HUD 포함)의 구간 외 무변형/구간 내 변화, 앱 패키지 음원 600종 열기, 설정 및 Undo 저장 왕복, MP4 320×320 내보내기와 반전 효과 픽셀 비교. 에뮬레이터 및 실제 기기 결과는 구별하며 iOS와 전체 기능·픽셀 동일 검증을 대신하지 않는다. 신규 계측 테스트 결과는 아직 미확인.


## 2026-12-21 — Android iOS 동등성 2차

- 2차 중간 CI 97cbf24(112 GLSL 컴파일 및 Android APK/단위 테스트), 81aad62(Android 및 Apple 회귀) 성공 확인. 이후 캔버스 비율/맞춤·채우기 및 프록시 비율 보완. 최종 CI/실기기 결과는 별도 확인하며 완전 동등성 및 출시에 대한 검증 완료가 아니다.


## 2026-12-20 — Android 동등성 1차

- Android 동등성 1차(93cdfda): 모델 테스트 4개 등록 및 Android 전용 CI APK 조립/단위 테스트 추가. 실제 CI 및 기기 검증 전. 121개 전체 효과 및 고급 기능 미완료, 실기기 출력 미확인.


## 2026-12-20 — 캠코더 VHS 영상 효과

- 기준 main 0940ebb, 작업 브랜치 feat/camcorder-vhs-effect. 정적 계약, 카탈로그 121종, 7개 언어, 기존 효과 ID/기본 스택 유지, 새 설정 JSON 왕복/분할/병합 및 픽셀 비교 XCTest 추가. GitHub Actions 실제 완료 결과, 기기 화면/성능/출력 실측 및 별도 Google Sheets 갱신은 미확인.

## 2026-12-20 — 모자이크 상태 및 검토 UI 개선

- 기준 main `9c6b805`, 작업 `fix/mosaic-workspace-status-ux`. 원격 소스 앵커 및 7개 언어 키/상태 정책/기존 확인·저장/분석 함수 보존 검사, 16개 상태 조합 XCTest 및 기존 런타임 회귀/정적 검사 등록. Apple SDK·실기기·시각 검증 및 QA 시트 반영 여부는 별도 확인. Android 변경 없음.

## 2026-12-20 — Apple CI 런타임 회귀 대응

- 기준 main `c497a17`, 작업 `fix/apple-ci-runtime-regressions`. 기존 run 49975210300 실패 5건: 모자이크 카드 329pt(상한 300), 화면 이탈 확인 및 자동 적용 3개 단언, 오디오 전용 합성 1.5초(기대 3초) Full/Lite 공통, Mac Lite 번들 ID 검사. 수정 및 기존 테스트 보존, 무음 길이·경계 근거 추가 단언. 원격 소스 확인만 수행; 신규 Apple SDK/전체 CI/실기기 통과 미확인. 모자이크 실제 추적 및 AVFoundation 무음 길이 재검증이 필요하며 통과 전 출시·main 병합 보류. Android 변경 없음.

## 2026-12-15 — 공통 미디어 카탈로그 UX (QA-10/QA-12/QA-14/QA-17b)

- 기준 main `b5daaef`, 작업 `feat/unified-media-catalog-ux`. 원격 소스 계약 26/26 확인, 기존 진입/적용/취소·필터/효과 선택 및 추가·스티커·음원 재생/삽입·오디오 6개 시작 메뉴 등 핵심 19개 함수 원문 동일 확인. AppString/manifest/7개 언어 각각 3267개 키 일치(중복/누락/추가 0); 번역 품질과 화면 배치 SDK 검증 별도. 실제 6개 카탈로그 마운트 및 확대/복원·원본/이력 불변 XCTest, 기존 탐색/필터/효과/스티커/오디오 회귀 테스트 iPhone/iPad 최적화 CI 등록; Mac Catalyst 빌드와 스티커 테스트 조건 등록. Google Sheets `09 스티커·GIF` F2:I2, `10 오디오·음악` F2:I2, `11 효과·필터·색상` F2:I4, `33 Mac 전용 편집` F2:I2/F5:I5 갱신·재조회(WRAP/검증 규칙 유지, 시각 렌더 미검증). 앞선 CI 49508710049는 기존 HDR/홈 진단 로그 다국어 검사 실패로 정적 회귀 전체 실행 미완료. 기존 모자이크/오디오 합성/Mac 빌드 결함도 이번 범위 밖. 실제 SDK/실기기 화면, 스크롤/크래시/성능의 최종 통과 미확인.

## 2026-12-15 — 필터 조정 진입 크래시 및 회귀 검증

- 기준 main `db26df6`; `fix/color-adjustment-runtime-crash`의 원격 소스 계약 43개 토큰/테스트 등록 확인, 기존 진입·완료·빠른 미리보기·비교·필터·프리셋 함수 7개 원문 동일성 확인. 동일 ColorAdjustmentSafety Swift 수치 함수 Linux 실행 6/6 통과(NaN/±Inf/범위/정상값), SwiftUI SDK 실행과는 구분. 실제 편집기 필터 탭 반복 마운트·밝기 변경/적용/취소·원본/이력 및 값 범위 XCTest 추가, 기존 색보정 모델/렌더링/LUT 테스트 5개와 함께 iPhone/iPad 최적화 CI 등록 및 브랜치 실행 조건 추가. Mac Catalyst 빌드 조건 포함. Google Sheets `11 효과·필터·색상` F2:I2/F4:I6 및 `23 HDR·전문 색상` F2:I3 갱신·재조회(검증 규칙/WRAP 유지, 시각 렌더 미검증). 기준 main CI run 49474877492 실패: 다국어 후보(HDR/홈 진단 로그), 모자이크 화면 크기/추적 exit/reentry, 원본 오디오 합성 길이, Mac Development Lite 빌드. 별도 기존 결함이며 이번 변경으로 통과했다고 보고하지 않는다. 신규 CI 결과 및 실제 기기 크래시 스택/재현 미확인; 원인 확정 및 상용 완료 선언 보류.

## 2026-12-15 — 홈 새 프로젝트 버튼 무반응 후속 대응

- 기준 main `a795588`; 이전 수정 후 사용자 기기 무반응 재보고. 홈 목록 독립 버튼, 시스템 생성 시트 제거, 직접 표시, 차단 안내 및 진단 로그를 작업 브랜치에 반영. 기존 3개 프로젝트 길이 메타데이터 fixture를 사용한 실제 HomeView 생성 화면 마운트 XCTest 추가(iPhone/iPad CI에 등록). 시작 핸들러를 테스트에서 호출하며 실제 물리 터치는 재현하지 않음. Google Sheets 홈 F3:I3 및 미디어 F5:I5 갱신·재조회(검증 규칙/WRAP 확인, 시각 렌더 미검증). 사용자 실제 파일·기기·SDK 실행 및 최종 원인 확정 미검증. Android 변경 없음.

## 2026-12-15 — 홈 신규 프로젝트 생성·가져오기 안정화

- 기준 main `d6fd596`; 원격 소스 조건 29개 확인, 신규 정적 스크립트 추가. 3개 프로젝트 길이 메타데이터 fixture와 4번째 생성·인덱스 실패 후 재시도·기존 파일 보존, 공간 오류 번역 XCTest 2개 CI 등록. 실제 14:42 파일 및 사용자 기기의 재현/원인 확정은 미검증. Google Sheets 홈 F3:I3, 미디어 F5:I5/F7:I7, 광고 F2:I2 갱신 및 검증 규칙·WRAP 재조회; 시각 렌더 미검증. Apple SDK/전체 CI 미완료; Android 변경 없음.

## 2026-12-15 — Apple 내보내기 실제 미리보기 및 설정 행 (EXPORT-001, QA-23j)

- 기준 main `b46a2c0`, 작업 `feat/apple-export-preview-layout`. 원격 소스 조건 64개 검사 통과, AppString 참조 77개 선언 확인 및 render/cancel/save/ad gate 함수 원문 동일성 확인. QA-23i/23j 정적 스크립트와 QA-92 실행 계약 갱신, 실제 영상 합성 미리보기 준비/취소/재준비·원본 불변 XCTest 및 최적화 iPhone/iPad CI 2개 등록. Google Sheets `25 내보내기·저장` F2:I2/F5:I5/F6:I6 갱신·재조회(검증 규칙과 WRAP 유지, 시각 렌더 미검증). 현재 전체 CI 및 SDK/실기기 재생/출력/색상/성능 검증 완료 전. 기존 main 다국어·모자이크·오디오 합성 관련 CI 실패는 별도 범위이며 이 작업에서 수정하지 않음. Android 변경 없음.

## 2026-12-15 — Apple 내보내기 작업 공간 개선 (EXPORT-001, QA-23i)

- 기준 main `17c5208`; 별도 `feat/apple-export-workspace-ux` 작업. 원격 소스 계약 37개 조건 및 render/cancel/save/ad gate 함수 원문 동일성, 신규 AppString 참조 0개 확인. `ios/scripts/verify_export_workspace_ux.py` 추가(전체 정적 회귀 자동 발견). Google Sheets `25 내보내기·저장` F2:I2/F3:I3/F5:I5/F7:I7 갱신 및 읽기 검증, 이전 미검증·선택 규칙 및 WRAP 유지; 시각 렌더 미확인. Python 전체 회귀, Apple SDK 빌드 및 실제 출력/취소/권한·광고·레이아웃/썸네일 성능은 아직 미검증. Android 변경 없음.

## 2026-12-14 — 음성·오디오 키프레임 상세 진입 안정화 (Apple, QA-70 후속)

- 기준 main `46bb1e9`(스티커 스크롤 변경 포함). 사용자 음성 키 편집 진입 크래시 보고(스택 로그 없음). 코드에서 QA-70과 유사한 깊은 오디오 SwiftUI 제네릭 조립 경로 확인, 독립 비인라인 렌더 경계 적용. 원격 소스 조건 43개 JS 검사 통과, Python 정적 계약 스크립트 및 실제 음성(키 없음/있음)·음악·효과음 6회 마운트 XCTest 추가, 최적화 iPhone/iPad SDK CI 등록. XCTest는 원본 오디오/영상, 키/프로젝트/Undo 및 Redo 이력 불변을 확인하도록 구성했으나 실제 실행 결과 미확인. Google Sheets 10 오디오·음악 F7:I7 및 15 키프레임·모션 F2:I2 갱신·읽기 검증, 기존 상태/유효성 규칙 및 WRAP 유지(시각 렌더 미검증). 전체 정적 CI, Apple SDK, 실기기 및 사용자 크래시 원인 확정은 별도. Android 변경 없음.

## 2026-12-14 — 스티커 카탈로그 스크롤 및 폭 안정화 (Apple, STICKER-001/002, QA-09/10)

- 기준 main `72c4f67` (오디오 음성 생성/기존 오디오 스크롤/스티커 가독성 포함). 원격 소스 조건 21개와 셀 폭 산식 8,928개 조합을 JS로 검사해 통과. `verify_sticker_catalog_scroll.py` 정적 회귀 추가(전체 정적 검사에서 자동 발견), 기존 스티커 포스터 계약은 동일 최대 크기 및 폭 제한 검증으로 갱신. Google Sheets 09 스티커·GIF F2:I2 갱신 및 읽기 검증(기존 검증값/WRAP/선택 규칙 유지); 화면 렌더 검증은 미실행. Python 회귀 전체/Apple SDK/실제 터치·관성·휠·회전/창 조절 미실행. Android 변경 없음.

## 2026-12-14 — 오디오 음성 생성 및 받아쓰기 (Apple)

- 기준 main `b9c5db2`, 최신 main `d78cccc` 오디오 목록 스크롤/행 조작 개선과 병합. 오디오 6개 경로/추출 통합, 공유 TTS 속도와 음성 인식 입력, 독립 오디오 추가/수명주기 소스 조건 검사. 정적 계약 및 XCTest/Simulator·Catalyst CI 등록. 전체 CI/Xcode/실제 마이크·음성 파일·시각 UI는 커넥터에서 미실행. Android 변경 없음.

## 2026-12-14 — 오디오 카탈로그 조작 및 높이 변경 (Apple, QA-12/QA-09)

- 기준 main `b9c5db2` (스티커 가독성 선행 변경 포함). 오디오 카탈로그 하단 중복 영역 제거, UIKit 실제 세로 좌표 기억 및 리사이즈와 사용자 스크롤 분리, 재생 중 불필요한 반복 상태 갱신 제거. 기존 오디오 헤더 검사에 행 조작·스크롤 복원 계약 추가. 원격 소스 28개 조건 및 Actions #49254165057 오디오 카탈로그 정적 검사 통과. 전체 정적 검사는 기존 QA-34의 터치 스크럽 4개를 전체 경로 수로 계산해 실패(Mac 휠 스크럽 1개 추가). 기존 터치 4개와 Mac 휠 1개를 분리 검증하도록 수정; 전체 CI 재검증, Xcode SDK 및 실기기 스크롤 좌표·오디오 재생 검증 별도. Android 변경 없음.

## 2026-12-14 — 내장 스티커 글자 가독성 (Apple)

- 기준 main `2397b50`. Full 225종/Lite 10종 및 ID·제목·모션 유지, 텍스트 원본 33종 영역 범위와 렌더 소스 계약 점검. 정적 테스트 및 Full/Lite Apple SDK 렌더 회귀 등록(64/192px 글자 포함 vs 제외, 미리보기/직접 렌더 비교, 사용자 색 대비). 커넥터에서 전체 CI/Xcode/실기기 실행 미수행. 실제 글자 모양·내보내기 화면 및 성능은 별도 확인 필요.

## 2026-12-14 — 오디오 추가 화면 UI (Apple)

- 기준 main `9a6a0ca`. 오디오 전용 헤더/하단 패널 수정; 소스 조건 검사(대칭 영역, 위치 문구 제거, 파형 행 제거, 58pt, 추가/정지·실제 삽입 위치 및 상세 파형 유지) 통과. 정적 회귀 스크립트 추가; 전체 CI, Apple SDK 빌드 및 실기기 화면 검증은 커넥터에서 미실행. Android 변경 없음.

- QA-MAC Actions #49223711677: QA-61 통과, QA-38의 순차 AnyView 구성 계약 실패 확인. 기존 makeEditorContent 순서를 원복하고 Mac 메뉴/시트만 독립 비인라인 경계로 분리. 전체 정적 및 SDK 결과는 재실행 확인 필요.

- QA-MAC CI 후속: 최초 Actions #49222990545의 기존 튜토리얼 KeyPress 개수 검사 및 두 번째 #49223457321의 기존 커서 추종 개수 검사 실패를 각각 확인. 모바일 기존 2개 키 핸들러/1개 재생 추종 검사 유지, Mac 전용 추가 핸들러 및 역재생 종료 분기를 별도 검사하도록 보강. 7개 언어 3,260개 키와 한국어 직접 표시 누락 0개는 두 번째 CI에서 통과. 최신 CI 재실행 결과 및 Mac SDK 빌드는 별도 확인.

## 2026-12-14 — QA-MAC-01~08 Mac 출시 준비

- 기준 main `9a6a0ca`. 기존 Mac 브랜치가 main의 조상임에도 최신 코드에 누락된 화면/키 처리 확인. 과거 파일 전체 복원 대신 최신 공통 도구/미디어 라우팅 위에 필요한 부분만 재적용.
- 원격 파일 앵커, 변경 전후 텍스트 및 참조 구조 확인. 정적 계약 추가 및 Release/Development Lite Mac Catalyst 빌드 job 등록. 이 작업 환경은 Apple SDK/Xcode 및 Git 직접 연결이 없어 전체 정적 회귀, 실제 SDK, 서명 Archive, Finder·마우스·창, 장시간 재생/정지/출력 실측은 미수행.
- 씬 포커스 메뉴바 및 스크롤 전용 경로, 역재생 종료 상태 및 그룹 길이 1회 계산 보강. 실제 동작 미검증. 합성 역재생 fallback 및 모든 상세 패널의 데스크톱 최적화는 완료 판정하지 않는다. Android/프로젝트 데이터 포맷 변경 없음.

## 2026-12-14 — HDR 미리보기 SDK 호환성

- 존재하지 않는 `CGColorSpace.usesExtendedRange` 멤버를 공개 Core Graphics 함수 `CGColorSpaceUsesExtendedRange(_:)`로 교체. HDR 색상 판정 및 톤 매핑 정책 유지. 정적 회귀 계약 추가; Xcode 재빌드는 미검증.

## 2026-12-14 — 미리보기 색상 일관성

- BT.709 미리보기 태그, HDR 공통 합성 및 직접 프레임 색 처리 보완. 혼합 방향 SDR 프레임의 일반/커스텀 합성·정지·스크럽 픽셀 비교, 선형 HDR 중간톤/하이라이트 XCTest와 정적 계약 추가. HDR 이미지 디코드 실패 시 SDR 복구 및 캐시 분리. 커넥터에서 Xcode 및 실기기 미실행. 실제 신고 영상의 HDR 여부/밝기, HLG/PQ/Dolby Vision, iOS 17 복구 경로 및 성능은 별도 검증 필요.

## 2026-12-14 — QA-61a 재생 커서/편집 대상

- 기준 main `1663761`. 재생 게시 tick과 실제 정지 경로에서 선택 ID를 동기화하고 메인 도구 진입 공통 대상 확정 및 병합/일반 라우팅을 추가. 기존 QA-61 정적 계약 갱신. 커넥터에서 Xcode/실기기/전체 CI 실행은 미수행; 실제 경계 탭, 미리보기/출력, 성능 검증 필요.

## 2026-12-10 — QA-43d 광고 없는 개발 스키마

- 기존 `FrameAdConfiguration.resolve`의 disabled 경로 재사용. 새 구성의 app/project/test 연결, 동일 Lite 설정, 환경 변수 불필요, 아카이브 제외, 기존 광고 모드 유지에 대한 정적 검사와 disabled+Lite 샘플 ID XCTest 추가. SDK 회귀에 새 스키마와 빌드 결과 Info.plist 검사를 추가. 커넥터 환경에서 실제 Xcode 빌드/실기기 실행 미수행; Actions 결과 및 수동 QA는 별도 확인 필요.

### Apple — sticker shadow / effect workspace validation
- Source changes and model regression test added; no Xcode build, XCTest, device playback, visual/export comparison or performance measurement performed in the connector environment. Existing static CI status must be checked for the resulting branch. No Android change.


## 2026-12-10 — 사진 정지 미리보기 화질 개선

- 기준 main `af641c8`. 원본 캐리어 직접 디코딩의 정밀 1280px 상한을 사진 유휴 경로에서 3840px로 높이고 최종 CI 래스터를 1920px로 제한. 별도 고화질 캐시 키, 250ms debounce 및 현재 항목/시각/세대/메모리 검사. 기존 720p 플레이어·스크럽·일반 정밀 렌더 유지. 커스텀 메인 사진 구간만 적용; 원본 사진 데이터 재가져오기 및 품질 메뉴는 별도. 정적 회귀와 렌더 해상도 XCTest 추가. 전체 CI·SDK·실제 화질 및 지연 실측 미확인.

## 2026-12-10 — 편집기 프로젝트명 수정 다이얼로그 (QA-02a)

- 기준 main `6ee6f01`. 사용자 보고: 수정 버튼을 누르면 다이얼로그가 즉시 닫힘. 기존 표시 앵커가 키보드/광고/반응형 작업 화면 재조립 대상인 것을 확인하여 상위 편집기 미디어 표시 단계의 독립 background 앵커로 이동. 기존 저장/Undo/현지화 유지. 정적 회귀 스크립트 추가; 실제 원인 재현 및 Apple SDK/실기기 검증과 전체 CI 결과는 미확인.

## 2026-12-10 — Mac 포인터 툴팁

- 기준 main `bb53b15`. 기존 Mac 전용 작업 가지의 일부 3분할/추가 단축키 코드가 현재 main에서 누락되어 있어 현존 키만 표시하며 해당 복구는 별도 작업. 공통 툴팁, 설정 및 7개 언어, 정적 계약 추가. 실제 Mac Catalyst 빌드 및 마우스 hover/클릭/스크롤/창 변경/언어 및 iPhone/iPad 회귀는 미검증.

## 2026-12-10 — QA-53 정적 회귀 실패 대응

- main `2f24499`, Actions #252: `verify_custom_editor_tool_order.py:45`의 drawing 기대 목록이 이전 UI에 머물러 실패. 현재 카탈로그의 순서 및 키프레임/더보기 라우팅을 소스에서 대조하고 기대값과 검증을 수정. Actions #257에서 QA-53 통과 확인(1,024개 참조 순서 케이스 포함). 이어 QA-42에서 메인 영상 음량 제거 전 기대값으로 실패하여 메인 영상 삭제·음량 제외 및 PIP 유지 계약을 수정했다. Actions #259에서 QA-42 통과 확인. 이어 QA-02a/38의 이전 STUDIO 홈 기대값을 승인된 QA-94 FRAME 홈 B안(검색, 그리드/리스트, 최근 카드, 안전 가드)에 맞춰 수정했다. Actions #263에서 QA-02a 및 QA-38/94 통과 확인. 이어 QA-59의 이전 레이어 앞뒤 이동 계약을 전용 순서 변경 화면, 프로젝트 revision 가드 및 원자적 저장 검증으로 갱신했다. 전체 Python 회귀 및 SDK 재실행 결과는 별도 확인; 통과로 기록하지 않는다. 기능 및 수동 검수 정의는 변경하지 않는다.

## 2026-12-10 — 그리기 색상·브러시·네온

- 기준 main `6a54b95`. 그리기 색상은 텍스트·스티커 공통 40색 팔레트/사용자 색/HEX/기본값 복원 사용. 도구 행 간격 4pt, 버튼 폭 54/64pt, 최소 44pt 조작 영역. 신규 브러시 압력 기반 다층 넓은 획, 신규 네온 12단 광륜 및 밝은 코어. 공통 실시간·미리보기·출력 렌더러 사용. 기존 저장 획은 이전 스타일, 새 획만 버전 2. 소스 확인, 래스터 픽셀/투명도/단일 탭/부분 재생/Codable XCTest 및 정적 계약 추가. Apple SDK 및 전체 회귀 미실행; 실제 그림, 성능 및 화면 검증 필요.

## 2026-12-10 — 스토어 자동 촬영 폐기

- 기준 main `c5920eb`. 자동 촬영 전용 커밋 `b8eaca7`의 앱 코드 변경만 역적용하고 4개 전용 파일 삭제. 일반 캡처·그리기 및 최신 편집 UI 변경 유지. 원격 소스 참조 검사 수행; 전체 정적 회귀 및 Apple SDK 미실행. 기존 자동 촬영 테스트 기록은 역사적 결과이며 현행 검수 대상에서 제외.

## 2026-12-10 — 그리기/캡처 UX 후속

- 소스 및 7개 언어 키 변경 확인. Apple SDK 빌드, 실제 저장 권한/스낵바 및 그려지는 효과 미리보기/출력 미검증. 전체 회귀 테스트 미실행.

## 2026-12-09 — QA-95 전체 적용 간격 및 Pan & Zoom 문구

- QA-95 후속: 전체 적용 공통 행 9개에 상하 각각 8pt 간격, 44pt 최소 조작 높이와 헤더 아래 위치 유지. Pan & Zoom 재생 버튼 문구는 기존 7개 언어의 미리보기/일시정지 사용(음원 미리 듣기 전용 문구 미사용). 프레임 이동 및 기존 재생 컨트롤은 제거 승인 전 유지. 기준 main `f31ef01`. 6개 파일 9개 적용 범위 행의 소스 교체 및 현지화 키 확인. 정적 회귀 계약 추가; 전체 회귀 및 Apple SDK/실제 화면 미검증.

## 2026-12-09 — 통합 후 CanvasOverlay 배율 참조 오류

- 기준 main `cccfe35`. Xcode에서 EditorMotion.swift의 `CanvasOverlay.artworkBaseScale` 멤버 미인식 2건 보고. 원격 코드에는 DrawingModels.swift 확장과 프로젝트 Sources 등록이 존재하므로 로컬 실패 원인 확정은 불가. 두 계산 속성을 CanvasOverlay 본체로 이동하고 기존 수식과 Codable 저장 형식 유지. 미리보기/선택 테두리/내보내기 호출부 유지, 기존 XCTest 보강 및 정적 계약 추가. 소스 확인만 수행; Apple SDK/전체 회귀 재실행 필요.

## 2026-12-09 — QA-95 편집 UX 정리

- 원격 main `e945ab5` 및 승인된 홈 B안 `51a3411` 기반. `fix/editor-ux-refinement`에 9건 구현 및 기존 계약 수정, 신규 `verify_editor_ux_refinement.py` 및 도구 순서 마이그레이션 XCTest/Apple CI 등록. 기존 지역화 키 재사용.
- 소스 교체 대상·지역화 키·집중 모드 상태 삭제를 확인. 현재 작업 환경은 GitHub 네트워크 직접 연결 불가 및 Apple SDK 부재: 전체 정적 회귀·Xcode 컴파일·시뮬레이터/실기기 UI·미디어 출력은 완료 판정하지 않음. CI 실행 결과 별도 확인.
- Google 검수 시트 03 #2/3, 04 #5/8, 05 #2, 07 #1, 08 #6, 09 #1, 10 #6, 15 #8 총 10건 F:I(04 #5 D 포함) 수정 후 10/10 값 및 상태 검증 규칙 재조회 일치. 검수 상태 미검증 유지, 이전 상태 비고 보존.

## 2026-12-09 — QA-94 홈 B안

- 기준 main `e945ab5`, 작업 브랜치 `feat/home-creator-studio`. 원격 코드에서 기존 헤더/196pt 그라데이션/썸네일 그라데이션 제거, 새 프로젝트/템플릿·최근 카드·목록 전환, 기존 홈 접근성 ID·광고·동기화·썸네일 로더 호출 보존을 확인. 전체 정적 회귀, Apple SDK 빌드, 시뮬레이터/실기기 화면은 미실행.
- Google 검수 시트 01 #1/#2/#4 F:I 갱신 및 재조회 확인. 기존 성공 상태는 비고에 보존, 재검증 상태 미검증; 5개 상태 드롭다운과 WRAP 유지. 네이티브 화면 렌더는 확인하지 못함.

## 2026-12-08 — QA-95 스토어 스크린샷 자동 촬영 (폐기된 과거 기록)

- main `e945ab5` 및 승인된 미병합 QA-94 캡처·그리기 브랜치 `97285a8`을 보존해 통합. Linux 전체 정적 회귀 및 신규 호스트 테스트 5건 통과(7개 언어 × 10장 × 2개 크기 레이아웃, 모의 READY/ERROR 및 원본/출력 안전성). Git diff 검사 통과.
- Google Sheets 32 스토어 스크린샷 5개 수용 기준 신규 추가, 9열/WRAP 및 5개 상태 드롭다운 재조회 일치. 실제 촬영 상태는 모두 미검증.
- Apple SDK가 없는 Linux 환경: 5개 빌드 구성 컴파일, iPhone/iPad 네이티브 편집 UI·렌더/촬영·권한 및 최종 App Store 이미지 수용 여부 미검증. 사용자 허가 영상 필요. 당시 실행 가이드는 2026-12-10 기능 폐기에 따라 삭제.

## 2026-12-08 — QA-94 캡처·그리기

- 기준 원격 main `e945ab5`, 작업 `feat/frame-capture-drawing`. 기존 재생 컨트롤·편집기/원본 보존 및 7개 언어(3,247 키). 전체 정적 회귀 및 신규 QA-94 계약 검사 통과.
- Apple XCTest: 벡터 JSON 호환·획 히트·픽셀 알파·지우개·그려지는 효과, 실제 정지 영상 합성 캡처 해상도·중앙 픽셀 비교 및 도구 순서. iPhone/iPad CI와 Mac Catalyst 컴파일 단계 등록. 현재 Linux 환경에서 SDK/시뮬레이터/실기기, 실제 영상 출력/권한/Pencil/마우스·성능 미실행.
- Google Sheets 31 캡처·그리기 신규 8건, 9열·WRAP·5개 검수 상태 드롭다운 및 값 재조회 일치. 기존 검수 이력 불변. Android 보류.

## 2026-12-08 — QA-85 녹음 효과음 500종 확장

- 최종 통합: main `5e9a8d7`의 QA-84 공통 피사체 추적과 원 작업 `989f05f` 합침. 문서 충돌 6개 해결 및 효과음 QA-85(v1.1.151)로 구분(시트의 원 작업 QA-84 이력 보존). 양쪽 CI/테스트 보존, 통합 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0, 3,178 키·7개 언어, diff 검사 통과. SDK 및 실기기 별도.
- 원격 main `9f57d96` 기반. 이전 200개 카탈로그 레코드 순서·ID·파일·제목/카테고리·출처/해시 및 Lite 30개 불변. 기존 공식 FSD50K 메타데이터 개별 CC0·원본 SHA-256을 대조하여 300개 추가(Full 500/Lite 50; 13개 분류와 7개 언어). 신규 300개 언어별 제목 중복 없음. Full 팩 39.30 MiB(41.21 MB), Lite 3.60 MiB(3.78 MB).
- `python3 ios/scripts/verify_recorded_sfx.py --require-decode` 통과: 실제 500개 AAC-LC 44.1kHz·채널·길이·비무음 PCM 고유 해시. 전체 정적 회귀 및 diff 검사 통과. Full/Lite Apple XCTest 확대·CI 분기 등록. Apple SDK·실기기 재생/편집/출력/청취 품질은 미검증.
- 실제 Google Sheets 10 #1 F:I·#8 D:I 갱신·9열 재조회, 그 외 값/5개 상태 드롭다운/WRAP 동일. 미검증 유지, 네이티브 렌더 별도. Android 변경 없음.

## 2026-12-08 — QA-84 공통 피사체 추적 화면·장시간 분석

- 기준 main `9f57d96`(QA-80~83 포함). 원래 즉시 화면 이탈, 직접 조작 이동 제한, 정확 시각 랜덤 seek 및 Vision 단일 손실 즉시 전체 실패를 확인; 사용자 실제 3분 원본/오류 문구 미제공으로 정확한 개별 실패 원인은 미확인. 실제 PTS 순차 분석/15fps·20초 실제 PTS/외형 체크포인트·실패 구간 1회 BGRA/CPU Vision·소프트웨어 CI 대체 분석·진행률 역행/경계 중복 키 방지/최대 1.2초 유일 후보+후속 관측·30초 정체/ reader+Vision 취소, 기존 데이터/원본·Undo 보존. 실제 확인 불가한 대상은 실패 시간 안내 및 미저장.
- Linux 최신 main 통합 및 체크포인트·대체 분석 반영 후 전체 정적 회귀 통과 (7개 언어 3,178 키); 신규 QA-84 모델 정책·3분 합성 매체 Apple XCTest 및 최적화 iPhone/iPad CI 등록. Apple SDK/실기기 없음: 컴파일·실제 트래킹/크기 조작·내보내기·영상 품질/성능 미검증. Android 보류.
- Sheets 07 #7, 09 #4, 14 #2 동작/결과/비고 갱신, 9개 열/상태 검증 및 WRAP 재조회. 상태 미검증·시트 실제 렌더는 별도.

## 2026-12-08 — QA-83 모자이크 검토 탐색 및 자동 스크롤

- 기준 main `f4c36b3` (QA-82 Pan & Zoom 및 QA-81 녹음 효과음 포함). 선택/비선택, 정확 프레임 준비, 요청/실제 PTS, 원본 비교, 재생/스크럽, 실패 분기 모델 XCTest 신규 등록, 기존 QA-79/80 유지. Apple SDK 컴파일 및 실제 스크롤·미리보기·버튼 조작은 환경에 SDK/기기 없음으로 미검증.
- 최신 main 재통합 후 Linux 전체 정적 회귀 exit 0 (3174 UI 키 × 7개 언어), 모자이크 QA-83 및 Pan & Zoom QA-82 계약 검사 통과. Sheets 17 모자이크 #3/4/9/12 F:I 갱신 및 재조회 일치, 기존 행·검증/WRAP 보존 확인.

## 2026-12-08 — QA-82 Pan & Zoom 조작 명칭 및 최근 사용

- 기준 main `12cd521`(QA-81 녹음 효과음 포함). Linux 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0, 7개 언어 3,172 키 및 QA-76/78/82 계약 통과. 신규 모델 XCTest `testQA82PanZoomExchangeDoesNotRecordRecentPreset` 및 기존 좁은/넓은 화면 호스트 테스트 iPhone/iPad CI 등록. Apple SDK/실기기 및 영상 출력 미실행.
- Google 검수 시트 15 #8 F:I 갱신, A:E·5개 상태 드롭다운·WRAP 및 신규 값 API 재조회 일치. 기존 상태 미검증 보존, 실제 Google 화면 렌더 미확인.

## 2026-12-07 — QA-81 녹음 효과음 전량 교체

- 원격 main `8fb8c88` (QA-80 모자이크 구간 복구 및 검토 승인 포함) 기반. 공식 FSD50K 메타데이터와 원본 아카이브 해시 대조, CC0 원본 200개, 독립 ID·파일명·SHA-256, 11개 카테고리·7개 언어, Lite 30개 동일 바이트 및 제외 파일 미포함 확인. Full 음원 13.96 MiB, Lite 1.58 MiB.
- `python3 ios/scripts/verify_recorded_sfx.py --require-decode` 통과: FFprobe AAC-LC 44.1kHz·채널·길이, FFmpeg 200개 모두 디코딩 및 서로 다른 비무음 PCM 해시 확인. 전체 정적 회귀 및 diff 검사 통과(Apple SDK와 구분). Full/Lite XCTest 추가 및 CI 등록, 실제 Apple SDK 컴파일·기기별 재생/편집/출력·청취 품질 미검증.
- Sheets 10 오디오·음악 #1 F:I, #8 D:I 갱신 및 9열 재조회 일치, 나머지 값/5종 드롭다운/WRAP 동일, 미검증 상태 유지. 실제 시트 렌더는 별도. Android 변경 없음.

## 2026-12-07 — QA-80 모자이크 단기 복구·구간별 재분석

- 기준 main `273d521` (QA-79 통합). QA-80 모델 XCTest: 단기 누락/컷/불완전 결과, 실제 관측 보존, 선택 구간 재분석, 승인/미승인 보호·JSON·트림, 느린 경계 이탈. Apple 모델 및 최적화 iPhone/iPad CI 등록. Apple SDK/실기기 및 동일 원본 미제공으로 재현·추적 정확도/성능 미검증. Android 변경 없음.
- Linux 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0 (3170 UI 키 × 7개 언어), 별도 QA-78 Pan & Zoom 및 QA-79 모자이크 간격/스티커 검사 통과. Sheets 17 모자이크 #1/2/3/4/6/9/12/13 F:I 값과 다른 행 불변, 상태·WRAP 재조회 확인.

## 2026-12-07 — QA-79 모자이크 시간 간격·스티커 피사체 추적

- 통합 검증: main `04edd58`의 QA-78 Pan & Zoom / 일반 재생 시간 행 제거와 `c198a9e`의 모자이크/스티커를 병합. 중복 QA 번호만 QA-79로 정리, CI 양쪽 테스트/분기 조건 유지. 통합 트리 전체 정적 회귀 (baseline `04edd58`) exit 0; QA-78 21,816 산술 표본 및 QA-79 검사, 7개 언어 함께 통과. Sheets 07 #7·09 #4·17 #9·26 #3의 번호 비고만 변경 후 9열/검증 규칙 재조회 확인, 상태/기존 이력 보존. SDK·실기기 및 시트 렌더는 별도.
- 시작 main `be850c5`에 승인된 QA-77 `532e1cb` 보존; 작업 중 main이 `532e1cb`로 갱신된 것을 확인. 모자이크 시간/원본 토글 8pt 및 12pt 하단 유지, 스티커 기본 행 추적 ID 신규/더보기 중복 제거, 기존 공통 추적과 위치 키·해제·저장/Undo 보호.
- Linux 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` (실행 당시 `be850c5`) exit 0. 7개 언어 3141 typed keys / 3164 UI keys, 신규 QA-79 정적 경로·여백·확정/해제 계약 확인. 정적/ GIF 모델의 독립 X/Y·실패 무변경·재추적/해제 및 JSON 복원, 도구 순서 이전/초기화 XCTest 추가 및 최적화 iPhone/iPad CI 등록; 기존 모자이크 SDK CI 유지. Apple SDK/Swift 및 실기기 없음: SDK 컴파일·실제 Vision 추적·실제 UI/출력·기기별 성능은 미검증. Android 기존 보류.
- 실제 Google Sheets 07 #7, 09 #4, 17 #9, 26 #3의 F/G/I만 갱신; 모든 9개 열·헤더·상태 드롭다운·WRAP 재조회 확인. 상태 미검증 유지, 네이티브 실화면 렌더/높이는 확인하지 못함.

## 2026-12-07 — QA-78 Pan & Zoom 확장·일반 재생바 시간 제거

- 기준 main `532e1cb`(QA-77 모자이크 포함). 기존 4종 보통 구도 유지, 기본 6/대각선 4/복합 8, 약/보통/강, 일정/부드럽게/가속/감속, 사용자 A/B 프리셋(기기 로컬 최대 50개), 명시적 제거/취소. 일반 재생바의 16pt 시간+6pt 여백 제거, 44/48pt 한 줄, VoiceOver 시간 값 및 상세 시간/눈금 유지. 최신 main과 문서·CI 충돌 4개 해결, 모자이크 변경·테스트 보존.
- Linux 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0, 7개 언어 3164키(+23), 18×3×4 정규화 구도 독립 산술 검사 21,816표본과 재생바 6,404폭 검사 통과. 산술 검사는 실제 Swift/미디어 렌더가 아님. 실제 A/B 보간·저장·제거·독립 키 모델 XCTest 및 최적화 iPad/iPhone 4개 카테고리 호스트 테스트 등록, Apple SDK·실기기·기존 회전/크롭/종횡비에 따른 출력 검증은 미실행. Android 보류.
- 기능별 Sheets 03 #2/#4 및 15 #8 F:I 갱신, QA-78 번호 재정리, 9열 값·A:E 불변·기존 5개 상태 드롭다운/WRAP 재조회 일치. 네이티브 Google 화면 렌더 검증 별도.

## 2026-12-07 — QA-77 모자이크 단일 확인·추적 복구

- 기준 main `be850c5`. 자동 얼굴 검출 수/ID/컷을 미확인으로 오판하는 기존 변환 및 실제 렌더 범위와 원본 선택 상자 차이 수정. 수동은 실패 캐시 재사용 방지, 유일 후보 국소/전역 탐색 및 실제 짧은 누락 프레임 역추적, 이탈 근거 보존. 실제 미확인/기존 저장 보호와 원본 불변.
- Linux 전체 정적 회귀 최신 변경 포함 재실행 exit 0 (3141 키, 7개 언어); SDK XCTest에 얼굴 수 변화, 실제 PTS 3회 음성(끝 복제 제외), 검출 실패/일부 유효, exact footprint, 단일 확인 정책 테스트 추가. 기존 실제 미디어 순차 재개/수동 이탈·재등장/렌더링 및 iPhone/iPad 최적화 호스트 검증 유지. 실행 환경에 Apple SDK/Swift/실기기가 없으며 사용자 신고 동영상 미제공: SDK 컴파일·실제 추적/피부/가림 품질·긴 영상/발열 및 실기기 재현 별도. Android 미변경.
- Sheets 17 모자이크 #1/2/3/4/6/9/10/11/12/13, 27 튜토리얼 #10 갱신. 재조회로 F:I 변경값, A:E 및 과거 이력 보존, 5개 상태 검증과 WRAP 유지 확인. 실제 QA 상태 미검증.


## 2026-12-07 — QA-76 Pan & Zoom 선택 표시

- 기준 main `2634f94`. 사용자 보고: 네 프리셋을 눌러도 모두 같은 스타일; 현재 A/B 위치·배율 비교와 독립 선택 타일로 수정. 기본 확대·각 프리셋·시간 범위 유지·A/B 교환·사용자 구도·JSON 재진입 및 독립 속성 모델 XCTest 추가. 기존 Pan & Zoom 테스트와 최적화 iPad/iPhone CI에 등록.
- Linux 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0, QA-76 소스 계약 통과, 7개 언어 3141키 유지. Swift/Xcode 및 실기기가 없어 컴파일·XCTest·실제 선택 강조/접근성·프리뷰 검증은 미실행. Android 보류.
- 기능별 Sheets 15 키프레임·모션 #8 F:I 갱신 후 값, A:E 불변, 미검증 상태 및 5개 드롭다운/WRAP 재조회 일치. 네이티브 화면 렌더 검증 별도.
- 통합: main fd97967의 QA-75 재생 여백/현재 커서 키를 보존하고 기존 선택 표시 브랜치 c9df5ba를 병합. 통합 버전 QA-76으로 구분. 충돌 7개 해결, 기존 QA-75와 QA-76 소스 계약 포함 전체 정적 회귀 재실행 exit 0. Sheets #8 비고 QA-76으로 구분 후 나머지 값과 검증/WRAP 불변 재조회.

## 2026-12-07 — QA-75

- 기준 main 2634f94(QA-73/74 통합 및 후속 main 포함). 사용자 보고: 일반 시간 표시 아래 간격 부족 및 중간 커서에서 키프레임 상세 가로 위치 조절 시 시작점 키도 자동 생성. 실제 시작점 강제 앵커를 사용하는 속성 경로를 커서만 설정하는 모델로 변경하고 6pt 여백을 화면 예산에 포함. 기존 저장 키는 자동 삭제하지 않으며 한 키는 기존 첫/끝 값 유지. 기존 값 복사/붙여넣기 및 Pan & Zoom은 별도 정책.
- Linux 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0, 7개 언어 3141키. 프레임·원본 트림/배속·병합·PIP/오버레이·독립축·보간/기존 키 및 실제 레이아웃 여백 XCTest CI 등록. Apple SDK 부재, Swift 컴파일·시뮬레이터/실기기 미실행. Android 보류.
- Sheets 03 #4, 15 #2/#4 F/G/I 갱신, 재조회로 9열 값·상태 드롭다운·WRAP·기존 상태 보존 확인. 네이티브 화면 렌더 별도.

## 2026-12-07 — QA-74 타임라인

- 통합 검증: main 1d37b90과 f505dc2의 두 부모 병합, 사양/CI 충돌 7개 해결·양쪽 테스트 보존. 전체 정적 회귀 exit 0, 7개 언어·3141키, QA-73 모자이크 및 QA-74 메뉴 검사 통과. 기존 Sheets 테스트 정의는 동일하며 기존 QA-73 메뉴 표기는 원 작업 이력으로 유지. SDK/실기기 검증 미실행.

- 기준 main f203afd. 마지막 타임라인 표시 메뉴 중복 제거·집중 모드 상태 표시·줌 조건부 대안·기존 스냅 설정 및 헤더 경로 유지. Linux 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0, 7개 언어 3139 키 및 QA-74(원 작업 QA-73) 메뉴 소유권/대체 경로 계약 통과. 기존 최적화 iPhone/iPad CI 회귀 실행 브랜치 등록.
- Apple SDK 부재: Swift 컴파일·시뮬레이터/실기기 메뉴 및 7개 언어 실제 화면 인수 미실행. Android 보류.
- Sheets 03 #4, 04 #1/#5, 15 #7, 26 #7 F/G/I 갱신 및 9열 값·기존 미검증 상태/드롭다운/WRAP 보존 재조회 확인. 네이티브 화면 렌더 검증 별도.

## 2026-12-07 — QA-73 모자이크

- 기준 main f203afd(QA-72 포함). 사용자 보고: 대상이 화면 밖에 나간 뒤 재등장하는 수동 분석에서 미확인 구간 경고로 자동 적용 차단. 이탈 관측 별도 모델, 경계 방향 근거 및 부분 재탐색, 재등장 직전 보정, 원본 확인 기반 선택 대상 부재 표시, 기존 v1 캐시 격리 구현. 모델·픽셀·4방향·실제 영상 fixture·저장 복원 XCTest 등록. 합성 외형 검색의 독립 Python 산술 확인으로 촘촘한 후보 격자 개선(AVFoundation·Vision 실제 실행 아님). Linux 정적 검사와 SDK/사용자 영상 실기기 실행·재인식 품질/시간 측정은 구분.

- Linux 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0, 7개 언어 3140개 UI 키, QA-73 정적 계약 통과. Apple SDK 없음: 등록한 XCTest/실기기 미실행.
- Sheets 17 #2/#3/#4/#6/#8/#12/#13 F:I 갱신, 값과 A:E 불변·5개 상태 드롭다운·WRAP 재조회 검증; 화면 렌더링 검수 별도.

## 2026-12-07 — QA-72

- 기준 main 02b0640 및 승인된 QA-71 d9afa3a. 일반 재생바 디자인 변경·중앙 정렬 및 시간 상시 표시, 아이콘/줌 fallback·키프레임 및 접근성 기존 동작 유지. Linux 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0, 7개 언어 3138 UI 키, QA-72 폭 산술 6404개 조합 통과.
- 기존 중앙 배치 테스트 유지, 44/48pt 폭 모델 및 실제 공통 SwiftUI 레이아웃 호스팅 회귀를 최적화 iPhone/iPad CI에 등록. Apple SDK 없음: 시뮬레이터·실기기·Mac 창·7개 언어 실제 화면 검수 미완료.
- Sheets 03 #2/#4, 04 #1, 15 #1 F/G/I 갱신 후 9열 값, 기존 상태·드롭다운 및 WRAP 유지 재조회 검증 완료. 실제 화면 렌더 검증 별도.

## 2026-12-07 — QA-71

- 기준 main 02b0640. 추적 불확실 시 전체 픽셀화 분기 확인, 전용 미리보기/기존 저장 보호 분리. 프레임 요청 병합, 하단 고정 UI, 정상 분석 자동 확정/미확인 미적용 구현. 전체 정적 회귀 및 7개 언어 3138키, QA-71 정적 계약 통과. 새 픽셀 대조·끝점 허용 범위·저장 정책 및 AVAssetImageGenerator 근사→정확 프레임 테스트를 CI에 등록. 로컬 Apple SDK 없음: 시뮬레이터·실제 지연/FPS·사용자 영상 실기기 검수 미완료.

- Sheets 17 #1/#2/#3/#4/#9/#10/#12/#13 F:I 갱신, 변경값·기존 5개 드롭다운·WRAP과 A:E 불변 재조회 검증. 실제 화면 렌더 검증 별도.

## 2026-12-07 — QA-70

- 기준 main 6928415. 사용자 iPad Development Lite 키프레임 편집 진입 시 EXC_BAD_ACCESS(code=2), __chkstk_darwin, motionTransformControls 및 motionDetailPanel 스택 보고. 뷰 제네릭/인라인 스택 소진 의심으로 화면 및 탭·섹션·행 평가를 분리. 전체 정적 회귀 및 7개 언어 3136 UI 키 검사 통과. 실제 호스트 메인/텍스트 4회 진입, 각 3탭 반복 및 저장 키/이력/파일 불변 검사 등록; 이전 QA-59 테스트 유지. 로컬 Apple SDK 없음; 실제 SDK/시뮬레이터/실기기 재검증 미완료.
- Sheets 15 #1/#4의 F/G/H/I 갱신 후 9열 값, 기존 미검증 상태, 상태 드롭다운 5개 및 WRAP 재조회 확인. 실제 화면 렌더 검증 별도.

## 2026-12-07 — QA-69

- 이전 모자이크 브랜치 520f460 CI 47795250446: static-regression / face-mosaic-sdk 성공; iPhone 및 iPad 최적화 실행에서 `testMosaicLayoutAndCompoundSelectionBarRuntime` 재마운트 횟수 1/3 실패, unsigned arm64 빌드 단계 미실행. 실패를 보존하고 각 화면을 독립 UIHostingController에 부착해 3개 실화면 마운트 및 해제를 검증하도록 수정.
- main 998df88 CI 47797341061: 두 iPhone/iPad 모델 테스트(testQA68ManagedTrackAtomicScopeAndProtection, testQA68LinkedAndCompoundTrackMutePreservesIndependentAudio)에서 nil 반환 실패. EditProject의 ID 기반 == 대신 실제 편집 컬렉션 비교로 수정하고 동일 UUID 유지 및 반복 무변경 명령 회귀 검사 추가. 기존 실패 로그 보존.
- main 998df88과 병합, 두 QA-68 테스트/7개 언어/문서·Sheets 기존 이력 보존. 통합 전체 정적 회귀 exit 0(3136개 UI 키) 및 도구 소유권 4803개 폭 검사 통과. Sheets 04 #11, 06 #1, 17 #3의 I 비고에 실제 이전 CI 결과 추가 및 재조회, H 상태/검증 규칙/WRAP 보존; 브라우저 렌더링 미실시. 통합 Apple SDK CI 및 실기기 검증 별도.

## 2026-12-07 — QA-68

- 기준 main 06436b0. 전체 정적 회귀 및 7개 언어 3135키 검사 통과; QA-68 전용 정적 계약, 4803개 헤더 폭 산술 검사 및 XCTest 등록 검사 통과. 모델/헤더 XCTest 3개를 iPhone/iPad 최적화 SDK CI 대상에 등록. 로컬 Apple SDK 없음; 실제 SDK/기기 결과는 미검증.
- Google Sheets 03 #2/#4, 04 #1/#5/#10/#11, 15 #1 총 7행 갱신·읽기 검증 완료. 9개 열, 상태 드롭다운/WRAP 보존 확인, 실제 화면 렌더 검증 별도. Android 변경 없음.

- 기준 원격 main 06436b0. `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0: 전체 정적 회귀, 7개 언어 3121키, 신규 고정 transport/선택 창/정확한 경계·앵커 PTS 계약 및 네거티브 테스트 통과.
- `testManualMosaicExactBoundsAndPendingAnchor` (경계 외 픽셀·타원·자동/구형 호환·미확인 PTS) 및 `testMosaicLayoutAndCompoundSelectionBarRuntime` (작은/넓은 viewport, 1/2/4개 선택 창 mount) Apple CI에 등록. Xcode 없는 Linux 정적 결과와 Apple SDK/시뮬레이터/실기기 결과는 구분; 현재 Apple CI 및 실제 기기에서 시각/제스처 미검증. Android 변경 없음.
- Sheets 06:1, 17:2/3/9/11, 22:1의 F/G/I 변경 16셀 재조회 일치. 기존 결과 H, 9열 값·WRAP·5개 상태 검증 규칙 유지. 브라우저 실제 렌더링은 미실시.

## 2026-12-07 — QA-67

- 기준 main cb26668. 속도(일반/병합/PIP) 진입·복귀, 팁 화면/선택 범위, 독립 시트, 노출 75%·우선순위·안전 배치·강조 OFF 및 명시적 실습 fallback 회귀 추가. 전체 정적 검사 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0. 7개 언어 정적 계약 통과.
- Google Sheets 27번 튜토리얼 6/7/14/15/16행 F/G/I 갱신 및 재조회: 기존 H 상태, 셀 서식/검증 규칙 유지 확인. 실제 렌더링은 검증하지 않음.
- Apple SDK/최적화 iPhone·iPad simulator/arm64 unsigned CI 실행 대상에 회귀 등록. 로컬 Xcode 없음; CI 실행 결과 및 실제 iPhone/iPad/Mac의 표시/동작은 별도 확인 필요(미검증). Android 변경 없음.

## 2026-12-07 — QA-65

- 선행 커밋 41eddb1, CI 47751673007: 모자이크 엄격 좌표, 얼굴 순차 분석 정체 및 RNNoise CAF nilError(iPhone/iPad) 실패 확인. 동일 테스트 판정 유지, 경계·취소·EOF·기존 파일 보호 회귀 추가.
- 정적 회귀 전체 실행 exit 0. Google Sheets 17/19/28 기존 7행 F/G/I 갱신 및 읽기 검증 완료(기존 H 상태·서식 보존). 34197da CI 47757048285: 정적 성공, face-mosaic-sdk 8개 중 7개 통과(좌표 및 자동 순차 분석/재개 포함). 수동 추적 테스트용 영상 생성 시 기존 1초 준비 대기를 초과하고 준비되지 않은 writer append로 실패. 테스트 fixture의 backpressure/실패 즉시 중단 및 CPU 렌더 보강, 기존 추적 수용 기준 그대로 유지. 후속 커밋에서 SDK 재실행 필요. iPhone 및 iPad Development Lite 시뮬레이터 실행 단계 성공(RNNoise PCM/MOV 포함); arm64 빌드 결과 대기, 실기기 15분 영상 및 음성 품질/출력 개인정보 검수는 미검증.

## 2026-12-07 — QA-62

- 사용자 iPhone Development Lite에서 홈 프로젝트 탭→편집 도구 진입 중 EXC_BAD_ACCESS(code=2), `__chkstk_darwin` 및 인라인 도구 getter 보고. 원격 main `a43be1b` 기준 스택 소진 대응.
- 이전 QA-61 run 47669216202 실제 XCTest 11건 중 10건 통과(편집기 mount 및 재진입 포함), RNNoise CAF/MOV 케이스 실패(Cocoa Code=4). 해당 파일 경로 보강 및 임시 디렉터리 잔존 확인 추가.
- Linux 정적/7개 언어 3070키, RNNoise 번들 네이티브 추론, 회귀·네거티브 검사 통과. iPhone/iPad 최적화 홈 목적지 push/pop·툴바/타임라인 probe와 unsigned arm64 SDK 빌드 CI 등록. 현재 수정 커밋 Apple 실행 및 실제 기기 결과는 후속 검증 필요.
- Sheets 03 탭 1/2/9, 19 탭 4/5 갱신 및 9열 값·WRAP·5개 상태 검증, 브라우저 렌더 미실시.

## 2026-12-07 — QA-61

- 원격 main `fc77f03` 기준, Linux 기존 정적 회귀·신규 추종/설정 계약·7개 언어 3070키 엄격 검사 통과. XCTest 경계/병합 모델 및 최적화 iPad 설정 루트/하위 화면 mount 등록. Apple SDK·실행 결과는 해당 커밋 CI 확인 필요.
- Google Sheets 4개 기존 탭 3행 수정·5행 추가, 9개 열 값 및 WRAP·성공여부 5개 선택지 읽기 검증 완료. 브라우저 실제 렌더 검수 미실시.
- 실기기 대기: ON/OFF, 재생/정지 및 경계, 그룹/상세/레이어 선택 보호, 설정 화면 접근성·회전·재실행·초기화 범위. Android 보류.

## 2026-12-06 — QA-59

- 사용자 신고 14항목 수용 기준 변경, Git 기준 main `753f029`. Linux 정적 회귀 및 번들 RNNoise C 추론 검사 실행. Swift/Xcode SDK 및 iPhone/iPad/Mac Catalyst 실행은 이 환경에서 미검증.
- Xcode 최적화 Development Lite iPad 호스트에서 텍스트 애니메이션→키 편집 실제 진입/재진입, CAF 및 MOV PCM 처리(음성/잔여음), 삽입 경계·파형 게인·미리보기 우선순위·추적 범위 및 스티커 반전 XCTest를 등록. 실행 결과는 CI에서 별도 확인해야 한다.
- Sheets 기존 12개 탭 28행의 동작/결과치/비고 수정 후 읽기 검증 성공, 기존 미검증 상태/드롭다운/서식 유지. 브라우저 실제 렌더 검수는 미실시.
- 잔여: 보고된 크래시, AI 효과 실제 원본/지원 OS별 작동 및 소음 품질, 키프레임 편집·PIP 터치·스티커 출력 픽셀 실기기 재검증. 전체 앱의 크래시 부재를 보증하지 않음.

## 2026-11-26

- iOS 타임라인을 중앙 재생 헤드와 클립 드래그 방식으로 변경하고, 재생 중인 클립과 편집 선택을 구분함. 변경 후 iOS Simulator SDK 빌드는 성공함. 시뮬레이터에서 터치, 핀치, 트림 및 클립 경계 동작은 미검증.

### 빌드 검증

- 환경: Xcode 26.6, iOS Deployment Target 17.0.
- 변경된 프로젝트를 iOS Simulator SDK로 빌드: 성공 (`CODE_SIGNING_ALLOWED=NO`, exit code 0).
- 변경된 프로젝트를 iPhoneOS SDK로 빌드: 성공 (`CODE_SIGNING_ALLOWED=NO`, exit code 0).
- 사진 → H.264 클립 변환, 해상도별 합성 캔버스, 혼합 화면비/방향 처리 코드까지 컴파일됨.
- 마지막 코드 변경 후 두 SDK 빌드 모두 exit code 0으로 종료됨. Xcode는 CoreSimulator 런타임/로그 서비스 오류를 출력하지만 컴파일 결과는 성공함.
- 다크/라이트/시스템 색상 모드, 전체 화면 미리보기, 클립 재정렬 제스처, 실영상 썸네일 코드도 최신 빌드에 포함됨.
- Undo/Redo 스냅샷을 프로젝트별 원자적 JSON 파일로 저장하고 앱 재진입 시 복원하도록 변경됨. 실제 앱 강제 종료 후 복원 동작은 런타임 검증 전.
- XCTest 타깃을 Xcode 프로젝트/공유 scheme에 추가하고 클립 시간·속도 한계·출력 해상도·Undo/Redo JSON 왕복·프로젝트 길이 검증 5개를 작성함. `build-for-testing`은 exit code 0.
- `xcodebuild test`는 실행 시도했으나 실패 코드 70: 테스트가 구체적인 시뮬레이터 대상을 요구하고 CoreSimulatorService에 연결되지 않아 테스트를 시작하지 못함. 따라서 테스트 코드 컴파일은 확인했지만 테스트 통과로 보고하지 않음.

### 실행 및 미디어 검증

- 디스크의 CoreSimulator 기기 상태를 직접 확인해 iPhone 17 Pro (iOS 26.5, UDID `D20F366F-3999-401E-9887-0E6AA87E951E`)가 부팅 상태이며 `com.jongseowon.frameeditor`가 설치되어 있음을 확인함. 이전의 “시뮬레이터가 없다”는 판단은 잘못이었음.
- 다만 현재 Codex 실행 세션에서 CoreSimulatorService가 등록/연결되지 않아 `simctl`과 `xcodebuild test`가 해당 기기를 열거하지 못함. 사용자 화면 캡처 API도 이 세션에 연결되어 있지 않아 현재 프레임을 읽지는 못함.
- Simulator 앱 바이너리를 셸에서 직접 실행한 추가 프로세스는 `NSApplication`의 AppKit 메뉴바 세션 등록 중 `SIGABRT`로 종료됨. 크래시 보고의 parent process는 Codex이며, 이는 사용자가 이미 열어 둔 시뮬레이터 프로세스의 크래시가 아님.
- 시뮬레이터에 설치된 앱 번들은 11:00경 설치된 이전 산출물임. 이후 소스 변경분은 시뮬레이터에 설치되지 않았음.
- 현재 키체인에서 유효한 Apple Development 서명 ID를 찾지 못함. 따라서 iPhoneOS 산출물은 설치용 서명이 없는 빌드임.
- 사용자가 이전에 제공한 스크린샷에서는 FRAME 홈 화면 실행을 확인했으나, 이번 수정분은 해당 기기에 설치되지 않았음.
- Photos Picker 가져오기, 사진 클립 인코딩, 타임라인 조작, 최종 MP4 재생/방향/오디오 동기화는 기기에서 확인 전임.
- UI 흐름 테스트는 별도 시뮬레이터가 필요한 상태이며 현재 실행 검증 전.

### 구현 범위와 제한

- 사진은 기기에서 긴 변 최대 1920px, 3초 H.264 MP4 클립으로 변환됨. 원본 사진은 수정하지 않음.
- 출력 합성 프레임은 선택 해상도(720p/1080p/4K), 첫 클립의 화면비, 세로/가로 혼합 클립의 중앙 맞춤을 반영함. 실기기 출력 인코딩은 미측정.
- 미리보기는 클립별 AVPlayerItem 교체 방식이며 경계에서 연속 재생 품질은 미검증.
- 기본 출력 프레임률은 30fps. 추가 음악 믹싱, 실제 파형, 텍스트/SRT, 필터, PIP/멀티트랙은 아직 구현되지 않음.
- 4K 성능, 메모리, 발열, 배터리, 저장 공간 부족/백그라운드 복구는 실기기 측정 전임.

### Android 구현 및 검증

- Kotlin/Jetpack Compose 프로젝트 뼈대, Android Manifest, minSdk 26 / targetSdk 35 설정을 추가함.
- 홈의 빈 상태·프로젝트 목록/검색/정렬·이름 변경·복제·삭제와 SAF 영상 선택을 연결함.
- 프로젝트/클립 JSON 필드를 iOS 모델과 동일한 논리 규격으로 구성하고 가져온 미디어는 앱 내부 프로젝트별 폴더로 복사함.
- 편집 화면에 선택 클립 ExoPlayer 미리보기, 타임라인 클립 선택/순서 조정, 시작/종료점, 분할, 속도 조절, 삭제, Undo/Redo를 구현함. 프로젝트 전체 클립의 연속 프리뷰는 미구현.
- AndroidX Media3 Transformer MP4 내보내기, 클립 속도 설정, SAF 저장 위치 선택 코드를 추가함. API 호환, 내보내기 완료·취소·진행률은 Android 기기에서 실행 검증 전임.
- Android SDK에 `Pixel_9_SDK36` AVD 및 Android 36 플랫폼이 있음을 확인함. ADB 서버는 포트 5037 바인딩에서 `Operation not permitted`로 시작하지 못함.
- Android Studio 설치는 확인했으나 IDE 자동화 인터페이스는 이 세션에 연결되지 않음. Wrapper 실행 스크립트/JAR은 로컬에서 찾지 못했으므로 Android Studio에서 `android` 폴더를 여는 경로를 문서화함.
- Gradle 빌드는 시도했으나 기본 Gradle 홈에서 `~/.gradle/native/...lock (Operation not permitted)`로 중단됨. 쓰기 가능한 `/tmp` Gradle 홈에서는 Native Services를 통과했지만 UDP 소켓 생성이 `Operation not permitted`로 거부되어 Gradle lock service 초기화에서 다시 중단됨. Compose/Transformer 라이브러리는 캐시에 없어 의존성 해석/소스 컴파일은 실행되지 못했음.
- 추가 제한: 현재 Android 가져오기는 영상만 지원하며 사진→영상 클립 변환은 미구현. Transformer composition의 복수 클립 이어붙이기/속도/오디오 결과는 API 컴파일 및 실기기 확인이 필요함.
- Android 편집 화면의 가로 레이아웃, 재생 위치 바 탭/드래그 스크럽, 클립 행 스크롤/핀치 확대, 길게 누른 클립 재정렬을 코드에 반영함. 에뮬레이터 실행과 터치 체감은 ADB/Gradle 제약으로 검증 전임.
- iOS 편집 화면도 가로 레이아웃, 클립 행 핀치 확대, 재생 위치 전용 드래그 영역, 24pt 트림 터치 영역을 반영함. iPhone 세로/가로 방향을 Info.plist에서 허용함. 이 수정분의 빌드와 기기 회전·터치 동작은 아직 검증 전임.
- 위 iOS 편집기 수정 후 `xcodebuild -project ios/VideoEditApp.xcodeproj -scheme VideoEditApp -sdk iphonesimulator -configuration Debug -derivedDataPath /tmp/frame-ios-derived CODE_SIGNING_ALLOWED=NO build` 성공(exit code 0). CoreSimulatorService 연결이 끊겨 시뮬레이터 설치·회전·터치 검증은 수행하지 못함.

### 재생 제어와 내보내기 점검

- iPhone 편집기에서 재생·대기·일시정지 상태를 관찰해 버튼을 갱신한다. 버퍼링 도중 일시정지, 앱 배경 전환과 내보내기 진입, 타임라인 터치 영역을 점검했다.
- iOS 시뮬레이터 SDK의 build-for-testing이 성공했다. macOS AVPlayer에서 재생 대기 상태를 만들고 일시정지 후 상태가 paused로 바뀌는 것을 실행 확인했다. 앱의 터치·영상 출력 테스트는 CoreSimulatorService 연결 거부로 실행하지 못했다.
- Android 재생 의도와 실제 재생 여부를 구분하고, 선택 클립의 종료 지점과 내보내기 취소를 처리했다. Gradle은 FileLockContentionHandler 소켓 생성이 거부되어 소스 컴파일에 도달하지 못했다.
- iOS 프로젝트 인덱스 쓰기 실패 시 편집기에 저장 실패와 재시도 버튼을 표시하도록 수정했다. 저장 공간 부족을 재현한 테스트는 미실행.
- macOS에서 4초 로컬 WAV를 AVPlayer로 재생한 뒤 약 0.209초에서 일시정지했다. 0.4초 후에도 재생 시간이 0.209012542초로 같고 상태가 paused임을 확인했다. iPhone 편집 화면을 경유한 검증은 아니다.


## 2026-12-01 — 통합 iOS 개선 브랜치

- 기준 main: `327d9e5`. 브랜치 `feature/ios-editor-engine-smart-upgrade`.
- 신규 XCTest 코드: 무음/급상승 계획 및 안전 범위, 원본/시간 보존, 독립 X/Y JSON/이징 변환, 중복 시각 및 중첩 반전.
- 원격 코드 반영 및 정적 확인과 별개로 Xcode 빌드, XCTest 실행, 시뮬레이터·실기기, AVFoundation 실제 내보내기, 성능 측정은 이 환경에서 실행하지 않았다. 따라서 통과로 표시하지 않는다.
- 필수 기기 검증: 기존 미디어/자막/오디오/효과/전환/타임라인 UI 전체 회귀, 취소/실패·저장공간, 8/20/50 트랙, X/Y 독립 키와 곡선·루프, 무음 분석/적용 및 Undo/Redo, 24/25/30/50/60fps 실제 출력.


## 2026-12-01 — 잔여 iOS 통합 개선

- 기준 `bcdac07`, 브랜치 `feature/ios-complete-editor-upgrades`.
- 신규/갱신 XCTest 소스: 복합 무음 분할, 잠금 및 영향 없는 행 보존, 오디오 소스·행 ID 보존, 추가 키프레임 JSON·평가, 밸런스 보간·게인, 주기 비트·짧은 자막 후보. 이 테스트는 작성 상태이며 실행 결과는 아니다.
- 원격 코드 변경을 확인한다. 이 환경에서 Xcode, XCTest, 실제 기기·미디어 출력, FPS/메모리/발열 측정은 실행하지 못했다.
- 사용자 검증: 모든 기존 편집 기능/저장·복구, 프록시 준비·취소·폴백·원본 출력, PIP/텍스트/영상 모션·마스크·크로마·색/효과 프리뷰 및 출력, 좌우 밸런스 스테레오 출력, 복합 무음·비트·하이라이트 및 잠금/Undo, 원본·전체 믹스 자막과 번역/취소. 추정 정확도 및 처리 시간은 별도 실측.


## 2026-12-02 — iOS 4K·장시간·다중 트랙 최적화

- 로컬 작업 브랜치 perf/ios-4k-long-multitrack, 기준 5f170bb (ed03291 위 합의 UX 재구성).
- 실행: `python ios/scripts/verify_editor_architecture.py` PASS (정적 구조 검사만), `git diff --check` PASS. Swift/Xcode/Apple SDK 부재로 iOS 빌드·XCTest 및 기기 계측 불가.
- `EditorPerformanceTests.swift` 9개 테스트 추가 및 Xcode XCTest Sources 등록. 10,000 구간 전수 비교·순서/경계, 10,000 순차 트랙 슬롯, 50 동시 트랙, 4,000 GIF 프레임 루프, 파형 블록 대조, 뷰포트 범위, 4K PNG 재로드, 저장 공간 실패. 테스트 실행 전.
- 아래는 미실행 실기기 검증표이며 통과 결과가 아니다. 시뮬레이터만으로 열/메모리/코덱 성능을 판단하지 않는다.

| 검증 | 조건 | 확인 지표 |
|---|---|---|
| 4K 출력 | 24/30/60fps, 가로·세로, H.264/지원 HEVC 입력, 전환·크롭·PIP | MP4 재생, 프레임 크기·FPS·길이, 색/알파·오디오 동기 |
| 장시간 편집 | 60분/120분 원본, 큰 음원, 1,000개 이상 순차 조각 | 표시 범위/마지막 프레임·스크럽 p50/p95·peak RSS·파형 |
| 다중 트랙 | 비겹침 1,000조각, 8/20/50 동시 레이어 스트레스 | 물리 트랙 수, z-order, 겹침, 볼륨/페이드/덕킹, 기기 한계 |
| 애니메이션 | 긴 GIF·자막·복수 전환·마스크·키프레임 | 비동기 프레임 누락, 메모리 압박 후 재구성, 렌더/프리뷰 동일성 |
| 취소·저장공간 | 합성 준비/인코딩 중 취소, 저용량 볼륨, 재시도 | 임시 파일 정리, UI 복귀, 원본 보존, 오류 메시지 |
| 프록시/원본 | 지원 SDR 프록시, 미지원 소스 폴백 | 원본 출력, 편집/AV 시간, 프리뷰 해상도 |
| 기존 UX 회귀 | 세부 편집·배경 전환·스크롤 기억·연속 텍스트 추가·크롭 | 이전 합의 동작 유지, 트림/드래그/Undo·Redo |

장시간/동시 레이어에서 제한 기기의 최고 해상도 60fps 실시간 재생 및 내보내기를 보장하지 않는다. 기존 1GiB 프록시 예산 및 서라운드 밸런스 미지원은 그대로다. 이 보고서에는 최신 iOS 실측 결과를 기재하지 않았다.


## 2026-12-02 — 레이아웃 프리셋 및 Pan & Zoom
- 기준: 복구한 9e0cd1e 위 feature/ios-layout-motion-presets.
- `ProjectModelTests.swift`에 레이아웃 레이어 생성·공통 구간·JSON 왕복·4분할 종횡비/크롭·기존 자유 PIP·Pan & Zoom 원본 시간/다른 키 보존 검증 4개 추가. Xcode 및 기기 미가용으로 미실행.
- 실기기: PIP 네 모서리, 2/4분할 각각 사진/영상 혼합·세로/가로 혼합·다른 길이·출력·트림·크롭·잠금·이동·음소거·Undo/Redo, Pan & Zoom A/B 설정·적용 범위·프리셋·기존 키 교체/취소·배속·백그라운드 및 출력 동등성.
- `git diff --check`, `python ios/scripts/verify_editor_architecture.py`는 정적 검사로만 기록.

## iPad 시작점 (2026-12-02)
- 모든 앱/테스트 구성의 device family 및 iPad 방향 plist 정적 확인. 가용 창 경계 XCTest 1개 추가(미실행). 960×560pt 이상의 창에서 전폭 타임라인, 작은 분할 창의 기존 UI 실제 검수 필요.

## Mac Catalyst 시작점 (2026-12-02)
- 모든 대상 Catalyst 빌드 설정, 일반 Undo/Redo 단축키 및 공통 엔진 상속. macOS/Xcode 부재로 데스크톱 빌드와 실행 검증 전.

## Android 동등 모델 시작점 (2026-12-02)
- Kotlin 구간 배치, 종횡비, 원본 시간 A/B 보간 JUnit 세 가지 추가. Android SDK/Gradle 미가용, 실행 안 함. Android 프리뷰 및 출력 연결 전.


## 2026-12-02 — iOS 회귀 복구
- 기준 main `7c426d5`. 메인 타임라인 좌표/썸네일/활성 클립 유지, 선택 구간 UI, 모션 범위 보호 및 메모리 우선 래스터. 추가 XCTest 2개 작성. Xcode/실기기 미실행.
- 확인 필요: 재생 1초마다 메인 클립/썸네일 이동, 짧은 전체 보기 재생헤드 이동, 10분 이상 영상 스크럽, 클립 경계/트림/자동 스크롤, 오디오/텍스트 행, Pan & Zoom 적용 구간 밖 키와 Undo, 더보기 복귀, GIF/전환 프리뷰 및 4K 출력. 전용 레이아웃/Pan & Zoom UX 재설계 및 GIF 선행 처리 제거 남음.

- 레이아웃 선택/정적 썸네일/분할 비율과 Pan & Zoom 직접 조작 진입 개선, 분할 경계 XCTest 1개 추가(미실행). 기존 메인 셀 재사용과 실제 프리뷰/출력 검증은 남음.

## Apple 파형 컴파일 오류 대응

- `fix/ios-editor-stability-recovery`의 `79bb2ad` 기준. 사용자 보고 `AudioWaveform.read`의 `CMTimeRangeGetIntersection(available,window)`를 Swift `available.intersection(window)`로 수정. Apple CoreMedia 공식 문서에서 Swift 시그니처 확인; 해당 호출 한 줄 외 파형 로직 변경 없음.
- Xcode 및 Apple SDK가 없는 Linux 환경이므로 실제 컴파일, XCTest, 실기기 검증 미실행. iPhone/iPad/Catalyst 빌드와 원본 범위 내·부분 교집합·겹치지 않는 범위·전체 파형 및 확대/축소/트림 회귀 확인 필요. Android 코드는 변경하지 않음.


## 2026-12-02 — 키프레임 UX 및 오디오 안정화

- 기준 main `959825c`, 작업 브랜치 `fix/editor-keyframe-audio-stability`.
- `git diff --check` 및 `ios/scripts/verify_editor_architecture.py`: 통과. Swift 파일 및 Xcode 타깃 정적 등록 확인. 해당 검사는 SDK 컴파일을 대체하지 않는다.
- 기존 썸네일 창 XCTest를 격자 테스트로 수정하고, 밀도/안정 ID, 스냅 진입·이탈·설정, 44.1kHz 시간 범위/속도, 포맷별 슬롯, 느린 배속 음량 키 추가·삭제, AAC/PCM 동시 합성·페이드 후 AVAssetReader 믹스 디코딩, 무음 합성의 빈 트랙 방지 테스트 7개 추가. 테스트는 작성만 했으며 Apple SDK/Xcode가 없어 실행하지 못했다.
- Android API 27+ 실제 썸네일 및 캐시 구현. API 26은 프레임 디코드로 인한 메모리 부담을 피하기 위해 아이콘 유지. Android SDK/Gradle 미가용으로 빌드·실행 미검증. 키프레임/녹음/페이드/다중 트랙 동등성은 엔진 미구현.
- 필수 사용자 QA: 1) 키 추가/삭제/Undo 및 상세 진입, ON/OFF 앱 재시작, 스냅 범위/줌 2) 4K/장시간/짧은 클립/재생·트림 썸네일 3) 영상 레이어 전역/선택 메뉴 4) 녹음 종료·백그라운드·권한·짧은 녹음 5) 메인 원본 오디오/PIP/음악/음향 볼륨·페이드·속도·밸런스·무음·다중 트랙 프리뷰/내보내기. -11800 실환경 재현 및 해결 확인은 미실시.


## 2026-12-03 — 직접 레이어 조작, 오디오 메뉴 및 재생/스크롤 회귀

- 기준 main `619aa92`, 작업 브랜치 `fix/preview-direct-gestures-audio-menu`.
- 직접 선택/이동/크기/회전, 비율 유지·독립 축, 텍스트 상자 변경은 Apple 공통 구현. 프로젝트 변경은 제스처 종료 한 번으로 처리하며 취소는 저장하지 않음. 선택 오디오 메뉴에서 중복 추가/더보기 제거, 음악 자동 감소는 음량에 통합.
- 재생 시작/정지에서 이전 정지 프레임을 무효화하여 잠깐 이전 이미지가 나타나는 경로를 차단. 키프레임 유무와 독립적. 도구 스크롤 상태는 클립/트랙 ID별로 분리.
- `git diff --check` 및 `ios/scripts/verify_editor_architecture.py`: 통과(정적 검사).
- XCTest 5개 추가(대상별 도구 위치, 회전된 변 핸들, PIP 키 이동/스케일, 스티커 독립 축 저장, 텍스트 상자). Apple SDK/Xcode가 없는 환경이므로 컴파일, XCTest 및 실기기 재현/검증 미실행.
- 실기기 필수 QA: iPhone/iPad 각 세로/가로/분할 창에서 재생/정지 반복(키프레임 유무, 여러 영상/PIP/효과/백그라운드), 다른 클립 선택·삭제 후 메뉴 스크롤, 각 레이어 선택/상하좌우 핸들/핀치/회전/키프레임/잠금/취소/Undo/출력, 오디오 원본 연결·독립·페이드·음악 자동 감소. Catalyst 마우스/트랙패드 검증 필요. Android 엔진 미구현 기능은 이번 변경의 대상 아님.

## 2026-12-03 — v1.1.36

- 추가 XCTest: 텍스트 너비 제한 시 줄바꿈·폰트 유지, 최소 높이 확장, 글자 크기 변경 시 상자 증가, 장시간/비선형 페이드 엔벌로프. 기존 도구명/가이드 기대값 수정.
- 검증 대상: 설정 재실행 후 지속, 동일/새 클립 스크롤, 공통 수치 초기화, 내 스타일/선택 자막 보호, 긴 텍스트/패딩/수동 폭·높이, 애니메이션 실제 구간 재생 및 저장 후 키 편집, 녹음과 페이드 -11800 오류, 원본/적용 파형과 실제 믹스·출력, PIP/스티커 드래그·크기 조절 중 프레임 보존, 4K/장시간/다중 트랙, iPhone/iPad/Catalyst 창 크기.
- 현재 작업 환경에 Apple SDK/Xcode 및 Android SDK/Gradle 없음. XCTest·Gradle·실기기·실제 출력 및 가청 결과는 미검증. Android 고급 합성 미구현.
- 정적 검증 결과: `git diff --check` 통과, `python3 ios/scripts/verify_editor_architecture.py` 통과. Xcode 컴파일을 대신하지 않는다.

## 2026-12-03 — v1.1.37

- 추가/갱신 XCTest: 대상별 도구 스크롤 제거 및 격리, 화면 폭별 남는 실제 슬롯, 15분 재개/축소된 프로젝트·잘못된 시간 클램프.
- 정적 검증: git diff --check 및 python3 ios/scripts/verify_editor_architecture.py 통과(최종 검증 후 기록).
- 실기기 QA: 재생 전 다중 영상 파형, 유·무음 및 일시 읽기 오류, 스크롤/확대 중 요청 취소, 선택된 숨은 행 자동 노출, 삭제 후 새로운 도구 위치, 메인/PIP 설정, 2개 영상 효과/필터 구간(끝 경계 포함), iPad 창 크기별 도구, 메인/레이어/텍스트/오디오 양쪽 트림·취소·Undo, 20분 영상 15분 위치 저장·복원, 일반 재생 반복 정지. Android 단일 메인 클립 위치 복원 확인.
- Apple SDK/Xcode, Android SDK/Gradle 및 기기 미가용: 실제 컴파일·XCTest·Gradle 실행 및 프레임/파형 성능 측정 미검증.

## v1.1.38 — 텍스트/키프레임 회귀 검증

- 회귀 XCTest 소스 추가: `testDraftHistoryGroupsContinuousChangesAndClearsRedoOnNewEdit`, `testDefaultTextPaddingIncreasesWithoutChangingLegacyOrCustomStyles`, `testAnimationSamplesStopWithoutChangingTimelineLoop`, `testTextHoldHorizontalDirectionAndIntentionalVerticalMove`.
- 정적 아키텍처 검사 및 git diff --check 수행. SDK/실기기 미가용으로 XCTest, Xcode/Gradle 컴파일, 레이어 재생 시작 시간, 제스처 충돌 및 화면 크기별 검증은 미수행.
- 기기 QA: 신규/기존 상자 패딩 및 출력, 연속 조절과 추가·삭제·Undo/Redo·취소·확정, 텍스트/스티커 재생 첫 버튼 및 반복 재생 지연, 모션 변경 후 메인/PIP 실제 합성, 시작/종료/반복 샘플 1회 및 다시 보기·출력, 짧은/선택 텍스트 홀드 좌우 및 세로 이동, 경계·잠금·키 시간 보존. Android 지원되는 미리보기 여백/샘플 반복 여부.

## v1.1.39 — P0 장시간 출력 및 편집 성능

- 기준 원격 main `02c0d6c`, 작업 브랜치 `fix/p0-editor-performance-stability`.
- 정적 검사: `git diff --check`, `python3 ios/scripts/verify_editor_architecture.py`, `python3 ios/scripts/verify_build_resources.py` 통과. Full 모티프 225종/GIF 60개, Lite 모티프 10종/GIF 5개.
- 추가 XCTest 8개(작성, 실행 전): 실제 진행·파일 바이트·합성 신호/0.1% 미만 표기, 177분 4K60 잠정 용량 계산, 불순서 합성 신호, 10,000 클립 검색 및 반복 소스 경계, 파형 완료 prefix, 프록시 우선순위, GIF 스타일/루프/캐시 제거 후 재디코딩, 잘못된 FPS 거부 및 짧은 실제 MP4 재시도/검증.
- QA-23c: 사용자 기기의 기존 177분 소스와 동일 설정(4K, 60fps), 충분한 저장 공간·발열 확인. 단일 영상 및 PIP/GIF/텍스트/오디오/전환 복합 케이스에서 준비·진행·바이트와 최대 RSS/발열/시간, 완성 파일의 크기·FPS·길이·오디오 동기·재생을 확인. 준비 중/인코딩 중 취소, 재시도, 저장공간 부족 및 백그라운드 유예 만료에서 부분 출력 정리 확인. 완성 영상 저장/공유 및 프로젝트·원본 보호 확인.
- QA-17/23a~b: 재생 버튼 첫 입력/반복/스크럽/초안 변경 직후 정합성 및 지연 p50/p95, 메인/PIP/텍스트/스티커, 1,000+ 클립 연속 스크롤/확대, 긴 음원 파형 부분 진행·취소/다시 표시, 여러 GIF의 캐시 정리·동일 스타일, 프록시 경로 및 공간 제한/원본 폴백, 출력 후 동일 커서 복귀. 기존 UX/Undo/Redo 포함.
- 환경: Xcode/Apple SDK, Android SDK/Gradle 및 실기기 없음. Apple 5개 구성 컴파일·XCTest 및 Android Gradle, 실측·177분 완성·저용량/백그라운드·결과 동등성 검증 전. 실제 인코더 병목 확정이나 4K60 성공 보장은 하지 않음.

## v1.1.65 — 영상 도구 적용 표시 (QA-17v)

- 기준 main `2d3ac81`, 작업 브랜치 `fix/editor-applied-tool-indicators`.
- XCTest 3개 및 JUnit 1개 추가: 기본값/수정/복원, 정적·가변 모션 구별, PIP 초기 기본값 및 전체 도구 적용 여부.
- `git diff --check`, `python3 ios/scripts/verify_editor_architecture.py`, `python3 ios/scripts/verify_build_resources.py` 통과. Apple SDK/Xcode 및 Android SDK/Gradle, 실제 기기 미가용: 앱 빌드, 새 단위 테스트 실행, 체크 위치·색상·VoiceOver/TalkBack·Undo/Redo·재실행은 미검증.
- v1.1.63~64 관련 사용자 미반영 보고: 미리보기/키 편집의 플랫폼·실행 커밋·선택한 대상·키 구간 정보를 확인한 뒤 실제 조작으로 재현해야 한다. 정적 코드 존재와 기기 결과를 동일시하지 않는다.

## v1.1.66 — 개발6 요청 및 장시간 출력 성능

- 기준 원격 main `2d3ac81`, 로컬 선행 `94b91d4`, 작업 브랜치 `fix/editor-review-and-4k-performance`.
- 정적 검사: `git diff --check`, `python3 ios/scripts/verify_editor_architecture.py`, `python3 ios/scripts/verify_build_resources.py` 통과.
- XCTest 4개 추가: plain 합성/일반 합성의 회전·레터박스 픽셀 일치, 연속 및 역방향 PCM 밸런스 참조 일치, 저장 좌표 호환/역재생 해상도·FPS, 관측 메모리·발열 최대치. 기존 실제 역재생 테스트 60fps 및 파생 파일 길이 검사 보강. JUnit 3개 추가: 2,001 키 보간, 화면 기준 좌표 및 PIP 화면 밖 배치, 역재생 설정과 길이. 적용 표시 테스트 음량 분리 보강.
- QA-17v/w: 같은 실제 실행 커밋에서 메인/PIP 속도 조절·초기화·취소·Undo/Redo·재진입, 키 위치 직접 입력/가이드·복사/붙여넣기·프리셋별 실제 곡선, 시작/종료/반복 32종 전수, 4K60/세로/회전/원본 설정 역재생, 실패/취소/디스크 및 레이어 시간 확인.
- QA-23c: 동일 기기와 매체, 177분 원본의 실제 4K60 및 동일 비트레이트/품질로 기준 main과 작업 버전 각각 실행. 단일 트랙과 복합 PIP/텍스트/GIF/오디오/전환을 비교하고 준비/인코딩/검사 시간, 결과 치수/FPS/길이/바이트, 관측 최대 메모리·발열, 합성 평균/최대, A/V 동기/재생·취소/재시도/저장 결과 기록. iOS footprint와 Android PSS는 다른 측정값이며 절대적 피크가 아니다.
- Xcode/Apple SDK/Android SDK 및 실기기 없음: 실제 빌드·단위 테스트·벤치마크·실제 재현/해결 판정은 미검증. Android 출력 FPS는 원본보다 높이지 않는 상한, 역재생 30초 제한 유지. 원격 게시 승인 대기.

## v1.1.67 — 메인 이동/연결 음성·키프레임 UI (QA-17x)

- 회전/반전 캐시 재사용, 메인 드래그 화면 기준 자동 스크롤 및 다중 배치, Apple 연결 음성 동시 이동/독립 음원 불변, 역재생 상향 및 확인 재시도, 앵커/피드백/여백/곡선 UI 변경.
- XCTest/JUnit 회귀 추가: 역재생 명시적 확대/원본/낮은 재시도 설정, 서로 다른 길이 클립의 다중 순서/연결 오디오, 가장자리 속도 및 확대 독립성.
- 정적 아키텍처·리소스 검사 및 diff 검사 통과. 현재 환경에는 Xcode/Android SDK/Swift/Kotlin 컴파일러 및 기기 없음. 단위 테스트 실행·실기기 UI·177분 4K60 성능 실측 미검증. Android 별도 연결 오디오 행 미지원 및 기존 내보내기 FPS 상한 유지.

## v1.1.68 — 곡선 탭 키프레임 미선택 안내 (QA-17x)

- main `86a3a78` 기준, 미선택 시 새 안내 문구 및 선택 시 기존 문구 유지 확인. 정적 검사 대상이며 Xcode 빌드·실기기 표시 검증은 별도 진행한다.

## v1.1.69 — Apple P0/P1 코드 및 검증 계획

- 기준 main `8dcbb53`; 브랜치 `fix/apple-editor-p0-p1-completion`. 추가 XCTest 6개: 지연 히스토그램, 177분 분석 창의 연속성, 넓은 화면 분기, CJK·구두점·자막 겹침, 위치 XY/배속 그래프, 독립 위치 경로/트림 경계.
- QA-17v/w/x: 이전 변경분 회전·반전 썸네일, 적용 표시, 연결 오디오 이동/가장자리 스크롤, 역재생 설정·취소·오류, 앵커/곡선/애니메이션, 기존 편집·저장·Undo/Redo 전수. QA-17y: 그래프 접기/열기, 두 축·단위, 정지/재생/스크럽 경로 일치·핸들 숨김·출력 미포함, 복사/붙여넣기, 후보 목록 수정 없이 취소/적용·분석 도중 revision 변경, 자막/번역 실제 지원/오류·취소/재시도. iPhone 세로/가로, iPad 전체/분할/키보드, Catalyst 창 크기·포인터/키보드 및 입력 충돌 확인.
- Apple SDK/Xcode 없음: Xcode 빌드 및 XCTest 실행, 실기기 QA 미실행. Android 제외. 아래는 실행 계획이며 측정 결과가 아니다.

### QA-23d 측정 매트릭스

| 테스트 | 입력/설정 | 기록 |
|---|---|---|
| 기준 A | main과 작업 브랜치 각각, 같은 물리 기기, 177분 3840×2160 60fps 원본 및 동일 출력 설정, 단일 트랙 | 준비/인코딩/검증 시간, 결과 치수·FPS·길이·크기, 메모리/발열, 화면·소리 동기 및 전체 파일 재생 |
| 복합 B/C/D | 동일하게 8/20/50 논리 트랙, PIP·텍스트/GIF·오디오·전환 조합, 최대 동시 활성 트랙을 별도 명시 | A와 같은 기록 + 합성 요청 p50/p95 상한/최대, 결과 동등성 |
| 편집 E | 각 프로젝트 동일 위치 60초 스크럽·30회 정밀 탐색·클립 이동/레이어·확대·키프레임, 원본 및 프록시 별도 | 편집기 더보기 → 편집 성능 기록 초기화 후 측정, 기록 복사. Xcode Instruments 별도 화면 FPS/메모리/입력 반응 기록 |
| 실패 F | 공간 부족·온도 상승·취소·재시도·화면 잠금/백그라운드 및 종료 이후 복귀 | 오류 안내, 임시 파일 정리, 원본/Undo/저장 상태, 의도치 않은 하향 변환 없음 |

인코딩 측정은 같은 원본/출력·발열 초기 조건·저장공간에서 비교한다. p50/p95는 고정 버킷 상한이며 UI FPS 또는 터치부터 실제 화면 표시까지의 지연이 아니다. 실측 표는 실제 실행 뒤 채운다.

## v1.1.70 — iPad Development Lite 런타임 진입 충돌 (QA-26b)

- 사용자 스택: `swift_getTypeByMangledNameImpl` → `specialized View.task` → `EditorView.editorPlayerLifecycleContent`. 코드 검토상 긴 중첩 타입의 런타임 메타데이터 생성이 의심되며 원인 확정은 실제 재현 필요.
- `EditorPerformanceTests.testEditorRuntimeMountAndReopenWithMedia`: 번들 영상 복사본·임시 프로젝트 라이브러리로 UIKit 테스트 윈도우에 SwiftUI 편집기를 실제 마운트 및 제거하고 재진입한다. Xcode/Apple 기기가 없어 실행하지 못함.
- 실기기에서 기존 충돌 프로젝트 및 신규 짧은 영상으로 편집 진입/닫기 3회, 회전·전체화면·내보내기 시트 열기/닫기·백그라운드 복귀, 미리보기/파형/PIP·시트/기존 이력 확인. Development Lite의 -O 최적화 유지. 동일 충돌 시 전체 심볼화 스택 및 Exception Codes로 원인 추가 분석.
- Mac에서 최적화된 구성의 단일 테스트: `xcodebuild -project ios/VideoEditApp.xcodeproj -scheme VideoEditApp-DevelopmentLite -configuration 'Development Lite' -destination 'platform=iOS,id=<DEVICE_UDID>' -only-testing:VideoEditAppTests/EditorPerformanceTests/testEditorRuntimeMountAndReopenWithMedia test`. 실제 사용 중인 기기의 UDID로 치환한다. 기존 5개 구성 컴파일 및 XCTest 별도.

## v1.1.71 — Mac Catalyst 받아쓰기 컴파일 오류 (QA-26c)

- 기준 main `2174d5c`, 브랜치 `fix/mac-catalyst-dictation-pcm-copy`. 사용자 보고: Development Lite의 EditorMediaServices.swift에서 UnsafeMutableAudioBufferListPointer 미정의 오류 2건. 해당 경로를 AVAudioPCMBuffer 타입별 채널 복사로 대체.
- XCTest 4개 작성: Float32/Int16/Int32 각각 모노/스테레오·인터리브/비인터리브 PCM, 독립 메모리·프레임 길이·빈 버퍼, 용량 부족/형식 불일치/동일 객체 거부.
- `git diff --check`, `python3 ios/scripts/verify_editor_architecture.py`, `python3 ios/scripts/verify_build_resources.py` 통과. 이 환경에 Apple SDK/Xcode가 없어 Mac Catalyst 빌드와 XCTest 실행은 미검증. 사용자 Mac에서 Development Lite 및 다른 구성 재빌드, 마이크 권한/부분 받아쓰기/중단·취소·오류 후 재시도, iPhone/iPad 동일 동작 확인 필요. Android 보류.


## v1.1.72 — HEVC/HLG/비트레이트·사진·7개 언어

- XCTest 4개 추가: 사진 논리 길이/기존 JSON/일반 영상 상한, 내보내기 옵션·평균 비트레이트 추정, 언어 fallback/리소스, 3초 사진 8초 연장+PIP/2Mbps H.264 출력 및 7초 프레임 디코딩.
- 정적 검사: `git diff --check`, `verify_editor_architecture.py`, `verify_build_resources.py`, `verify_localizations.py`. 7개 언어별 658 UI 키 및 4개 권한 키 동등성, placeholder/중복 및 프로젝트 리소스 등록. 96개 직접 UI 리터럴 미등록(동적 문자열/카탈로그 별도 검수).
- QA-23e: iPhone/iPad/Mac에서 H.264/HEVC SDR, HEVC HLG와 1/16/80/160Mbps, 480p/1080p/4K 24/30/60fps; HDR 원본·SDR 원본/텍스트·PIP·효과 혼합, 실제 10비트·HLG·Rec.2020, 색감 및 평균 데이터율, 결과 재생·오디오 싱크·저장, 취소(설정/준비/인코딩/종료)·공간 부족 및 미지원 오류. 기존 177분 QA-23c/d 진행.
- 사진 3→8/120초, 1시간 장시간 정지 이미지, 메인/PIP 변환·트림·저장·재진입·복제·분할·Undo/Redo·캔버스 회전/공간/세로; 기존 3초 영상은 자동으로 사진 처리하지 않음.
- QA-25: 7언어/시스템 자동·미지원 언어 fallback, 실행 중 전환, 저장 데이터·사용자 콘텐츠 유지, 권한 문구·레이아웃·접근성·미번역 및 번역 검수. Xcode/Apple 기기 미가용: 위 XCTest 및 기기 QA 미실행. Android 변경 없음.


## v1.1.73 — DATA-002 / QA-26d

- XCTest 5개: 파일 왕복/이력·충돌 복사본 및 그림자 파일, 변경 파일만 해시/청크 재사용·중복 방지, 원본/manifest 손상, 경로/누락 참조 거부, 로컬 cloud store 청크 복원 및 미업로드 상태 구별. Apple SDK/Xcode 없어 작성만 완료.
- 정적 검사: `git diff --check`, `verify_editor_architecture.py`, `verify_build_resources.py`, `verify_localizations.py`, `verify_backup_contract.py`.
- 실기기: 초기 iCloud 오프라인/MDM/계정 변경/공간 부족 및 Full/Lite/Catalyst 공용 container signing; 새 프로젝트/이력/사용자 글꼴 및 LUT/GIF/PIP/오디오, A→B→A, 같은 ID 충돌, 편집 재개 커서, 파일/외장 SSD/AirDrop, 삭제와 복원·버전 5/다른 기기 버전 보호, 청크 손상·누락·취소/재시도·앱 강제 종료.
- QA-23c/d와 함께 동일 177분 4K60 및 8/20/50 논리 트랙 기준으로 OFF vs ON 자동 백업, 앱이 유휴인 첫 원본 staging·증분 후 재생/스크럽/트림·출력: 프레임 FPS 및 seek p50/p95, peak RSS/디스크·발열, 청크 신규/재사용 바이트/합성 준비·인코딩/업로드 대기 시간을 분리 기록. iCloud 자체 전송은 OS 제어이므로 편집 중에도 전송이 계속되는 조건을 포함. 실제 측정값이 아님.

## v1.1.74 — DATA-003 / QA-26e

- 사용자 Xcode 스크린샷: ProjectBackupView.start catch의 암시적 error binding 충돌 2건. 명시적인 failure binding과 self.error 대입으로 수정. Swift 6 전환 경고/콘솔 별도 진단 및 실제 Xcode 빌드는 미실행.
- XCTest 6개 작성(미실행): clock skew/동시 수정·삭제 DAG 및 merge, 부모 누락·순환·다른 프로젝트·중복, header 재시도/충돌·휴지통 expiry, metadata-only local link reuse·동일 UUID, 변경 파일만 다운로드·손상 방어, 중간 종료 journal 복원.
- 정적 검사: `git diff --check`, `verify_editor_architecture.py`, `verify_build_resources.py`, `verify_localizations.py`, `verify_backup_contract.py`, `verify_sync_contract.py`. 실제 Swift compiler/Apple SDK/계정/기기 미가용.
- 실기기 행렬: A 생성/ON 후 B 홈 원격 목록(영상 미다운로드); B 열기·취소·재개; A 수정만→B dirty 없는 동작 및 동일 UUID; B 로컬 offline 수정→A 수정/생성/삭제→B 재연결, 양쪽 head 유지; 동시 삭제/승인 복원·삭제 전 미전송 데이터 보존; 충돌 확정 중 제3기기 분기 추가; 선택되지 않은 버전 독립 복사; 원격-only 삭제; 30일 expiry/로컬 청소·pending/충돌 보존. 개별 OFF·다른 Apple 계정·로그아웃·서명/MDM·용량 부족·네트워크/충전·앱 취소/강제 종료 및 중복 창/편집 중 적용 금지. 기존 백업 삭제가 동기화에 영향 없는지 확인.
- 177분 4K60·8/20/50 트랙: sync OFF/ON/backup ON+sync ON 각 peak RSS/디스크/온도/스크럽 p95·미디어 새/재사용 바이트와 업로드 대기·원격 다운로드/metadata-only 시간 분리. 실제 측정값 없음.

### QA-23f — 원본 기반 압축

- 정적 계약/아키텍처/리소스/언어/백업/동기화 검사 및 git diff --check. 합성 699.5MB 3864초 fixture 모델 XCTest(원본 데이터 미제공으로 실제 영상과 무관), 편집 시 스트림 우회 금지, AVFoundation 원본 및 재인코딩 fixture XCTest 작성.
- Apple SDK/Xcode 환경 및 실제 사용자 원본이 없으므로 빌드·XCTest·실제 용량/시간/품질·기기별 압축/177분 4K60 성능 미실행.

### QA-23g — 적응형 압축 회귀

- `verify_export_contract.py`: 실제 Swift 정책 상수를 추출한 독립 수치 모델 2,400 조합(8 원본 조건 × 4 모드 × 3 포맷 × 5 해상도 × 5 FPS), 인접 조합 증가/감소 및 상하한 예외, HDR/SDR·HEVC/H.264 보정, 목표 크기/이전 H.264 사례 통과. 합성 3520초 H.265 SDR 1.431Mbps + 오디오 128kbps: 2K60 HLG 목표 2.468Mbps / 1165.1MB, 4K60 HLG 4.928Mbps / 2269.0MB. 기존 합성 H.264 3864초: 1080p30 595.8MB. 실제 사용자의 영상 길이·색상·실제 용량은 미확인, 이 값은 실측이 아님.
- XCTest: 실제 ExportPlan 다중 소스/정지/미확인/해상도×FPS×형식×모드 행렬, 목표/수동/상하한/원본 우회, 177분 계획 길이/64비트, AVFoundation 720p 자동 목표율 및 결과 검사 추가. Xcode 및 기기 미가용으로 실행하지 못함. 2K/4K60 HLG 색감·화질·실제 파일 크기 및 177분 다중 트랙 실측 대기.

### QA-23h — 내보내기 시작 스크롤

- 정적 계약: 안정적인 진행/결과 UI ID, isExporting 시작 이벤트만 스크롤, Task.yield 이후 가시 영역 이동, 축소 모션, 오프라인 문구 제거, 기존 시스템 시트 모서리 유지.
- 기기 미실행: iPhone/iPad/Mac에서 시작 직후 진행 영역 노출, 빠른 완료/오류/취소/재시도 및 길어진 진행 상세, 수동 스크롤과 모션 줄이기 설정 확인. Xcode/Apple SDK 미가용.

## 2026-12-04 — v1.1.78 (QA-27a)

- 정적 검사 7개(`ios/scripts/verify_*.py`) 및 `git diff --check` 통과. 7개 언어 각 809 UI 키와 4개 권한 키 일치. 기존 직접 리터럴 미매칭 96개는 별도 로컬라이제이션 개선 대상.
- 최근 사용 제한·중복·삭제 항목·범위 분리, 자동 너비 90%와 글자 크기·수동 너비 보존, 트림/분할/사진 썸네일 요청 ID에 대한 XCTest 3개 추가.
- 현재 Linux 작업 환경에서 Xcode와 Apple SDK/실기기를 이용할 수 없으므로 XCTest, 실제 빌드 및 화면/프레임 확인은 미실행. QA-27a에서 확인 필요.

## 2026-12-04 — v1.1.79 (QA-26f)

- 동기화 활성화/목록 확인 사이의 자동 작업 재진입 및 취소 완료 전 수동 시작 경로 점검. 모든 관리 화면/수동 작업 전체 수명 예약, 자동 동기화 metadata 조회/백업 전송 종료 인계, 60초 제한 및 취소, 다른 수동/편집 보호로 수정.
- `git diff --check`, 정적 검사 7개 및 7개 언어 리소스(각 810 UI 키) 통과. foreground gate 다중 창, 자동 작업 종료 인계, 수동 작업 보호/취소/시간 초과 XCTest 3개 추가.
- Linux에서는 Xcode/실제 iCloud 기기 검증 미실행. 실제 자동 백업 ON/OFF, 최초 동기화 켜기, iPad 다중 창/Mac Catalyst 및 iCloud 접근 제약의 회귀 확인 필요.


## 2026-12-04 — v1.1.80 (QA-26g, QA-27a-1)

- 편집기 설정 ON/OFF가 실제 편집 세션을 busy로 거부하던 코드를 분리. 편집 중 전송 차단과 설정 변경 가능/자동 작업 인계/수동 요청 보호를 검증하는 XCTest 및 정적 검사 추가.
- 홈 대표 프레임 유효 범위 및 빨강→파랑 영상의 잔존 픽셀, 사진 캐리어 회귀 XCTest 추가. 정적 검사 7개·7개 언어 각 812 UI 키·git diff --check 통과. 기존 미매칭 직접 리터럴 96개 유지.
- Linux 환경 Xcode/Apple SDK/실기기 없음: 실제 빌드와 XCTest 실행, 사용자 iPad/iPhone/Catalyst iCloud 및 썸네일 기기 재현 검증 대기.


## 2026-12-04 — v1.1.81 (QA-02a)

- EditProject UUID 동일성은 유지하고 홈 카드/이어 편집을 내용 비교형 데이터로 분리. 이름 다이얼로그 대상·표시 분리 및 최신 ID의 이름만 저장 성공 후 즉시 게시. 이름만 변경 시 썸네일 요청 동일.
- 정적 검사 7개 및 git diff --check 통과. 3개 XCTest 추가(카드 값 변경/ID·썸네일 유지, 목록 게시·최신 편집/기존 이력·재개, 인덱스 실패/재시도). 7개 언어 리소스 변경 없음.
- Linux 환경에서 Apple SDK/Xcode/XCTest/실기기 실행 불가. QA-02a에서 실제 화면·검색·정렬·복귀 확인 필요.


## 2026-12-04 — v1.1.82 (QA-26h)

- 개별 프로젝트 일시 중지 상태를 기존 ledger 호환 optional 플래그에 저장, 대상 작업만 취소 및 재개 전 이전 작업 무효화. 부모/내용 기준/pending revision 유지, 기존 청크 재사용 및 원격 적용 제외. 상태는 실제 작업/최근 iCloud 메타데이터 관측으로 대기·중·완료·중지·실패를 구분.
- 정적 검사 7개·git diff --check·7개 언어 각 813 UI 키 통과. XCTest 4개 추가(구 ledger 및 pause 재실행/재개, 대상 작업과 빠른 OFF→ON, 실제 관측 상태 정책, 로컬 청크 부분 준비 중단 후 재사용).
- Linux 환경에서 Xcode 및 XCTest 실행과 기기 iCloud QA는 미실행. 55분 실제 영상 업로드 중 ON/OFF, iPhone 조회, 다른 프로젝트 작업/독립 백업, 원격 변경/충돌 및 종료 후 재개를 기기에서 확인해야 함. 이미 iCloud에 전달된 OS 전송 즉시 중단은 보장하지 않음.

## 2026-12-04 — v1.1.83 (QA-29)

- 사진 논리 길이 조절을 모델로 분리하고 신규 영상/사진 표식, 메인/PIP 직접 입력과 트림, 짧은 PIP 트림; Mac 컨트롤·카탈로그 크기 및 입력 정책 공통화.
- 정적 검사 7종·git diff --check 통과. XCTest 3개 추가(177분 모델/PIP·구형/신규 영상·잠금, PNG 가져오기→90초 합성 및 재실행/원본 파일 비교, Mac/모바일 크기·물리 키보드 정책). 기존 테스트의 플랫폼별 기대 크기 갱신. 7개 UI 언어.
- Linux에서 Xcode/XCTest/실기기 실행 불가. QA-29: 실제 사진 3초 연장 및 장시간 렌더링, 트림/Undo/Redo, Mac 창·도구/샘플·텍스트 입력, iPad 외장/가상 키보드 및 좁은 창, iPhone 세로/가로 회귀 검증 대기.

## 2026-12-04 — v1.1.84 (QA-12a)

- 정적 검사 7종 및 `git diff --check` 통과. 이전 카탈로그와 대조해 58개 효과음 제목·카테고리, 효과음 렌더러 불변 및 Lite 10개 선택 경로 확인. 기본 음악 0곡, 이전 음악 생성/추가 경로 제거, 음악 리소스 파일 없음, 이전 ID 및 전용 미리 듣기 캐시 정리 경로 확인. 7개 언어 각 815 UI 키 일치.
- 기존 카탈로그 XCTest 갱신 및 삭제한 음악 신규 재생/추가 거부, 캐시 정리 시 효과음·기존 프로젝트 파일/JSON 참조 보존 XCTest 작성.
- Apple SDK/Xcode 없는 Linux 환경으로 XCTest와 실제 기기 테스트 미실행. Full/Lite 음악 메뉴 빈 상태, 가져오기/녹음, 효과음 미리 듣기·추가 및 이전 음악을 사용한 프로젝트 재생/출력을 실제 기기에서 확인해야 한다. Android 내장 음악 없음, 변경 없음.

## 2026-12-04 — v1.1.85 (QA-26i)

- 정적 검사 7종 및 git diff --check 통과. 7개 언어 각 838 UI 키/4개 권한 키 일치. 기존 미등록 직접 UI 문자열 96개는 별도 개선 대상.
- XCTest 3개 추가: 기존 ledger 자동/수동 기본값·설정 영속 및 연결/완료 시각 보존, 동기화 관리 화면과 백업/명시 작업 게이트, 독립 네트워크·충전·열·편집 정책.
- Linux 환경에서 Xcode/Apple SDK/XCTest/실기기 불가. 자동/수동 실제 업로드·다운로드, 설정 화면 자동 진행, 모드 전환 중 지연 결과, 프로젝트 2개 이상 수동 한 번 실행, 앱 비활성·전원·Wi-Fi 및 Mac Catalyst 기기 QA 대기. OS가 전달받은 업로드의 즉시 중단/백그라운드 완료는 보장하지 않는다.

### v1.1.85 통합 회귀 확인

- 내장 음악 제거 커밋 `ba2b151`과 동기화 커밋 `31e5905`의 병합 충돌 12개(문서 5개, 번역 7개)를 모두 양측 내용 보존 방식으로 해결. 통합 사양서 v1.1.85.
- 통합 트리에서 정적 검사 7종 및 git diff --check 통과, 7개 언어 각 839 UI 키/4개 권한 키 일치. 기존 내장 음악 제거 및 자동/수동 동기화 경로, 양측 XCTest 소스 보존. Apple SDK·실기기 검증 대기.

## 2026-12-04 — Apple 다국어 확장 (UX-008, v1.1.86)

- 기준: 통합 main `4074fee`; 작업 가지 `fix/complete-apple-localization`. Linux 환경으로 Xcode/Swift/Apple SDK 미설치.
- 정적 검사: `ios/scripts/verify_*.py` 7종 PASS (백업, Full/Lite 자원, 편집 구조, 최근 레이아웃, 출력, 다국어, 동기화). `git diff --check` PASS.
- 다국어: 7개 언어 모두 UI 2,083개 및 권한 설명 4개. 키 일치, 중복/빈 값, 번역 및 포맷 인자 일치, Xcode 리소스 등록 확인. 내장 카탈로그 표시 키 863개 검사 PASS (음원·필터·전환·효과·스티커·GIF). 기존 좁은 직접 한국어 UI 검사 누락 96개 → 0개.
- 실패 검증: 임시 새 한국어 UI, 새 영어 모델 제목, 독일어 키 삭제, 영어 포맷 인자 타입 변경, Lite 스티커 새 제목을 각각 넣으면 모두 검사 실패. 검증용 파일과 변경은 원상복원한 뒤 다시 PASS 확인.
- 넓은 검사: 기존 미분류 파일/키 742쌍, 776회(실제 UI 후보와 내부 식별자·검색어가 혼재). 신규 누락 0개, `--strict-complete`는 의도대로 실패. 이 숫자는 미번역 화면 수가 아니다. 기존 후보를 감축하기 위한 명시적 목록을 추가했다.
- XCTest: 등록 언어/리소스, 포맷·파일명 보존, 현재 언어와 원문 양쪽 카탈로그 검색, 카탈로그 키 모두 존재, Undo/Redo 표시 테스트를 소스에 추가했다. 실행/컴파일 미검증. iPhone/iPad/Mac Catalyst 전체 화면과 접근성, 줄바꿈·번역 품질 검수 및 완전 커버리지 gate는 남아 있다. Android 변경 없음.

## 2026-12-04 — Apple v1.1.87 자동 편집·자동 자막·iPad/Mac
- QA-30 정적 검사: 분석 설정 전달/검토 전 비변경, 명시적 확정·스냅샷·Undo, 범위/혼합 오디오 분할·온디바이스 인식, 파일 가져오기·화면 적응·키보드 경로 확인. 기존 QA-27a 최근 사용 검사도 확정 이후 기록 여부를 확인하도록 갱신.
- 다국어: 7개 언어 각 2,123 UI 키/4개 권한 키, 863 카탈로그 표시 키, 직접 한국어 UI 미등록 0, 신규 후보 증가 없음. 기존 미분류 729 쌍/761회는 실제 UI 여부 검토 필요.
- XCTest 회귀 5개 추가: 개별 삭제/분할 검토, 분석 기준 변경, 트림/배속 및 혼합 창, 자막 선택/수정/범위, iPad/Mac 창 및 60fps 키 이동. Linux에서 Apple SDK/Xcode가 제공되지 않아 컴파일 및 실행하지 않음.
- 실제 iPhone/iPad/Mac Catalyst 파일 접근, 창 변화·키보드/포인터, 무음·음악·배속·긴 영상·다국어 음성 모델 및 출력/Undo 검증 필요. Android 변경 없음.

## 2026-12-04 — v1.1.88 QA-31
- 정적 검사: 공통 가속식·포인터 좌표·16ms 세션·실제 변위만 누적·완료/취소 및 창 폭 변경·48pt 미만 손잡이 표시/히트 연결 확인. 기존 8개 검사 스크립트 실행 및 다국어 신규 누락 0 확인.
- XCTest 4개 등록: 확대 축소와 좌우 속도, 프로젝트/원본 한계 누적 방지 및 반전, 선택 경계만 변경, 초단문 막대 양쪽 히트 영역. 현재 Linux에는 Xcode/Swift SDK가 없어 컴파일 및 실행은 미검증.
- 실제 iPhone/iPad/Mac Catalyst에서 긴 영상 및 다중 레이어의 양쪽 트림·홀드 이동, 좁은 막대, 키프레임/잠금, 원본/프로젝트/인접 오디오 경계, 커서·프리뷰·취소/Undo/Redo·회전/분할/창 크기, FPS/메모리 확인 필요.

## 2026-12-04 — 24곡 브랜치 febb0e8 (당시 v1.1.86) (QA-12a)

- 정적 검사 7종 및 git diff --check 통과. Full 24곡(12개 카테고리, 19.02 MiB)/Lite 5곡(5개 카테고리, 4.15 MiB)과 실제 파일 SHA-256, 원본/대표 파일 바이트·메타데이터 일치, 다국어 제목 및 5개 Xcode 구성의 리소스 등록/상대 모드 제외 확인. FFprobe에서 AAC-LC/44.1kHz/스테레오 및 길이 오차 0.15초 미만 확인, FFmpeg로 원본 M4A 24곡 전체 오류 없이 디코딩. 기존 58개 효과음 정의·ID/파일명·생성 코드 및 이후 프로젝트 로직 불변 확인.
- 카탈로그/검색/즐겨찾기 필터 XCTest 갱신, 다국어 표시와 AVAudioPlayer 읽기, 번들 직접 미리 듣기/프로젝트 원본 복사·재사용 XCTest 2개 신규. 기존 폐기 음원·효과음·프로젝트 데이터 보존 XCTest 유지.
- Apple SDK/Xcode 없는 Linux 환경에서 실제 앱 빌드·XCTest·기기 미리 듣기/파형/트림/페이드/반복·내보내기/백업·동기화 검증 및 빌드 시간·설치 크기 측정은 미실행. Android와 별도 400종 음악/효과 팩 보류.

## 2026-12-04 — v1.1.89 오리지널 BGM 100곡 (QA-12a)
- 최신 main `446b914` 및 기존 BGM 24곡 브랜치 `febb0e8` 통합. 충돌 7개(문서 5개, Swift 2개)에서 기존 QA-30/31 및 7개 언어 검색/표시 로직 보존.
- Full 100곡(20개 분류 각 5곡, 88.00 MiB), Lite 5곡(4.15 MiB), 총 92.75분. 두 원본 ZIP의 100개 ID/파일명/크기/SHA-256 전부 일치, 기존 24곡 및 Lite의 원본 바이트 불변. 7개 언어 제목/분류 및 Lite 메타데이터 일치.
- FFprobe 100곡 AAC-LC/44.1kHz/스테레오, 최대 카탈로그 길이 오차 0.005초; FFmpeg 오류 엄격 모드로 전곡 디코딩 통과.
- 기존 정적 검사 8종 전체 PASS, 다국어 신규 누락 0(이전 미분류 729쌍 유지), Full/Lite 번들 등록·제외 검사 및 원본/검색/언어 선택/파일 복사·효과음 보존 XCTest 사례 갱신. XCTest는 소스 등록만.
- Linux 환경에 Xcode/Apple SDK 없음. 5개 실제 구성 빌드, XCTest, 기기별 미리 듣기·파형·검색 및 언어 전환, 타임라인 편집·내보내기·백업/동기화, 설치 크기/빌드시간 확인 필요. Android 및 400종 팩은 보류.

## 2026-12-04 — v1.1.90 QA-26j

- 최신 main `04173aa`의 100곡 BGM 통합 위에서 동기화 작업 재통합. `ios/scripts/verify_*.py` 8종, `git diff --check` 통과; Full 100곡(88.00 MiB)/Lite 5곡(4.15 MiB), 7개 언어 키 2165개씩, 신규 누락 0. 기존 미분류 현지화 후보 729개는 그대로 남으며 전체 엄격 현지화 검증 완료로 간주하지 않는다.
- XCTest 신규 등록: legacy 저장 옵션 호환/자동 보관·제외/신규 연결 정책, 안전한 로컬 제거 및 같은 UUID 재설치. 기존 계보·중단·journal·증분 테스트는 보존.
- 기기 QA: iPhone/iPad/Mac 같은 계정, 최초/재동의, 자동·수동 및 필요 시/모두 보관, 원격 목록 재실행/오프라인/검색 정렬, 추가 미디어, 개별·전체 sync, 저장 부족/로컬 변경/원격 충돌/제거 취소 및 재시작, 두 버전 보관 중 새 head, 30일 휴지통/독립 백업, 7개 언어·창 크기, BGM 포함 내보내기. 177분 4K60 동일 기기 ON/OFF 프레임 드롭/메모리/CPU/전송/열/배터리 측정.
- Linux 작업 환경에 Apple SDK/Xcode/Swift compiler 및 실제 iCloud 계정·기기 없음. XCTest 및 실기기 동작/성능 수치는 미검증, 정적 검사를 실측으로 대체하지 않는다.

## 2026-12-04 — v1.1.91 QA-32 (Apple 재생 응답성)
- 사용자 보고: Mac 단일 15분 영상, Space 및 마우스 정지 시 수 초 뒤 아이콘 변경. 코드에서 긴 메인 클립의 전체 논리 폭 View·반복적인 전역 playhead 갱신·미디어 디코더 경쟁 경로 확인. 실제 원인/병목 비중은 기기 측정 필요.
- 정적 검사 8종 및 git diff --check, QA-32 독립 좌표 모델 336개 조합 통과. XCTest 4개 작성: 적응형 갱신/지연 이후 최신 샘플, 15/177분 화면 폭·좌표·경계, 원본 썸네일 셀 격자, 정지 상태 관측/콜백 기록 분리. Apple SDK 없는 환경이라 Swift 컴파일/XCTest 미실행.
- 실기기에서 편집기 상단 더보기 → 편집 성능 기록 초기화 → 동일 15분 영상 재생/정지 20회 → 편집 성능 기록 복사. 정지 버튼/Space 각각 테스트하고 영상·소리·아이콘의 실제 정지 및 재개 시각, 현재 위치·이전 프레임 노출 여부 확인. Instruments Time Profiler/Animation Hitches로 실제 입력 지연 및 수동 스크롤 FPS 확인. 일반/복합 레이어·4K60·긴 영상·Source/Proxy 기존 모드·Full/Lite·iPhone/iPad/Mac Catalyst 회귀. 측정치와 목표 달성 여부는 미확인.

## 2026-12-04 — v1.1.92 Full BGM 선택 빌드 (QA-12a)
- 원본 100곡(88.00 MiB) 및 Lite 5곡(4.15 MiB)의 메타데이터/파일/SHA-256 검사 통과. 기본 선택 100곡.
- Python 패키징 회귀 4개 통과: 전체→2곡(1.58 MiB)→3곡(2.38 MiB)→0곡→1곡→Lite 변경 시 물리 파일·카탈로그 일치, 기존 유지곡의 수정 시각 불변, 잘못된/중복 파일명 거절, 원본·Lite 경로 보호.
- Xcode 등록된 실제 셸 명령을 Linux 임시 모의 .app에서 Full(Catalyst 경로) 및 Lite(iOS 경로)로 실행하고 `verify_build_resources.py --app` 검사 통과. 기존 정적 검사 8종 통과(다국어 신규 누락 0), git diff --check 통과.
- 실제 Xcode 빌드·XCTest·Archive 코드 서명·기기 설치 및 실제 앱 크기/기존 프로젝트 재생은 환경 제약으로 미실행. Android 보류.

## 2026-12-04 — v1.1.93 QA-33

- 정적 검사 8종 통과(다국어 신규 누락 0, 기존 미분류 후보는 별개). QA-32의 뷰포트 좌표 336건 보존, QA-33 원본 부하/해상도·재생 우선·캐시/기기 경고 연결 및 밀도 수치 모델 80건 통과; git diff --check 통과.
- EditorPerformanceTests: 기존 가시 범위·안정 셀 identity 테스트 갱신, 원본 해상도/FPS/길이/바이트/리소스별 밀도/경계, 파생 캐시 재오픈·키 무효화·LRU 제외·손상 복구 XCTest 2개 등록. Linux에서 Apple SDK/XCTest 미실행.
- 실기기: 동일 프로젝트/기기 cold/warm 15분/177분 4K60, 1080p·8K·사진, 다중 클립/트랙, 저전력/발열/메모리/디스크 부족, 빠른 스크럽/줌/트림, 20회 반복 재생·정지와 버튼 관측/영상 FPS, 메모리/CPU/GPU, 앱 재실행/원본 교체/출력 비교. 실제 개선율 미측정; Android 보류.

## 2026-12-04 — v1.1.94 QA-33a

- 정적 8종 통과, 최신 Xcode BGM build phase 실제 정의/연결 및 중복 ID 검사로 변경(Catalyst/Full/Lite 원본 보존), BGM 패키징 시험 통과, diff --check 통과. 재생/스크럽 상태의 완전 차단 제거 및 task ID 안정, 디코더 휴지 시간·실패 복구·대표 범위/캐시 인덱스 정적 검사.
- XCTest 2개 등록: 작업 정책/시간 포함 경계와 실제 1초 영상의 busy·limited 가시 셀 연속 생성, 메모리 적중/유효 대표·잘못된 시간 배제. Linux에서 실행 불가. 실제 15분 4K 영상 cold/warm·앱 재실행·스크럽/줌/정지 전환의 빈 썸네일 및 버튼 latency/FPS 비교 필요.

## 2026-12-04 — v1.1.95 QA-33b

- 정적 검사 8종 및 BGM 패키징 4개 시험, git diff --check 통과(다국어 신규 누락 0). QA-33b 메타데이터 선행 조건 제거, 직접 URL generator, 가시 셀 실크기 및 이미지 렌더링, 캐시 기록과 표시의 분리, 실제 픽셀 검사 등록 확인. QA-32(336건)/33(80건) 수치 모델 및 QA-33a 유지.
- XCTest: 기존 busy/limited 영상 테스트가 메타데이터 캐시 미생성 상태에서 성공해야 함. 신규 `testClipThumbnailStripRendersRealVideoPixels`는 실제 생성한 3초 영상 스트립을 앱 호스트에 표시하고 왼쪽·중앙·오른쪽의 원본 색상 픽셀까지 검사한다. Linux 환경에서는 Swift/Xcode 빌드 및 XCTest를 실행하지 못했다.
- 실제 사용자 환경의 전체 미표시 원인은 아직 확정되지 않았다. 동일 프로젝트를 재실행하고 메인 영상의 모든 가시 장면 표시, 이동·줌·재생/정지, 15분/177분·4K60, 사진/회전/반전, cold/warm 캐시 성능을 확인해야 한다.

## 2026-12-04 — v1.1.96 전체 맞춤 탐색 및 텍스트 분할 (QA-34)
- 최신 main `cc4dae7`의 실제 장면 표시 복구(QA-33b), 기존 가시 썸네일 채우기 및 BGM 빌드 ID 검증 수정과 `40854e1`의 QA-34 구현 보존, 문서 및 정적 검사 충돌 통합.
- 정적 검사 8종 및 BGM 패키징 회귀 4종 통과. 다국어 신규 누락 0. QA-34 전체 맞춤 중심 제한/좌우 끝/초기 좌표/플레이헤드 가시성 420건의 수치 모델과 가로 팬·눈금·스냅·분할 모델/기본 도구/Undo·프리뷰 연결 점검 통과.
- XCTest 4개 등록: 전체 맞춤 0.2초~177분/창 폭, 이동·해제·스냅 좌표, 같은 행/내용/자막 정보/모션·애니메이션 및 경계 인덱스·JSON 재열기, 잠금/숨김/스티커/잘못된 시간·재분할. Linux에 Apple SDK/Swift 컴파일러가 없으므로 XCTest는 미실행.
- 실제 Xcode 5개 구성, iPhone/iPad/Catalyst 가로 탐색/마우스·터치/창 크기/트림, 텍스트 분할의 독립 편집·Undo/Redo/출력 연속성 검증 대기. Android 보류.


## 2026-12-04 — v1.1.97 프로젝트 중심 홈 (QA-02b)
- 기준 main `7901495` (QA-33b/QA-34 통합)에서 HomeView 표시와 테스트만 변경. 프로젝트 저장/미디어 엔진/백업·동기화 실행 로직 및 Android 보류 유지.
- 정적 검사 8종(기존 DATA-003·QA-02a·QA-27a 및 최신 QA-33b/34 포함), BGM 패키징 4개 시험, git diff --check 통과. 다국어 신규 누락 0. QA-02b 정적 연결/단일 생성·최신 ID·16:9·동기화/오류 보호 및 폭 수치 모델 5284건 통과.
- 기존 등록 ProjectModelTests에 열 수(좁은 창·iPhone/iPad/Mac·접근성 크기) 및 최신 로컬 ID(빈 목록·순서·동일 날짜·삭제/재편집) XCTest 2개 작성. 기존 UI 스모크 소스의 홈 ID도 갱신(별도 UI 테스트 타깃 미등록). Linux에 Apple SDK/Swift 컴파일러 없음, 실제 SDK/XCTest 및 UI 미실행.
- 실기기: 빈/다수·이름 변경·복제·삭제/검색/정렬·최신 표시/메뉴 터치, iPhone 세로/가로·iPad 분할/가로·Mac 좁은/넓은 창, 7개 언어·Dynamic Type·테마 및 클라우드 전용/충돌·자동/수동·작업 중 취소와 실제 편집기 진입 검증 필요.

## 2026-12-04 — v1.1.98 QA-35
- 기존 QA-02b/32/33a/33b/34 및 모든 정적 검사 8종과 BGM 패키징 테스트 4종, git diff --check 통과. 보조 레이어 뷰포트, 512 좌표 및 2,468 마커 범위 수치 모델, 색인/캐시/디코더/합성 준비 경로 점검.
- XCTest 6개 등록: 긴 보조 레이어 경계/키 좌표, 2,400+ 자막/50 PIP 색인과 수정 revision의 전체 스캔 비교, 24,000 key 가시 범위, 파형 파일 cache reopen/eviction/corruption, 합성 진행 cadence, 실제 짧은 영상의 정지 디코더 취소/복구. Linux에서 Apple SDK/XCTest 미실행.
- 15분·177분 4K60/8·20·50 트랙 실제 기기 동일 설정 성능 검증 대기. 특정 FPS·정지 지연·개선율 및 열/메모리 보장하지 않는다. 실제 출력 해상도/FPS/HDR·시간/A/V 등 회귀 확인.

## 2026-12-04 — v1.1.99 QA-36
- 실행: `bash ios/scripts/run_static_regression.sh --baseline-ref 823ec53` — 8개 정적 검증 모두 통과, BGM 패키징 4개와 현지화 계약 양성/음성 6개 테스트 통과. 각 언어 동일 2,842 UI 키 및 4 권한 키, 863 카탈로그 표시 키, Full/Lite BGM 100/5곡, 후보 0. 기존 727개 부채 제거. Android 변경 없음.
- 신규 XCTest: 사용자 입력/파일명 보존과 원본 소리 표시, 7개 언어 편집기 재진입/원본 파일 보존, 인덱스 쓰기 실패 시 저장/삭제/복제/가져오기 및 재시도 보호. 테스트 코드는 추가했으나 Apple SDK가 없어 실행하지 못했다.
- Mac 명령: `bash ios/scripts/run_apple_regression.sh` (필요 시 FRAME_SIMULATOR_UDID 지정). CI 수동 실행도 가능. 실기기 전체 메뉴/언어별 자연스러움·줄바꿈/VoiceOver, iCloud·미디어 입출력·QA-35 4K 장시간 등은 별도 기기 검수 필요.

## 2026-12-04 — v1.1.100 QA-37
- 실행 `bash ios/scripts/run_static_regression.sh --baseline-ref a074e4d`: 9개 정적 검증, Python BGM/현지화 테스트 10개 전부 통과. 7개 언어 UI 2,874 키/권한 4, 후보 0. 신규 문맥 창·번호 경계 검증/개별 fallback/그룹 UUID·트랙·저장/Undo 경로 검사 포함.
- 신규 Swift XCTest 7개: 행·언어·시간·크기 제한/변형 번호 경계, 그룹 출처·별도 행·JSON, 잠금/숨김/원문 보호·SRT, 1:1 재번역/ID 순서/기록 round-trip 및 레거시. 테스트 코드는 추가했으나 Apple SDK가 없어 실행하지 못했다.
- 실기기: `bash ios/scripts/run_apple_regression.sh` 및 실제 모델 설치/번역·문맥 ON/OFF 비교·fallback·취소·재번역·SRT·편집기 저장/Undo·7개 UI 언어/레이아웃 검수. 문맥 품질과 실제 엔진 지원은 미검증.

## 2026-12-05 — v1.1.101 HOME-001/QA-38
- 기준 main `1e19a01`; v1.1.97의 홈 표시/관련 테스트만 역적용하고 이후 현지화·편집/저장·동기화/자막 그룹 변경 유지. QA-02b 디자인 전용 시험은 철회하고 QA-02a 및 QA-38로 복원 화면을 검사한다.
- `bash ios/scripts/run_static_regression.sh`: 9개 정적 검사, BGM/현지화 Python 시험 총 10개 통과. 7개 언어 2,876 UI 키/권한 4, 신규/기존 미번역 후보 0. 순차 호출 순서·비인라인 경계, 원래 홈 및 QA-26b/QA-33b/QA-35/36/37 연결 회귀 포함.
- `testEditorRuntimeMountAndReopenWithMedia` 수정: 기존 실제 앱 호스트 및 7개 언어 반복 진입에 각 레이아웃 5회, 원본 바이트/창 연결 확인 추가. Linux에 Xcode/Swift 컴파일러 및 기기가 없어 Apple SDK/XCTest/실제 스택 측정은 미실행.
- 실기기: iPhone Development Lite 동일 프로젝트와 신규 프로젝트 반복 열기/종료, 방향 전환·재생·트림·미디어/자막 그룹/시트/내보내기 및 Android 제외 iPad/Mac/타 빌드 구성. 기존 디자인·7개 언어·지속 저장/동기화 확인. 오류가 다시 나타나면 전체 LLDB backtrace와 scheme 기록.


## 2026-12-05 — v1.1.102 QA-39 (TL-001, EDIT-002, HOME-001, UX-012)
- 환경: Linux, Swift/Xcode 및 Apple 시뮬레이터/실기기 없음. `bash ios/scripts/run_static_regression.sh --baseline-ref HEAD` 전체 통과(7개 언어 strict, 패키징 4개/현지화 계약 6개, QA-39 정적 연결 및 1,120 수치 참조 케이스 포함).
- 신규 XCTest: 프로젝트별 배율 저장/복원/삭제, 원본 프레임 및 리플 배속 매핑/곡선/PIP, 시각 설정별 커버 키. 기존 실제 트림/사진 디코드 시험에 회전 방향·크롭/스케일/불투명도/마스크의 픽셀 결과 검증 추가. 미실행.
- 실제 Apple 빌드·기기 및 장시간 영상의 커버 렌더링 지연은 확인 전. iPhone/iPad/Mac 상세 초기화 고정 위치 및 개별 범위/확인/취소/Undo 검증 필요. Android 보류.


## 2026-12-05 — v1.1.103 QA-40 (HOME-001, PREVIEW-001, TEXT-001, UX-012)
- Linux에서 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref HEAD` 통과: 7 언어 strict 0 신규 누락, 패키징 4/현지화 계약 6 테스트, QA-39 및 QA-40 25 스타일/70 후보/675 좌표 참조 케이스 포함.
- 신규 XCTest 4개: 25 프리셋 저장 왕복/픽셀 샘플·기존 시간/키/글꼴 보호, 실제 설치 폰트/표시 ID, 결정론적 알파 마스크 768→240 실제 커버 픽셀 및 실패/미검출 캐시 정책, SwiftUI ImageRenderer 영상 경계 부분/전체 클리핑. Swift/Xcode 없음으로 미실행; 실제 Vision 인물/피사체 인식 및 기기 UI/속도 별도 검증.

## QA-41 — 음성 생성 및 오버레이 애니메이션/변형 (2026-12-05)
- 정적: `run_static_regression.sh` 및 `verify_overlay_animation_speech_ui.py`, 7개 현지화 검사.
- XCTest 등록(Apple 실행 미확인): 변환 전후 표본 자세/기존 키/비영향 채널/JSON/미확정 원본, 분할 반복 위상·연속 회전·긴 구간 제한, 밀집 마커 표시, 위치 포함/미포함 초기화.
- 기기 필요: iPhone/iPad/Mac Catalyst에서 실제 설치 음성의 지역/음성 선택·출력·취소, 텍스트 변형/스티커 조절 초기화·Undo, 각 시작/종료/반복 저장→키 편집 즉시 표시·재편집·취소·개별 키 수정·출력 프레임 비교, 긴 반복 표시 및 직접 조작 성능. Android는 별도.

## QA-42 — 동적 현지화 및 애니메이션/추적/공통 UI (2026-12-05)
- `bash ios/scripts/run_static_regression.sh`: 현지화 7개 언어 2,890개 UI 키/권한 4개, 미등록 후보 0, 기존 정적 계약 및 신규 QA-42 검사, BGM 패키징 4개/현지화 계약 6개 통과.
- 신규 `testSavedOverlayAnimationKeyframesRoundTrip`, `testTrackingRemovalPreservesManualKeys`, `testAnimatedCoverUsesVisibleTime` 등록. 현 환경은 Apple SDK/Xcode가 없어 XCTest는 실행하지 못함.
- 기기 QA: 7개 언어의 진행 팝업·접근성·수치 입력/길이, 첫 클립 페이드/슬라이드/트림·배경 제거 홈 커버, 음성 변경 시 중지/무파일/닫기, 추적 재적용/해제/Undo 및 수동 키, 텍스트·스티커 애니메이션 선택 즉시 마커/저장·재진입·상세 취소/키 수정·Undo·출력, 캔버스 우측 삭제 및 마지막 영상, 배속/회전/크롭/효과/전환 값과 취소. 실제 4K/장시간 성능 계측 대기.

## 2026-12-05 — v1.1.106 QA-43
- 최신 main `d5162d6` 기반으로 기존 QA-42와 광고 변경 통합. Google Mobile Ads SDK 13.13.0 패키지 공식 태그 존재 확인. 정적 전체 회귀 및 AdMob 빌드 구성/ID 격리/결과 전달 계약 통과. 구성/전달·중복 차단/화면 크기 XCTest 3개 등록.
- Linux 환경에서 Xcode/Swift Apple SDK 실행 불가: 패키지 해석/컴파일·실행/XCTest 및 광고 응답, 실제 기기 화면, Catalyst 빌드, UMP/서명은 미검증. [QA-43 절차](ios/ADMOB.md).
- Android ID만 기록, 구현 미진행.

## QA-43b — GoogleMobileAds 패키지 해석 보강 (2026-12-05)
- main `a6d8f53` 기준. 공식 Google Mobile Ads 13.13.0 및 UMP 3.1.0 Git 태그, manifest 제품, 의존 범위와 커밋 해시 확인. 공유 Package.resolved 추가 및 프로젝트/타깃/제품/Frameworks 연결 정적 검사 강화. 광고 정책과 번들 ID 불변.
- 실제 Xcode Missing package product 원인은 패키지 해석 로그 없이 확정 불가. Mac에서 패키지 해석 및 DevelopmentLite 빌드 재확인 필요. 절차는 [AdMob 사양](ios/ADMOB.md).

## QA-43c — GoogleMobileAds SDK Swift API (2026-12-05)
- iPad DevelopmentLite 빌드에서 `startMuted` 명칭 변경 진단을 확인. 공식 Swift API `shouldStartMuted`를 적용하고 계약 검사 추가. 실제 Xcode 재빌드 및 광고 표시는 별도 검증.

## QA-44 — Apple 한국어 표시 경로 전수 감사 (2026-12-05)
- `bash ios/scripts/run_static_regression.sh`: 7개 언어 각각 UI 키 2,893개와 권한 4개, 카탈로그 863개 표시 키, 직접 미등록 후보 0; 모든 기존 계약 및 신규 QA-44 토큰 검사(86개 Swift 파일/46,837줄, 정상·부정 사례 21개, 간접 표시 계약 14개), BGM 4개와 현지화 계약 6개 통과.
- 새 모델 XCTest 2개 등록: 파생 편집 라벨·언어 전환 시 저장값 보존, 구버전 분리 오디오 접미사의 모든 지원 언어 조합. 정적 등록 확인만 수행.
- 이 환경은 Linux로 Apple SDK, Xcode 빌드/XCTest 및 실기기 7개 언어 UI, 실제 VoiceOver/시스템·광고 문구는 검증하지 못함. 토큰 검사만으로 모든 동적 데이터 경로의 완전성을 보장하지 않음.


## 2026-12-05 — QA-45 Apple 타입 기반 현지화
- `bash ios/scripts/run_static_regression.sh`: 전체 정적 검사 통과. 7개 언어별 UI 키 2,893개, 포맷 인자/카탈로그/리소스 등록, 생성기 재현성, Swift 정적 참조와 표시 경로 및 비표시 예외 검사, 기존 편집/저장/출력 계약 회귀. BGM 4개·현지화 계약 6개 Python 테스트 통과.
- 기존 한국어/신규 영어 편집 종류 및 효과음·애니메이션 기록 변환, 음원 표시 라벨의 모델 XCTest 추가. Linux에서는 Apple SDK/Xcode 빌드·XCTest 실행·실화면·실제 속도 측정 불가. 최신 앱에서 구버전 데이터 읽기 계약을 구현했으나 실제 저장 파일/기기 검증은 대기.


## 2026-12-05 — QA-46 Apple 메인 클립 타입 검사 시간 초과
- 사용자 Xcode DevelopmentLite 빌드에서 타임라인 클립 `clipTile`의 Swift 타입 검사 시간 초과 확인. 독립 불투명 뷰 함수, 명시적인 CGFloat/Bool/String 타입 및 분리된 접근성 표현식으로 변경. 기존 QA-32/33의 썸네일, 트림 조건, 선택 및 키프레임 계약을 분리된 코드에 맞춰 유지하고 QA-46 정적 계약 검사를 추가.
- 전체 정적 회귀 검사 통과. Apple SDK가 없는 Linux 환경으로 Xcode 실제 컴파일 및 런타임 확인은 미실시. DevelopmentLite로 재빌드하여 진단 제거를 확인해야 한다.


## 2026-12-05 — QA-47 미디어 선택/자동 자막
- 신규 정적 계약: 사진첩/파일 분기·레이아웃 개수·드래그 제스처/자동 스크롤·선택 취소·온디바이스/중첩/오디오 전용 합성/실패 구간 검토·재시도. 독립 Python 모델 2,640개 드래그 사례, 804개 45초 이내 인식 창 통과. 전체 정적 회귀, 7개 언어 2,900개 키, BGM 4개/현지화 6개 테스트 통과.
- XCTest 추가: 양방향 선택·개수 제한, 중첩 타임스탬프 소유 및 재시도 범위, 검토 행 수정/제외 보존, 공유 메인/PIP 시간 계산. 기존 실제 AVAsset 원본/분리/음소거 합성 테스트에 오디오 전용 합성 비교 추가. Linux에서 XCTest/SDK 실행 불가.
- 실기기 검증: iPhone/iPad 파일 선택 취소/성공/권한 거부/PIP 인원 제한, 사진첩 탭/앨범/드래그 방향·스크롤·45초 경계, 한국어/영어/일본어 인식, 15분 이상 전체 믹스 처리 시간, 강제 오류 후 재시도/검토 편집 보존, 음소거/배속/분리 원본/무음 끝 구간, 자막 취소/Undo. 실제 성능·인식률 개선 수치 미측정.


## 2026-12-05 — QA-48 공통 앱 아이콘
- 7개 RGB 픽셀 크기/무알파/검정 외곽/원본 재생성 일치, Mac 아이콘 10개 슬롯 및 iOS 1024px, Full/Lite 앱 구성 5개와 Resources 타깃, Android 적응형 66dp 원형 안전 영역 및 런처 매니페스트 정적 검사 통과. 전체 정적 회귀 검사(원격 main 기준 비교 포함) 통과.
- Linux 환경에서 Xcode/Android Gradle SDK 빌드 및 iPhone/iPad/Mac Dock/Android 기기 런처 확인 미실시. 시스템 마스크·사용자 테마 적용 모습 확인 필요.

## 2026-12-05 — QA-49 미디어 선택 제스처 및 마름모
- 전체 정적 회귀(`bash ios/scripts/run_static_regression.sh --baseline-ref origin/main`) 통과. 기존 2,640개 드래그/804개 자막 구간에 더해 835개 셀의 미리보기/44pt 배지 영역 분할, 드래그 시작 시 하단 스트립 가시성 고정, 팬 우선순위/자동 스크롤 제거/기능 및 마름모 색상 계약 검증.
- `testMediaPickerControlsHaveDisjointHitRegionsAndFrozenSelectionStrip` XCTest 추가(등록 정적 확인). SDK 미설치 Linux로 Xcode 빌드/실제 터치 테스트 미실행.
- 기기 검증: iPhone/iPad에서 세로 스크롤, 양방향 선택 드래그/중간 재진입/가장자리/첫 선택/마지막 해제 중 격자 위치 고정, 선택 숫자 및 스트립 X 클릭 시 미리보기 미출현, 썸네일 탭 미리보기/재생, 이동/개수 제한/취소, 일반 화면 마름모 채움 및 기본색·보라색/키 추가·삭제·상세. 광고 QA-43 기존 정책 유지.

## 2026-12-05 — QA-50 일반 편집 배너 확대
- 전체 정적 회귀 검사(`bash ios/scripts/run_static_regression.sh --baseline-ref origin/main`) 통과. 광고 ID/동의/내보내기 계약 유지, iPhone/iPad 세로·가로 7개 적합 크기/2개 극소 창 기준, 표준 및 적응형 크기 대체, 20pt 분리/최소 편집 높이 230pt, 재생 및 SDK 준비와 레이아웃 분리 계약 검증.
- `testFrameAdLayoutOmitsEmptyHomeAndConstrainedEditor` XCTest 확장. Linux에서 Apple SDK/Xcode 빌드 및 XCTest·실기기 배너 수신/레이아웃/성능 미실행.
- DevelopmentLite 실기기: 재생/정지 반복 및 스크럽/트림, iPhone/iPad 회전·분할창, SDK 준비 지연 및 광고 실패에서 슬롯 유지/안전 간격/편집 도구와 타임라인 접근성, 전체 미리보기/전용 편집/내보내기 등 제외; 실제 노출은 광고 서버/동의 상태에 의존.

## 2026-12-05 — QA-51 전체 편집 도구 통합
- 전체 정적 회귀 검사(`bash ios/scripts/run_static_regression.sh --baseline-ref origin/main`) 통과. 전체 도구 순서 8개, 모드 읽기/필터/전환 UI 제거, 단일 전체 도구 스크롤 범위와 대상별 범위, 기존 프로젝트 메뉴 및 QA-50 광고 유지 확인.
- `testBottomToolOffsetRestoresGlobalAndTrackScopesIndependentlyBySession` 및 `testVideoMenusHaveFixedDisjointToolOwnership` XCTest 보강. Linux에서 SDK/Xcode/XCTest·실기기 미실행. 이전 간편 모드 설정으로 앱 갱신 후 영상 레이어 포함 전체 도구 및 선택·상세·복귀/스크롤 확인 필요.

## 2026-12-06 — QA-52 개발 전용 진단
- `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main`: 전체 회귀 통과(Apple 7개 언어 각 2,901 UI 키, 신규 미등록 후보 0, BGM 4/현지화 계약 6 Python 테스트). 신규 `verify_development_diagnostics.py`: Apple 5개 스킴의 Run/Archive 및 플래그, 개발 라벨/릴리스 진단 제외, 일반 정보·안전 경고·파일 저장 경로, 진단 probe 분리 및 Android 변형/7개 언어 포맷 검사.
- 신규 XCTest `testExportResultSeparatesUserInformationFromDiagnostics`: 일반 결과의 진단 수치 변경 독립성과 상세 복사 조합을 검증. Linux에서 Xcode/Apple SDK/Android SDK·Gradle 빌드 및 실기기 실행은 미검증.
- 기기 QA: 각 스킴의 Run과 Archive 구성에서 편집 더보기, 내보내기 진행/완료, 실제 결과·용량 비교·용량 초과, 복사 및 초기화, 저장·공유/취소, 언어 전환 및 가로·세로. Android debug/release에서도 성공 결과, 파일 저장/취소, debug 상세 및 clipboard를 확인한다.

## 2026-12-06 — QA-53 편집 도구 순서 설정
- `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` (기준 67551e7): 전체 통과. Apple 7개 언어 각각 2,904 UI 키, 미등록 신규 후보 0, QA-53의 카탈로그/기존 명령 소유권/조건/설정 경로/Android 7개 언어/1,024개 참조 순서 모델 및 기존 회귀, Python BGM 4/현지화 6 테스트 통과.
- 실제 플랫폼 모델 테스트: Apple `testToolOrderPreservesIndependentGroupsAndRestoresDefaults`, `testToolOrderRemovesUnknownAndDuplicateIDsAndAppendsAddedTools` 및 Android `EditorToolOrderTest` 추가. Linux에 Xcode/Apple SDK 및 Gradle/Android SDK가 없어 빌드·해당 단위 테스트 실행·실기기 조작은 미검증.
- 기기 QA: 홈/편집에서 설정 진입, 순서 변경 및 이동 접근성, 긴 목록/스크롤/모든 그룹·초기화·앱 재시작, 언어 변경 후 동일 배치, 가로/세로와 선택 대상 전환, 사진 길이·삭제·원본 오디오 연결/해제 조건, 기존 Undo/내보내기 및 재생 성능 회귀.

## 2026-12-06 — QA-54 튜토리얼
- `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` (main 67551e7, 선행 QA-53 ee697b4 포함) 전체 통과: 7개 언어 각각 2,969 UI 키, 신규 미등록 후보 0. QA-54 신규 `verify_frame_tutorial.py`: 실제 편집기 라우팅, 저장/키/분할 증거, 격리된 프로젝트 및 커서, 광고 제외, 설정 초기화 경로, 7개 Android 리소스, 원본 샘플 동일 및 1,600개 참조 분할 사례. Python BGM 4/현지화 6 테스트 및 기존 회귀 통과.
- ffprobe: 샘플 2개 모두 H.264 480×270, 3.000초. 기존 Apple 에셋 그대로 사용, Android 복사본 총 74,650바이트.
- Apple `testTutorialProgressRequiresActualEditsAndDistinctKeys`, `testTutorialResetPreservesOtherSettingsAndSemanticToolIDs`, `testTutorialLibraryUsesSeparateIndexMediaAndCursor`, Android `FrameTutorialTest` 단위 테스트 추가. Linux Xcode/SwiftUI·Android SDK/Gradle 미설치: SDK 빌드, 플랫폼 단위 테스트 및 실제 UI 조작 미실행.
- 기기 QA: 첫 실행/건너뛰기/다시 보기/모든 설정·초기화, 7개 언어 및 각 화면 방향, 사용자 도구 순서 변경 후 실습 강조와 찾기, 분할/텍스트/배속/곡선/키프레임 저장 성공 및 취소·실패·기본값에서 진행하지 않음, 앱 재시작 완료 표시, 임시 종료/실습 준비 실패/내보내기 및 광고 예외, 실제 프로젝트 목록·원본·동기화·커서 및 일반 편집 성능 회귀.

## 2026-12-05 — Apple P1-52 advanced editor (v1.1.115)

- 작업 기준: main 82915d2, 작업 브랜치 fix/apple-advanced-editor-p1.
- Linux 환경: Swift/Xcode/Apple SDK 없음. `bash ios/scripts/run_static_regression.sh` 최종 실행 exit 0; 전체 정적 계약·7개 언어 키·기존 회귀 및 Python 테스트 통과.
- 신규 `verify_advanced_p1.py`: 원본 시간, 합성 경로, 저장/백업, 다중 선택·양쪽 손잡이, 멀티캠 및 RNNoise Xcode 구성 확인. 실제 벤더 C 소스 및 학습 가중치를 cc로 공유 라이브러리 컴파일; 100개의 480-sample 프레임에 대한 rnnoise_process_frame 호출, 유한 VAD/샘플, 비영 출력과 실제 변경을 확인. 음질 또는 Swift AVAudioFile 연결 결과를 검증한 것은 아님.
- `ProjectModelTests`에 연속 병합/이동/해제 JSON roundtrip, 추적 누락 보호/배속·분할, 멀티캠 소스 전환/백업, 무정보 오디오 동기화 거부의 XCTest 4개 추가. Apple 실행 미검증.
- 해야 할 실기기 회귀: 세 플랫폼 터치/마우스 다중 선택 및 병합 외곽 트림/복제/해제/Undo/재시작; 90° 원본·가로/세로·다중 얼굴/누락 구간·속도/분할·외곽 확장과 실제 출력 픽셀; 저조도/빠른 피사체 리프레임; 안정화 전후 방향/크롭; 44.1k/48k/stereo RNNoise 길이·지연·취소/초기화; SDR 24/25/30fps VFR·원본 방향/60fps/음성 동기 출력; 2~4인 멀티캠 기준 음성/컷/원본 복원 및 동기 실패; SDR/HDR 내보내기 실제 태그/스코프.
- 출시 판정: 미완료. 전문 스템 분리, 광류, 실시간 멀티뷰, 고급 HDR 및 전체 복합클립 합성/키프레임은 FRAME_SPEC.md P1-52의 남은 상용 조건으로 분리. 정적 통과를 실제 Xcode·실기기 빌드 또는 8개 기능 완성으로 보고하지 않음.

## 2026-12-06 — P1-52 통합 및 후속 보강 (v1.1.118)
- 기준: 원격 main 67551e7, QA-53 ee697b4/QA-54 b558d84 포함, 기존 P1 f4dcc89의 실제 내용 복구(bb853cd). 이전 병합 fe5a03d는 첫 부모와 동일 트리 확인.
- Linux에서 ios/scripts/run_static_regression.sh --baseline-ref origin/main 전체 실행 성공. P1 소스 계약 + 실제 RNNoise C 라이브러리 컴파일 및 100프레임 추론, 7개 언어 3,017 UI 키, 튜토리얼/도구 순서/광고/동기화/백업 및 기존 정적 회귀 통과. git diff --check 통과. Android SDK 빌드 실행하지 않음.
- 신규 XCTest 4개 등록: 그룹 범위 트림/원자 이동, 다중 대상 소실 및 재분석, 구버전 회전 JSON/보간, 기준 오디오 메타데이터 roundtrip. 기존 4개 P1 테스트 유지. XCTest는 Linux에서 실행하지 못함.
- 출시 검증 대기: 실제 iPhone/iPad/Mac Catalyst Full/Lite SDK 빌드와 XCTest, 그룹 접기·터치·이동/트림/잠금/Undo, 원본 방향·가림·다수 대상 추적과 출력 검토, RNNoise 음성/잔여음 혼합·샘플 타이밍, 회전 안정화 방향 및 크롭, Vision 광류와 HLG Main10 출력·FPS/VFR/AV sync·기기 메모리, 멀티캠 동시 재생/기준 음성 교체 정확도, PQ/HLG 코드값 스코프.
- 코드 미충족: 복합 클립 그룹 전체 합성/키프레임, 리프레임 직접 키프레임/장면 자동분할, 전문 3+ 스템 모델/가중치, 원근·롤링셔터, 고품질 광류 품질 검증/PQ·Dolby Vision 보간, 타임코드·PCM 정밀 동기/프록시, calibrated nits·float 실시간 HDR 색 관리. 완성 판정 아님. Vision 요청이 실패하면 파일을 적용하지 않고, 낮은 끝점 개선은 명시된 블렌드 대체, HDR 지원 태그 외에는 원본을 SDR로 강등하지 않는다.

## 2026-12-06 — P1-52 상용 기준 추가 대응 (v1.1.119)
- 기준 작업: 888446b, 사용자 명령 문서 커밋 21566a6. 원격 main은 변경하지 않음.
- Linux: 전체 ios/scripts/run_static_regression.sh --baseline-ref origin/main 성공. 7개 언어 3,039 키, 기존 튜토리얼·도구 순서·광고·백업/동기화·내보내기·P1 검증, 실제 RNNoise C 컴파일/추론 및 git diff --check 통과.
- 신규 Apple XCTest 6개: 구형 기준 음성 정확한 매칭/모호한 후보 거부, 그룹 스타일 연속성/JSON/단일 트림 및 합성 결과, 자동·수동 리프레임, 원근 모서리/구형 필드, 합성 PCM 지연/동일 시간코드 기준 및 tmcd32/tc64 signed big endian 해석, PQ EOTF 100nit/10000nit·HLG 참조/HEVC 요구. 현재 환경에 Swift/Xcode 및 Apple 기기가 없어 실행하지 못함.
- 실제 media acceptance: 다중 모자이크 가림/미검출과 실제 프레임, 다양한 방향·장면/속도·트림·Undo, 원근/롤링셔터 추정과 실제 화질·크롭, 광류 가림/씬 컷/FPS/태그·동기, 여러 각도 실제 오디오 및 timecode·프록시·발열, PQ/HLG/SDR 색차 및 내보낸 10비트 확인. Full/Lite iPhone/iPad/Mac Catalyst build 및 테스트 실행 필요.
- 코드·외부 자산 차단의 구분: 전문 대사/음악/SFX 스템 모델 가중치가 저장소에 없으며 RNNoise는 대체 아님. 적법한 상업 배포 조건 및 모델에 맞는 추론 엔진 필요. HDR10/Dolby Vision metadata, 합성 float 스코프, 멀티캠 long-session 드리프트는 남음. 완전 상품 상태 판정 금지. GitHub 업로드는 이전 실행에서 외부 소스 전송 승인이 요구되어 대기.

## 2026-12-06 — QA-55 Apple P1 컴파일 회귀 (v1.1.120)
- 사용자 Xcode 14개 오류 보고. CoreMedia 인자명 누락은 SDK 시그니처와 불일치 확인; 나머지는 튜토리얼 멤버 및 연쇄 키 입력 타입 추론 오류. 원격 main의 FrameTutorial 파일 등록은 존재하며 Xcode 캐시 원인은 미확정. 기존 EditorView/Theme 컴파일 단위로 접근 선언을 이동하고 KeyPress 타입을 명시.
- Linux 정적 전체 회귀 및 실제 RNNoise C 추론 재검증. Apple SDK/Xcode 실행 환경 없음. 실제 iPhone/iPad/Mac Catalyst Full/Lite clean build 및 튜토리얼 실습/키보드 동작 확인 필요.

### 병합 클립 공통 편집 추가 회귀 (2026-12-06)
- 분할 내부/경계·그룹 애니메이션 연속성·JSON 왕복, 서로 다른 자식 배속·후속 커서/레이어 리플·그룹 게인과 원본 음량 키·공통 합성 오디오 입력·잠금·단일 멤버 유지/해제에 대한 XCTest 및 연결 검사 추가.
- 정적 회귀 로컬 실행 및 Apple Development Lite SDK 빌드/시뮬레이터 XCTest를 작업 브랜치에서 실행하도록 CI 구성. 정적 결과와 XCTest 결과는 해당 커밋의 GitHub Actions에서 각각 확인한다. 실제 iPhone/iPad/Mac 외곽 조작, 렌더 프레임/음량 청취 및 성능은 이 환경에서 실기기 검증할 수 없다.

### 얼굴 자동 모자이크 장시간 안정화 (2026-12-06)
- 15분 영상 91% 멈춤 보고: 소스 확인에서 정확한 랜덤 프레임 요청 반복, 제한 없는 대기/재개 부재를 확인. 실제 보고 영상/기기 로그는 미제공이므로 동일 파일 원인 확정과 성능 개선 수치 측정은 불가.
- XCTest: 15분 범위 45개 구간·감지 정책·정체 판정·방향·손상 체크포인트, 구형 JSON/확인된 무얼굴·미확인·장면 전환 보호 및 실제 렌더 픽셀, 실영상 순차 읽기/저장 구간 재실행 검증 등록. 기존 모자이크 손실/원본 시간 테스트 포함.
- 이전 병합 클립 Apple SDK 앱 빌드 성공, XCTest 컴파일 실패(기존 EditorPerformanceTests의 ImageRenderer MainActor 격리 오류)를 CI 로그로 확인해 수정했다. 신규 브랜치의 정적 검사와 SDK/XCTest 결과는 해당 커밋 CI에서 검증한다. 실제 얼굴 검출 성능 및 15분/장시간·발열/메모리 수치는 실기기와 실제 미디어에서 측정해야 한다.

## QA-56 — 튜토리얼 코치마크
- 정적 회귀 및 현지화 검사, 실제 성공 이벤트 및 레이아웃 XCTest 등록. Apple SDK 테스트는 원격 CI에서 실행하도록 설정.
- 수동 QA: iPhone 세로/가로, iPad 분할 창, Mac 창에서 대상 재정렬/스크롤/회전 후 강조 위치·카드 접기·원래 제스처 전달 확인. VoiceOver/Reduce Motion, 7개 언어, 첫 사용 확인/설정 초기화, 실습 건너뛰기·실패·재설정 후 완료 상태 확인. 각 고급 실습에서 실제 저장 후 다음 단계, 모자이크 검토 이동, 멀티캠 수동 정렬, 음성 파일 가져오기, 임시 프로젝트만 변경되는지 검증.
- 실기기 및 SDK 실행 결과가 확보되기 전 상품 완료로 표시하지 않는다.

## 2026-12-06 — 기능별 QA 매트릭스 (v1.1.122)

- 원격 main `b73ce65e7feb6ee21b79a41800cfa0feae80c8c3` 기준. 로컬 정적 회귀 실행 exit 0, 7개 언어 3,059 UI 키 및 P1/RNNoise C 추론, QA-56 튜토리얼, BGM/Python 계약 테스트 통과. Apple SDK 및 실기기와 별개.
- 기능별 29개 탭 194건과 동일 내용 `QA_TEST_CASES.md` 작성; 스프레드시트 전체 9열 readback 대조 불일치 0. 초기 상태 미검증 187, 정적 검사 성공 1, 미구현 4, 보류 2. 실기기 테스트 성공을 임의 기록하지 않음.
- 시트: https://docs.google.com/spreadsheets/d/1bBBK3z3XEuPg6B7MLBi17V6tpesgRN9jC19t_lwQ080/edit?gid=238778201#gid=238778201
- 현재 환경 Apple SDK/실기기 없음. Android 동등성·전문 스템/고급 HDR/Dolby Vision/클록 드리프트 등은 미구현 또는 사용자 보류 상태 명시.

## QA-57 — Apple 편집 일관성
- 신규 정적 계약 및 전체 정적 회귀 실행, XCTest 저장 실패/중간 종료 및 그룹 정적 스타일 추가. 이전 튜토리얼 CI의 MainActor/타입 추론/enum 비교 컴파일 오류 수정. 최신 SDK/실기기 결과 미확정. Google 검수 시트 8개 신규 행 및 기존 병합 경로 수정, 값·검증 규칙 API 재조회 일치, 실제 화면 렌더 미검증.

## QA-58 — iPad 타임라인 EXC_BAD_ACCESS (2026-12-06)
- 사용자 Xcode 스크린샷: Development Lite iPad, Thread 1 `swift_getTypeByMangledNameImpl` → SwiftUI background, EditorTimeline.swift:774, EXC_BAD_ACCESS(code=2). main ab0bf97의 코드 위치와 일치; 정확한 보고 빌드 SHA, 전체 백트레이스 및 기기 재현은 미확인. 가설에 대응하는 소스 구조 수정.
- 정적 계약 `verify_timeline_runtime_stack.py`: 비인라인 실제 AnyView 경계, 순차 modifier, 행 ID, bridge 1×1, 기존 task·네이티브 제스처 유지 확인; 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh` exit 0 (7개 언어 3,059 키, RNNoise C 및 Python 계약 포함).
- iPad 최적화 시뮬레이터 CI 등록. 기존 앱 호스트 XCTest의 단독/복합 프로젝트 반복 진입 및 probe/인식기 연결 해제, 원본 검사를 강화. 현재 Linux에는 Xcode/실기기 없음; 실제 SDK·재현 해결·제스처 검증 미실시.
- 기능별 Google Sheets 03 편집 UI·재생 A10:I10, 04 타임라인·트랙 A8:I8 추가. 9열 데이터/드롭다운/줄바꿈 API 재조회 일치; 실제 화면 렌더 미검증. 성공여부는 미검증. 과거 결과 보존.


## QA-60 — pcmDiskSettings 범위 오류 (2026-12-06)
- main a3683b1의 사용자 Xcode 스크린샷과 QA-59 Apple CI job 146123813582에서 동일 컴파일 오류 확인. QA-59 정적 회귀 CI는 성공했으나 SDK 컴파일 실패로 XCTest 취소.
- 수정 후 bash ios/scripts/run_static_regression.sh --baseline-ref origin/main exit 0 (7개 언어 3,060 키, 범위·호출 계약 및 RNNoise C 추론 포함).
- testCaptionAudioConditionerPCMFile 및 기존 testNeuralSpeechPCMAndVideoContainer를 최적화 Development Lite iPad CI에 등록. 로컬 Linux에 Xcode/SDK 없음; 실제 Apple CI 결과·실기기 별도.
- 기능별 시트 08 A3:I3, 19 A5:I5, 28 A6:I6 값/줄바꿈/상태 검증 규칙 API 재조회 일치. 실제 Google 화면 렌더 확인은 별도.


## QA-66 — 병합 클립 전체 편집 (2026-12-07)
- 원격 main `1a0d4e6`에서 분기. 기존 QA-63 원본 선택 승인 사양을 사용자 최신 명령으로 대체.
- 정적 회귀 검사 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0, 7개 언어 3,120 키 및 신규 라우팅 계약. 그룹 시간/곡선, 원자 속성·리비전, 모자이크 ID/원본 PTS, 스마트 편집 모델 XCTest 2종 및 기존 Apple CI 등록. Linux에는 Swift/Xcode 및 실기기 없음: SDK 컴파일·XCTest·실제 미디어 합성 및 실기기 검증 대기.
- Google 검수 시트 06/16/17/18/20/21 관련 6행 업데이트, 정확한 값 및 WRAP 형식 재조회 일치. 성공 상태 미검증 유지. 실제 Google 화면 렌더 미확인.

- QA-66 CI 47776281505: 정적 검사 성공, Apple iPad SDK에서 파일 생성 로컬 함수의 MainActor 격리 컴파일 오류 확인. 로컬 destination 함수에 명시적 @MainActor 적용. 수정 커밋 SDK 재검증 필요.

## QA-86 — 모자이크 미확인 프레임 보정·속도 (2026-12-08 JST)
- 원격 main `5e9a8d7` 기준. 자동 추적 정상 결과를 유지하고 실제 PTS 프레임별 영역, 보간, 추가 가림 없음, 수정/제거를 별도 데이터로 저장. 원본 전환 및 같은 합성 경로, 트림/병합, 프로젝트 원자 커밋/초안 Undo·Redo 적용. 새 범위/대상 변경에 대한 확인 무효화.
- 재분석 범위 병합, 동일 원본 배치/개별 실패 복구, 새 창 하드웨어 우선, 후보 격자 동일 점수/조기 종료. 15/30Hz 및 기존 분석 해상도 유지. 처리 시간 개선율은 실제 측정 전 미확정.
- 정적 전체 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` 로컬 통과(7개 언어 각 3,193 키, QA-86 정적 계약 포함, Python 테스트 포함). 신규 XCTest 5개 등록: 프레임별 가림/인접 미확인/직렬화·철회/변경, 동일 ID 보간·재시도 창, 병합 PTS 및 VFR 실제 원본, 후보 점수 일치. 기존 Apple CI 시뮬레이터/런타임 분기에 등록. Linux에는 Swift/Xcode/Apple SDK 및 실기기 없음; Swift 컴파일과 XCTest 실행, 사용자 제공 장시간 실제 영상의 속도/정확도/내보내기 검증 미실시. Android 기존 보류.
- 통합: 최신 main `7d80222` (QA-85 효과음 Full 500/Lite 50) 및 모자이크 원 작업 `4c611b7` 병합. CI 47859256844의 face-mosaic-sdk와 editor-phone-runtime-sdk에서 `EditorVideoEditing.swift:2367`의 `=!` 연산자로 Swift 컴파일 실패를 확인, 대입과 부정 연산자 사이 공백 수정. 문서/CI 조건 충돌 4개 해결, QA-86(v1.1.152)으로 분리. 통합 정적 회귀 exit 0, 3,193 키와 7개 언어, 효과음 및 모자이크 검증 보존. 통합 Apple SDK 재실행 및 실기기 검증 별도.

## 2026-12-08 — QA-87 모자이크 구간/프레임 UI
- 기준 실제 원격 main `945c71f`. 공통 타일/헤더·고정 저장/프레임 탐색·영역 및 선택 구간·복귀·다국어를 통합. 분석/가림·저장 범위의 기존 조건 유지.
- main Actions 47956512154: 정적 및 튜토리얼 SDK 성공, VFR 프레임 PTS 테스트 실패(압축 샘플 시간 +0.14초, 미리보기와 불일치). 보정 인덱스를 NV12 디코딩 실제 표시 PTS로 변경, BGRA 대체 및 데이터 미보관, 원래 VFR 테스트 유지. 동일 run에서 수동 이탈·재진입 검증과 원본 오디오 경로 검사도 실패했으며 이 UI 작업에서는 해당 분석·오디오 동작을 변경하지 않음. 새 CI에서 재확인 필요.
- Linux 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0, 3205개 UI 키·7개 언어, QA-83/86/87 안전/배치 계약 통과. 신규 `testMosaicReviewAndCorrectionToolsRuntime` (240/320/560pt, 7개 표시 언어, 구간 선택·고정 도구 호스팅과 초기 부작용 없음) iPhone/iPad runtime CI 추가. Xcode 없는 환경이므로 SDK/실기기 실제 화면·VFR·손동작·속도 검증 별도.

## 2026-12-08 — QA-88 모자이크 실제 프레임 미리보기/직접 진입/타원 기본값

- 기준 실제 원격 main `4d23743`. 기존 보정 진입 및 이동에서 원본 보기 강제, 원본에서만 위치 조작되던 문제를 개선. 초안 프레임의 가림을 공통 렌더러로 실제 표시, 선택 테두리·조작 유지 및 최신 PTS/렌더 저장 제한. 직접 진입, 전체 영상 탐색·원본별 제한 PTS 창·명시적 보간, 기존 미확인 승인 제한. 신규 수동/자동 및 초기화 타원, 이전 사각형 저장 보존.
- QA-87 Actions 47972159620 검증 실패 로그: VFR 실제 5개 프레임 중 4개 인덱싱, iPhone 검토 카드 호스팅 높이 329pt(기준 300pt 미만). 전체 소스 읽기는 timeRange 생략, 실제 마지막 디코딩 PTS/샘플 길이 또는 실제 트랙 끝으로 종료(추정 FPS 없음), 카드 내용의 고유 높이 제한. 기존 XCTest 조건 유지, 재실행 필요. 동 run의 추적 이탈·재진입 실패와 자동 분석 정체(subjectAnalysisStalled)는 별도 기존 문제이며 추적 엔진 미변경.
- 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0, diff 검사 및 모자이크 계약, 3,207 키·7개 언어. 신규 `testMosaicDirectFrameNavigationAndLiveDraftRendering` Apple face/phone/iPad CI에 등록. Linux 환경 Swift/Apple SDK·실기기 없음. 실제 렌더·프레임 탐색·저장과 출력·제스처 및 SDK 회귀 재검증 필요.
- Google Sheets 17 #9·#11의 F:I 갱신 후 A1:I22 재조회. 다른 값/기존 데이터 유효성 검사/WRAP 동일, 미검증 상태와 이전 비고 보존. Android 기존 보류.

## 2026-12-08 — QA-89 모자이크 구간 이동 후 보정 위치 유지

- 실제 원격 main b5007a0 기준. 구간 이동은 중간 시각으로 요청하지만 보정 진입이 무조건 구간 첫 프레임을 선택하던 문제를 수정. 최신 표시 프레임의 실제 원본 PTS 및 구간 내부 비교 상태를 보존하며 구간 외 진입만 시작점 선택. 정확 PTS 부재 시 실패로 표시; 기존 직접 전체 영상 탐색 및 미확인 저장 정책 유지.
- Linux 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0, 7개 언어·3,207 키 및 QA-89 정적 계약 통과. 신규 XCTest `testMosaicCorrectionEntryPreservesDisplayedPlayhead` (5.8~6.798초 구간, 정확 PTS, 경계/구간 밖, 직접 진입 및 변환 시각) face/phone/iPad CI 등록. Apple SDK/Swift 및 실기기 없음; 실제 장면과 커서 동일성·사용자 영상·UI 확인 별도.
- Sheets 17 모자이크 #9 F:I 갱신, A1:I22 재조회에서 F/G/I만 변경, 미검증 상태, 5개 값 드롭다운과 WRAP 보존. 실제 Google 화면 렌더 별도. Android 기존 보류.

## 2026-12-08 — QA-90 모자이크 피사체 목록·추적 준비
- 최신 원격 main 5ceca42 기준. 기존 보정 목록이 수동 추가 영역만 집계하던 경로 수정, 현재 정확 표시 PTS의 기존 추적 가림 및 추가 영역 합계/읽기 전용 분리. 추적 준비에서 크기·회전 제스처/핸들 차단, 점선 영역 1% 조절. 기존 분석·저장 정책은 그대로.
- Linux 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0, 3,209 UI 키·7개 언어. 신규 `testMosaicCorrectionCountsExistingVisibleRegions`와 기존 QA-84 테스트의 이동 허용·크기 잠금 및 여러 범위 검사 등록. Apple SDK 및 실기기 환경 없음; 실제 0초 장면·원본 전환·누적/삭제·슬라이더/제스처 및 UI 확인 별도. 기존 미확인 추적 및 카드 높이 CI 문제는 변경 범위 아님.
- Google Sheets 07 #7, 09 #4, 14 #2, 17 #9 F/G/I 갱신·재조회, 드롭다운 유효성/WRAP 및 기존 미검증 상태 유지.

## 2026-12-08 — QA-91 타임라인 썸네일·파형 연속 표시

- 최신 main 119eaab (QA-90 포함) 기반. 이전 실제 시간 셀 유지 및 투명 미준비 셀, 동일 물리 픽셀 경계, 가시 우선 양쪽 제한 prefetch. 개별 AVAssetImageGenerator 및 단일 디코더는 QA-33b 회귀 방지를 위해 유지(공유 generator로 재작성하지 않음). 파형 원본 시간 타일(최대 4개 가시 창), 이전 완료/부분 데이터의 해상도별 보존(최대 6개·768KiB), 실제 경계·무음/미분석 점선, 픽셀 밀도·감쇠 의미 유지. 표시 전용 Accelerate 전체 PCM 진폭 집계 및 비정렬 안전 폴백, 타일 캐시 v2. 자동 편집·멀티캠·출력 불변.
- Linux 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0, 3,209 키·7개 언어, QA-91 소스 계약/독립 수치 4,200건 및 diff check 통과. 실제 Swift/Accelerate 연산·타일 WAV 및 픽셀/메타데이터 독립성 XCTest를 iPhone/iPad 최적화 CI에 등록. Linux에 Apple SDK/Swift/실기기 없음: 실제 빌드·XCTest 및 4K/177분·8/20/50트랙에서 첫 썸네일/파형 빈 부분, p95/FPS/RSS/발열 실측 별도. 기존 알려진 CI 실패는 이 표시 전용 수정 범위 외이며 완전 통과를 주장하지 않음.
- Google Sheets 04 #1/#4, 10 #6, 29 #2의 F/G/I 12셀 갱신, 3탭 A:I 재조회 비교 불일치 0, 다른 값·미검증/5개 상태 드롭다운 및 WRAP 보존. 실제 네이티브 화면 렌더 미검증. QA_TEST_CASES 동일 동작/수용 기준 반영, Android 기존 보류.

## QA-92 종합 UI (2026-12-08 JST)
- 로컬 환경: Linux, Swift/Xcode/Apple SDK 없음. 전체 43개 정적 검사와 Python 테스트 10개 통과, 신규 QA-92 소스/범위/확대 참조 870건 통과. 실제 Swift 컴파일 및 XCTest 실행, 영상·오디오 재생, 내보내기/시트 레이아웃, 터치/드래그/VoiceOver, 실제 GPU/RSS는 검증하지 못함.
- 새로운 XCTest `testQA92ReviewPlaybackBoundsAndMotionViewport` 및 기존 모자이크/스티커 검사, Mac Catalyst 컴파일을 전용 CI 작업에 등록.
- 7개 로케일 17개 신규 키, 생성 계약 3226개. 기능별 검수 Google Sheets `30 UI 개선 종합` A1:I14 값과 미검증 드롭다운/줄바꿈 조회 일치. Google 렌더 화면은 별도.
- 기존 자동 적용 정적 계약은 명시적 검토 후 적용 계약으로 변경. 관련 이전 검사에서 실패한 기존 UI 형태 조건을 새로운 동작을 검증하도록 수정. 원본/PTS/Undo/실패 보호 조건 유지.

## 2026-12-08 — QA-93 오디오 파형 표시
- 원격 main 37f3e83 기준으로 재통합, QA-91 및 QA-92 보존. 전체 표시용 파형 구조적 OFF, 공유 표시 캐시 대기 취소·메모리 해제, 진행바/페이드/키 및 녹음·사용자 분석/출력 보존.
- Linux 전체 정적 회귀 `bash ios/scripts/run_static_regression.sh --baseline-ref origin/main` exit 0, 3,228 키/7개 언어. 기존 `testTimelineWaveformTileCacheRetainsAdjacentCoverage`에 OFF/ON 실제 호스트·표시 캐시 해제·PCM 분석 독립성 검사 추가, iPhone/iPad SDK CI 등록. Apple SDK/실기기 미사용, 실제 스크롤/메모리/CPU/FPS 성능 개선율 미측정.
- Google Sheets 04 #1, 06 #7, 10 #6, 22 #4, 29 #2 F/G/I 갱신·재조회, 기존 미검증/드롭다운/WRAP 및 데이터 보존.

## Mac workspace layout preference

- QA-MAC-LAYOUT: Mac 전용 로컬 환경설정/두 진입점/3분할·와이드 인스펙터 분기/모바일 분기/7개 번역 정적 계약 추가. 실제 Catalyst 빌드, 창 조절, 재생·선택·줌 유지, 키보드·휠 및 iPhone/iPad 실기기 검증은 미실행. 낮은 창은 압축 공통 배치 유지.

## 2026-12-17 — 카탈로그 중심 편집 배치

- QA-CATALOG-FIRST: 목록별/방향별 분리 비율, 88% 확대 요청과 기존 비카탈로그 제한, 반응형 그리드 계약을 자동 회귀 검사에 추가. 기존 6개 진입 경로 SDK 런타임 검사 유지. 이번 변경의 실제 Xcode 빌드 및 실기기/창 크기/스크롤 시각 검증은 미실행.

## 2026-12-17 — 필터·영상 효과 2열 미리보기

- 2열 상한 및 좁은 폭 1열, 기존 스티커 열 수 회귀 단언 추가. Xcode SDK 빌드·실기기 시각 검증은 미실행.

## 2026-12-17 — 영상 효과 직접 복수 선택 및 1열 목록

- 기존 CI 대상 모델 테스트에 추가/해제, 기존 설정 보존, 중복 종류 해제 및 병합 단일 효과 제한을 검증하는 단언 추가. 기존 명시적 종류 교체 검증 유지. 소스 계약 갱신. SDK 테스트 및 실기기 UI/재생/저장·취소 검증은 미실행.

## 2026-12-17 — 기존 Apple CI 실패 대응

- CI #568 로그에서 기존 HDR/홈 진단 관련 다국어 오류 해결 및 strict gate 통과 확인. 후속 정적 검사에서 이전 고정 효과 썸네일 개수 단언이 현재 적응형 UI와 불일치하는 것을 확인하여 실제 분기/크기/종횡비 계약으로 갱신. 효과 브랜치 iPhone/iPad/Mac SDK 실행 조건 활성화. 전체 정적 검사와 SDK 결과는 최종 커밋 CI에서 별도 확인 필요.
- CI #571: 다국어 및 미리보기 크기 검사 통과, 홈 최근 템플릿 검사에서 이전 메서드명 불일치 확인. #576: 홈/내보내기 검사 통과, 공유 카탈로그 스티커/필터/효과 범위 검사 불일치 확인. #578: 모든 검사 동시 실행으로 튜토리얼, Mac 표시, 스티커 스크롤/가독성, 생성 상수의 5개 실패 확인 및 수정. #584 재검증 대상: 03237c0. SDK 실제 실행 결과 및 실기기 확인은 별도.


## 2026-12-24 — Android iOS 작업공간 디자인

- 독립 채널/곡선 단위 테스트 2개 추가(IndependentMotionTest). 실제 실행 결과는 최종 브랜치 CI 확인 필요. 로컬 Gradle/Android SDK 및 iOS/Android 실기기 시각 테스트 미실행.
- 남은 항목은 android/ANDROID_PARITY.md의 해당 절 참조. 완전 동등성/출시 승인 판정 보류.


## 2026-12-24 — Android 재생 안정화 및 전체 기능 재점검

- 기준 main e18819e: static-regression, android(APK/단위/릴리스), android-runtime(에뮬레이터) GitHub Actions 성공 확인. 실제 편집 화면의 재생 검증은 포함되지 않았음.
- 변경 중간 8634e2f 및 734d6f9 static-regression 성공 확인. 최종 브랜치 빌드/단위/신규 실제 편집기 계측 테스트는 결과 미확정. 실제 사용자 단말 재현/시각·음향/장시간 QA 미실행.
- 모든 기능 및 iOS 동일성 통과 판정 금지. android/ANDROID_FUNCTIONAL_AUDIT.md 참조.


## 2026-12-24 — Android 재생 버튼 무반응 (P0)

- 기존 main 9cf3842 및 직전 브랜치의 실제 EditorScreen 재생 계측 테스트 실패(30초 timeout). 이전 수정은 해결 검증되지 않았음.
- Media3 1.9.2→1.11.1 안정 릴리스, 독립 스트림 진행 기능 활성화. 일반 순차 영상/사진 및 오디오 전용 추가 트랙에는 기본 단일 영상 그래프, 실제 PIP/겹치는 페이드·디졸브가 있는 경우에만 다중 영상 그래프. 메인/상세/출력 검토 공유. 그래프 종류가 바뀔 때 플레이어와 효과 생명주기 갱신. 기존 효과/오디오를 제거하지 않음.
- 종료 이벤트에서 커서 확정, 준비 이후 재생 명시, 재생 테스트의 단계별 실패 메시지 및 그래프 선택 단위 테스트 추가. 기존 실제 재생 테스트의 기준은 완화하지 않음.
- 근거: https://github.com/androidx/media/issues/3058 및 https://github.com/androidx/media/issues/3019, https://developer.android.com/media/media3/transformer/compositionplayer . 사용자 기기의 직접 원인은 로그 없이 확정할 수 없고 이 커밋의 CI 및 실기기 성공은 아직 미확인.


## 2026-12-24 — Android 타임라인 상호작용 회귀 수정

- 기준 main f4171d4: Apple EditorTimeline.swift의 selectMainTimelineClip/clearTimelineSelection, 공통 시간축, lane grouping 및 EditorTimelineLayout.swift의 홀드/팬 분리와 대조.
- 선택과 재생 커서 분리: 일반 재생/스크럽/클립 선택 시 다른 상태를 자동 변경하지 않음. 메인 클립 탭은 선택만, 빈 곳은 선택 해제, 눈금 탭은 탐색. 전역 도구는 선택 없을 때 커서의 클립을 사용.
- 안정적인 행 단위 제스처 처리: 가로 팬/세로 스크롤/핀치/홀드 이동을 하나의 상태 머신에서 판정. 움직이는 클립 자체가 제스처를 소유하지 않음. 핀치 누적 배율, 메인 클립 드래그 자동 스크롤 보존. 선택과 탐색이 서로의 좌표를 바꾸지 않음.
- 같은 유형의 겹치지 않는 텍스트/스티커/오디오/PIP를 한 표시 행에 배치. 저장 모델과 합성 순서 변경 없음. 메인 클립 보이는 구간 색인, 작은 시간 라벨, 선택 테두리 유지.
- 테스트: TimelineViewportTest에 제스처 판정·행 배치 추가. AndroidTimelineGestureTest는 실제 타임라인 탭/스와이프/눈금 탐색 및 선택 유지·이동 미발생 검증. 단말 및 최종 CI 미확인.
- 별도 잔여: 실제 트림 핸들, 전환 버튼, 트랙 잠금/숨김/이름/수동 순서 및 행 간 이동, iOS와 정확한 시각·관성 스크롤·전체 맞춤 동등성 미완료. 이번 작업은 전 기능 출시 승인 아님.
- 기준 main의 Android 빌드와 static-regression 성공, AndroidEditorPlaybackTest는 첫 재생 및 클립 경계 이후 종료 후 재재생 단계에서 실패(cursor=3.0). 재재생 문제를 해결 완료로 기록하지 않음. 신규 브랜치의 최종 CI 별도 확인.


## 2026-12-25 — 영상 장면에 그리기 연동 및 번역 개행 보존

- 전 플랫폼 기본 적용: 별도 플랫폼 제한이 명시되지 않는 한 사용자 지시 전체를 iOS(iPhone), iPadOS(iPad), Mac(Mac Catalyst), Android에 적용한다. AGENTS.md의 필수 원칙 참조. 플랫폼별 구현과 실제 검증 결과를 구분한다.
- Apple 공통(iPhone/iPad/Mac): 일반 메인 영상 트림·삭제·순서 변경·삽입·복제·속도/사진 길이 및 복합 트림/복제/삭제에서 그리기의 표시 구간·키프레임을 살아남은 원본 프레임 시간에 맞춰 이동. 잠긴 그리기는 고정. 완전히 삭제된 장면의 그리기는 Undo에 남고 단순 분할은 시간 유지. 다른 레이어의 기존 정책 유지.
- Android: 메인 편집 commit에서 기존 그리기의 원본 시간 매핑을 수행하며 가변 속도 timeMap 사용. Undo/Redo 스냅샷 복원에서는 재매핑하지 않음. 장면 삭제/비연속 이동 시 필요한 그리기 조각 유지. 파생 파일은 원본 시간 매핑이 없으므로 길이 비율로 대응; 역재생 등 파생 영상의 정확한 장면 연동 및 Apple 고급 파생 편집은 별도 검증/보완 필요.
- 번역: 실제 개행(CRLF/CR은 LF 정규화), 앞뒤 빈 줄 및 중간 빈 줄 보존. 비어 있지 않은 각 줄을 번역하며 엔진의 임의 개행을 공백으로 합침. Apple 한 줄 자막의 기존 문맥 번역은 유지하고 여러 줄은 줄별 번역. Android ML Kit도 동일 원칙. 번역 미리보기에서 사용자가 직접 수정한 내용은 존중. Apple 지원 OS 제한 유지.
- QA 추가: 앞 5초 트림/삭제 후 10~15초 그리기→5~10초, 완전 삭제, 순서 이동, 속도 2배, 단순 분할, 키프레임 이동, 개행/빈 줄/CRLF 및 엔진 개행. 저장·재실행·Undo/Redo·내보내기와 실제 번역 엔진은 별도 실행 확인 필요. 테스트 코드를 추가했으나 SDK/실기기 및 최종 CI 결과는 미확정.


## 2026-12-25 — 자동 번역 적용 버튼 고정 (iOS/iPadOS/Mac/Android)

- Apple: SubtitleTranslationView의 번역 미리보기/타임라인 적용을 스크롤 Form 외부 고정 하단 영역으로 이동. 번역 결과가 많아도 적용 버튼이 보이며, 기존 번역 설정 복귀·취소·실패 복구를 보존. 완료된 모든 결과가 비어 있지 않을 때만 적용.
- Android: TranslationDialog의 좁은 상단 확인 영역 대신 IME/안전 영역을 반영하는 기존 워크스페이스 내부 하단에 전폭 적용 버튼을 고정. 결과 준비 전/번역 중/빈 결과가 있으면 비활성. 기존 저장 성공 시 닫기 및 원문/개행 보존 경로 유지. 공용 적용 문자열(7개 언어) 재사용.
- QA: 100개 자막 결과, 스크롤 처음/끝, 키보드 표시, 세로/가로 및 Mac 창 크기 변경, 빈 결과 수정, 취소, 적용 후 타임라인·Undo 확인. Android 고정 버튼 계측 테스트 및 공통 정적 검사 추가. 실제 번역 모델/실기기 및 최종 SDK/CI 결과는 아직 미확인. 기존 OS별 번역 지원 제한 유지.


## 2026-12-25 — 번역 자막 물결표/기호 자동 줄바꿈 방지 (iOS/iPadOS/Mac/Android)

- 원인 후보: 이전 개행 처리에서는 CR/LF만 제거했고, 영상의 자막 렌더러는 폭에 따른 일반 자동 줄바꿈을 사용했다. 사용자의 실제 단말에서 어느 경로가 발생했는지는 미확인.
- 공통 번역 규칙: CRLF, CR, LF, VT, FF, NEL, U+2028/U+2029를 명시적 줄 구분으로 처리. 번역기 응답 내부의 줄 구분을 공백으로 연결하고 원문의 빈 줄과 개행 수를 유지. ~, ～, 〜, ! 등 기호 자체는 개행으로 분류하지 않음. 사용자가 검토 화면에서 직접 수정한 개행은 허용.
- Apple 신규 번역에는 줄바꿈 없음 + fitExplicitLines 적용, 기존 일반 텍스트 서식/글자 크기 정책 유지. 기존 번역 그룹의 재번역은 아직 정책이 없는 그룹에만 새 기본값 적용. 미리보기 예시도 명시적 줄 단위로 표시. 필요 시 실제 렌더 글자 크기를 줄여 잘림 방지. 원형 디자인 및 사용자가 다시 선택한 일반 줄바꿈 정책은 예외.
- Android 신규 번역 레이어에 fitExplicitLines 저장(레거시 기본 false), 공통 미리보기/내보내기 TextArtworkRenderer에서 폭에 맞는 크기를 계산하고 자동 줄바꿈 방지. 기존 일반 자막과 저장/Undo 경로 보존. 이미 저장된 기존 번역은 자동 변경하지 않음.
- QA: 물결 3종/일반 기호/유니코드 줄 구분/빈 줄/긴 단일 행/두 줄에 대해 문자열 및 Apple 실제 레이아웃, Android StaticLayout 줄 수 회귀 테스트 추가. 편집용 텍스트 입력 영역 자체의 화면 폭에 따른 시각적 줄바꿈은 명시적 개행과 구분. 최종 CI와 실기기, 실제 번역 엔진 결과 미확인.

## 2026-12-28 — 초저속·정지 프레임·캡처·타임라인 자석

2026-12-28 코드 변경 및 테스트 추가. 이전 Apple localization 실패의 세 키를 manifest에 등록하고 AppString 생성 순서를 복구. 최신 변경은 CI와 실기기 결과가 아직 확인되지 않았다. Android 합성 캡처는 미리보기 해상도 제한, Catalyst Option 임시 해제 및 독립적인 가이드라인, 추가 스냅 타깃의 완전 동등성 미검증. 신규 기능 배포 승인 아님.

## 2026-12-28 — 타임라인 트림 자석 및 중복 기능 조사

코드와 Apple/Android 모델 회귀 사례 추가. 최신 브랜치의 CI/실기기 결과는 아직 확인 전. Android 신규 레이어 손잡이의 제스처 충돌·실제 프레임 렌더링 및 Catalyst 마우스 입력 확인 필요. 기능 중복 조사 결과는 별도 문서에 기록, 사용자 승인 없는 메뉴 삭제·기존 데이터 변환 없음.

## 2026-12-29 — 편집 기능 통합 및 자석 후속

이전 PR #6: iPad SDK 성공, iPhone 취소, Apple 정적 검증 기본 자력 .normal 기대값 불일치, Android 문자열 s 미번역 및 Compose Canvas 내부 Accent 호출 컴파일 실패. 이번 브랜치에서 원인 코드/검증 계약 수정. 중간 Apple 정적 검증의 이전 FIT_SIZE 리소스 기대값도 수정. 중간 Android 로컬라이제이션/도구 배치/셰이더 검사 성공을 확인했으나 최종 커밋 전체 CI, Android 오프스크린 GPU, Catalyst Option, 실제 기기 제스처 및 내보내기 검증은 아직 미완료. 자동 테스트 추가를 통과로 간주하지 않는다.

## 2026-12-30 — Stable Audio HQ BGM 교체

- Full/Android 100곡, Apple Lite 5곡, 새 ID 201–300, 기존 효과음·프로젝트 복사본 유지. 상세 `ios/BGM_LIBRARY.md`.
- 로컬 변환/디코딩·길이·해시 검증 수행. 정적 회귀 게이트는 별도 실행. SDK/실기기 청취·추가·재실행·내보내기·배포 용량 및 상업 라이선스 확인은 미완료.
