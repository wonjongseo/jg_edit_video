# FRAME 멀티 플랫폼 동등 개발 지침

## 2026-12-27 — 체크리스트·PIP 작업 통합

2026-12-27 통합: 사용자가 지정한 원본 체크리스트는 fix/android-ios-parity의 android/IOS_PARITY_CHECKLIST.md (fa455b3)에서 확인했다. 기존 8개 커밋과 PIP 모션 3개 커밋(0d86e7f)을 모두 보존한다. 독립 브랜치 PIP CI 51981129290의 Android 빌드/단위 테스트/AAB/에뮬레이터 성공을 확인했다. 통합 후 새 회귀 및 실기기 검증은 미확정이며, 체크리스트 21번은 부분 구현이다. 백업 교환의 PIP 변환은 미구현(로컬 ZIP 보존과 구분). Android 클라우드만 제외.


## 2026-12-27 — Android PIP 배치 키프레임 (ANDROID-PARITY-18, QA-15/QA-17)

- 기준 main 5577f28. 사용자 지정 로컬 android/IOS_PARITY_CHECKLIST.md 원문은 원격 main에서 404, Project/Library에서도 미확인. 저장소의 RELEASE_PARITY_LEDGER.md P1-14 기준으로 진행하며 사용자 로컬 파일은 덮어쓰거나 새로 생성하지 않는다. 클라우드 동기화만 제외.
- PIP 자유 배치 X/Y/균일 크기/불투명도를 독립 원본 시간 키로 편집. 공통 재생바 마름모 추가/삭제 및 상세 진입, 속성별 키·자동 키·곡선·키 탐색, 실제 합성 미리보기, 확인 1회/취소 불변. 기존 키가 있는 속성의 일반 조절은 현재 시각 키를 수정; 없는 채널은 기존 정적 속성 수정. 잠금/숨김 및 고정 레이아웃에서는 키 편집 제한, 고정 레이아웃 동안 자유 배치 키 보존. 원본/기존 내부 클립 변형과 구분.
- 배속/트림/분할/복제 및 Undo에서 원본 시간 키 유지. 선택 시간 범위만 표시. JSON/백업/복원에 선택형 placementKeys 저장, 기존 데이터 기본 빈 배열. 공통 Media3 compositor에서 좌표·크기·불투명도 평가, 기존 내부 모션과 곱셈 유지.
- QA 추가: 2배속·트림된 PIP의 키 시간 및 독립 채널/분할, 실제 red PIP/blue 배경 MP4 100/900ms 색상 비교, 그룹 저장/백업 복원. 최신 main 5577f28 Android compile/JVM/AAB 및 emulator GPU/MP4 통과(51958434324). 새 PIP 변경의 CI/실기기 및 Apple 비교는 미확정; Apple 앱 소스 불변.
- 남은 PIP 차이: 독립 축/회전/앵커의 배치 키, 직접 조작/피사체 추적, 고급 마스크/블렌딩, 고정 레이아웃 키 UX, Apple와 실제 화면/출력 비교. READY 변경 금지.


## v1.1.172 — ZIP64 및 기본 독립 오디오 복원 (DATA-002)

Apple 복원은 단일 디스크 ZIP64의 64비트 디렉터리·엔트리를 지원한다. 양쪽은 기본 독립 오디오의 미디어·소스 구간·고정 배속·음량·선형 페이드·지원 범위의 음량 키 및 행 순서를 복원한다. 플랫폼별 소음 처리·리믹스·연결 음원 및 미지원 속성은 변환하지 않고 복원을 거부한다. 사진·텍스트·PIP·효과의 왕복은 구현 대기다.

## v1.1.171 — Apple Android ZIP 기본 영상 가져오기 (DATA-002)

Apple 파일 복원에서 Android ZIP v1/v2의 기본 영상 프로젝트를 가져온다. ZIP 경로·길이·CRC·참조 미디어를 확인한 후 기존 Apple 복원 절차로 설치한다. 트림·고정 배속·영상 반전과 회전·음량, 호환되는 이력 및 커서를 보존한다. ZIP64와 사진·독립 오디오·텍스트·PIP·고급 효과를 포함한 파일은 지원 범위 밖이다.

## v1.1.170 — Android FRAMEPK1 기본 영상 가져오기 (DATA-002)

Android 로컬 복원에서 Apple FRAMEPK1 기본 영상 프로젝트를 읽는다. 컨테이너 서명·길이·manifest 및 미디어 청크 무결성을 검사하고, 지원되는 영상 트림·고정 배속·편집 이력·커서를 복원한다. 미지원 편집 필드 또는 손상이 발견되면 프로젝트를 게시하지 않는다. 사진·독립 오디오·텍스트/PIP·고급 효과 변환과 Android ZIP → iOS는 구현 대기다.

## v1.1.169 — Android 로컬 백업 상태 보존 (DATA-002)

Android 로컬 ZIP v2는 현재 프로젝트, Undo/Redo, 과거 이력에서만 참조하는 미디어 및 마지막 커서를 보존한다. 복원은 새 프로젝트 ID에 저장하고 프록시 캐시를 제외한다. 기존 v1 ZIP은 현재 프로젝트만 복원한다. 이력 또는 필수 자산 검증 실패 시 기존 프로젝트를 보호한다. Apple FRAMEPK1과의 양방향 교환은 미구현이다.

## v1.1.168 — Android PIP 애니메이션 미리보기 (QA-18)

Android PIP 애니메이션 상세에서 시작·반복은 PIP 시작, 종료는 퇴장 효과 시작부터 자동 재생한다. 같은 프리셋도 다시 재생하며 PIP 이후 메인 영상은 프로젝트 끝까지 이어진다. 새 요청이 이전 준비 콜백을 대체하고 백그라운드에서 재생과 대기 요청을 중지한다. Android JVM 113건 통과. 실제 프리셋 연속 변경과 디코더·화면 전환·출력은 에뮬레이터 및 실기기 검증 대기.

## v1.1.167 — Android 오디오 복제 (QA-17t)

Android QA-17t: 같은 행에 복제본을 삽입하고 겹치는 같은 행의 후속 오디오만 이동한다. 잠금·연결 충돌·공간 부족 시 전체 변경을 거부한다. 기본 오디오 도구에서 실행하며 저장 성공 후 복제본을 선택한다. Apple 구현과 클라우드 제외 범위는 기존과 동일하다. Android JVM 회귀 통과, 기기 UI·저장/재실행·출력 검증은 대기 중이다.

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


## 2026-12-26 — Android canvas preview runtime (CANVAS-RUNTIME-12)

- P0-02/P2-02: Apple 기준 비율 편집에서 현재 프레임을 유지하고 실제 비율 초안 적용/취소를 분리. Android 공통 프리뷰 그래프와 EOS 재생 수명 개선. iOS/iPadOS/Mac Catalyst 소스 변경 없음. 새 Android CI 및 전체 실기기 비교 미확정.


## 2026-12-24 — EXPORT-001 / PERF-001

- `perf/media-export-and-thumbnails`에서 Apple 공통 오디오 편집 출력의 압축 영상 재사용·내보내기 원본 트랙 캐시·개발 진단을 적용했다. Android는 미리보기 타임라인의 클립별 썸네일 일괄 읽기를 적용했다. 양 플랫폼의 장시간 실기기 개선율은 미측정이다.

## 2026-12-22 — Android 홈·도구 다국어 (QA-STORE-02)

- Android 홈과 편집기 상단·도구 표시에 7개 언어 리소스를 적용한다. 사용자 이름 및 내부 동작 키는 보존한다. 다른 고급 기능과 오류 메시지의 직접 작성 문자열은 아직 남아 있으며 Android 전체 현지화는 미완료다. Apple 앱 변경 없음.

## 2026-12-22 — Android 안전 영역 (QA-STORE-01)

- Android 시스템 표시줄 및 컷아웃과 앱 콘텐츠를 분리한다. Apple 플랫폼의 기존 구현은 변경하지 않는다. 에뮬레이터와 실기기 검증 상태는 구분한다. Android 전체 UI 다국어 통일은 미완료다.

## 2026-12-20 — 모자이크 상태 및 검토 UI 개선

- QA-17/87: iPhone/iPad/Mac Catalyst 공유 모자이크 상태/구간 탐색 및 외형 조절 UI 개편, 기존 공통 분석·검토 안전·저장·Undo/Redo 유지. 기존 좁은/넓은 배치와 7개 언어 유지. SDK 및 실기기 검증 별도, Android 변경 없음(기존 보류).

## 2026-12-15 — 공통 미디어 카탈로그 UX (QA-10/QA-12/QA-14/QA-17b)

- 공통 카탈로그 QA-10/12/14/17b: iOS/iPadOS/Mac Catalyst 공유 탐색 컴포넌트, 폭 적응 그리드와 오디오 세로 목록, 확대/복원 및 Mac 레이아웃 선택 반영. 7개 언어 키 일치 확인. SDK/실기기 검증 별도. Android 변경 없음(기존 보류).

## 2026-12-15 — 필터 조정 진입 크래시 및 회귀 검증

