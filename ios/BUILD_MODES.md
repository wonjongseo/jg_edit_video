# iOS 빌드 모드

Xcode의 상단 Scheme 메뉴에서 선택합니다. 기존 `VideoEditApp`은 Debug Full로 그대로 유지합니다.

| Scheme | Run | Test | Profile / Archive | 앱 표시 이름 |
| --- | --- | --- | --- | --- |
| VideoEditApp | Debug | Debug | Release | FRAME |
| VideoEditApp-DebugLite | Debug Lite | Debug Lite | Release Lite | FRAME Lite |
| VideoEditApp-Release | Release | Debug | Release | FRAME |
| VideoEditApp-ReleaseLite | Release Lite | Debug Lite | Release Lite | FRAME Lite |
| VideoEditApp-DevelopmentLite | Development Lite | Debug Lite | Release Lite | FRAME Lite |

- Debug: `-Onone`, 증분 컴파일, 활성 아키텍처. 일반 개발 시 Debug Lite 권장.
- Development Lite: `-O`, 증분 컴파일, 활성 아키텍처. 최적화된 개발 실행용이며 Release 성능과 완전히 같다고 보장하지 않습니다.
- Release: `-O`, Whole Module 최적화. 실제 배포 UI와 엔진 성능 검증에는 Release 또는 Release Lite를 사용합니다. 앱 내 진단 로그를 수집할 때는 Development Lite 등 개발 구성 또는 외부 계측 도구를 사용합니다. Release 빌드 자체는 Debug보다 오래 걸릴 수 있습니다.
- Full 음악은 선택 패키징하며 녹음 SFX는 500종을 포함합니다. 기존 프로젝트 파일명 보존과 새 SFX ID는 독립입니다. Lite에서는 Copy Bundle Resources에서 Full 카탈로그와 GIF·SFX를 제외하고 `ResourcesLite`만 포함합니다. Full 음악 전체 원본 폴더는 어느 모드에서도 자동 복사하지 않습니다.
- Lite: 대표 벡터 디자인 20종(모티프 10종), GIF 5종, 녹음 효과음 50종, 추천 시스템 글꼴. 기존 도형/이모지와 사용자 가져오기 기능은 유지합니다.
- v1.1.92부터 Full의 원본 100곡(88.00 MiB) 중 `FullMusicSelection.txt`에서 주석 없는 파일만 포함합니다(기본 100곡, 0곡 허용). Lite 대표 5곡(4.15 MiB)은 그대로입니다. 기존 합성 음악 및 기존 합성 효과음은 제거 상태이며 프로젝트에 저장된 이전 파일 및 표시명은 보존합니다. v1.1.151부터 Full 녹음 SFX 500종/Lite 50종(기존 200/30 보존, 신규 300/20)이며 [SFX 라이브러리](SFX_LIBRARY.md)를 참고합니다. 음악 파일은 해당 빌드에만 포함하며 설치 후 오프라인 사용합니다. [BGM 라이브러리](BGM_LIBRARY.md) 참고. 실제 설치 크기·빌드 시간은 Xcode 산출물에서 측정해야 합니다.
- 효과/필터/전환/영상 편집/내보내기 등 다른 기능은 변경하지 않습니다.
- Lite는 기존 앱에 덮어쓰지 않도록 Bundle ID가 `com.jongseowon.frameeditor.lite`이고 이름은 FRAME Lite입니다. Debug Lite ↔ Development Lite ↔ Release Lite는 동일한 앱 데이터, Full ↔ Lite는 별도 앱 데이터입니다. 최초 실기기 빌드 시 자동 서명이 새 Bundle ID를 등록해야 할 수 있습니다.
- FRAME 출시용 App Store 업로드는 반드시 **VideoEditApp-Release** 또는 기존 **VideoEditApp** 스킴의 Archive를 이용합니다. Lite를 Archive하면 별도 Bundle ID의 경량 앱이 생성되며, 기존 배포 앱을 대체하지 않습니다.

## Full BGM 선택

Xcode 프로젝트 탐색기의 `FullMusicSelection.txt`에서 파일명 앞에 `#`을 붙여 제외하거나 제거하여 포함한 뒤 일반 Build/Archive를 실행합니다. Full Debug/Release 및 Mac Catalyst 공통입니다. 원본 100곡은 보존하며, Python 3가 PATH에 있어야 합니다. 선택 목록에 따라 Package Selected Full BGM 빌드 단계가 실제 앱 번들의 음원과 카탈로그를 갱신합니다. 제외/복구에 Clean은 필요하지 않도록 구현했습니다(실제 Xcode 증분 검증 필요). Lite는 고정 5곡입니다.

