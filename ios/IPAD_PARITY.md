# FRAME iPad 동등 개발 — v1.1.40

- 기준: main 6bd5111 + P0 실제 트리 복구; iPhone의 Swift 모델·미디어 엔진·편집 화면을 복제 없이 공유한다. 다섯 App 구성과 테스트 타깃의 universal 설정, iPad 네 방향 지원을 유지한다.
- UX-003/011/012, TL-001~005: 960×560pt 이상 및 768×740pt 이상 창에서 상세 문맥 타임라인을 유지하고, 상세 편집 영역 최소 420pt 확보 후 남는 영역에 타임라인을 배치한다. 작은 Split View/Stage Manager 창에서는 기존 축 전환, 좁은 창·키보드에는 상세 편집 우선. 선택·초안·시간은 기존 EditorView 단일 소유권 유지.
- TEXT, MOTION, AUDIO, LAYER, EXPORT, PERF: 복구한 P0 포함 동일 Swift 코드와 Full/Lite 자산, 원본 보호 및 기존 설정. iPad 전용 합성 엔진을 만들지 않는다.

## 확인

- 정적 검증: iPad universal 및 방향 설정, 아키텍처, Full/Lite 리소스, diff 검사. 창 경계 XCTest 코드 갱신. Xcode/실기기 미가용, 빌드/테스트 미실행.
- QA-26: iPad mini, Air/Pro, 세로/가로, Split View·Stage Manager(320/500/768/820/960/1024/1366pt), 키보드 표시/닫기, 포인터·트랙패드, 미리보기/타임라인 크기 조절과 텍스트/스티커/영상/오디오 키프레임, 상세 취소·확정·Undo, 177분 4K60 및 파일 결과 검증. 실제 기기 동등성은 검증 전.