- 필터 조정 진입 안정화: iOS/iPadOS/Mac Catalyst 공통 뷰 타입 경계와 조정값 방어, 기존 필터·효과·HDR 스코프·LUT·프리셋 기능 유지. iPhone/iPad 최적화 테스트 및 Mac 빌드 등록, SDK/실기기 미검증. Android 변경 없음.

## 2026-12-15 — 홈 새 프로젝트 버튼 무반응 후속 대응

- 홈 새 프로젝트 진입 후속: Apple 공통 직접 표시 및 상태 피드백, iPhone/iPad 런타임 테스트 등록. Mac/실기기/전체 SDK 검증 필요. Android 변경 없음.

## 2026-12-15 — 홈 신규 프로젝트 생성·가져오기 안정화

- 신규 프로젝트 생성·가져오기 안정화: iOS/iPadOS/Mac Catalyst 공통 홈 경로·파일 저장·오류/취소, iOS 홈 네이티브 광고 터치 범위. Android 변경 없음. SDK/실기기 재현 필요.

## 2026-12-15 — Apple 내보내기 실제 미리보기 및 설정 행 (EXPORT-001, QA-23j)

- EXPORT-001 / QA-23j: Apple 공통 720p SDR 실제 합성 검토 재생 및 설정 행/메뉴/HDR 스위치/압축 카드. 기존 출력·저장·광고 의미/7개 언어 유지. iPhone/iPad 최적화 SDK 회귀 등록, Mac/실기기/레이아웃 미검증. Android 기존 보류.

## 2026-12-15 — Apple 내보내기 작업 공간 개선 (EXPORT-001, QA-23i)

- EXPORT-001 / QA-23i: iPhone/iPad/Mac Catalyst 공통 내보내기 설정·진행·완료 UI 개선, 기존 테마/7개 언어 및 엔진/저장/광고 의미 유지. iOS 사진 저장 우선, Mac 파일 저장 유지. Android 기존 보류. 실제 Apple SDK/기기 및 시각 검증 필요.

## 2026-12-14 — 음성·오디오 키프레임 상세 진입 안정화 (Apple, QA-70 후속)

- AUDIO-002 / MOTION-001/002, QA-70 후속: Apple iPhone/iPad/Mac Catalyst 공통 오디오 키프레임 작업 공간 독립 렌더링 경계 및 진입 보호. 음량/밸런스·키/편집/출력 의미 불변, 기존 7개 언어 유지. 최적화 iPhone/iPad 런타임 검사 추가, 실제 SDK/실기기 미검증. Android 보류.

## 2026-12-14 — 스티커 카탈로그 스크롤 및 폭 안정화 (Apple, STICKER-001/002, QA-09/10)

- STICKER-001/002, QA-09/10: iPhone/iPad/Mac Catalyst 공통 스티커 폭·축별 탐색 위치 변경. 기존 선택/검색/즐겨찾기/렌더링 및 7개 언어 유지. Apple SDK/실기기 검증 필요. Android 보류.

## 2026-12-14 — 오디오 카탈로그 조작 및 높이 변경 (Apple, QA-12/QA-09)

- QA-12/QA-09: iPhone/iPad/Mac Catalyst 공통 음악·효과음·즐겨찾기 목록 행 재생/추가 및 독립 세로 위치 복원, 기존 7개 언어·편집/출력 불변. Android 보류 유지. Apple SDK 및 실기기 높이·스크롤·휠/접근성 검증 필요.

## QA-85 — 녹음 효과음 500종 확장 (v1.1.151)

- Apple iPhone/iPad/Mac Catalyst 공통 Full 500/Lite 50·13개 카테고리·7개 언어. 기존 200/30 ID·파일·표시·순서 보존. BGM 및 Android 변경 없음.
- 실제 500개 파일 FFmpeg 디코딩·고유 비무음 PCM/해시, 전체 정적 회귀 통과. 기기별 SDK·청취·편집/출력 검증 별도.

## QA-84 — 피사체 추적 화면/장시간 분석 (v1.1.150)

- iPhone/iPad/Mac Catalyst 공통 텍스트/스티커 준비 변형, 분석 중 진행/취소·성공 후 복귀, 실제 PTS 순차 분석, 20초 확인 체크포인트·실패 구간만 대체 분석 및 제한적 복구/오류 시간. PIP 공통 엔진·진행 및 기존 준비 이동 규칙. 7개 언어, 원본·Undo 보호. Android 보류(변경 없음). SDK 및 실기기 추적 품질 별도.

## QA-83 — 모자이크 검토 탐색 및 자동 스크롤 (v1.1.149)

- iPhone/iPad/Mac Catalyst 공통 검토 UI: 설정 영역만 스크롤·선택한 정확 원본 프레임에서만 승인. 7개 언어 및 Android 보류, Apple SDK/실기기 별도.

## QA-82 — Pan & Zoom 조작 명칭 및 최근 사용 (v1.1.148)

- Apple 공통(iPhone/iPad/Mac Catalyst) 코드와 7개 언어 반영, 기존 18종 및 구도 기반 선택·저장/Undo 보호. 정적 회귀 통과, iPhone/iPad SDK CI 등록 및 기기 검수 별도. Android 기존 보류.

## QA-81 — 녹음 기반 효과음 전량 교체 (v1.1.147)

- Apple iPhone/iPad/Mac Catalyst 공통 번들 카탈로그·검색·미리 듣기/삽입·기존 파일 보존 코드 적용. Full 200/Lite 30, 11개 카테고리, 7개 언어. 레거시 효과음은 신규 추가/탐색 불가.
- 소스와 실제 파일 디코딩 정적 검사 통과; Apple SDK/기기별 UI·청취·출력 미검증. Android 구현 보류 그대로.

## QA-80 — 모자이크 단기 복구 및 원본 검토 승인 (v1.1.146)

- iPhone/iPad/Mac Catalyst 공통. 실제 PTS 기반 재분석·승인 범위 저장 및 출력 규칙, 7개 언어. Android 보류, SDK/실기기 미검증.

## QA-79 — 모자이크 여백·스티커 추적 (v1.1.145)

- iPhone/iPad/Mac Catalyst 공유 화면에서 시간과 원본 비교 8pt 간격 및 스티커 기본 도구의 공통 피사체 추적. 기존 텍스트/PIP 추적, 사용자 지정 순서, 위치 키·해제·Undo/저장 및 7개 언어 유지. Android 보류(변경 없음). QA-77 포함, Apple SDK/실기기 별도.

## QA-78 — Pan & Zoom 확장 및 재생바 시간 제거 (v1.1.144)

- iPhone/iPad/Mac Catalyst 공통 18종·강도·곡선·사용자 프리셋·제거 및 재생바 한 줄. 기존 출력/데이터 규약 유지. Android 전용 A/B 및 UI 동등 구현 사용자 보류, 변경 없음. SDK/기기 검수 별도.

## QA-76 — Pan & Zoom 프리셋 선택 표시 (v1.1.142)

- iPhone/iPad/Mac Catalyst 공통 A/B 구도 기반 선택 강조·접근성 및 저장 재진입. 기존 데이터·화면 배치·최근 사용 유지. Android 동등 전용 A/B 편집 사용자 보류, 이번 변경 없음. 최적화 Apple SDK/실기기 검수 별도.

## QA-75 — 재생 시간 여백·속성 자동 키 (v1.1.141)

- iPhone/iPad/Mac Catalyst 일반 재생바 6pt 아래 여백, 공통 상세 속성 자동 키 현재 커서만 생성. 기존 첫/끝 값 유지 보간, 키/원본·저장/Undo·Pan & Zoom 전용 동작 보존. Apple SDK 및 실기기 검증 별도. Android 보류 유지.

## QA-74 — 타임라인 표시 메뉴 (v1.1.140)

- iPhone/iPad/Mac Catalyst 공통 표시 설정 세 항목 및 별도 줌 숨김 시 대체 접근. 스냅 설정은 공통 홈·편집기 편집 환경, 헤더 조작은 헤더, 시간은 중앙 재생 아래. 저장값/프로젝트/출력 불변. SDK 및 실기기 검증 별도. Android 보류 유지.

## QA-73 — 모자이크 이탈·재등장 (v1.1.139)

- Apple 수동 모자이크 원본 PTS 자료의 확인/화면 밖/미확인 분리, 경계 근거와 외형 부분 재매칭, 단일 확인 저장·Undo 복귀 유지. 기존 nil과 신규 offscreen을 구분하며 회전/배속/병합을 보존. iPhone/iPad/Mac Catalyst 실제 검수 별도, Android 보류.

## QA-72 — 일반 재생바 (v1.1.138)

- iPhone/iPad/Mac Catalyst 동일 Apple 공통 재생바 의미·중앙 시간, 기기별 버튼 크기·접근성·창 너비 대안. 일반 편집만 변경, 상세 편집/기존 실행 동작 및 저장 데이터 유지. Android 키프레임/타임라인 동등 구현 보류 상태 유지(이번 코드 변경 없음). 실제 SDK/기기 검수 별도.

## QA-71 — 모자이크 미리보기 및 분석 완료 (v1.1.137)

- Apple 공유 작업 화면에 영상 하단 고정 조절과 12pt 여백, 최신 대기 요청 병합·정확 정착, 영역별 미리보기와 미확인 경고, 정상 분석 자동 확정/Undo 적용. 기존 저장 데이터 보호·원본 PTS 유지. iPhone/iPad/Catalyst 실제 SDK/기기 검수 별도, Android 보류.

