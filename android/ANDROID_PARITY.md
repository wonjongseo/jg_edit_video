# Android v1.1.40 — 동등성 작업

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

- 선행 통합 브랜치 9983b0e의 런타임 비율 테스트 실패(51944641174)를 대응한다. ArtworkFrame의 무조건 다중 입력 그래프 대신 입력 수별 공통 생성기와 표면 연결 후 준비 사용, 비율 변경·EOS 재생·커서 유지 회귀 추가. 7언어 기존 문구 유지. 새 CI/실기기 미확정.


## 2026-12-26 — Integrated Android regression (INTEGRATION-11)

- Reconciled unmerged feat/android-apple-parity-07 with main b2bf48d, retaining localization-09 and playback-10. Integration 0c2bd5f passes Android JVM/debug/AAB, 18 emulator cases (51943675666) and Apple static (51943675654). Restored conditional HLG/PQ, 2–4 camera monitor, member editing, foreground export and audio pitch. Added real draft canvas preview, custom 1–1000 component ratios within 1:4–4:1, 7680 dimension cap with proportional scaling, safe-area guide, seven-language labels. Added canvas actual preview and MP4 dimension tests and foreground-service export test. Latest combined CI and device coverage not yet established. Existing feature limits remain; see ledger.

## 2026-12-26 — Android preview playback regression (PLAYBACK-10)

- 재생/정지 회귀: 상세 편집에서 정지/탐색 시 시작 위치로 되돌아가는 경로를 분리된 요청 위치로 수정. 상세 모드가 자체 플레이어를 쓰는 경우 메인 그래프 정지 및 복귀 시 재준비. 재생 종료 시 정지, 재재생 시 플레이어 재생성. 메인 EOS 중 탐색 및 재생 취소 보강, 겹치지 않는 조작 행과 48dp 모드 버튼. Android만 변경.

## 2026-12-26 — Android localization audit (L10N-09)

- Android user-facing editor, export, text, audio, sticker, PIP, filter/adjustment, caption/translation, timeline controls, project default names, motion presets and errors: 301 new resource keys in 7 locales (ko/en/ja/zh-Hans/es/fr/de). Model route IDs and previously saved user text unchanged. Android 13+ app language settings declared. Legacy engine diagnostics mapped at presentation boundary, unknown OS errors use localized fallback. New static all-resource coverage / direct literal guard and instrumented locale-switch test. Base main d080f09 had missing filter sample functions and resources; supplied source thumbnail + shared grade approximation and corrected source-contract tests. Actual screen QA, complete indirect-string audit and latest CI results are pending; do not label localization fully verified.

## 2026-12-25 — P0–P2 release parity audit (RELEASE-PARITY-06)

기준 main 9770603: Android debug/JUnit, 15개 에뮬레이터 테스트, unsigned AAB/600개 공유 오디오 및 네이티브 ELF 정렬 검사 통과 (run 51793111096). Apple static 통과, SDK별 작업 일부 진행 중. 이번 브랜치: 길게 눌러 직접 다른 행 이동(동일 종류, 잠금/숨김 대상 거부, 시간 변경/충돌 재배치 원자화), 트랙 순서 직접 드래그, 크로마 원본 컬러 추출/HEX, .cube SDR 2–64³ LUT 가져오기·강도·렌더·백업, TTF/OTF/TTC 사용자 글꼴 가져오기·공유 렌더·백업, Apple 카탈로그 참고 문맥별 텍스트/스티커/그리기/오디오/PIP 도구 분리·순서. 전체 28개 P0–P2 대조표 RELEASE_PARITY_LEDGER.md 및 검사 추가. 신규 테스트 5개(모델 2, 실제 드래그 1, LUT 2) 작성. 7언어 신규 49개 키 일치 확인. 실기기/새 CI 미확정. optical flow, 일반 물체 분할, 회전/원근 보정, 복합 내부 workspace, 동시 live multicam, AI 음성 분리, 벡터 재편집, HDR/CFR, cloud sync, 합성 트림, background jobs 등 잔여 항목은 명시적으로 OPEN/PARTIAL/PENDING. Apple 앱 소스 유지.

## 2026-12-25 — Android 고급 편집 동등성 (ADVANCED-PARITY-05)

기준 main 41e94ec. 이전 EDITOR-PARITY-04 Android/Apple CI 통과. 이번 브랜치 Apple 앱(iOS/iPadOS/Mac Catalyst) 소스 유지. 트랙 고정 ID/이름/잠금/숨김/순서/충돌 시 대상 우선 재배치 및 편집 잠금 검증; 실제 텍스트/오디오/PIP 출력 반영. 트림 드래그 중 원본 경계 프레임 및 길이, 완료 시 저장 1회. 사용자 템플릿 저장/적용/삭제(첫 클립 색상·전환·애니메이션 스타일), 전체 소스 프록시 생성/길이 확인/원본 출력. 크로마키 GPU, ML Kit 기기 내 인물 분할, 120초 이하 평행 이동 안정화, 30초 이하 원본의 고FPS 프레임 혼합(AAC/무음, 원본 복원), 연속 메인 클립 그룹 생성/이동/속도·볼륨/해제, 멀티캠 동기 스틸 모니터 및 연속 마스터 오디오, 텍스트 곡선/그라데이션, 스티커 교체, 저음량 노이즈 게이트. 7언어 리소스 추가. 완전 동일 아님: 트림 합성 드래프트/세로 드래그로 트랙 이동, 완전 복합 클립 내부 작업공간/독립 효과, 동시 실시간 멀티캠, 일반 물체 분할, 회전/원근 안정화, 광학 흐름 보간 및 길이·코덱 제한 해소, AI 음성 분리, 벡터 스티커 재편집과 텍스트 고급 전체, 기기별 성능/출력/시각 QA 미완료. ML Kit 신규 의존성 패키징/16KB 호환성 검증 필요.

## 2026-12-25 — Android 전체 편집 기능 대조 및 회귀 복구 (EDITOR-PARITY-04)

