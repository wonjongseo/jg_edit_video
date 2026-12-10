# FRAME 광고 연동 (PROD-003 / QA-43)

## 광고 ID

사용자가 2026-12-05 제공한 FRAME 전용 ID. 광고 단위 ID는 비밀 키가 아니지만 개발 시 실광고 요청 및 본인 광고 클릭을 금지한다.

| 플랫폼 | App ID | 배너 | 전면 | 네이티브 고급형 |
|---|---|---|---|---|
| iOS/iPadOS | `ca-app-pub-9712392194582442~4405398726` | `ca-app-pub-9712392194582442/4854001613` | `ca-app-pub-9712392194582442/9723184914` | `ca-app-pub-9712392194582442/6513346451` |
| Android (ID 기록만, SDK 미연동) | `ca-app-pub-9712392194582442~3732491636` | `ca-app-pub-9712392194582442/8344643730` | `ca-app-pub-9712392194582442/6170952715` | `ca-app-pub-9712392194582442/4219576794` |

iOS Google Mobile Ads SDK Swift Package 13.13.0 및 호환 UMP 3.1.0을 공유 `Package.resolved`로 고정(공식 Git 태그 및 manifest 확인). UMP를 통해 실제 요청 전 동의 상태를 확인. Mac Catalyst는 광고 비활성화(패키지 해석/링크 회귀 확인 필요).

| iOS 실행 구성 | Bundle ID | 광고 |
|---|---|---|
| Development Lite / Debug Lite / Release Lite | `com.jongseowon.frameeditor.lite` | Google 테스트 |
| Development Lite NoAds | `com.jongseowon.frameeditor.lite` | 없음 (빌드 설정) |
| Debug | `com.jongseowon.frameeditor` | Google 테스트 |
| Release (Full) | `com.wonjongseo.frame` | FRAME 실광고, 동의 및 ID 일치 시 |
| Mac Catalyst | 기존 Catalyst ID 유지 | 없음 |

DevelopmentLite에서 Google의 공식 iOS 샘플 App ID `ca-app-pub-3940256099942544~1458002511`, 고정 배너 `/2934735716`, 적응형 배너 `/2435281174`, 전면 `/4411468910`, 네이티브 `/3986624511` 사용(단위 ID 접두어 `ca-app-pub-3940256099942544`). XCTest 호스트 및 `FRAME_DISABLE_ADS=1`에서는 요청 금지. 잘못된 모드/앱 ID 조합은 비활성화한다. 테스트 광고는 실제 수익을 발생시키지 않는다.

## 사용자 합의 및 구현

- 홈: 기존 디자인·최근 프로젝트 목록 유지, 최대 첫 4개의 프로젝트 다음에 하나의 네이티브 고급형 광고 삽입. 빈 목록이나 검색 결과에서는 요청하지 않고, 동기화/백업/미디어 가져오기/다른 화면 표시 중 숨긴다. 광고 배지와 SDK AdChoices, 미디어, 제목, 본문, CTA 및 제공된 아이콘을 사용한다. 미수신 시 광고 높이 0.
- 편집(QA-50): iPhone/iPad 일반 편집 화면의 세로·가로 및 재생·정지·스크럽·트림·드래그 중 동일한 하단 고정 SDK 배너 슬롯을 유지한다. 편집 도구/타임라인과 20pt 비클릭 간격, 앱 안전 영역 내 배치, 광고 콘텐츠와 편집 제어 겹침 금지. 폭 320pt 미만 또는 높이 300pt 미만처럼 표준 배너(320×50)+간격 후 편집 영역 230pt를 확보할 수 없는 극소 창, 전용 편집/소프트웨어 키보드/전체 미리보기/내보내기, 비활성 씬은 제외한다. 폭 600pt 이상·높이 560pt 이상에서는 현재 방향 적응형을 우선하되 실제 배너 크기가 안전 영역에 들어가지 않으면 고정 배너로 대체한다. 광고 동의/SDK 준비 전에도 슬롯을 유지하고 준비 후 요청하며, 재생 상태 또는 광고 수신/실패로 뷰포트가 재배치되지 않도록 한다. 광고 로딩/실패 시 편집 종료·재시작 금지. SDK 노출 가능 여부는 동의/네트워크/광고 수신에 의존한다.
- 내보내기: 렌더 성공 후 실제 사진 저장 또는 공유 성공을 기록하고, 결과 완료/닫기 또는 새 결과 내보내기로 넘어가는 자연스러운 전환에서 전면 광고 최대 한 번. 동일 결과(같은 렌더 결과 UUID)의 재저장·재공유에는 추가 광고 없음. 새로운 렌더 결과는 첫 회부터 대상, 앱 자체 최소 간격/일일 횟수 제한 없음. 실패·취소·미저장·미공유는 제외. 광고 미리 로딩, 미준비·만료·네트워크/SDK 오류 시 기다리지 않고 즉시 계속. 메모리 경고 시 선로드 해제. 전면 광고를 출력 영상에 삽입하지 않는다.
- 광고/동의 오류와 편집·프로젝트 데이터 분리. 광고 제거 구독/IAP는 별도 사양. 앱에서 광고의 자동 갱신을 직접 반복하지 않는다(SDK/AdMob 콘솔 설정 별도).

## Xcode 실기기 QA