## QA-70 — 키프레임 작업 공간 안정화 (v1.1.136)

- iPhone/iPad/Mac Catalyst 공유 SwiftUI 화면의 비인라인 라우팅·독립 속성/키 목록/곡선 영역 및 슬라이더. 키프레임 모델·원본·출력 의미 불변. 최적화 iPhone/iPad 테스트 등록, 실기기 및 Catalyst 검증 별도. Android 보류 유지.

## QA-68 — 도구 위치·반응형 트랙 헤더 (v1.1.134)

- Apple 공통 모델·표현 계층에서 선택 대상 키프레임, 중앙 재생, 미리보기 설정, 타임라인 표시·트랙 관리 분리를 적용. iPhone 좁은 화면에서는 접힌 헤더/행 메뉴, 넓은 iPad/Catalyst는 펼친 헤더/직접 조작 기본. 창 폭 변화에 반응하고 시간축 보존. 잠금 및 원본·Undo 의미는 동일. Android 보류 유지, 향후 동등 구현 요구로 등록. 실제 SDK/기기 인수 별도.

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
| UX-003/011/012 / LAYER-001 / AUDIO-001~003 — 직접 레이어 조작·오디오 메뉴·정지/스크롤 | 공통 모서리/손잡이·핀치/회전·비율, 메뉴 정리, 프리뷰 및 스크롤 보완, 미빌드 | Apple 공통 코드, 좁은/넓은 창·정지 재현 QA 필요 | Apple 공통 코드, 포인터 제스처/Catalyst 빌드 확인 필요 | 현재 PIP/스티커/다중 트랙 오디오 합성 및 텍스트 출력 미구현; 동일 기능의 실제 편집 엔진 선행 필요. 기존 Android 코드 미변경 |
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

## 2026-12-03 공통 편집 환경·텍스트·페이드 개정

작업 브랜치 `fix/editor-text-fade-preview-preferences`는 직접 조작 승인 작업 `bc154b3` 위에서 이어 작업한다.

| 요구 | iPhone | iPad | Mac | Android |
|---|---|---|---|---|
| UX-003/011/012, TL-001: 편집 환경·선택·스크롤 | 코드 반영 | 공통 코드, 창 크기별 QA | 공통 Catalyst, 포인터 QA | 클립 탭 기본 선택 및 영속 설정 코드 반영, 스크롤/스냅/레이어 설정은 엔진 선행 |
| TEXT-001~003 / MOTION-001~002: 텍스트 상자·서식·초기화·구간 재생 | 코드 반영 | 공통 코드, 넓은 상세 화면 | 공통 Catalyst, 네이티브 Mac 미구현 | 자동 너비 미리보기·글꼴 크기·초기화·애니메이션 표기, 실제 프로젝트 레이어 구간 재생/텍스트 출력 및 고급 서식 미구현 |
| AUDIO-002~003: 페이드 곡선·파형·미리 듣기 | 코드 반영 | 공통 코드 | 공통 Catalyst | 다중 트랙 오디오 엔진 및 파형/페이드 미구현 |
| LAYER-001/PERF-001: 미리보기 연속성·직접 조작 | 코드 반영, 이전 승인 핸들 유지 | 공통 코드, 넓은 창 구간 QA | 공통 Catalyst, 포인터 QA | PIP/스티커 합성 엔진 미구현 |
| QA | SDK 빌드/기기 미검증 | 기기/창 크기 검증 대기 | Catalyst 빌드/기기 미검증 | Gradle/기기 미검증 |

기능 의미는 동일하게 유지하되 미지원 Android 기능을 완성으로 표기하거나 가짜 UI를 추가하지 않는다.

## v1.1.37 — 2026-12-03

| 요구 | iPhone/iPad/Mac Catalyst | Android |
|---|---|---|
| TL-001~005 / UX-003: 선택·도구·재개 | 메인/PIP 선택 정책, 세로 최소 노출, 삭제 후 스크롤, 가용 폭 바로가기, 위치 복원 코드 | 기존 메인 선택 정책 유지, 프로젝트별 커서 저장/복원 추가 |
| AUDIO-002 / PERF-001 | 메타데이터/파형 병렬 상한·재생 독립 준비·재시도 | 다중 트랙 오디오/파형 미구현 |
| TL-002 / 효과·필터 | 손잡이의 실제 경계 추종/취소·마지막 표시 프레임, 선택 구간 재생 | 실시간 레이어 손잡이 및 효과·필터 엔진 미구현 |
| QA | SDK/실기기 및 실제 성능 측정 대기 | SDK/기기 검증 대기 |

기준 main b8d0ba5, 작업 브랜치 fix/timeline-preview-resume-adaptive-tools. Apple 공통 작업 공간 및 Catalyst 코드, 네이티브 Mac 미구현.

## v1.1.38 — 2026-12-03

| 요구 | iPhone/iPad/Mac Catalyst | Android |
|---|---|---|
| TEXT-002/003 | 새 좌우 기본 여백, 기존 스타일 유지, 샘플 1회 및 다시 보기 | 기존 텍스트 미리보기 9dp 가로/6dp 세로, 선택 샘플 1회 및 다시 보기 |
| MOTION-001/002, UX-011 | 시각/오디오 키프레임 초안 Undo/Redo, 텍스트/스티커 영상 재사용, 준비된 메인/PIP 합성 재사용 | 키프레임 합성/초안 엔진 미구현 |
| TL-002 | 홀드 이동 겹침 및 방향 판정 보완 | 다중 행 텍스트 타임라인 미구현 |

SDK/실기기 및 실제 재생 지연 측정 대기. Apple 공통 코드이며 네이티브 Mac 미구현.

## v1.1.39 — P0 내보내기 및 성능

| 요구 | iPhone/iPad/Mac Catalyst 공통 코드 | Android 기존 구현 |
|---|---|---|
| EXPORT-001 / QA-23c | 준비/대기/인코딩/검증, 실제 진행 신호·용량·경과, 디스크/발열 경고, 취소·재시도·설정 검증, 미리보기 자원 해제 | Media3 메인 영상 준비·진행/경과/바이트 및 저용량 검사·취소·빈 파일 검사, 플레이어 중지/복귀; 기존 해상도/FPS 기능 범위 유지 |
| PERF-001 / MOTION-001~002 | 중복 seek 억제, 정확한 최신 초안 사전 합성, GIF lazy decode·캐시 및 커서 우선 프록시 | 고급 키프레임/프록시/합성 엔진 미구현 |
| TL-001~005 / AUDIO-002 | 구간 색인, 공유 썸네일/파형, 완료 구간 부분 표시, 취소/재시도 | 기존 메인 시퀀스; 다중 트랙/파형 동등성 미구현 |
| 기기 QA | iPhone/iPad 및 Catalyst 빌드·177분 4K60·출력 동등성·지연/메모리/발열 미검증 | Gradle 및 기기 검증 미실행; 고급 출력 기능 구현·검증 별도 |

원본/출력 설정 강제 하향 금지. 장시간 처리 중 백그라운드 지속은 플랫폼 제약을 따른다. 90초 무변화는 경고이지 실패 판정이 아니다.

## v1.1.40 — 플랫폼 가지 분리

| 가지 | 범위 | 상세 검증/격차 기록 |
|---|---|---|
| fix/restore-p0-merge-content | main의 병합 내용 누락 복구, 공통 기준 | FRAME_SPEC v1.1.39/40 |
| feature/ipad-parity-v1.1.40 | Apple 공유 엔진 및 iPad 창 적응 | ios/IPAD_PARITY.md |
| feature/mac-catalyst-parity-v1.1.40 | Apple 공유 엔진 및 Catalyst 환경 | ios/MAC_PARITY.md |
| feature/android-parity-v1.1.40 | Android 실제 렌더러/편집 기능 확대 | android/ANDROID_PARITY.md |

기존 플랫폼 역사 가지를 덮어쓰지 않는다. 위 3가지의 결과는 각 플랫폼 상세 기록에서 확인하며 미구현 및 미검증을 구분한다.


## v1.1.41 — Mac Catalyst 빌드 오류 대응

| 가지 | 반영 | 확인 상태 |
|---|---|---|
| fix/mac-catalyst-build-compatibility | 최신 main `40a0d32` + Mac 승인 작업 보존; 번역 API iOS 18+/Catalyst 26+ 가드, 미지원 번역 안내, 10개 앱/테스트 조건부 Mac 번들 ID 및 테스트 경로, AVFoundation Sendable 경고 대응 | 소스/리소스 정적 확인; Xcode 빌드·서명·실기기 대기 |

기존 iPhone/iPad 최소 버전, 번역 지원 조건과 번들 ID 유지. Android/iPad 별도 가지 미변경. 미지원 Mac 번역 때문에 앱 전체 최소 OS를 올리지 않는다.


## v1.1.42 — 음성 텍스트 입력