- 기준 main 9def38b의 Android APK/단위 테스트 성공, 에뮬레이터 14개 중 2개 실패(종료 후 재생 및 타임라인 탭/스와이프). EOS/끝 근처 재생 요청 시 CompositionPlayer 수명 분리, 선택 트림 제스처 독립, 기존 테스트 보존 및 실제 트림 제스처 검증 추가.
- SRT 2개 독립 진입 경로(기존 UTF-8/검증/저장), 텍스트·스티커 복제, 그리기 직접 편집, 자간 실제 TextPaint, 프로젝트 기본 위치 및 전체 텍스트 위치 반영/이력·JSON. 원본 오디오 gain 키/타임라인·렌더 공유, 소유 클립 ID 저장 및 동일 범위 안전 재연결(애매한 레거시/분할/이동은 거부). 비파괴 Crop과 OPACITY 모션 채널·UI/저장/공통 합성. 기본+12 스타일 템플릿 적용(비율/필터/지원 전환/모션/선택 인트로, 원본·레이어 보존). 7언어 추가.
- 남은 차이: iOS 전체 트랙 관리(잠금/숨김/이름/순서/레이어 충돌), 실시간 트림 드래프트, 사용자 템플릿/프로젝트 전체 프록시, 템플릿 일부 전환·모션/필터 강도 정확 일치, 크롭 직접 조작, 복합 클립/멀티캠 고급, 크로마키/배경제거/손떨림·보간·리프레임, 외부 LUT, 고급 텍스트/스티커/PIP/오디오 및 노이즈 제거, HDR/고정 FPS/동기화, 모든 화면 실기기 비교. Apple 앱 코드는 유지. 최종 CI/실기기 결과 미확정, 완전 동등 판정 금지.

## 2026-12-25 — Android 편집기 제어 UI Apple 비교 (EDITOR-CONTROLS-03)

- Apple EditorView/EditorPlaybackBar/EditorTimeline/EditorVideoEditing/EditorToolOrder/EditorCommands를 직접 비교. 상단 프로젝트 메뉴와 미리보기/편집 설정/템플릿 진입, 재생 행 마름모+곡선 아이콘 및 반 프레임 탐색, 14/11dp 마커, 타임라인 확대·축소·전체 맞춤 및 높이/그룹 표시, Undo/Redo 스낵바, 전역 10도구 및 48dp 행/56dp 버튼, 편집 시작·종료 대신 트림 핸들 및 More, 텍스트 생성 분기, 회전/배율/위치 구현. iOS/iPadOS/Mac Catalyst 앱 소스 변경 없음.
- 남은 차이: Android 프로젝트 템플릿은 비율 선택만 연결됨(Apple 스타일/사용자 템플릿 미구현), 프록시는 선택 영상 단위, Apple 크롭·불투명도·복합 선택 및 고급 More 전체, SRT 가져오기/내보내기, 트랙 관리·원본 오디오 키프레임/재연결, 전체 화면의 기기 검증 미완료. 종료 후 재생 실패 대응은 새 컴포지션 재준비로 변경했으나 런타임 결과 미확정.

## 2026-12-25 — Android 타임라인·텍스트·오디오 Apple 비교 (EDITOR-PARITY-02)

- `EditorTimeline.swift`, `EditorText.swift`, `EditorAudio.swift`, `EditorPlaybackBar.swift`를 기준으로 Android 원본 오디오 표시 전용 행, 링크/해제 배지, 선택형 키프레임 마름모(11dp/7dp, 28×26dp 탐색 영역), 텍스트·오디오 선택별 도구, 텍스트 디자인 11탭 및 저장/출력 렌더링, 오디오 추가/편집 경로 분리, 7개 언어 신규 문구를 구현했다. iOS/iPadOS/Mac Catalyst 앱 소스는 유지한다.
- 미완료: 원본 오디오 재연결 및 기존 분리 프로젝트 마이그레이션, Apple의 고급 텍스트/오디오 전체 옵션·레이어 조작 정책, 긴 파형 최적화, 모든 화면의 기기별 시각 및 기능 비교. 완전 동등성 판정 금지.

## 2026-12-25 — Android 타임라인 썸네일 동등성 (TIMELINE-THUMB-ANDROID)

- Android 메인 영상 타임라인의 기존 가시 구간 기준 최대 8개 분할/키프레임 추출을 Apple `TimelineThumbnailGrid` 기반의 고정 시간 격자(100dp 기본, 폭/길이/파일 크기에 따라 제한) 및 실제 프레임 근접 추출로 변경. 셀 전체 폭을 보존해 viewport에서 클리핑하며 재생/스크롤 시 기존 셀의 키를 유지한다. 회전·반전 및 속도 곡선 시간 매핑, 16MiB 캐시/동시 2개 디코더, 기존 제스처·저장·출력 유지. 7dp 모서리, 기본 1dp/선택 2dp 경계, 실제 시작에서만 9sp 길이 배지. 홈 썸네일의 기존 추출 모드 유지.
- Apple의 기존 iOS/iPadOS/Mac Catalyst 동작은 변경 없음. Apple의 해상도/FPS/열 상태 기반 밀도, 디스크 캐시·prefetch·이전 배율 프레임 재사용, 원본 오디오 배지 및 실제 기기 픽셀 일치는 이번 변경 미포함. API 26의 큰/알 수 없는 크기 원본은 안전하게 빈 자리 표시 가능. 순수 Kotlin 격자 4개 시나리오 로컬 검증 통과; 전체 Android 빌드/실기기 확인 별도.

## 2026-12-24 — 기존 지원 기능 UI 마무리 및 검증

- 텍스트·필터·전체 화면 모자이크 독립 도구, 필터 2열 선택, 기존 합성 경로 재사용. 얼굴 및 물체 추적 미지원 명시. 음성 생성에 기기 내 받아쓰기 및 권한/생명주기 취소. 내보내기 설정에서 선택적으로 720p 원본 합성 검토(자막·스티커 포함), 실패 시 설정 유지.
- 비율 확정/취소 및 필터 안정 ID 라우팅 Compose 계측 테스트 추가. 짧은 원본의 트림 범위 예외 방지. 신규 표시 문구 7개 언어.
- 남은 Apple 전용 기능과 실제 픽셀 비교는 미완료. 고급 스티커 카탈로그·영역/얼굴 추적·고급 필터/LUT·합성/멀티캠·그림/캡처·백업/동기화 등은 미구현 엔진과 연결해야 한다. 모든 CI/실기기 검증을 통과하기 전 완전 동등 판정 금지.


