# FRAME 스토어 스크린샷 자동 촬영 (QA-95)

Mac의 Xcode 및 iOS Simulator에서 실제 FRAME 앱 화면을 자동으로 열어 촬영하고,
같은 픽셀 크기로 짙은 보라색 마케팅 문구를 추가합니다. 가짜 UI를 생성하지 않습니다.
배포용 Release 및 실기기에는 촬영 코드가 포함되지 않으며, 별도 Debug 앱 ID와
새 UUID 폴더를 사용합니다. 일반 설치 앱과 프로젝트는 삭제하지 않습니다.

## 준비 및 실행

- Xcode 및 iPhone/iPad Simulator 런타임을 설치하고 Xcode를 한 번 실행합니다.
- Python 3 및 Pillow, macOS의 한글/일본어/중국어 글꼴을 사용합니다.
- 스토어 홍보에 사용 허가된 3초 이상 영상(여행/풍경 등), 첫 프레임에 얼굴이 명확한
  영상(모자이크/추적), 필요하면 음성이 명확한 영상 및 오디오를 준비합니다.
  입력 파일은 직접 고르며 다운로드하거나 외부 서비스에 업로드하지 않습니다.
- 아래 경로는 예시입니다. 실제 파일 경로로 바꾸고 아직 없는 출력 디렉터리를 지정합니다.

```bash
python3 -m venv /tmp/frame-shot-venv
source /tmp/frame-shot-venv/bin/activate
python -m pip install Pillow
python ios/scripts/store_screenshots.py \
  --video "$HOME/Downloads/travel.mp4" \
  --face-video "$HOME/Downloads/face.mp4" \
  --output "$HOME/Desktop/FRAME-Store-iPhone"
```

위 명령은 기본 7개 언어 × 10개 장면을 시도합니다. 처음에는
`--languages ko --screens editor,keyframes,filters,export`로 실행해 확인하는 것을 권장합니다.
iPad는 `--family iPad`와 별도의 출력 경로를 사용합니다. 준비된 기기를 직접 지정하려면
`xcrun simctl list devices available`에서 UDID를 확인하고 `--device UDID`를 사용합니다.
기기 화면은 세로 방향으로 두고, 상태표시줄이 촬영 종료 후 기본으로 돌아오도록 전용 시뮬레이터 사용을 권장합니다.
동시에 같은 시뮬레이터에서 촬영을 실행하지 않습니다.

| 순서 | 장면 | 실제 촬영 화면 |
|---|---|---|
| 01 | editor | 메인 편집기/타임라인 |
| 02 | keyframes | 키프레임 작업 공간 |
| 03 | captions | 자동 자막 언어 선택 또는 실제 인식 검토 |
| 04 | filters | 필터 탐색/실제 색감 |
| 05 | mosaic | 실제 얼굴 검출 및 가림 |
| 06 | speed | 속도 커브 |
| 07 | audio | 실제 오디오/효과음 |
| 08 | export | 실제 분석 기반 내보내기 설정 |
| 09 | layers | 영상 레이어 편집 |
| 10 | tracking | 피사체 추적 준비 |

옵션: `--video`를 최대 3회 지정해 서로 다른 클립 구성,
`--speech-video PATH --speech-language en-US`로 실제 음성 인식 시도,
`--audio PATH`로 별도 허가된 오디오 추가, `--raw-only`로 원본만 촬영합니다.
음성 인식은 입력 영상, 시스템/네트워크 지원 및 권한에 따라 실패할 수 있습니다.
얼굴 검출이 실패하면 해당 스크린샷을 성공으로 저장하지 않습니다.

## 결과

각 언어 폴더 아래 `raw/01-editor.png` 등의 원본과 `store/01-editor.png` 등의
홍보 이미지를 저장합니다. `capture-report.json`에서 기기/해상도/실패 상태를 확인합니다.
기존 출력 경로는 덮어쓰지 않습니다. 각 화면 내용, 자막 인식 내용, 소재 권리,
시뮬레이터 픽셀 크기 및 App Store Connect의 대상 기기 요구를 직접 검토한 후
`store` 또는 `raw`에서 적합한 이미지를 골라 수동으로 업로드합니다.
한국어/일본어/영어/독일어/프랑스어/스페인어/중국어 간체를 지원합니다.
촬영된 원본의 앱 UI를 가리거나 합성 이미지로 대체하지 않습니다.

## 검증

`python3 ios/scripts/test_store_screenshots.py`는 호스트에서 언어별 문구, 이미지 크기,
준비/실패 처리 및 입력 안전성을 검증합니다. Linux에서는 Xcode 빌드, 실제 화면 촬영,
권한 및 네이티브 영상 렌더 검증이 불가능합니다. Mac에서 위 절차와 QA-95를 실행해야 합니다.
실패 시 보고서의 장면 및 오류를 확인하고 새 출력 경로로 재실행합니다.