| 가지 | 작업 범위 |
|---|---|
| feature/ios-voice-text-input | 공통 Apple 받아쓰기, 자동 자막 안정성 |
| feature/ipad-voice-text-input | 공통 Apple 받아쓰기 + 기존 승인 iPad 적응 |
| feature/mac-voice-text-input | 공통 Apple 받아쓰기 + Catalyst 마이크 접근 설정 |
| feature/android-voice-text-input | Android 별도 실제 온디바이스 받아쓰기 + 이전 Android 편집 작업 |

Apple 정적 확인/Xcode 빌드 대기, Android SDK/Gradle 및 실기기 검증 대기. 사용자 승인 없는 녹음 트랙 자동 자막 및 배속 커서 변경 제외.


## v1.1.43 — Apple 공통 빌드 및 취소 경고 대응

| 가지 | 대상 / 코드 | 검증 상태 |
|---|---|---|
| fix/apple-editor-typecheck-and-export-cancellation | iPhone/iPad/Mac Catalyst 공통 생명주기 뷰 타입 검사 분리, 세션별 actor 취소, 자막 언어 onChange | 정적 검사 및 소스 대조; 5개 스킴 Xcode 빌드, XCTest 및 실기기 QA-26a 대기 |
| Android | 기존 feature/android-voice-text-input 병합 상태 유지 | 이번 Apple 빌드 문제 대상 아님 |

별도 iPad/Mac 코드 복제 없이 기존 공통 Apple 소스에 수정. 플랫폼별 기존 권한/빌드 구성 및 Android 코드 보존.


## v1.1.44 — Apple 타임라인 최초 표시 및 받아쓰기

| 가지 | 대상 / 코드 | 검증 상태 |
|---|---|---|
| fix/timeline-initial-layout-and-dictation | iPhone/iPad/Mac Catalyst 공통 초기 커서 및 폭 기반 타임라인 배치, 최신 온디바이스 받아쓰기/언어 목록·상태·오류 개선 | 정적 검사; Xcode 스킴 빌드, XCTest 및 각 기기 QA-04c/QA-08e 대기 |
| Android | 별도 네이티브 구현 유지 | 이번 Apple API 및 SwiftUI 문제와 다른 구현; Android 코드 변경 없음 |

기존 최소 OS/사용자 데이터/자동 자막/서버 미사용 원칙 유지. 최신 Speech API의 실제 언어 및 모델 지원, 시스템 권한 및 관리 정책 차이는 기기별 확인 필요.


## v1.1.45 — 실시간 텍스트 받아쓰기

| 가지 | 대상 / 코드 | 검증 상태 |
|---|---|---|
| fix/live-text-dictation-feedback | iPhone/iPad/Mac Catalyst 공통 최신 인식 엔진의 실시간 결과 설정, 입력 스트리밍·중간 문자열 처리·직접 표시 | 정적 검사; Apple SDK 빌드, XCTest 및 QA-08f 실기기 대기 |
| Android | 기존 별도 음성 입력의 부분 결과 구현 유지 | 이번 사용자 보고는 Apple 동작; Android 코드 변경 없음 |

main `d9fe801`의 실제 파일 내용에서 작업. v1.1.44의 수정은 복구 브랜치로 재반영되었으며 사용자 음성 인식 시작 성공 확인, 이번 변경은 듣는 도중 표시 문제 대응이다.


## v1.1.46 — 타임라인 텍스트 홀드 이동

| 가지 | 대상 / 코드 | 검증 상태 |
|---|---|---|
| fix/landscape-text-track-drag | iPhone/iPad/Mac Catalyst 공통 UIKit 홀드·팬 배타적 소유, 동일 표시/히트 좌표와 짧은 텍스트 터치 보정, 축·취소 구분 | 정적 검사; Xcode 빌드, XCTest, 실기기 QA-04d 대기 |
| Android | 기존 네이티브 타임라인 제스처 유지 | 이번 SwiftUI/UIKit 사용자 보고의 대상 아님 |

현재 main `f3c97dd`의 실제 파일에서 작업. 가로 모드 재현 실패 보고를 별도 회귀 QA로 추적하며, 이전 타임라인 기능을 유지한다.


## v1.1.47 — 텍스트 시간 이동 재발 대응

| 가지 | 대상 / 코드 | 검증 상태 |
|---|---|---|
| fix/text-timeline-horizontal-move | iPhone/iPad/Mac Catalyst 공통 텍스트 홀드 시간 이동 계산·확정 분리, 스크롤뷰 로컬 좌표, 축 교정, 시작 시간/경계 피드백 | 정적 검사; XCTest 및 실기기 QA-04e 대기 |
| Android | 기존 네이티브 타임라인 유지 | 이번 Apple 사용자 보고의 대상 아님, 변경 없음 |

main `16f9406` 기준. 사용자가 상하 행 이동 성공을 확인했으나 좌우 시간 이동 실패를 다시 보고함. 기존 Apple 공통 코드 및 Android 분리 유지.


## v1.1.48 — 영상 도구 소유권 및 상세 타임라인

| 가지 | 대상 / 코드 | 검증 상태 |
|---|---|---|
| fix/apple-editor-tool-deduplication | iPhone/iPad/Mac Catalyst 공통 전체/기본/더보기 중복 제거, 마스크·애니메이션·더보기 시간축 제거, 상세 읽기 전용 타임라인 폐기, 영상 애니메이션 분류 및 구간 1회 재생 | 정적 검사; XCTest/Xcode 및 QA-17j 기기 검증 대기 |
| Android | 기존 네이티브 구현 유지; 메인 효과·마스크·고급 영상 애니메이션·더보기 경로 미구현 | 동일 메뉴 중복 없음, 향후 구현 시 v1.1.48 정책 적용 |

## v1.1.49 — 영상 애니메이션 문맥 자동 미리보기

| 브랜치/플랫폼 | 공통 요구 | 검증 상태 |
|---|---|---|
| fix/apple-animation-context-preview | iPhone/iPad/Mac Catalyst: 프리셋 자동 1회, 메인 시작 효과의 직전 영상 꼬리 최대 1초, 이전 요청 취소/동일 합성 재사용, 실제 영상 연결·키 저장 불변 | 정적 검사 및 모델 테스트 추가; Xcode/실제 재생·실기기 QA-17k 대기 |
| Android | 동일 메인/PIP 애니메이션 UI 미구현; 기존 텍스트 샘플 1회 유지. 동일 기능 도입 시 공통 정책 적용 | 변경 없음 |

## v1.1.50 — 영상 애니메이션 연속 재생

| 브랜치/플랫폼 | 공통 요구 | 검증 상태 |
|---|---|---|
| fix/apple-animation-continuous-preview | iPhone/iPad/Mac Catalyst: 메인 시작 효과 직전 클립 끝 최대 2초, 종료 이후 다음 클립까지 실제 재생, 모든 영상 애니메이션 프로젝트 자연 종료까지 연속 재생, 기존 키 편집/다른 도구의 제한 유지 | 정적 검사 및 모델 테스트 갱신; Xcode/실제 재생 QA-17l 대기 |
| Android | 동일 영상 애니메이션 UI 미구현. 기존 텍스트 샘플 동작 유지. | 변경 없음 |

main `eca3a34` 기준. 이전 가로 텍스트 시간 이동 수정 및 플랫폼별 엔진, 프로젝트 데이터·기존 키프레임/전환 보존.

## v1.1.51 — 키프레임 자석

| 작업 브랜치 | 공통 적용 및 차이 | 검증 |
|---|---|---|
| fix/apple-timeline-keyframe-snap | iPhone/iPad/Mac Catalyst 일반/상세 느린 탐색만 스냅, 정확 좌표·인접 키·선택 우선/다른 펼쳐진 트랙·햅틱/강조; Android 동등 키 표시/스냅 엔진 미구현(변경 없음) | 정적 검사 및 XCTest 추가, Xcode/QA-17m 기기 검증 대기 |

## v1.1.52 — 키프레임 스냅 기기별 감도 회귀

| 작업 브랜치 | 공통 적용 및 차이 | 검증 |
|---|---|---|
| fix/apple-keyframe-snap-device-consistency | iPhone/iPad/Mac Catalyst 동일 선택 키 8/16pt와 실제 이동 속도 및 고정 pps; 다른 행 보조 자석 4/6pt, iPad/Mac 전폭 680pt 이상 8/10pt 및 연속 저속 표본 보완(좁은 창 포함). Android 동등 엔진 미구현으로 변경 없음. | QA-17n 정적/리소스 검사 통과, 모델 XCTest 추가, 사용자 보고 iPad 증상 및 Xcode/실기기 검증 대기 |

## v1.1.53 — Pan & Zoom A/B 시간축

| 작업 브랜치 | 플랫폼 | 검증 |
|---|---|---|
| fix/apple-pan-zoom-endpoint-keyframes | iPhone/iPad/Mac Catalyst 공통 A/B 두 점 표시·스냅, 슬라이더 저장 시 이전 A/B 대체, 필요할 때만 식별된 내부 보호 키. Android는 전용 A/B UI/렌더 미구현으로 변경 없음. | 모델 XCTest 4개 추가, QA-17o Xcode/실기기/출력 대기 |

## v1.1.54 — iPad 스냅 입력 재회귀