## 2026-12-24 — iOS UI 동등성 3차

- Android 홈 최근 프로젝트 이어서 편집, 비율 템플릿 9종. 비율은 신규 프로젝트 저장에 포함(Apple 사용자 템플릿·인트로는 미구현).
- 설정/도구 순서/튜토리얼/자막/번역/역재생/프록시/분석 도구를 공통 전체 화면으로 변경. Pan & Zoom 4개 프리셋·A/B 교환 및 실제 초안 반영. 신규 문구 7개 언어.
- main에서 실패했던 Apple 광고 preload 정적 검사의 기대값을 실제 foreground 조건에 맞춰 강화(3회 중 foreground guard 2회, 일반 guard 1회). Apple 앱 소스 변경 없음.
- 미완료: 고급 Apple 전용 미디어 처리(얼굴/물체 추적, 합성/멀티캠, 고급 필터/LUT, 그림/캡처, 백업/동기화, 고급 스티커/음성 기능 등)와 동일 화면 비교는 별도. 완전 동등 판정 아님.
- QA: 신규 비율 저장/가져오기 취소/이어 편집, 설정·도구 재정렬/튜토리얼 뒤로가기, 자막·번역/분석 취소, Pan & Zoom 프리셋·A/B·확정 및 내보내기 일치, 현지화/정적 검사. 실제 기기 검증 별도.


## 2026-12-24 — iOS UI 동등성 2차 (진행 중)

- 기준 main `8ef9d7f`. iOS Theme.swift의 라이트/다크 색상 역할, 시스템 테마 및 표시줄 대비를 Android에 반영. 텍스트·스티커 편집의 좌우 44dp 닫기/확정과 중앙 제목, 도구 아이콘을 통일.
- 기존 상세 도구를 전체 화면 작업 공간으로 이전(비율, 스티커, 오디오, PIP, 크기, 효과/필터/조정, 음량, 애니메이션, 전환, 마스크, Pan & Zoom, 키프레임). 시각 편집의 미리보기는 세로 화면 위쪽 및 넓은 가로 화면 왼쪽에 고정하고 조절 영역은 독립 세로 스크롤. 기존 초안·저장/취소·플레이어·키/효과 모델 유지. 단순 알림·수치 입력·처리 진행은 기존 모달 유지.
- 오디오 추가 6개 메뉴(음악/효과음, 음성 생성/녹음, 가져오기/즐겨찾기), 내장 음원 전체 화면 검색·카테고리·즐겨찾기·행별 재생/추가, 음성 생성 전체 화면. 기존 자산/오프라인 TTS/권한/녹음 취소·저장 경로 유지. 신규 소스·필터 문구 7개 언어.
- 미완료: iOS 고급 필터/LUT·효과 동영상 카드·모자이크 추적·키프레임 독립 속성·스티커 벡터 카탈로그·고급 오디오 및 음성 입력·홈 템플릿/설정·튜토리얼/전체 현지화, 기기별 동일 UI/출력 판정. 이번 변경은 기존 엔진에 없는 기능을 추가했다고 표시하지 않는다.
- 검증 시나리오: 라이트/다크 전환 및 상태 표시줄, 작은 화면/태블릿/가로 회전·글자 확대, 편집 전후 프로젝트/Undo/Redo 및 취소, 시각 도구 미리보기 독립 스크롤과 재진입, 효과·필터·조정 탭 이동 후 설정 보존, 오디오 6경로·권한 거부·녹음 취소·즐겨찾기/검색/카테고리·추가, 오프라인 음성 실패 및 취소. 최종 SDK/실기기 결과는 별도 판정.


## 2026-12-24 — iOS UI 동등성 1차 (진행 중)

- 기준 Apple main `5d4b618`: Android 홈 고정 헤더/중립 배경/보라색 강조, 검색과 정렬/목록·그리드 전환, 실제 원본 프레임 썸네일 및 재생 길이 표시. 썸네일은 기존 제한 캐시·IO 디코더를 공유한다(Apple 합성 표지와는 차이가 있음).
- 편집기 다크 색상, 설정 아이콘, 재생 컨트롤 중앙 배치와 시간 하단 표시, 가로 도구 아이콘/제목/적용 체크, 타임라인 아래 도구 순서. 기존 도구 ID/활성 조건/콜백/Undo 및 저장 경로를 변경하지 않는다.
- 내보내기 설정은 전체 화면, 해상도/FPS 상한/코덱 메뉴, 압축 카드·선택 표시 및 고정 내보내기 버튼. Media3의 기존 옵션과 출력 계약 유지. HDR·고정 FPS·실제 합성 검토 미리보기는 미완료.
- **완전 동등성 미충족**: Apple 라이트 테마, 홈 템플릿/이어 편집, 상세 도구 전용 패널·모자이크·키프레임·오디오/스티커/필터·설정/튜토리얼 등 전 화면 및 기능 격차, 7언어 전체 문구, 실제 기기 시각 비교 미완료. 기존 기능을 가짜 버튼으로 표시하지 않는다.
- 인수 QA: 같은 원본의 빈/1개/복수 프로젝트, 검색/정렬/리스트·그리드/재시작, 썸네일 결손·회전·사진, 프로젝트 이름/복제/삭제·원본 보존; 편집기 세로·가로·태블릿·글꼴 확대, 재생/프레임 이동/도구 선택/튜토리얼/Undo·Redo; 출력 설정 취소/재진입, 압축 프리셋·해상도·FPS 상한·코덱·실제 출력. GitHub Actions 및 기기 검증 결과를 별도로 기록하며 UI 동일 또는 무결함 판정은 하지 않는다.


## 2026-12-21 — Android 통합 출시 준비

