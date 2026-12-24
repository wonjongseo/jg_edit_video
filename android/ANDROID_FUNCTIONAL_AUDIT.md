# Android 전체 기능 재점검 — 2026-12-24

기준: main e18819e61654d84b08cb520f2ad33f04cf0f927b 및 fix/android-playback-functional-audit 변경.
이 문서는 과거 ANDROID_PARITY.md 작업 기록의 '구현'과 '실제 실행 검증'을 구분한다. 현재 소스 및 관련 테스트를 검토했으며, 모든 버튼을 물리 기기에서 실행했다는 의미가 아니다. iOS Swift 소스는 재생 구조의 기준으로 사용했다.

| 기능 | 소스/테스트 근거 | 남은 검증 또는 차이 |
|---|---|---|
| 홈/프로젝트 생성·저장·백업 | ProjectRepository, AndroidCompletionStorageTest, AndroidParityRuntimeTest, AndroidUiParityTest | 실제 가져오기 권한, 디스크 부족, 대량 프로젝트, 복원 실패/손상 기기 테스트 |
| 재생/정지/탐색/재재생 | MainActivity, PreviewSeekPolicyTest, 신규 AndroidEditorPlaybackTest | 신규 CI/실기기, 혼합 가로세로/HDR, 오디오가 있는 영상, 4K 장시간, 프록시 전환 |
| 타임라인 확대/스크럽/클립 이동 | TimelineViewportTest, AdvancedEditorParityTest | iOS 트랙 표시/트림/잠금/숨김/이름/순서/레이어 충돌 처리 및 실제 제스처 |
| 분할/트림/복제/속도/정지 프레임 | ProjectParityTest, AdvancedEditingTest, AdvancedEditorParityTest | 실제 UI 버튼, 원본 보존, 가변 속도 프레임 및 음성 동기 |
| 영상 키프레임/Pan & Zoom/애니메이션/전환 | IndependentMotionTest, AdvancedEditorParityTest, ClipAppearanceDialog | 상세 재생 신규 변경, 불투명도/독립 색상/마스크, 키 드래그·다중 선택, 실제 합성 출력 |
| 텍스트/스티커/그리기 | ProjectParityTest, AndroidCompletionParityTest, TextDictationPolicyTest | iOS 선택형 작업 메뉴, 서식/추적 UI, 실기기 키보드·GIF·스타일·그리기 출력 |
| 효과/필터/색보정/모자이크/추적 | AndroidEffectCatalogTest, AndroidVideoEffectsTest, SubjectMatcherTest, AndroidParityRuntimeTest | 121개 GPU 효과/등급 기존 CI, 피사체 추적 정확도/실제 움직임, 외부 LUT 차이 |
| 오디오/음악/효과음/녹음/음성 생성/페이드/키 | AudioAndSrtParityTest, AndroidCompletionParityTest, AndroidParityRuntimeTest | 실제 녹음·오디오 포커스·믹스 동기/청취·TTS 모델, AI 노이즈 제거 미완료 |
| PIP/레이아웃/캔버스 | CanvasParityTest, AndroidUiParityTest | 다중 디코더, 오디오/비디오 겹침 및 기기별 합성 출력 |
| 자동자막/번역/SRT/스마트 편집 | AudioAndSrtParityTest, SmartEditorTest, TextDictationPolicyTest | 모델 설치/오프라인 인식/번역·실제 정확도·취소 |
| 멀티캠/역재생/프록시 | AdvancedEditingTest, AdvancedEditorParityTest, AndroidParityRuntimeTest | 라이브 각도 모니터·고정 마스터 오디오·타임코드·복합 클립 미완료, 장시간 자원 |
| 내보내기/프레임 캡처 | AndroidParityRuntimeTest (MP4/효과/캔버스/속도곡선/멀티캠), MediaRenderer | 기기별 H.264/H.265/HDR/장시간 프레임/음성 싱크, 갤러리 권한, 배경 처리 |
| 설정/도구 순서/튜토리얼/7언어 | EditorToolOrderTest, FrameTutorialTest, 정적 검사 | 실기기 시각/탐색, iOS 튜토리얼 전체 동등성 |
| 클라우드 동기화/복합 클립/외부 LUT/AI 노이즈 제거 | Android에는 완전 구현 없음 | 출시 전 요구사항별 구현 및 검증 필요 |