| 작업 브랜치 | 플랫폼 | 검증 |
|---|---|---|
| fix/ipad-keyframe-snap-input | iPad 실제 입력 시각/짧은 표본 보정 및 독립 거리 12/18pt(다른 행 10/14pt); iPhone 기존 8/16pt 및 4/6pt, Mac 기존 규칙 유지. Android 미변경. | 모델 XCTest 5개 추가, QA-17p Xcode/실기기 대기 |

## v1.1.55 — 모바일 스냅 통일 및 Pan & Zoom 복귀

| 작업 브랜치 | 플랫폼 | 검증 |
|---|---|---|
| fix/apple-snap-parity-pan-zoom-return | iPhone/iPad 동일 8/16pt·4/6pt, 기본 ON 및 사용자 OFF 존중; Mac 기존 스냅 유지. Apple 공통 Pan & Zoom 진입 커서/오프셋 확인·취소 복원. Android 미변경. | QA-17q/r 정적·리소스 검사 통과, 모델 XCTest 추가, Xcode/실기기 대기 |

## v1.1.56 — 스냅 강도 및 오디오 인접 복제

| 작업 브랜치 | 플랫폼 | 검증 |
|---|---|---|
| fix/apple-snap-strength-audio-insert | iPhone/iPad/Mac 공통 강도 설정 및 오디오 같은 행 인접 복제·충돌 후속 최소 이동. Android 동등 엔진 미구현으로 변경 없음. | QA-17s/t 모델 XCTest 추가, 정적/리소스 및 Xcode/실기기 구분 |

## v1.1.58 — 선택 모서리 크기 조절

| 작업 브랜치 | 플랫폼 | 검증 |
|---|---|---|
| fix/apple-overlay-corner-resize | iPhone/iPad/Mac Catalyst: 일반 텍스트/자막/스티커 및 스티커 조절의 원형 손잡이 대신 L자 모서리 드래그. 정밀 텍스트 상자/PIP 유지. | QA-17u 모델 XCTest 4개 추가, Xcode/터치/마우스/실기기 및 출력 대기 |
| fix/android-text-corner-resize (v1.1.59, Apple 작업에 이어서 병합) | Android 기존 텍스트 전용 편집에서 네 모서리 드래그/공유 렌더 배율/초안·취소. 스티커/GIF 엔진과 Apple식 일반 선택 모드 미구현은 그대로. | QA-17u JUnit 3개 추가, Gradle/SDK·실기기 및 출력 대기 |

## v1.1.60 — Android 편집 기능 통합 작업

| 작업 브랜치 | 플랫폼 | 검증 및 남은 차이 |
|---|---|---|
| feature/android-complete-editor-parity | Android Compose/Media3 합성·다중 레이어·효과·모션·오디오·자동 편집·오프라인 자막/번역·프록시·출력 경로 확장 | SDK 36/Kotlin 실제 의존성 전체 컴파일, JUnit 23개. Gradle APK 조립 및 단말/장시간 QA 미검증, 세부 미충족 사양은 `android/ANDROID_PARITY.md` v1.1.60. iPhone/iPad/Mac 미변경. |

## v1.1.61 — 분석 기반 편집 명칭 및 안내

| 작업 브랜치 | 플랫폼 | 검증 |
|---|---|---|
| fix/apple-analysis-edit-labels-and-feedback | iPhone/iPad/Mac: SMART-001 명칭 및 분석 조건별 안내. 분석/편집 기준 유지. | XCTest 추가, Xcode/실기기 미실행. Android 별도 작업. |
| fix/android-analysis-edit-labels-and-feedback (v1.1.62, Apple 작업에 이어서 병합) | Android: 공통 명칭, 오디오 분석 불가/후보 없음/변경 없음/적용 실패 구별. | JUnit 추가, Gradle/SDK 및 실기기 검증 대기. |

## v1.1.63 — 키프레임 피드백/애니메이션 확대

| 작업 브랜치 | 플랫폼 | 검증 |
|---|---|---|
| fix/apple-keyframe-feedback-animation-catalog | Apple 공통 앵커/현재 값 복사·붙여넣기/중앙 이동 및 실제 보간 그래프, 시작 14·종료 10·반복 8개. | XCTest 추가, Xcode 및 실기기 미실행. Android 별도 대응. |
| fix/android-keyframe-feedback-animation-catalog (v1.1.64, Apple 작업에 이어서 병합) | Android 메인 영상 키 복사/앵커/보간/그래프 및 모션 32종 실제 합성 연결. | JUnit 추가, SDK/Gradle/실기기 대기. PIP·텍스트/스티커 고급 키 및 플랫폼별 합성 차이는 Android 동등성 문서 참조. |

## v1.1.65 — 영상 편집 적용 표시 (UX-006)

| 작업 브랜치 | 플랫폼 | 검증 |
|---|---|---|
| fix/editor-applied-tool-indicators | Apple 공통: 메인/PIP 기본 행 및 더보기, 전체 편집·필터·효과·캔버스의 저장된 편집값 표시 | XCTest 3개 작성, 정적 검사 통과, SDK 및 QA-17v 실기기 대기 |
| fix/editor-applied-tool-indicators | Android: 현행 메인 영상 속도/효과/애니메이션/전환/마스크/Pan & Zoom/키프레임 버튼 적용 표시 | JUnit 1개 작성. Gradle/SDK 및 실기기 대기, PIP 개별 도구 행 미충족 |

## v1.1.66 — 개발6 요청 보강 / 장시간 4K60

| 작업 브랜치 | 플랫폼 | 구현 및 검증 |
|---|---|---|
| fix/editor-review-and-4k-performance | iPhone/iPad/Mac | 적용 표시 선행 변경, 중심 좌표·키 복사/앵커·곡선·32종 안내·선택 해상도/FPS 역재생, 합성/오디오 연산 재사용 및 결과 측정 복사. XCTest 4개 추가, 기존 역재생 테스트 보강. SDK/실기기 대기. |
| fix/editor-review-and-4k-performance | Android | 음량 독립 도구, 메인 키 및 PIP 위치/표시, 역재생 H.264 파생 파일, 모션 및 PIP 구간 검색, 관측 PSS/발열/FPS 측정 복사. JUnit 3개 및 기존 표시 테스트 보강. 고급 독립 XY/전체 PIP 키/고정 FPS 동등성은 여전히 미충족; 기기 인코더/방향/출력 및 SDK 검증 대기. |

공통 QA-17v/w 및 QA-23c 실기기 검수 전 완료로 판정하지 않는다. 원격 main `2d3ac81` 및 로컬 선행 커밋 `94b91d4` 기반.

## v1.1.67 — 타임라인 드래그 및 상세 UI

- Apple/Android: 정적 회전·반전 썸네일, 길게 잡고 가장자리 연속 자동 스크롤 및 다중 순서 미리보기. Apple 연결 음성 행도 동기 이동, 독립 레이어 불변; Android 원본 소리는 메인 영상에 내장되어 함께 이동하나 별도 연결 음성 행/분리 UI 미지원.
- 공통 역재생 명시적 확대·실패 시 사용자 확인 재시도, 앵커 기본 OFF/자동 ON, 순간 복사 피드백, 중앙 이동 여백, 곡선 기준선 점선. 30초 제한 유지. QA-17x 실제 실행 검증 대기.

## v1.1.68 — 키프레임 선택 안내

- iPhone/iPad/Mac 공통 곡선 탭에서 "키프레임을 선택해 주세요"로 수정. Android는 이미 시작 키 선택을 안내하므로 변경 없음. 그래프 배치와 재생 중 이동 경로 표시 변경은 승인 대기.

## v1.1.69 — Apple P0/P1 (Android 보류)

| 범위 | iPhone | iPad | Mac Catalyst | Android |
|---|---|---|---|---|
| MOTION-001/002, QA-17y | 고급 그래프/경로/복사 코드 반영, QA 대기 | 공통 코드, 회전·창 검수 대기 | 공통 코드, 포인터·창 검수 대기 | 사용자 요청 보류; v1.1.68 상태 |
| PERF-001, QA-23d | 색인/메타데이터/합성 계측, 실측 대기 | 공통 코드, 실측 대기 | 공통 코드, 실측 대기 | 보류 |
| SMART-001/SUB-001 | 분석·리뷰·자막·번역 개선, 지원 언어/정확도 검수 대기 | 공통 코드, 실측 대기 | OS별 Speech/Translation 지원 조건 및 실측 대기 | 보류 |
| 적응형 작업공간 | 기존 기본·상세 화면 유지 | 넓은 창 세로 분할 및 전폭 타임라인 | 넓은 창 분할, 타임라인 포커스 단축키, 간접 포인터 홀드 | 보류 |

Apple 앱 빌드 및 QA 전 실제 동작/성능 성공으로 판정하지 않는다. Android 공통 동등성은 후속 일괄 작업에서 확인한다.

## v1.1.70 — Apple 편집기 진입 충돌 (QA-26b)

- iPad Development Lite 실제 EXC_BAD_ACCESS 보고: SwiftUI 생명주기·프레젠테이션 타입 깊이 제한 및 독립 메타데이터 호스트 적용. iPhone/iPad/Mac 공통 코드, 원래 기능/저장/빌드 구성 불변. 실제 최적화 빌드 및 진입·재진입/시트/트랙 메타데이터 검수 대기.
- Android 사용자 보류 유지, 코드 변경 없음.