- 통합 출시 준비 브랜치: 이전 Android 에뮬레이터 검증 브랜치를 포함. SRT UTF-8 가져오기/가져오기 전 검토/저장 및 잘못된 시간코드·범위 검증. 프로젝트 목록 JSON 손상 시 기존 데이터를 빈 목록으로 간주하여 덮어쓰지 않음; AtomicFile 저장, 삭제는 메타데이터 저장 이후 미디어 삭제, 무관한 프로젝트의 미지 필드 보존, 저장 실패 시 Undo/Redo 복구. **전체 출시 판정은 보류**: 남은 고급 기능과 실제 기기·장시간 출력·스토어 설정 검증 필요.


## 2026-12-21 — Android iOS 동등성 2차

- 기준 main f64cd67. Android 신규 112개 GLSL 구현 및 기존 9개 Media3 효과를 같은 Apple ID/카테고리 순서/애니메이션 속성과 연결 (121개, 10개 카테고리, 7개 언어). 검색과 1열 카탈로그, 기존 범위/강도/복수 적용/전체 적용/JSON 및 preview/export 공유. Core Image 전용 필터는 OpenGL 시각적 대응 구현이며 픽셀 동일성을 보장하지 않는다. 개별 카드의 자동 움직이는 썸네일은 미구현.
- iOS Full의 기존 내장 음원 파일/메타데이터를 Android 빌드에서 공유(100 BGM, 500 CC0 SFX, 원본 132.5MB 수준; Git에 바이너리 중복 없음). 검색/미리듣기/즐겨찾기/오디오 레이어 추가. Android Lite 음원 패키지 별도 미구현. 설치된 오프라인 TTS 음성의 파일 생성 및 오디오 레이어 추가(7언어 선택, 미설치 시 오류, 음성별 품질/목소리 차이).
- 오디오 원본 시간 음량 키프레임/선형 보간/분할 보존/스냅/JSON. SRT 내보내기는 저장된 비스티커 텍스트 레이어를 시간 순 정렬, 구간 보정, UTF-8 저장한다. 프로젝트 비율 9개(원본 포함), 클립 맞춤/채우기, Undo/Redo 및 저장과 공통 미리보기/출력 반영. 프록시/소스 앵커는 원본 비율 유지.
- CI: 커밋 97cbf24에서 112 GLSL 오프라인 컴파일, APK/단위 테스트 통과. 커밋 81aad62에서 오디오 키/SRT 포함 Android 및 Apple CI 통과. 최종 브랜치 빌드 상태와 물리기기 렌더/출력/성능은 별도 확인 필요.
- **완전 동등성 미충족**: 고급 색보정·LUT·전환/속도 곡선·정지 프레임, 모자이크 영역/얼굴/피사체 추적 및 수동 보정, 병합 클립·멀티캠, 텍스트/스티커 고급 스타일·모션 독립 채널, 오디오 AI 노이즈 제거·배속/키 편집 UX, 자동자막/번역 상세 및 언어 저장, 그리기/합성 프레임 캡처, HDR HLG 10bit 및 고정 FPS·장시간 테스트, 백업/동기화·광고/출시 설정, 추가 실습 9종·전체 UI 현지화/통일 및 실제 기기 QA. 모든 버튼/결과가 iOS와 같다고 주장하지 않는다.


## 2026-12-20 — Android 동등성 1차

- Android 실제 Media3 효과 9개(캠코더 VHS, VHS, 레트로 DV, RGB 분리/웨이브, 스캔라인, 글리치, 시그널 밀림, 뷰파인더), 복수 스택/원본 시간 구간/강도/전체 적용/기존 효과 보존. 캠코더 REC·뷰파인더·날짜/시간·노이즈, JSON/이력. H.265 선택 및 압축 프리셋, 기존 H.264 기본 유지. 튜토리얼 카테고리와 진행률/미완료 바로가기, 기존 3개 실습 유지. 새 UI 7개 언어.

- 미완료: iOS 121개 전체 효과(신규 스택 카탈로그 기준 112개 차이), 고급 색보정/전환, 모자이크·피사체 추적, 멀티캠/병합, 오디오 고급 기능 및 라이브러리, 자막/번역 상세, 텍스트/스티커 고급 스타일, 키프레임 독립 속성/곡선, 캔버스/그리기/프레임 캡처, iCloud 대체 동기화/백업·광고·스토어 배포, HDR/고정 FPS/장시간 검증, 실습 9개 추가 및 UI 동등성. Apple 기능이 있다고 Android 구현 완료로 표시하지 않는다.
- Android SDK/Gradle 및 물리 기기 검증은 CI/기기 별도. 효과의 Media3 시간축과 GPU/출력 일치 확인 필요.


기준: P0 복구 및 공통 사양 v1.1.40. Android는 Apple의 AVFoundation 코드를 복제하지 않고 Compose/Media3 구현을 확장한다.

## 반영 코드
- 메인 클립 누적 시간 색인, 배속/트림 기준 프로젝트 시간 변환, 영상 간 자동 연속 재생과 재생 헤드 탐색. 재생 대상과 편집 선택을 분리한다.
- 기존 프로젝트 추가 영상 가져오기, 실패 시 신규 복사 파일 정리. 파일 복사·내보내기 저장은 IO에서 수행.
- 전체 클립/텍스트 저장 및 Undo/Redo, 기존 클립만 있는 저장 이력 호환.
- 텍스트 Canvas 렌더러를 프리뷰와 Media3 합성 출력에서 공유. 스타일/여백/정렬, 위치·키프레임·투명도·구간 애니메이션 연결. 텍스트 샘플은 1회 실행 및 다시 보기.
- 키프레임 추가/삭제 및 초안 Undo/Redo, X/Y/크기/회전/불투명도 조절. 텍스트 레이어 범위 편집 및 타임라인 홀드 이동에 키프레임 시간도 함께 이동.
- 타임라인 행 LazyColumn, 프리뷰 텍스트 레이아웃 제한 캐시, 프로젝트 시간 색인. Apple P0 코드만으로 Android의 내보내기 안정성이 검증되는 것은 아니다.