1. Xcode에서 `VideoEditApp-DevelopmentLite` 선택, 패키지 해석 및 iPhone/iPad 앱 설치. 기존 Lite 앱 ID와 iCloud 컨테이너는 유지된다.
2. 프로젝트가 있는 홈에서 테스트 네이티브 광고 및 광고 표시/AdChoices 확인. 빈 홈, 검색, 동기화/백업 도중, 광고 로드 실패에서 목록과 스크롤 확인.
3. iPhone/iPad 일반 세로·가로 편집에서 재생·정지·스크럽·트림·드래그 중 테스트 배너가 동일 슬롯에 표시되고 조작 방해/오클릭/타임라인 점프가 없는지 확인. 회전·iPad 분할창의 적응형/고정 배너, 동의 준비 지연 및 실패, 극소 창/키보드/전용 편집/전체 화면/내보내기 제외를 검증한다.
4. 영상 내보내기 후 사진 저장 또는 공유 성공 및 완료/닫기 → 테스트 전면 광고 → 닫고 기존 흐름 계속. 여러 새로운 결과, 동일 결과 재공유, 렌더 실패/취소, 공유 취소, 광고 미준비 및 오프라인 검증.
5. Debug/Development Lite/Release Lite 모두 테스트 ID, Release Full만 실광고 ID인지 빌드 결과 plist로 확인. Mac Catalyst 빌드/실행 회귀 확인. Xcode SDK 빌드 및 XCTest 실제 실행 필요.

## 출시 전 필수 확인

- Full Release만 사용자 제공 번들 ID로 변경됨. 기존 Debug/Lite 및 Mac Catalyst ID, iCloud 컨테이너/UTI 유지. 새 Full Release는 기존 Debug와 로컬 앱 데이터가 별개다. Apple Developer에서 새 App ID, 서명 프로파일, 기존 iCloud 컨테이너 연결/권한, 실제 기기간 동기화와 배포 앱 연결을 검증한다. 기존 스토어 앱이 다른 번들 ID라면 출시 변경 전 확인한다.
- AdMob 콘솔에 iOS/Android 등록 ID/광고 단위/스토어 연결, 개인정보 및 메시지 UMP 설정, 필요 시 ATT 및 개인정보 라벨/Privacy Manifest/SDK 요구 사항, 지역별 동의, 광고 신고, app-ads.txt, 광고 콘텐츠/빈도 정책 확인. 테스트용 샘플 ID만 개발 중 사용. 본인 실광고 클릭 금지.
- 광고 표시 자체는 Google 응답·동의·네트워크·정책에 따라 성공하지 않을 수 있다. 배너/전면 광고 배치 관련 최신 정책 및 실기기 접근성 검수 필수. Android 광고 SDK 및 Android 동등 UI는 추후 별도 구현.

공식 참고: [iOS SDK](https://developers.google.com/admob/ios/quick-start), [테스트 광고](https://developers.google.com/admob/ios/test-ads), [네이티브](https://developers.google.com/admob/ios/native/advanced), [배너](https://developers.google.com/admob/ios/banner), [전면](https://developers.google.com/admob/ios/interstitial), [개인정보](https://developers.google.com/admob/ios/privacy).


## QA-43b — Xcode Missing package product 'GoogleMobileAds'

Git으로 처음 패키지를 추가하거나 변경한 뒤 기존 Xcode 창이 열린 상태면 패키지 해석이 필요할 수 있다. `Package.resolved`가 공식 두 패키지의 버전/리비전을 고정한다. 이미 등록된 패키지를 중복 추가하지 않는다.

1. Xcode를 완전히 종료하고 저장소 루트에서 실행:

```bash
xcodebuild -resolvePackageDependencies -project ios/VideoEditApp.xcodeproj -scheme VideoEditApp-DevelopmentLite
```

2. 성공하면 Xcode를 다시 열고 DevelopmentLite 빌드. 실패하면 Xcode의 File > Packages > Reset Package Caches 후 Resolve Package Versions를 실행하여 다시 시도한다. GitHub 및 SDK 바이너리 배포 서버에 접근 가능해야 한다.
3. 재실패 시 패키지 해석 명령의 최초 오류와 전체 출력 확인. 제품명/태그는 공식 manifest와 일치하나 Linux 정적 검사로 실제 Xcode 해석·다운로드 성공까지 확인할 수 없다.

## QA-43c — 네이티브 영상 옵션 SDK 호환

- Google Mobile Ads 13.13.0 Swift API에 맞게 `VideoOptions.shouldStartMuted = true` 사용. 광고 재생 음소거 기본값과 기존 정책 유지. Xcode 실제 빌드 재확인 필요.

## QA-43d — 광고 없는 개발 전용 스키마

Xcode의 `VideoEditApp-DevelopmentLite-NoAds`를 선택하여 Run한다. `FRAME_DISABLE_ADS` 환경 변수를 별도로 설정할 필요 없이 `FrameAdMode=disabled`가 빌드된 앱에 유지된다. 홈 네이티브, 편집 배너/예약 영역, 내보내기 전면 광고 및 앱의 광고 SDK 시작 경로가 비활성화된다. Xcode를 종료한 뒤 기기에서 직접 실행해도 동일하다. 기존 Lite 앱과 번들 ID가 같으므로 덮어 설치되며 프로젝트 데이터 접근을 유지하도록 설계했다. 테스트 광고를 다시 확인하려면 기존 `VideoEditApp-DevelopmentLite`로 다시 빌드·설치한다. 이 스키마는 개발/스크린샷 전용이며 아카이브 빌드 대상에서 제외한다. 출시에는 기존 Release 스키마를 사용한다.

빌드 결과 확인: `/usr/libexec/PlistBuddy -c 'Print :FrameAdMode' <VideoEditApp.app/Info.plist>` → `disabled`. 실기기 직접 실행, 모든 광고 배치, 일반 스키마 복귀를 검증한다.