## v1.1.71 — Mac Catalyst 받아쓰기 PCM 호환성 (TEXT-001, BUILD-001, QA-26c)

- 브랜치 `fix/mac-catalyst-dictation-pcm-copy`: iPhone/iPad/Mac 공통 AVAudioPCMBuffer 채널 복사, 기존 변환·권한·오류 처리 유지. Mac Catalyst Development Lite 컴파일 오류에 대한 코드 대응이며 실제 Apple SDK 빌드/마이크 입력은 미검증.
- Android 사용자 보류 유지, 코드 변경 없음.


## v1.1.72 — 출력/사진/언어 (Apple)

- iPhone/iPad/Mac Catalyst 공통 HEVC, HLG HDR(HEVC Main10), 목표 평균 비트레이트 및 예상 파일 크기 구현. 실제 지원 여부·색감·Xcode 컴파일과 4K60 실측 대기.
- 공통 사진 기본 3초/논리 길이 연장(메인 및 PIP), 명시적 구형 사진 처리. 실기기 재생·합성/Undo 및 저장 재검증.
- 공통 시스템/7개 언어 설정 및 네이티브 .lproj 리소스. 모든 UI 완전 현지화/레이아웃 검수는 아직 미완료.
- Android 보류 유지.


## v1.1.73 — DATA-002 (Apple 백업)

- iPhone/iPad/Mac Catalyst 공통: 계정 iCloud 자동 증분·수동 .frameproject 스트리밍·복원/충돌·설정·7언어. iPhone/iPad 충전 조건, Catalyst 충전 조건 미제공(전원 상태 확인 불가).
- Full/Lite 공통 컨테이너. 미지원 절차적 스티커는 Full 빌드 안내, GIF 실제 파일 포함. 서명/전송/기기 성능 실제 검증 전.
- Android 보류/포맷 명세로 설계 기반만 확보.

## v1.1.74 — DATA-003 (선택적 기기 간 동기화)

| 대상 | 상태 | 검증 |
|---|---|---|
| iPhone/iPad | Apple 공통 코드; 계정/프로젝트별 opt-in·DAG·충돌·휴지통 | 실제 iCloud 및 Xcode QA-26e 대기 |
| Mac Catalyst | 동일 구현 및 기존 shared container | entitlement/provisioning 및 실제 빌드 대기 |
| Android | 사용자 보류 | 별도 동등성/공통 포맷 검토 |

DATA-002 백업/파일 교환 유지. 실시간 공동 편집·원격 이력 자동 물리 GC 없음; 30일 휴지통과 로컬 clean 미디어 회수. 클라우드 이력과 청크는 다른 기기 안전을 위해 보존.

- v1.1.75 EXPORT-001: 원본 해상도/FPS·원본 데이터율 기반 압축/목표 용량·조건부 무편집 스트림 유지 및 실제 비트레이트 공통 계획은 Apple 구현 코드, 기기 QA 대기; Android 후속 대응.

- v1.1.76 EXPORT-001/QA-23g: 해상도/FPS 증가 및 HDR/코덱 적응형 목표율, 고정 예산·상하한 UX/추천값은 Apple에 반영; 실제 기기 검증 대기. Android 후속 대응.

- v1.1.79 DATA-002/003/QA-26f: iPhone/iPad/Mac Catalyst 공통 자동 작업 인계 및 수동 예약 수정. 다중 창·기기 iCloud 실측 및 Xcode 확인 대기. Android 보류.


- v1.1.80 DATA-002/003/QA-26g/QA-27a-1: 편집기 설정 ON/OFF와 실제 전송 분리 및 잔존 프레임 대표 이미지 추출 개선을 iPhone/iPad/Mac Catalyst 공통 코드에 반영. 실기기/iCloud/Apple SDK QA 대기. Android 보류.


- v1.1.81 HOME-001/DATA-001/QA-02a: 홈 이름 즉시 갱신 및 원자적 메타데이터 저장을 iPhone/iPad/Mac Catalyst 공통 코드에 반영. Apple SDK/실기기 QA 대기, Android 보류.


- v1.1.82 DATA-003/QA-26h: iPhone/iPad/Mac Catalyst 공통 프로젝트별 일시 중지·재개, pending/이력 보존, 실제 전송 상태 및 7개 언어 코드 반영. 실제 Apple SDK/iCloud 다기기 QA 대기. Android 보류.

- v1.1.83 IMPORT-001/EDIT-001/PLAT-001/UX-012/QA-29: Apple 공통 사진 논리 길이·트림 및 직접 입력, 모바일과 Mac Catalyst 별도 표시 크기/키보드 정책, 가용 폭에 맞는 미디어 목록. 실제 빌드/기기 회귀 검증 대기. Android 보류.

- v1.1.84 AUDIO-001/004/QA-12a: iPhone/iPad/Mac Catalyst 공통 기존 합성 배경 음악 50곡 및 생성 코드 제거, Full/Lite 모두 0곡. 효과음·프로젝트 저장 음원·가져오기/녹음 유지. Android는 내장 음악 카탈로그가 없어 변경 없음. 신규 음악 도입 및 실제 기기 검증 대기.

- v1.1.85 DATA-003/QA-26i: iPhone/iPad/Mac Catalyst 공통 자동/수동 모드, 독립 네트워크/전원 조건(Mac 전원 옵션 없음), 자동 다운로드 및 대기/시간 표시. 실제 Apple SDK 빌드 및 iCloud 다기기 검증 대기. Android 보류.


## Apple 다국어 공통 기준 (v1.1.86)
- iPhone/iPad/Mac Catalyst는 동일 7개 언어 문자열 자원·표시/검색 helper를 사용하고 플랫폼별로 긴 문장, 대체 입력과 VoiceOver, 저장/복원 동작을 검수한다.
- 신규 UI/카탈로그/오류/접근성 텍스트는 같은 커밋에서 7개 언어 등록 및 정적 검사 통과 필수. 기존 후보 strict gate 및 실제 SDK/기기 검증 대기. Android 코드 변경 및 개발 재개 없음.

## v1.1.87 (QA-30) — Apple 자동 편집 및 자막

iPhone/iPad/Mac Catalyst에서 분석 옵션, 부분 범위, 개별 후보 검토, 자막 수정, 한 번의 적용/Undo, 취소 및 기존 원본 보호를 공통 코드로 제공한다. iPad 파일 앱과 사진 보관함, Mac Finder와 사진 보관함을 지원하고 창 크기에 맞춘 전폭 타임라인/인스펙터 및 합성 프레임 간격의 하드웨어 입력을 적용한다. 좁은 창은 기존 컴팩트 작업 공간을 유지한다. 실제 Apple SDK 빌드/실기기·언어 모델·모든 화면 크기 검증은 남아 있다. Android 새 구현 없음; 네이티브 macOS 이관을 의미하지 않는다.

## v1.1.88 — QA-31

Apple 공통 시간축에서 텍스트/자막 및 기타 트랙 이동의 가속 자동 스크롤을 통일하고, 선택된 모든 편집 가능 타임라인 손잡이의 가장자리 연속 트림·경계 누적 제한·짧은 막대 판정을 연결한다. iPhone 터치, iPad 터치/트랙패드·분할 창, Mac Catalyst 포인터/창 변경의 실제 제스처 및 프리뷰 검증은 남아 있다. Android 보류 및 기존 파일/데이터/언어 정책 유지.

## v1.1.89 — AUDIO-001/BUILD-001/QA-12a

Apple 공통 오리지널 BGM Full 100곡/Lite 대표 5곡/7개 언어를 동일 엔진·원본 ID 및 파일명으로 제공한다. Apple 실제 빌드 및 iPhone/iPad/Mac Catalyst 재생·출력 검증은 대기. Android 보류, 추후 원본 재사용 가능.

## v1.1.90 — DATA-003 / QA-26j

| 공통 기능 | iPhone | iPad | Mac Catalyst | Android |
|---|---|---|---|---|
| 통합 홈·설정·자동/수동·보관/대상 선택 | 코드 반영 | Apple 공통 | Apple 공통, 충전 설정 제외 | 보류 |
| 양방향 미디어·로컬 제거/재가져오기·충돌 복사 | 코드 반영 | Apple 공통 | Apple 공통 | 보류 |
| 편집 우선·증분·캐시·유휴 backoff·7개 언어 | 코드 반영 | Apple 공통 | Apple 공통 | 보류 |

정적 검사 통과; 실제 Xcode 및 다기기 iCloud·성능·UI 검증 대기. 다른 채팅의 100곡 BGM 변경 보존.

## v1.1.91 — QA-32 재생 응답성
iPhone/iPad/Mac Catalyst는 공통 정지·재생 의도/seek 보호, 메인 타임라인 표시 범위 제한, 적응형 편집기 갱신과 독립 오버레이 시계, 캐시/디코더 제한 및 계측을 공유한다. 실제 터치/마우스/Space, 창 크기·스크럽·트림·영상/음성/오버레이 동등성 검증 대기. 원본 및 출력 품질은 그대로, Android 보류.

## v1.1.92 — AUDIO-001/BUILD-001/QA-12a

