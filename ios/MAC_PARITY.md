# FRAME Mac Catalyst 동등 개발 — v1.1.40

- 기준: main 6bd5111 + P0 실제 트리 복구. 기존 5개 App 구성 및 XCTest의 Catalyst 설정, Mac 별도 번들 ID와 공통 엔진/Undo/Redo/키프레임/미리보기/내보내기 유지. 독립 native macOS 엔진으로 복제하지 않는다.
- MEDIA/PROJECT/LAYER: Finder 파일 선택을 사진 보관함과 함께 제공한다. 새 프로젝트에서 템플릿 적용, 기존 프로젝트의 메인 영상 삽입 및 PIP/레이아웃에 동일 편집 명령 사용. 동영상·사진 파일, 보안 범위, 다중 선택, 원본 유지, 실패 신규 복사본만 삭제. 사진은 Apple 공통 이미지를 MP4로 변환하는 엔진 사용. 파일 선택 레이아웃 비율은 기본값, 사진 보관함 경로의 기존 비율 미리보기 유지.
- EXPORT/PERF: 검증된 내보내기 결과 URL을 OS 파일 저장 선택기에 전달하고 공유/사진 저장 제공. Mac에서는 iOS 잠금/백그라운드 유예 API를 호출하지 않고 P0 취소/저장공간/진행/검증을 공통 사용.
- QA-26: Mac Catalyst My Mac(Apple Silicon/Intel 지원 환경), 실제 Xcode 5개 구성, 창 크기·전체화면·키보드 및 마우스/트랙패드, Cmd+Z/Shift+Cmd+Z 및 키프레임 초안, Finder 영상/사진 다중 선택·취소·실패·삽입 위치·원본 보호, 파일 저장과 공유, 177분 4K60 및 지원 코덱. Photo/Speech/Translation/AVAudioSession/AVFoundation 가용성·권한과 배포 서명 별도 검증.
- 정적 아키텍처 및 리소스 검사 통과. 실제 Xcode/SDK·Mac 미가용: 빌드/실행, 파일 선택기/권한, 미디어 출력 및 전체 기능 동등성 미검증. 직접 Finder drag-drop/네이티브 Mac 배포 인증은 미구현.


## v1.1.41 — Xcode 26 빌드 호환성

- `fix/mac-catalyst-build-compatibility`: 기존 Mac 작업과 최신 main 유지. TranslationSession 직접 참조는 iOS 18+/Mac Catalyst 26+ 및 지원 SDK로 제한; 구형 Mac 미지원 진입 안내, SRT와 일반 편집은 독립. 번역 실패/모델 다운로드 정책은 기존 Apple API를 따름. Apple macOS 26 Release Notes에는 Catalyst 번역 다운로드 승인 UI 문제가 있어 모델 사전 설치 등 실제 QA 필요.
- 폐기된 DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER를 삭제하고 macosx SDK 조건부 maccatalyst.* ID 도입(Full/Lite와 각 테스트). iOS ID/서명팀/최소 배포 버전 유지. Catalyst 테스트 호스트 Contents/MacOS 경로 지정.
- NSValue 저장 대신 정수 ID를 저장/브리지, compositor 픽셀 속성은 새 SDK Sendable 타입으로 변경하고 이전 SDK Any 호환 유지. BGRA/Metal/IOSurface 설정 유지.
- **검증 대기**: 실제 Xcode 26 Catalyst 빌드/실행, 이전 SDK 및 iOS/iPadOS, Mac 번역 OS 분기, 모든 구성의 유효 서명·프로비저닝 및 XCTest 실행. 정적 확인은 컴파일 성공을 의미하지 않는다.

## v1.1.42 받아쓰기
- Apple 공통 음성 입력과 자동 자막 안정성 반영. Full/Lite 5개 Mac Catalyst 앱 구성에만 audio-input 접근 entitlement 지정; 기존 iPhone/iPad 서명/ID 유지. Mac의 Speech 언어 모델/기기 지원과 개인정보 보호 설정을 따름.
- 실제 Xcode의 My Mac (Mac Catalyst) Development Lite·Debug·Release, 마이크/음성 인식 권한, 내장/외장 마이크, 창 전환·취소 및 재생 복구 검증 대기.


## v1.1.48 도구 중복 및 상세 화면

- Apple 공통 도구 소유권/상세 타임라인 정책 동일. 넓은 창의 조작 불가 타임라인 제거, 일반 전폭 시간축 및 실제 상세 시간 편집 기능 보존. Mac 창 폭 변경·마우스/트랙패드 및 Xcode 빌드/QA-17j 대기.

## v1.1.49 영상 애니메이션

- Apple 공통 자동 1회 미리보기 및 메인 시작 효과 직전 영상 끝 최대 1초 포함. Mac Catalyst 빌드·창 크기 전환/마우스로 연속 프리셋 선택·완료/취소/실제 렌더 QA-17k 대기.

## v1.1.50 영상 애니메이션 연속 재생

- Apple 공통 이전 영상 끝 최대 2초, 종료 효과 뒤 다음 영상부터 프로젝트 끝까지 재생. 사용자 정지 외 프로젝트 자연 종료 및 초안 닫기/확정에서 정지. Mac Catalyst 빌드/창 크기 및 QA-17l 검증 대기.

## v1.1.51 키프레임 자석

- Apple 공통 느린 탐색 스냅, 빠른 드래그 해제·빠른 손 떼기 재부착 방지, 표시 키 실제 좌표·다른 트랙·인접 키 전환. Mac Catalyst 창 크기·마우스/트랙패드 팬, 빌드 및 QA-17m 검증 대기.

## v1.1.52 키프레임 스냅 감도

- 공통 모델 실제 이동 좌표 속도 및 고정 시간 배율, 선택 키 8/16pt, 전폭 680pt 이상 다른 행 8/10pt(좁은 창 4/6pt), 연속 저속 표본 사이의 근접 키 보완. Mac Catalyst 마우스/트랙패드, 창 크기 변경 및 QA-17n 대기.

## v1.1.53 Pan & Zoom A/B

- 공통 전용 시간축에서 A/B 두 점만 표시·스냅하며 각각 슬라이더와 커서 일치. 저장·재진입·트림·창 크기·마우스/트랙패드 및 출력 QA-17o 대기.

## v1.1.54 iPad 스냅 보정과 분리

- Catalyst에서 iPad 전용 입력 보정·거리 미적용(기존 선택 8/16pt 및 화면 폭 기반 다른 행 규칙). 회귀 QA-17p 대기.

## v1.1.55 모바일 감도 분리 및 Pan & Zoom 복귀

- Catalyst 스냅 기존 넓은 화면/저속 표본 규칙 유지, Pan & Zoom은 공통 진입 시각 및 오프셋 확인·취소 복귀. QA-17q/r 대기.

## v1.1.56 스냅 강도 및 오디오 복제

- 기존 Mac 보통 감도/저속 보정 유지, 약/강 선택 및 같은 행 오디오 인접 삽입 적용. 마우스/트랙패드·Undo·출력 QA-17s/t 대기.
