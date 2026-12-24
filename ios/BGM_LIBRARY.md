# FRAME BGM — 100곡 교체 팩 (original_studio_100)

기존 100곡은 현재 앱의 카탈로그와 번들 소스에서 제거합니다. Git 이전 커밋에는 보존됩니다. 새 100곡은 신규 안정 ID `frame_original_bgm_v1_101`~`200`을 사용합니다. 기존 즐겨찾기가 다른 곡으로 바뀌지 않도록 이전 ID를 재사용하지 않습니다. 기존 프로젝트에 복사된 음원과 효과음 리소스에는 손대지 않습니다.

- Full: 20개 카테고리 × 5곡, 기본 전곡 활성. `FullMusicSelection.txt`에서 파일명 앞 `#`로 선택 제외, 복원 가능.
- Lite: 101, 106, 116, 126, 136번 대표 5곡. Full과 동일한 M4A 바이트 및 메타데이터.
- Android: 기존 Gradle `syncFrameAudio`에서 같은 Full 소스 사용. iOS, iPadOS, Mac Catalyst의 기존 리소스 선택 흐름 유지.
- 형식: M4A/AAC-LC, 스테레오 44.1kHz, 목표 128kbps. 7개 언어 제목·카테고리·검색어. 보컬 없음.
- 음원: 새로운 편곡과 독자 합성 악기/타악기. 외부 음악, 음원 샘플 및 녹음 미사용. 실제 악기 녹음이 아니며 전문 마스터링/청취 심사를 대체하지 않습니다. 타 작품과의 우연한 유사성 또는 독점권을 보증하지 않습니다.
- 각 큐는 개별 악기 구성·박자·템포·화성·리듬·모티프를 사용하며 인트로/중간 전개/끝맺음 포함. 무한 루프 경계는 보장하지 않습니다.
- QA: `BGM_QA_REPORT.json`은 전곡 디코딩/PCM·스코어 해시/피크·RMS/저레벨 구간/가까운 특성 쌍 검사 결과입니다. 특성 거리는 청감 유사도 판정이 아닙니다. 152번은 미스터리 연출의 정지 구간으로 0.1초 블록 중 약 12%가 -60 dBFS 미만입니다.
- 재생성 소스: `scripts/frame_music_source/compose_music.py` 및 `translations.txt`. Python, numpy, scipy, ffmpeg/ffprobe 필요. 빈 임시 디렉터리를 출력 경로로 지정하십시오. `verify_audio.py`는 생성된 임시 디렉터리 기준 QA를 수행합니다. 인코더/라이브러리 버전에 따라 바이트가 달라질 수 있습니다.

## 검증

```sh
python3 ios/scripts/verify_build_resources.py
python3 ios/scripts/test_package_full_music.py
```

Apple/Android 실제 빌드 및 기기 청취·미리듣기·추가·저장·재실행·내보내기 검증은 별도 수행이 필요합니다.