## 미완료 / 별도 작업 필요
- PIP/스티커/GIF, 전환·영상 효과·필터·모자이크 및 다중 영상 합성, 배치 프리셋과 A/B Pan & Zoom UI/합성.
- 오디오 멀티트랙, 파형, 녹음·페이드·오디오 키프레임. 고급 텍스트 서식/키프레임 곡선, 정밀 타임라인 스냅 및 레이어 조작.
- 사진 직접 가져오기, 자동 자막·번역 등 플랫폼 기능, 프록시 미리보기, 해상도/FPS 내보내기 옵션 및 장시간 4K60 품질/진행/메모리 검증.
- 순수 모델 JUnit 5개 추가(인덱스, 긴 타임라인, 키프레임 이동, 이력, 애니메이션). Android SDK·Gradle·기기 미가용으로 컴파일/테스트/측정 미실행. 실제 출력의 타임스탬프, 세로/가로 영상, 회전/종횡비, 라이프사이클 및 렌더링 성능은 기기에서 검증해야 한다.
- 승인되지 않은 최신 제안/질문은 제품 요구 확정 전 구현 대상에 포함하지 않는다.


## v1.1.42 — 텍스트 음성 입력
- API 31+ 온디바이스 SpeechRecognizer를 사용하고 네트워크 인식으로 전환하지 않는다. 마이크 권한 및 언어 선택(시스템 언어 기본, 검색 가능), 권한 거부/언어 미지원/무음/서비스 오류에 대한 안내. 모델 지원은 실제 서비스에 따라 달라진다.
- 텍스트 초안에 실시간 가설을 대체 반영(기존 문자열 보존), 60초 입력·15초 준비·3초 최종화 한도, 이전 콜백 및 화면 전환/백그라운드 취소, 완료 1회 프로젝트 Undo, 취소 시 초안 폐기. 오디오 트랙/녹음 파일 없음.
- 문자열 정책 JUnit 3개 추가. SDK/Gradle/실기기 없이 빌드 및 테스트 미실행. 자동 자막은 기존 Android 미구현 상태로 남아 있으며 이번 받아쓰기와 별개이다.

## v1.1.59 — 텍스트 모서리 크기 조절 (QA-17u)
- `fix/android-text-corner-resize`: 타임라인에서 텍스트 선택 후 기존 전용 편집 화면의 전체 테두리를 네 L자 모서리로 교체, 실제 회전 모서리 히트 판정/비율 확대 축소. 내부 드래그는 이동, 애니메이션 미리보기에는 가이드 없음, 키프레임 탭의 별도 키 편집 유지. 드래그 시작의 원본 배율을 기준으로 초안 갱신/취소 복원·완료 이력 1회.
- 일반 정적 배율은 선택적 JSON `scale`(없으면 1), 기존 키의 시간/위치/회전/불투명도 보존. 공통 Canvas 렌더를 통해 미리보기와 실제 Media3 출력에 반영; 가이드는 출력에서 제외. JUnit 3개 추가, SDK/Gradle·실기기/출력 미검증. 기존 Android 스티커/GIF 엔진 및 일반 선택 모드 격차는 이번 범위에서 해소되지 않음.

## v1.1.60 — Android 편집 기능 통합 작업 (2026-12-03)

기준 main `9b2c174`, 작업 브랜치 `feature/android-complete-editor-parity`. Apple 소스와 사용자 보류(커서 이동 방향, 신규 음원 400종)는 건드리지 않는다. **구현 코드와 실제 단말/출력 검증을 구분한다.**

| 영역 | 이번 구현 코드 | 남은 사양/검증 |
|---|---|---|
| 합성 | Media3 1.9.2 CompositionPlayer/Transformer 공유 편집 모델, 동일 캔버스 크기, 원본 보존, 동시 비디오/오디오 트랙 제한 및 순차 트랙 공유 | HDR 톤 매핑·코덱·다중 입력 최대 수·프레임 시각·오디오 동기 실제 단말 검증 |
| 영상 편집 | 영상/정적 이미지 가져오기, 0.25~10배속·원본 커서 유지, 분할·인접 복제, 회전/반전·밝기·대비·필터·흐림·전체 프레임 모자이크, 원형/사각 마스크 | 부분 모자이크·추적/고급 마스크·효과 전체 카탈로그 등 Apple과 세부 기능 차이 |
| 모션/전환 | 클립 원본 시각 키프레임, A/B 설정 및 재편집 시 기존 A/B 교체, 다른 키 보존, 진입 커서 유지, 인/아웃 애니메이션 자동 반복 미리보기·정지, 이전 2초 문맥 및 인접 영상 페이드/디졸브, 검정 전환 | 전환은 메인 경계를 유지하기 위해 인접 원본 구간을 겹치므로 해당 구간의 반복이 가능함. Apple 방식과 정확한 타임스탬프/출력 비교 및 고급 키프레임 보간/속성/전환 카탈로그 필요 |
| 레이어 | PIP 가져오기·시간·위치·크기·불투명도·코너/좌우/상하/4분할 레이아웃, 이미지/GIF/이모지 스티커, 공통 Canvas 표면·타임라인 홀드 이동·키프레임·L자 네 모서리 비례 배율(스티커 최대 1000%) | 스티커/GIF 카탈로그·비균등 변형/비율 잠금·일반 선택 직접 편집 화면·PIP 전체 키 속성, 마스크 알파/레이어 합성 및 GIF 실기기 검증 |
| 타임라인 | 기본 스냅 보통·끄기/약함/보통/강함 설정, dp·드래그 속도 고려, 키 마커·클립 효과 표시, 수동 탐색/재생 시 클립 선택, 오디오 및 PIP 이동 | 메인/텍스트/오디오/PIP 확대·공통 스크롤/스냅 표식 일치·정밀 조작, 사용자 보류 커서 방향은 변경하지 않음 |
| 오디오 | 실제 믹스·원본 볼륨·파일/녹음·원본 소리 분리(1배속)·볼륨/페이드·파형·분할·복제·이동·삭제, 충돌한 후속 오디오 제한 이동 | 독립 행/잠금·리플 동작·배속 오디오 분리·오디오 키프레임 등 상세 사양 및 녹음/파형/동기 단말 검증 |
| 분석 기반 편집 | 원본 PCM 무음·저음량 및 음량 급상승, 축소 프레임·음량 변화, 실제 전체 오디오 믹스의 박자 추정·후보 확인 후 한 번 저장/Undo | 자동 삭제 후 다른 시간 고정 레이어는 현재 프로젝트 좌표를 유지(Apple 복합 리플/잠금 사양 미충족). 후보 알고리즘·사용성 및 긴 영상 성능 검증 |
| 자막/번역 | Vosk 0.3.75로 영상 원본/전체 믹스의 파일 PCM을 16kHz 모노로 변환·단어 시각 자막 묶음, 선택/전체·결과 수정/취소, ML Kit 17.0.3 기기 내 번역·원문 유지 | Vosk 언어별 Apache-2.0 모바일 모델 ZIP 최초 설치(모델 목록 안내), ML Kit 모델 최초 다운로드 필요. 자동 언어 감지·시간/단어 단위 정확도·번역 언어 설정 저장·SRT/TTS 포함 상세 사양 및 반복 요청 실기기 검증 |
| 프록시/출력 | 선택 영상 원본 전체의 540p 저해상도 복사(1GB 캐시 정리), 미리보기 전용, 출력은 원본. 720p/1080p/4K(짧은 변)·비트레이트·FPS 상한 및 시작 전 용량 예측/진행/취소·결과 크기/길이/프레임 검증 | FPS는 원본보다 높은 값을 생성하지 않는 상한(정확한 고정 60fps 사양 미충족). 177분 4K60·장시간 실제 기기 성능·메모리·A/V 동기·프록시 생성/원본 전환 검증 |

