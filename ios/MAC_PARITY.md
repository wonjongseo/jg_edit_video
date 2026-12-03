# FRAME Mac Catalyst 동등 개발 — v1.1.40

- 기준: main 6bd5111 + P0 실제 트리 복구. 기존 5개 App 구성 및 XCTest의 Catalyst 설정, 파생 번들 ID와 공통 엔진/Undo/Redo/키프레임/미리보기/내보내기 유지. 독립 native macOS 엔진으로 복제하지 않는다.
- MEDIA/PROJECT/LAYER: Finder 파일 선택을 사진 보관함과 함께 제공한다. 새 프로젝트에서 템플릿 적용, 기존 프로젝트의 메인 영상 삽입 및 PIP/레이아웃에 동일 편집 명령 사용. 동영상·사진 파일, 보안 범위, 다중 선택, 원본 유지, 실패 신규 복사본만 삭제. 사진은 Apple 공통 이미지를 MP4로 변환하는 엔진 사용. 파일 선택 레이아웃 비율은 기본값, 사진 보관함 경로의 기존 비율 미리보기 유지.
- EXPORT/PERF: 검증된 내보내기 결과 URL을 OS 파일 저장 선택기에 전달하고 공유/사진 저장 제공. Mac에서는 iOS 잠금/백그라운드 유예 API를 호출하지 않고 P0 취소/저장공간/진행/검증을 공통 사용.
- QA-26: Mac Catalyst My Mac(Apple Silicon/Intel 지원 환경), 실제 Xcode 5개 구성, 창 크기·전체화면·키보드 및 마우스/트랙패드, Cmd+Z/Shift+Cmd+Z 및 키프레임 초안, Finder 영상/사진 다중 선택·취소·실패·삽입 위치·원본 보호, 파일 저장과 공유, 177분 4K60 및 지원 코덱. Photo/Speech/Translation/AVAudioSession/AVFoundation 가용성·권한과 배포 서명 별도 검증.
- 정적 아키텍처 및 리소스 검사 통과. 실제 Xcode/SDK·Mac 미가용: 빌드/실행, 파일 선택기/권한, 미디어 출력 및 전체 기능 동등성 미검증. 직접 Finder drag-drop/네이티브 Mac 배포 인증은 미구현.
