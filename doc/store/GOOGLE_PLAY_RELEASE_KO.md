# FRAME Android — Google Play 출시 게이트

기준: 2026-12-24. Android applicationId: `com.jongseowon.frameeditor` (기존 ID 유지). 기본 버전명 1.0.0 / 버전코드 1은 새 앱 가정이며 이미 업로드한 버전코드가 있으면 반드시 더 큰 값 사용. iOS/Android 기능 동등성은 별도 검증한다.

## 빌드 및 자동 테스트
- targetSdk/compileSdk 36, 최소 API 26. Android 16 에뮬레이터 CI, 단위 테스트와 실제 GPU/MP4/저장 테스트.
- CI의 AAB는 **서명되지 않은 후보**이다. 서명 키를 Git에 저장하거나 ChatGPT에 전달하지 말 것.
- 로컬에서 기존 Google Play 업로드 키를 준비한 후 `FRAME_UPLOAD_KEYSTORE`, `FRAME_UPLOAD_STORE_PASSWORD`, `FRAME_UPLOAD_KEY_ALIAS`, `FRAME_UPLOAD_KEY_PASSWORD`, `FRAME_VERSION_CODE`, `FRAME_VERSION_NAME` 환경 변수를 안전하게 설정한다. `bash android/scripts/build_signed_release.sh` 실행. 스크립트는 테스트, AAB 빌드, 패키지 검사와 서명 확인을 수행한다.
- AAB 경로: `android/app/build/outputs/bundle/release/app-release.aab`.
- 16 KiB ELF LOAD 세그먼트와 번들 자산을 자동 검사한다. Play 생성 APK의 16 KiB zip 정렬 및 16 KiB 기기의 설치/네이티브 인식도 추가 확인 필요.

## 스토어 등록 정보 (Android용)
- 제목: FRAME - 영상 편집
- 짧은 설명: 영상·사진 편집, 자막, 효과, 음악과 키프레임으로 나만의 영상을 만드세요.
- 상세 설명: FRAME은 사진과 영상을 타임라인에서 편집하고 자막, 스티커, 음악, 효과와 그리기를 추가하는 영상 편집 앱입니다. 클립 분할·복제·배속, 화면 비율, 키프레임, 필터, 수동 영역 모자이크, 음악과 효과음, 음성 입력, 자막 및 번역, PNG 프레임 캡처, 프로젝트 ZIP 백업과 복원 기능을 제공합니다. 기기에 따라 코덱, 해상도, 음성 모델 지원이 다를 수 있습니다. 자동 자막 및 번역은 모델 설치가 필요할 수 있습니다.
- 광고: 현재 Android Gradle 의존성에는 광고 SDK 없음. 출시 후보의 최종 manifest 및 의존성 검사 후 Console에 정확히 선언. iOS 광고와 혼동하지 말 것.
- 아직 미구현인 자동 얼굴 추적, 멀티캠, 외부 LUT, HDR 고정 FPS, iCloud 동기화 등은 설명/스크린샷에서 광고하지 않는다.
- 기존 `doc/store/android-captures`, `android-marketing` 이미지는 최신 API36 release 후보의 실제 화면과 비교한 후 사용. 변경된 기능을 과장하지 않는다.

## 개인정보 및 Play Console (개발자 확인 필수)
- 설정의 개인정보 보호 안내를 제공한다. 앱 자동 백업 비활성화, 사용자 명시 ZIP 백업 사용. 원본 사진/영상은 프로젝트 삭제 시 유지.
- 공개 개인정보처리방침 URL과 개발자 문의 이메일은 실제 개발자가 관리하는 공개 페이지 및 연락처를 사용한다. 공개 URL/연락처를 임의 생성하지 않는다.
- Data safety: 선택 미디어, 마이크, 온디바이스 Vosk, ML Kit 번역 SDK, 시스템 TTS, 사용자 선택 저장 제공자 및 SDK별 데이터 처리/전송 여부를 최종 확인하여 작성한다. 기기 내 처리만 한다는 이유로 모든 SDK가 데이터 미수집이라고 단정하지 않는다.
- 콘텐츠 등급, 타겟 연령, 앱 접근(로그인 없음 여부), 권한, 광고, 개발자 정보 및 Play 앱 서명은 실제 Console에서 완료한다.
- 2023-11-13 이후 신규 개인 개발자 계정에 적용되는 12명/14일 비공개 테스트 및 프로덕션 액세스 신청 조건은 계정에서 확인한다.
- 공식 참고: https://support.google.com/googleplay/android-developer/answer/11926878 ; https://developer.android.com/guide/practices/page-sizes ; https://support.google.com/googleplay/android-developer/answer/10787469 ; https://support.google.com/googleplay/android-developer/answer/14151465

## 출시 승인 기준 (미확인 항목은 미통과)
1. 동일한 최종 SHA의 Android 단위·API36 런타임·AAB 검사 성공, Apple 정적 회귀 통과.
2. 실제 ARM64 휴대폰 및 태블릿에서 신규 설치/업데이트/재실행, 시스템 뒤로가기, 화면 회전, 한국어/일본어/영어/기타 4개 언어, 작은 화면/큰 글꼴, 다크/라이트 모드 점검.
3. 프로젝트 생성/복사/삭제/백업/복원, 저용량·잘못된 파일·마이크 거부·중단·재시작 시 원본 및 저장된 데이터 유지.
4. 실제 단말에서 720p/1080p/4K, H264/HEVC, 장시간·혼합 가로세로·PIP/텍스트/음원·모자이크·색상 프리셋·그리기 출력 재생 및 A/V 동기 확인.
5. 16KiB 기기 검증, 서명된 AAB, Play 사전 출시 보고서에서 해결되지 않은 크래시/ANR/정책 오류 없음.
6. iOS 화면과 Android의 실제 스크린샷 및 기능별 사용자 조작 비교. 미구현 기능을 숨긴 상태로 완전 동등성이라고 표시하지 않는다.

현재 문서는 출시 승인서가 아니라 실제 출시를 차단하는 조건을 명시한 체크리스트다. 물리 기기 결과와 Play Console 확인 없이는 프로덕션 승인으로 변경하지 않는다.