### 저장/성능/의존성
- 기존 JSON/이력의 누락 필드는 기본값을 적용. 클립 효과·모션, 오디오/PIP·스티커·GIF 등 새 모델을 JSON 및 스냅샷에 포함하며 파괴적 원본 편집 없음.
- Vosk API Apache-2.0, 모델은 공식 목록의 라이선스를 확인해 설치. ML Kit 번역 모델은 다운로드 후 기기 내 처리; 프로젝트 영상/음성/텍스트를 인식·번역 서버에 보내지 않는다. Vosk 0.3.75, JNA 5.18.1, ML Kit translate 17.0.3의 ARM64 바이너리 LOAD 정렬은 0x4000 확인.
- PCM 파형 최대 200,000 bins, 활동도 최대 600개 축소 프레임, 스티커 비트맵 캐시 16MiB, 자동 자막 모델 압축 해제 최대 750MiB·zip-slip 차단. UI 내 모드별 초기화는 다른 도구의 편집값을 유지한다.
- 공통 UX는 Android Compose 구현으로 기능 경로를 제공하며 Apple 도구의 전체 메뉴/세부 동작·정밀 UI를 그대로 완성했다고 판단하지 않는다.

### 검증
- 설치한 Android SDK 36, Kotlin 2.2.21과 실제 Maven AAR의 Media3/Compose/Vosk/ML Kit 클래스 및 Compose 컴파일러 플러그인을 사용해 전체 Kotlin 앱 소스와 단위 테스트를 컴파일. 순수 모델/분석 JUnit 23개(기존 14, 신규 9).
- Gradle APK 조립은 원격 Maven 의존성의 다운로드/환경 제약으로 완료하지 못함. 리소스·Manifest 병합, 네이티브 패키징 및 APK 설치와 실행은 검증되지 않았다. 실제 단말·영상 내보내기, 오디오 믹스·네이티브 모델·제스처·UI QA는 미실행. **Android 완전 동등성 또는 출시 준비 완료가 아니다.**

## v1.1.64 — 메인 영상 키프레임과 모션 카탈로그
- 현재 값 복사·붙여넣기, 화면 중앙 이동, 앵커 좌표 및 기준점 미리보기, 키 구간 실제 보간과 사용자 곡선 편집. 기존 JSON 기본값을 유지하며 Media3 합성과 출력에 공통 평가기를 사용한다.
- 시작 14/종료 10/반복 8종, 기존 시작·종료 독립 설정/ID 유지 및 반복 필드 추가. 애니메이션 선택 분류별 시작 시각, 프로젝트 끝 정지. 기존 인접 페이드 합성과 새 이동·크기·밝기 프리셋의 실제 미리보기/출력은 장치 비교 필요.
- JUnit 2개 추가, SDK/Gradle 및 실기기 미실행. 독립 X/Y 채널, 텍스트/스티커/PIP의 전체 고급 키 편집, 전환/알파 합성 동등성 차이 유지.

## v1.1.65 — 메인 영상 도구 적용 표시
- 저장된 속도·효과·애니메이션·전환·마스크·Pan & Zoom·키를 기준으로 기존 도구의 체크·강조색·TalkBack 상태 표시. 적용 여부를 별도 저장하지 않는다. 취소·초기화·Undo/Redo·대상 전환에 동일 기준 사용.
- JUnit 1개 작성, 실행 환경 SDK/Gradle/실기기 없음. PIP 별도 대화상자 및 Apple과 다른 개별 도구 메뉴 동등성은 미충족으로 유지.

## v1.1.66 — 역재생·위치·성능 계측

- 음량 조절을 효과와 분리하고 저장값 표시. 메인 키 및 PIP 위치 중앙 0%, ±150%, 직접 입력/중앙 이동, PIP 적용 라벨, 원본 좌표 호환. 메인 앵커/복사 피드백/실제 곡선과 cubic 기준점 갱신, 기존 32종 카탈로그 개수 안내. 고급 PIP/텍스트/스티커 키 및 독립 XY와 Apple 공통 도구 행은 동등성 차이 유지.
- 역재생 원본/선택 해상도·FPS, 최대 30초, MMR 역순 프레임 단위 읽기 → 전용 EGL 스레드 → H.264/MP4 생성, 타임라인 길이 보존과 원본 소리 제외. 취소/오류 시 파생 파일만 삭제, 원본/별도 레이어 유지. 회전 메타데이터·HDR 색·GPU/인코더 지원 및 시간 정확성은 실제 기기 검증 필요.
- 합성 시 메인 모션 키·곡선 사전 평가기 및 비중첩 PIP 트랙 구간 이진 검색. 출력 준비·인코딩/대기·관측 PSS/발열·근사 FPS·크기 측정 복사. 출력 FPS는 여전히 상한으로, 원본보다 높은 고정 FPS는 미충족.
- JUnit 3개 추가, 기존 체크 테스트 보강. 정적 diff 통과; Android SDK/Gradle 및 기기 없음. APK와 QA-17w, 177분 4K60 QA-23c 미실행.