## 이번 회귀 수정
- 기준 main e18819e61654d84b08cb520f2ad33f04cf0f927b. iOS EditorPlayback/EditorPlaybackBar와 Android MainActivity/AdvancedEditorTools/ProjectComposition, 도구 카탈로그와 테스트 목록 비교.
- 메인: 프로젝트 시간 기준 탐색, 최신 탐색 1개만 유지/33ms 처리, 종료 지점 이전 프레임 탐색 및 종료 후 처음부터 재생, IDLE/오류 시 합성기 재준비, 같은 프레임 중복 탐색 회피, 12초 진행 정체 시 한 번 복구 후 재정체 오류 표시, 백그라운드 정지. 효과·오디오를 생략하는 대체 재생 없음.
- 상세: 초안/실제 렌더 입력 변경 시에만 합성 재준비, 키프레임 탐색과 재생 분리, 실제 재생 시간 반영, 정지 및 재시도. PlayerView 해제 시 연결 해제.
- 저장: 비율·PIP·자막·번역·프록시·분석의 저장 실패 시 화면을 임의로 닫지 않음. 오디오/PIP 가져오기·녹음·음원·TTS의 저장 실패 시 새 자산 정리, 분할/삭제/원본 오디오 분리의 선택 상태는 저장 성공 후 변경.
- 신규 테스트: PreviewSeekPolicyTest(최신 탐색/종료/재생 범위/정체 복구), AndroidEditorPlaybackTest(실제 EditorScreen/CompositionPlayer 2클립 재생·일시정지·프레임 이동·경계 통과·종료·재재생). 기존 main CI가 통과했더라도 이 신규 테스트 및 실제 기기 재생을 보장하지 않는다.
- 전체 기능 구현/검증 현황은 android/ANDROID_FUNCTIONAL_AUDIT.md 참조. Apple 앱 코드는 변경하지 않음. Android 완전 동등성/출시 승인 보류.


## 검증 기준
- 기존 main e18819e의 static-regression, android, android-runtime 성공은 확인했다. 기존 에뮬레이터 테스트는 GPU/저장/출력/일부 Compose 화면을 검증하나 실제 EditorScreen 연속 재생을 검증하지 않았다.
- 8634e2f 및 734d6f9 static-regression 성공. 최종 브랜치 결과는 아직 미확정.
- 신규 테스트 통과, 실제 기기에서 2개 이상 영상(가로/세로/사진 포함)의 재생/탐색/오디오/효과/출력을 확인하고 나서만 해당 기능의 실행 검증 통과로 기록한다.
- 실제 사용자 증상의 직접 원인과 기기별 Media3 디코더 문제는 로그 없이 확정할 수 없다. 전체 출시 가능/무결함/완전 동등성 판정 보류.


## 2026-12-24 — Android 재생 버튼 무반응 (P0)

- 기존 main 9cf3842 및 직전 브랜치의 실제 EditorScreen 재생 계측 테스트 실패(30초 timeout). 이전 수정은 해결 검증되지 않았음.
- Media3 1.9.2→1.11.1 안정 릴리스, 독립 스트림 진행 기능 활성화. 일반 순차 영상/사진 및 오디오 전용 추가 트랙에는 기본 단일 영상 그래프, 실제 PIP/겹치는 페이드·디졸브가 있는 경우에만 다중 영상 그래프. 메인/상세/출력 검토 공유. 그래프 종류가 바뀔 때 플레이어와 효과 생명주기 갱신. 기존 효과/오디오를 제거하지 않음.
- 종료 이벤트에서 커서 확정, 준비 이후 재생 명시, 재생 테스트의 단계별 실패 메시지 및 그래프 선택 단위 테스트 추가. 기존 실제 재생 테스트의 기준은 완화하지 않음.
- 근거: https://github.com/androidx/media/issues/3058 및 https://github.com/androidx/media/issues/3019, https://developer.android.com/media/media3/transformer/compositionplayer . 사용자 기기의 직접 원인은 로그 없이 확정할 수 없고 이 커밋의 CI 및 실기기 성공은 아직 미확인.