Apple iPhone/iPad/Mac Catalyst Full은 동일 `ios/FullMusicSelection.txt` 및 빌드 단계 사용(원본 100곡 보존, 실제 0~100곡 선택, 기본 100곡). Lite 고정 5곡, 기존 프로젝트·효과음 유지. 빌드 스크립트 회귀 검사와 실제 Apple SDK/서명/기기 검증은 구분한다. Android 보류.

## v1.1.93 — PERF-001/TL-001/QA-33

iPhone/iPad/Mac Catalyst 공통 원본 부하 및 리소스 기반 적응형 썸네일, 동일 가시 범위/원본 시간, 재생/제스처 우선, 제한 캐시 및 원본 폴백. Mac의 넓은 창에 동일 밀도 정책 적용; 터치/마우스·창 변경과 자원 상태 및 실제 성능은 각 기기 검증 대기. Android는 기존 구현 유지(보류).

## v1.1.94 — QA-33a

iPhone/iPad/Mac Catalyst 공통 지속 가시 썸네일 채우기/유한 pacing, 동일 원본/시간 범위 대표 캐시와 동적 밀도 유지. 실제 기기별 채우기 지연, FPS 및 조작 응답성 검증 대기. Android 보류.

## v1.1.95 — QA-33b

iPhone/iPad/Mac Catalyst는 같은 실제 장면 셀/원본 URL 프레임 생성 경로 및 적응형 밀도·캐시 제한을 공유한다. 메타데이터 완료를 표시의 전제 조건으로 사용하지 않는다. 각 플랫폼의 실제 화면 픽셀 및 장시간 영상 성능 검증 대기. Android 기존 구현 유지(보류).

## v1.1.96 — TL-001/TL-003/TEXT-001/QA-34
Apple 공통 전체 맞춤 가로 탐색 및 같은 행 텍스트/자막 분할 구현. 배율/시간/출력 및 합성 순서 규약 동일. 실제 SDK·기기 검증 대기. Android 사용자 보류 유지.


## v1.1.97 — HOME-001/SETTINGS-001/PLAT-001/QA-02b
iPhone/iPad/Mac Catalyst 공통 프로젝트 중심 홈(단색 새 프로젝트 버튼, 16:9 통합 그리드, 최신 로컬 ID에만 이어 편집, 설정/동기화 진입·동일 메뉴/데이터 의미). 일반 iPhone 세로 2열, iPad·Mac의 가용 폭/접근성 글자 크기별 열 수 및 Mac 포인터. 실제 SDK/XCTest, iPhone/iPad 분할 창/Mac 창 크기/다국어·테마·동기화 검증 대기. Android 사용자 보류, 기존 코드 유지.

## v1.1.98 — Apple QA-35
iPhone/iPad/Mac Catalyst에서 동일 가시 슬라이스/키/시간 색인·파형 캐시·정지/스크럽 단일 디코더 및 합성 준비 스케줄링을 공유한다. iPhone 터치, iPad 분할 창/터치 및 포인터, Mac 넓은 창/Space/마우스를 동일 프로젝트로 성능 및 출력 검증. Android 보류.

## QA-36 — v1.1.99
공유 iPhone/iPad/Mac Catalyst 코드에 7개 UI 언어 리소스 및 저장 실패 보호 적용. 정적 검사 통과; 플랫폼별 Xcode 빌드/실행/접근성·텍스트 넘침 검증 대기. Android 보류.

## SUB-001/QA-37 v1.1.100
공유 iPhone/iPad/Mac Catalyst 코드에 그룹 관리·SRT·문맥 번역/제자리 재번역 반영. 번역 OS 조건 기존 유지(iOS/iPadOS 18+, Catalyst 26+), 그룹 관리는 번역 미지원 OS에도 제공. Apple SDK·실기기 모델/레이아웃 검증 대기, Android 보류.

## v1.1.101 — HOME-001/QA-38
- iPhone/iPad/Mac Catalyst 공통 HomeView를 기존 홈 디자인으로 복원. 최신 프로젝트 및 현지화·동기화 보존. 플랫폼별 실제 레이아웃 미검증.
- 공통 EditorView의 반복 getter 스택 구조 수정. Development Lite iPhone 보고 검증 및 모든 Apple 구성의 재진입/편집기·시트·내보내기 검증 대기. Android 보류.


## 2026-12-05 — v1.1.102 QA-39 (TL-001, EDIT-002, HOME-001, UX-012)
| 공통 기능 | iPhone/iPad/Mac Catalyst | Android |
|---|---|---|
| TL-001 프로젝트별 배율, EDIT-002 배속 커서 | 공유 Swift 구현, 정적 검증, SDK/기기 대기 | 보류 |
| HOME-001 편집된 첫 메인 클립 커버, UX-012 초기화 | 공유 Swift 구현, 정적 검증, SDK/기기 대기 | 보류 |


## 2026-12-05 — v1.1.103 QA-40 (HOME-001, PREVIEW-001, TEXT-001, UX-012)
| 공통 기능 | iPhone/iPad/Mac Catalyst | Android |
|---|---|---|
| HOME-001 배경 제거 커버 | Apple Vision 작업 크기/품질 및 실패 캐시 대응, 정적 검증; 실제 Vision/SDK 대기 | 보류 |
| TEXT-001/UX-012 카탈로그 및 수정/초기화, PREVIEW-001 경계 | Apple 공유 구현, 25 스타일·설치 글꼴/70 후보; 정적 검증, SDK/기기 대기 | 보류 |

## 2026-12-05 — v1.1.105 QA-42 (HOME-001, TEXT-001, UX-012)
| 공통 기능 | iPhone/iPad/Mac Catalyst | Android |
|---|---|---|
| 현지화, 음성 미리 듣기, 추적 적용/해제 | 공유 Swift 구현, 정적 검증; 시스템 음성/Vision/7개 UI 대기 | 보류 |
| 시작 효과 커버, 오버레이 애니메이션 키, 편집 UI | 공유 구현, 정적 검증, XCTest 등록; SDK/기기 대기 | 보류 |

## 2026-12-05 — v1.1.106 PROD-003 / QA-43
| 공통 기능 | iPhone/iPad | Mac Catalyst | Android |
|---|---|---|---|
| 홈 네이티브 / 일반 편집 배너 / 완료 전면 광고 | 코드 및 테스트 ID/실광고 분리 반영, 정적 검증; 실제 SDK/기기 대기 | 광고 비활성, 기존 ID 유지 및 빌드 회귀 대기 | 사용자 제공 ID 문서 기록, SDK 미연동 |

## 2026-12-05 — v1.1.107 QA-44 (현지화)
- Apple 공통 브랜치 `fix/apple-korean-hardcoding-audit`: iPhone/iPad/Mac의 앱 표시 경로·동적 문구·locale 일치, 프로젝트/사용자 텍스트 불변. 정적 통과, SDK/실화면 및 기기별 언어 전환 확인 대기.
- Android: 동일 의미의 현지화 요구 유지, 이번 개발은 보류.


## 2026-12-05 — v1.1.108

- QA-45: Apple 공통 Swift에서 타입 기반 AppString/의미 enum으로 표시와 ID를 분리한다. Android는 보류하고 재개 시 동일 의미와 안정적 ID 원칙을 적용한다.


- QA-47: iPhone/iPad 미디어 사진첩·파일/드래그 UX 공통화, Mac Finder 유지. Apple 공통 자동 자막 안정화 및 오디오 전용 합성; Android 보류.

## QA-52 — 개발 전용 진단 (BUILD-001 / PERF-001 / EXPORT-001)
- Apple 공통 iPhone/iPad/Mac: `fix/development-only-diagnostics`, Debug Full/Debug Lite/Development Lite 개발 진단 표시, Release/Release Lite 및 Archive 숨김. 정상 결과·경고 및 저장/공유 유지.
- Android: 동일 브랜치, debug에 메모리/발열 진단 및 복사 표시, release에 기존 실제 결과·저장 유지. 7개 언어 추가 문구만 지역화; 기존 전체 UI 지역화는 별도.
- 정적 구현 확인과 Apple SDK/Android Gradle 빌드 및 실제 기기 검증을 구분한다.

## QA-53 — 편집 도구 순서 설정 (UX-007)
- iPhone/iPad/Mac 공통 Swift: 설정 8개 그룹, 각 그룹 재정렬/개별 및 전체 초기화/저장/접근성 이동, 기존 한 줄 도구 유지.
- Android: 현재 실제 전체/영상/텍스트/스티커 도구 행 4개에 동일 설정 및 드래그/상하 이동 적용. 별도 오디오·PIP 대화상자 및 아직 없는 Apple 기능은 이번 범위가 아니다. 두 플랫폼 모두 7개 언어 신규 설정과 안정적 ID, 프로젝트와 무관한 단말 저장.
- 동일 브랜치 `feat/custom-editor-tool-order`. 정적 검사와 실제 SDK/단말 검증을 구분한다.

## QA-54 — 튜토리얼 (UX-013)
- iPhone/iPad/Mac 공통: 시작 안내 4단계, 13개 도움말 주제, 기본/배속 및 속도 곡선/키프레임 실습, 설정 및 기록, 편집·출력 광고 없는 격리 저장소.
- Android: 동일 시작 안내, 현행 기능 12개 도움말 주제 및 기본/배속/키프레임 실습. 속도 곡선 및 Apple 전용 캔버스/고급 설정은 미지원 안내에서 제외; 실제 모달 제어를 사용. 현지화 7개 언어, 별도 캐시 저장소 및 프록시. 기존 앱 전체 UI 현지화와는 별개.
- 원격 `feat/interactive-tutorials` (QA-53 포함), 정적 검사와 SDK/실기기 검증을 구분한다.