## v1.1.67 — 이동 연속성 / 키프레임 UI

- 메인 행 길게 눌러 이동 시 LazyRow 화면 가장자리 연속 스크롤 및 다중 삽입 위치 표시, 회전·반전 썸네일. 원본 소리는 메인 클립 자체에 포함되므로 함께 재배치, 독립 트랙 불변. 별도 연결 원본 음성 행/분리 UI는 미지원.
- 역재생 확대·실패 재시도(사용자 확인), 앵커 표시 스위치/자동 ON, 복사 Toast, 중앙 이동 여백, 모든 보간 점선 기준선. QA-17x 기기 검증 대기.


## 2026-12-24 — Android 기능 통합 브랜치 `feat/android-editor-parity-completion`

- 영역 모자이크 최대 8개, 타원/사각형, 원본 시간 기준 영역 키프레임, 강도/위치/크기, 트림·역재생 시간 변환 및 공통 GPU 렌더. 자동 얼굴/피사체 감지·추적이 아니라 수동 설정이며 개인정보 보호 용도는 전체 프레임 확인 필요.
- 텍스트/스티커 시간 분할 시 경계 포즈 보존. 그리기 편집 가능한 벡터 레이어, 펜/브러시/형광펜/네온/지우개, 색상·굵기·불투명도, 자체 Undo/Redo, 공통 Canvas 미리보기/출력. 프레임 캡처는 현재 합성 미리보기 PNG(720p 경로, 실제 화면 크기) 저장이며 원본 출력 해상도 캡처와 구분.
- 현재 프로젝트 스냅샷과 참조 미디어를 ZIP 백업/새 프로젝트로 복원, 경로/크기/개수 검증, 실패 시 임시 폴더 제거. 전체 Undo 이력·클라우드 자동 동기화는 미포함.
- Apple 색상 레시피 100종의 원본 ID·8개 파라미터·10개 카테고리·7개 언어 이름을 재사용. Android GPU에서 연속 수식으로 평가하며 Apple 24³ LUT 보간 및 색공간과 픽셀 단위 동일성을 보장하지 않는다. 12개 추가 Android 색 매트릭스 프리셋 유지. 외부 LUT 가져오기 미지원.
- Apple StickerPack.json 모티프 225종을 빌드 시 공유, 6종 스타일, 검색/카테고리/즐겨찾기, 7개 언어 제목. Android Canvas로 768px PNG를 생성하여 삽입(모션은 기존 반복 애니메이션으로 대응). Apple 벡터 레이어 재편집/정밀 외형/개별 모션·GIF 라이브러리와 동일하지 않음.
- 독립 오디오 .25~4배속, 원본 시간 키/스냅/분할/합성 연결, 분리 시 기존 볼륨·페이드 보존, 중복 분리 방지. 노이즈 제거 및 원본 소리 자동 재연결은 미포함.
- 모델 5개 테스트 및 백업 왕복/zip 경로 공격 거부/스티커 모티프 렌더 기기 테스트 추가. 현재 변경분의 최종 CI와 물리 기기 QA 결과를 구분할 것. 중간 커밋 a895ab4는 Android 빌드/단위/에뮬레이터 및 Apple 정적 검사 통과.
- 남은 차이: 자동 추적, 복합 클립/멀티캠, 고급 속도 곡선, 외부 LUT·고급 색상, 스티커 벡터/모션 상세, 고급 오디오 처리, 클라우드 동기화, 전체 UI 시각 비교 및 물리 기기 장시간/HDR/코덱·A/V 검증. 완전 동일/무결함 또는 출시 준비 완료를 의미하지 않는다.


## 2026-12-24 — 고급 편집 통합 `feat/android-advanced-editing`
- 원본 시간 기준 속도 곡선(0.25~10배속, 최대 32점, 선형/부드러운 보간, 가속·감속·펄스), 최대 64개 중간 샘플/구간. 동일 ClipTimeMap을 타임라인·트림·분할·키프레임·모자이크·효과·전환·역재생·Media3 SpeedProvider에 사용한다. 일정 배속 기존 프로젝트는 호환. 자동 배속 후 독립 오디오 분리는 불가능하며 일반 배속으로 되돌려야 한다.
- 시스템 FaceDetector의 정면 얼굴 후보와 정규화 영상 패치 상관관계 기반 선택 영역 자동 추적(8fps 샘플, 최대 120초). 낮은 신뢰도 또는 모호한 결과에서 중단. 추적 결과 검토 승인, 부분 추적 구간 밖은 적용하지 않음을 명시. 신뢰도와 개인정보 보호 성능은 실기기 테스트 필요. 장시간 재감지/다중 얼굴 지속 추적은 별도 기능.
- 연속된 2~4개 메인 영상에서 멀티캠 그룹 생성. 오디오 RMS 상관관계 기반 ±10초/50ms 오프셋 추정(1배속, 첫 60초, 모호하면 수동), 수동 동기화, 공통 구간, 컷 전환/삭제 및 미리보기, 원본 각도 정보와 그룹을 프로젝트/Undo/ZIP에 보존. 각 컷은 기존 합성 엔진에서 처리. 개별 컷 변경 후 그룹 재편집 시 덮어쓰기 방지. 동시 다중 화면 라이브 모니터, 고정 마스터 오디오, 복합 클립 내부 편집, 기기 타임코드 메타데이터 자동 동기화는 미포함.
- 원본 정지 프레임 PNG 삽입(0.5~10초)과 원본 구간 분할, 당시 필터/변형/모자이크 유지. 독립 레이어의 절대 시간 위치 유지. 최대 4K 추출 경로(API27+).
- 자동 회귀: 속도 시간 변환/트림/분할, 멀티캠 각도·동기화·기존 편집 보존, 추적 템플릿, 정지 프레임 모델, 실제 MP4 곡선·멀티캠 렌더, 프로젝트/백업/Undo 왕복. 최종 CI 결과와 물리 기기 결과를 별도로 기록한다.
- 텍스트/스티커 키프레임에서 선택 영역 추적과 검토 승인 추가. 원본과 캔버스의 fit/fill 좌표를 변환하고 기존 크기·회전·불투명도를 유지한다. 변형·전환·애니메이션 원본 및 120초 초과, 부분 추적은 제한한다.
- 남은 기능: 복합 클립, 외부 LUT, AI 노이즈 제거, 클라우드 자동 동기화, 멀티캠 마스터 오디오·동시 미리보기·타임코드, 정밀 iOS UI/기능 비교, 기기별 장시간/HDR/코덱 검증. 이 브랜치는 전체 iOS 동등성 또는 무결함 출시 승인을 의미하지 않는다.


