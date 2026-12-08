# 영상편집앱

오프라인 우선 모바일 영상 편집기 프로젝트입니다. iOS(SwiftUI/AVFoundation)와 Android(Kotlin/Compose/Media3)에서 동일한 논리 프로젝트 JSON 형식을 사용합니다.

## 현재 상태

iOS 17 이상 네이티브 앱의 초기 편집 MVP입니다. 여러 영상과 사진을 가져올 수 있으며, 사진은 원본을 유지한 채 3초 H.264 클립으로 앱 안에서 변환됩니다. 편집 가능한 도구는 자르기/분할, 순서 변경, 속도 조절입니다. 선택 해상도별 MP4 내보내기 UI와 합성 구성이 포함되어 있습니다.

현재 iOS Simulator 및 iPhoneOS SDK 빌드는 통과했습니다. iOS 앱 실행/실제 MP4 재생은 CoreSimulator 연결 문제로 기기 검증 전입니다. Android에는 네이티브 홈/편집 화면, 가로 편집 레이아웃, 영상 SAF 가져오기, 선택 클립 ExoPlayer 미리보기, 별도 재생 위치 바 스크럽, 클립 행 스크롤/핀치 확대/길게 눌러 재정렬, 컷 편집 도구, 프로젝트 JSON 자동 저장 및 Media3 Transformer 기반 MP4 내보내기 코드를 구현했습니다. Android 빌드와 미디어 처리는 검증하지 못했습니다. 사진 가져오기, 프로젝트 전체 연속 미리보기, 음악 트랙, 자막 렌더링, 필터, PIP, 멀티트랙 편집은 아직 구현되지 않았습니다.

## 실행

Xcode 26에서 `ios/VideoEditApp.xcodeproj`를 열어 iOS 17 이상 대상으로 빌드합니다. 실기기 설치 전 `Signing & Capabilities`에서 유효한 Apple Development 팀과 프로비저닝을 선택해 자동 서명을 설정해야 합니다. 서명되지 않은 앱은 iPhone에 설치할 수 없습니다. Android Studio에서 프로젝트의 `android` 폴더를 엽니다. Gradle JDK는 17로 설정하고 첫 동기화 때 Google Maven/Maven Central에서 의존성을 내려받습니다. 에뮬레이터 `Pixel_9_SDK36` 또는 Android 8.0(API 26) 이상 기기를 선택한 뒤 Run을 실행합니다. Android 영상은 시스템 문서 선택기(SAF)에서 선택하고 앱 내부에 복사합니다. SRT 가져오기/자막 합성은 아직 지원하지 않습니다.

## 문서

- [스토어 스크린샷 자동 촬영](ios/STORE_SCREENSHOTS.md)
- [아키텍처](ARCHITECTURE.md)
- [UI/UX 명세](UI_UX_SPEC.md)
- [개발 계획](DEVELOPMENT_PLAN.md)
- [변경 기록](CHANGELOG.md)
- [테스트 보고서](TEST_REPORT.md)
# my_vlog
# jg_edit_video


<!-- FRAME_SPEC_LINK_START -->
## FRAME 공통 제품 사양서

- [FRAME_SPEC.md](FRAME_SPEC.md) — iPhone/iPad/Android/Mac 공통 기능·UX, 현재 구현 상태, QA 및 사양 갱신 규칙의 기준 문서.
<!-- FRAME_SPEC_LINK_END -->