## P1-52 고급 편집 도구 (2026-12-05)
- 브랜치: fix/apple-advanced-editor-p1, 기준 main 82915d2.
- 공통 요구 ID P1-52-01~08은 FRAME_SPEC.md의 실제 코드/잔여 상용 조건 기준으로 관리.
- iPhone/iPad/Mac Catalyst: 공통 Swift 구현 코드 및 RNNoise C/가중치 포함, 정적 검사 및 Linux C 추론 테스트 수행. 각 플랫폼 SDK 빌드 및 사용성/실영상 출력 미검증.
- Android: 사용자 보류 유지, 코드 및 UI 변경 없음.

## P1-52 후속 통합 (v1.1.118, 2026-12-06 JST)
- 작업 브랜치 feat/apple-p1-commercial-editor: QA-53/54 선행 변경 보존 및 실제 P1 적용 누락 복구. Apple iPhone/iPad/Mac Catalyst 공통 Swift 소스에서 8개 영역을 보강.
- 동일 원본 보존/Undo/잠금/오프라인 원칙과 7개 UI 언어 유지. 광류·HLG 보간/동시 모니터 및 10비트 HDR 스코프는 소스 구현이며 Apple SDK 및 실기기 검증 전 상용 완료 판정 금지.
- 전문 스템 분리, 그룹 전체 합성/키프레임, 원근/롤링셔터, 정밀 멀티캠, 완전 HDR 색 관리의 미충족 조건은 FRAME_SPEC P1-52 표 기준. Android 기존 보류 유지(선행 QA-53/54 변경 외 신규 P1 없음).

## P1-52 상용 완료 기준 강화 (v1.1.119, 2026-12-06 JST)
- iPhone/iPad/Mac Catalyst 공통 Swift: 그룹 합성/키프레임, 구도 직접 키, 원근/행별 안정화, PQ 보간·출력, 멀티캠 PCM/QuickTime tmcd32·tc64/수동 보정/프록시 및 HDR 신호 휘도·톤 매핑 경로. 7개 언어 3,039 키. Android P1는 기존 사용자 보류.
- 상품 상태를 목표로 하되 실제 기기/SDK 평가를 대체하지 않는다. 전문 모델 자산·추론과 출력 HDR metadata/합성 결과 scope·클록 드리프트 보정은 사양서 명시 미충족. 원격 브랜치 전송 승인 대기.

### QA-56 / UX-013
- iPhone/iPad/Mac Catalyst: 공통 SwiftUI 앵커 기반 가이드와 12개 실습 코드 반영. SDK·창 크기 및 터치/마우스 실기기 검증 별도.
- Android: 기존 튜토리얼 유지, 사용자 보류 범위에 따라 코치마크/고급 실습 변경 미적용.

## QA-57 (1.1.123)
- iPhone/iPad/Mac 공통 코드 반영: 병합 정적 속성, 저장 journal, P1 공통 조절 및 튜토리얼. Apple SDK/실기기 검증 별도, Android 보류 유지.

## QA-58 — 타임라인 런타임 경계
- Apple 공유 편집기 `fix/apple-timeline-runtime-stack`: iPad Development Lite EXC_BAD_ACCESS 보고 대응, iPhone/iPad/Mac 공통 타입 경계·선택 및 네이티브 스크롤·제스처 의미 유지. 정적 소스 검사와 iPad 최적화 시뮬레이터/실기기 검증을 분리한다. Android 변경 없음(사용자 보류).

## QA-59 — 편집 사용성·미디어 오류 및 키프레임 런타임
- `fix/apple-editor-usability-runtime` (main `753f029` 기반): 공통 Apple 14개 사용자 승인 항목, 세부 동작 FRAME_SPEC v1.1.125. iPhone/iPad/Mac Catalyst에 동일 Swift 코드, Android 보류. 플랫폼별 실제 제스처, 음원/영상 컨테이너·오디오 싱크, 키 상세 화면의 Apple SDK와 실기기 검증 대기.


## QA-60 — 공통 오디오 PCM 컴파일
- iPhone/iPad/Mac Catalyst 공유 EditorMediaServices.swift의 자막 및 RNNoise 공통 설정 접근 범위 수정. Android 코드 변경 없음. 정적 회귀와 Apple SDK/실기기 검증 분리.


### QA-61 / TL-001 / SETTINGS-001 (2026-12-07)

- iPhone/iPad/Mac Catalyst: Apple 공통 커서 추종 및 카테고리 설정 코드 반영. 7개 언어 정적 검사 통과, 최적화 iPad 모델/화면 mount CI 대상 등록. SDK/실기기 검수 별도.
- Android: 사용자 보류에 따라 미변경. 향후 동일한 시간 선택 경계/레이어 보호·설정 분류/초기화 의미 적용.


### QA-62 / PERF-001 / HOME-001 (2026-12-07)

- Apple 공통 UI 스택 경계 수정 및 RNNoise 작업 파일 보강. 실제 iPhone 신고, 기존 iPad XCTest 진입 통과. 새 iPhone/iPad 최적화 CI 및 iPhone arm64 SDK 빌드 등록, Mac Catalyst 및 실제 기기 검증 별도. Android 변경 없음.


## QA-66 — 접힌 병합 클립
- Apple 공통 코드: 개별 원본 선택 제거, 전체 병합 시간축/일괄 처리 및 저장. 내부 편집에서만 개별 선택. Android 기존 보류. Apple SDK·실제 미디어·실기기 확인 별도.

## QA-77 — 모자이크 단일 확인·추적 검토
- iPhone/iPad/Mac Catalyst 공유 엔진/UI: 확인 한 번, 얼굴 수/ID 변경 오판 수정, 새 자동 실제 렌더 범위, 수동 실제 프레임 재탐색, 실패 캐시 재시도. 기존 저장 보호 및 7개 언어 유지. SDK 및 실제 기기/사용자 원본 검증 대기.
- Android: 기존 사용자 보류, 변경 없음.

## QA-87 — 모자이크 검토/프레임 보정 UI
- iPhone/iPad/Mac Catalyst: 공통 타일/헤더와 고정 프레임 탐색/저장, 선택 및 scroll 복귀, 7개 언어·원본 표시 PTS 보정 인덱스를 공통 구현. SDK mount·VFR·실기기 화면/제스처/성능 검증 필요.
- Android: 기존 사용자 보류, 변경 없음.

## QA-88 — 모자이크 실제 프레임 보정·직접 진입 (v1.1.154)
- iPhone/iPad/Mac Catalyst 공유: 선택 테두리+실제 공통 렌더 미리보기, 전체 시간 직접 진입/실제 PTS 제한 창, 정확 원본 비교·기존 저장 안전, 신규 타원 기본 및 기존 모양 보존. 7개 언어, 신규 모델/픽셀 XCTest. SDK/실기기 검증 별도. Android 기존 보류.

## QA-90 — v1.1.156
- iPhone/iPad/Mac Catalyst 공유 코드: 정확한 현재 프레임의 기존 추적 가림 집계 및 읽기 전용 행, 별도 수동 영역 저장 유지. 텍스트/스티커 추적 준비의 실제 크기·회전 조작 잠금, 공통 5~80% 추적 영역 슬라이더, 7개 언어. Android 보류. SDK 및 실제 기기 별도.

## QA-91 — v1.1.157 타임라인 미디어 연속성
- iPhone/iPad/Mac Catalyst: 공유 SwiftUI 타임라인의 물리 픽셀 경계, 실제 이전 시간대 썸네일 캐시와 가시 셀 우선 prefetch, 파형 원본 시간 타일·다해상도 표시/Accelerate PCM 분석. Apple 실제 호스팅·PCM/캐시 XCTest 등록, 실기기 4K·장시간·다중 트랙 실측 필요. Android 기존 보류.

## QA-92 종합 UI — Apple 우선 (v1.1.158)
- iPhone/iPad/Mac Catalyst SwiftUI 공용 구현 변경. 소형 창/가로 검토 배치·주요 조작 접근성 및 7개 언어. 검수 상태: 정적 검사 중심, Apple SDK·실기기 별도. Android는 사용자 기존 보류 사항 유지, 동등 기능 구현으로 표시하지 않음.

## QA-93 — v1.1.159
- iPhone/iPad/Mac Catalyst 공통 기기 로컬 표시 설정 OFF 기본, 모든 시각 오디오 파형의 분석·렌더 중단과 기존 진행바/키/페이드·내보내기·QA-91 캐시/썸네일 유지. 7개 언어, Android 보류. SDK·실기기 및 성능 실측 별도.

## QA-94 — v1.1.160
- Apple 공유 SwiftUI 캡처/벡터 그리기 코드 및 7개 언어 추가. 사진 저장·공유·레이어 삽입, 독립 그리기 트랙/공통 렌더·Pencil 압력·Mac 입력의 SDK/실제 기기 확인 필요. Android 보류.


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