## 2026-12-24 — Editor toolbar placement

- Align the standard Android editor with the Apple workspace: primary and contextual editing tools are placed before the timeline in portrait and landscape. Existing preview, playback, dialogs, selection, tool ordering and timeline sizing/handlers are retained. The separate text/sticker editor is unchanged.
- Static ordering check: `python3 android/scripts/verify_editor_tool_placement.py`. Android build/emulator and physical-device visual checks remain separate.


## 2026-12-24 — Shared timeline viewport and clip motion workspace

- Standard timeline now uses one project-time scale for ruler, main video and text/sticker/audio/PIP lanes, with a centered cursor, shared horizontal scrub, pinch zoom, visible-slice thumbnail rendering, key markers and fixed track labels. Preserve long-press clip reorder/edge scrolling and layer time moves. Existing project schema and rendering are unchanged.
- Main video keyframe workspace: property/key/curve tabs, previous/next navigation, preview key strip, explicit add/delete, auto-add switch, local playback-time scrubbing mapped to source time, and copy/paste. New labels in seven locales.
- Remaining: independent property tracks and opacity for main clip motion, iOS-equivalent waveform tracks/visibility/lock/rename/trim/row reordering and layer collision logic, separate text/audio/PIP keyframe workspace parity, exact visual comparison, device performance and existing advanced tool parity. This is not complete Apple UI/functional equivalence.
- Unit regression: TimelineViewportTest. Device visual/runtime and CI results are separate.


## 2026-12-24 — 사용자 승인 iOS 작업공간 설계 반영

- 원본 기준: Apple main 9fae5895eb891521d1342c9bdbf4b93cfbb441e6. EditorView.swift, EditorTimelineLayout.swift, EditorPlaybackBar.swift, EditorTimeline.swift, EditorVideoEditing.swift, EditorToolOrder.swift, EditorMotion.swift, VisualMotionModels.swift, Theme.swift.
- 일반 작업공간: 상단 헤더 외형, 세로 미리보기 크기 조절 핸들, 44dp 재생 행과 키 추가/상세 진입, 줌/표시 설정, 선택 시 메인 영상 도구 한 줄 전환(기존 도구 순서 사용자 설정 보존), 22dp 눈금, 94/78/176dp 트랙 헤더, 42/56/82dp 메인 트랙, 강조색 커서, 유형별 색상 및 실제 독립 오디오 RMS 파형(64개 캐시/동시 분석 1개).
- 영상 키프레임: 미리보기·시간 스트립·재생 제어 다음 편집 헤더, 3탭, 이전/다음 키, 초안 Undo/Redo, 독립 속성별 키 추가/삭제·보간 및 X/Y 크기, 속성별 키 레인 및 곡선 카드. 기존 키 JSON을 전체 속성 키로 읽고 새 채널/곡선 필드를 저장하며 공통 렌더에서 독립 보간 적용. 새 문자열 7개 언어.
- 미완료/차이: 영상 불투명도 및 상세 색상·마스크 키프레임, 키 다중 선택/드래그/숫자 입력, 텍스트·스티커·오디오·PIP 선택 메뉴 및 상세 화면 완전 통일, 가로 작업공간의 공통 상단/조절 핸들, 원본 오디오 레인, 트랙 잠금·숨김·이름·순서·충돌 처리, 타임라인 트림/전환 핸들, iOS 실기기 화면과 정확한 시각 비교. 기존 기능 유지 여부와 렌더는 CI/실기기 확인 필요. 완전 동등성으로 표시하지 않음.


## 2026-12-24 — Android 재생 안정화 및 전체 기능 재점검

- 기준 main e18819e61654d84b08cb520f2ad33f04cf0f927b. iOS EditorPlayback/EditorPlaybackBar와 Android MainActivity/AdvancedEditorTools/ProjectComposition, 도구 카탈로그와 테스트 목록 비교.
- 메인: 프로젝트 시간 기준 탐색, 최신 탐색 1개만 유지/33ms 처리, 종료 지점 이전 프레임 탐색 및 종료 후 처음부터 재생, IDLE/오류 시 합성기 재준비, 같은 프레임 중복 탐색 회피, 12초 진행 정체 시 한 번 복구 후 재정체 오류 표시, 백그라운드 정지. 효과·오디오를 생략하는 대체 재생 없음.
- 상세: 초안/실제 렌더 입력 변경 시에만 합성 재준비, 키프레임 탐색과 재생 분리, 실제 재생 시간 반영, 정지 및 재시도. PlayerView 해제 시 연결 해제.
- 저장: 비율·PIP·자막·번역·프록시·분석의 저장 실패 시 화면을 임의로 닫지 않음. 오디오/PIP 가져오기·녹음·음원·TTS의 저장 실패 시 새 자산 정리, 분할/삭제/원본 오디오 분리의 선택 상태는 저장 성공 후 변경.
- 신규 테스트: PreviewSeekPolicyTest(최신 탐색/종료/재생 범위/정체 복구), AndroidEditorPlaybackTest(실제 EditorScreen/CompositionPlayer 2클립 재생·일시정지·프레임 이동·경계 통과·종료·재재생). 기존 main CI가 통과했더라도 이 신규 테스트 및 실제 기기 재생을 보장하지 않는다.
- 전체 기능 구현/검증 현황은 android/ANDROID_FUNCTIONAL_AUDIT.md 참조. Apple 앱 코드는 변경하지 않음. Android 완전 동등성/출시 승인 보류.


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