## 빌드 속도 비교

Xcode에서 **Product > Perform Action > Build With Timing Summary**를 실행해 각 Phase 시간을 비교합니다. 최초 빌드(설치된 DerivedData가 없는 경우)와 이후 동일 스킴 빌드 시간을 각각 비교합니다. 매번 Clean을 실행하지 마세요.

프로젝트 루트에서 CLI로 측정할 수도 있습니다.

```bash
xcodebuild -project ios/VideoEditApp.xcodeproj \
  -scheme VideoEditApp-DebugLite \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/jg-build-lite \
  -showBuildTimingSummary CODE_SIGNING_ALLOWED=NO build
```

Full 비교는 같은 방식으로 `-scheme VideoEditApp -derivedDataPath /tmp/jg-build-full`를 사용합니다. 각각 두 번 실행하면 첫 빌드와 증분 빌드를 비교할 수 있습니다. Release 성능 비교 시에는 `VideoEditApp-Release`, `VideoEditApp-ReleaseLite`를 사용합니다.

## 리소스 검증

```bash
python3 ios/scripts/verify_build_resources.py
python3 ios/scripts/test_package_full_music.py
python3 ios/scripts/verify_build_resources.py --mode lite \
  --app "/tmp/jg-build-lite/Build/Products/Debug Lite-iphonesimulator/VideoEditApp.app"
```

Full은 `--mode full`과 Full .app 경로를 사용합니다. 같은 DerivedData 안의 기존 산출물 때문에 오래된 리소스가 남아 있는 경우 한 번 Clean Build Folder 후 다시 빌드합니다.

Xcode에서 기존 스킴과 Debug Lite 스킴 각각 Product > Test를 실행하면 카탈로그, 파일 접근, 디자인 렌더링, 앱 번들에 선택한 리소스만 포함되었는지 검증합니다. Full 음악 테스트는 선택된 카탈로그와 실제 파일을 비교하고 0곡도 허용합니다.

## 리소스 추가

기존 `VideoEditApp/StickerPack.json`, `VideoEditApp/BuiltInGIFs`에 Full 리소스를 추가하세요.
Lite 샘플을 바꾸려면 `VideoEditApp/ResourcesLite`의 JSON/GIF 및 `Models/StickerPack.swift`의 `allowedIDs`를 맞추고 검증 스크립트를 실행하세요. ID/파일명을 새로 부여하지 않습니다.

## 한계

리소스 복사량을 줄여 초기 빌드·설치 부담을 줄이는 조치입니다. Swift 컴파일이 병목인 경우에는 대형 `EditorView.swift`를 기능별로 분리하는 별도 리팩터링이 필요할 수 있습니다. 전체 빌드 시간은 실제 Mac의 Timing Summary 결과로 확인해야 합니다. 구조 분리 이후 `VideoEditApp-DevelopmentLite`를 동일 기기/DerivedData에서 최초 및 수정 후 반복 빌드하고 기존 Debug Lite/Release Lite와 비교합니다. 상세 회귀 절차는 [EDITOR_ARCHITECTURE.md](EDITOR_ARCHITECTURE.md)를 참조합니다.


## v1.1.106 — AdMob
- DevelopmentLite, Debug, Debug Lite, Release Lite는 Google 공식 테스트 광고를 사용한다. Full Release만 `com.wonjongseo.frame` 및 실광고 ID. 기존 Debug와 Lite 번들 ID, iCloud 컨테이너, Catalyst ID 유지. 새 Full Release 앱은 Debug와 로컬 데이터를 공유하지 않는다.
- Full Release 서명과 iCloud 컨테이너 연결 검증 필요. Mac Catalyst 광고 비활성. 실제 광고/테스트 QA: [AdMob](ADMOB.md).


## 개발 전용 성능 진단 (QA-52)
- `FRAME_DEBUG_DIAGNOSTICS`: Debug/Debug Lite/Development Lite에만 정의. Development Lite는 최적화 개발 빌드이므로 일반 `DEBUG`와 별개다. Release/Release Lite 및 모든 Archive는 해당 플래그가 없다.
- 개발 버전의 편집 성능 기록 복사/초기화, 내보내기 계측과 복사는 현지화된 디버그용 라벨을 붙인다. Release 계열의 일반 출력 정보, 진행 및 발열/저장 공간 경고, 저장·공유는 유지한다. 광고 테스트 모드와 독립적이다.
