# FRAME BGM — Stable Audio HQ 100곡 (2026-12-30)

- iOS/iPadOS/Mac Catalyst Full 및 Android: 동일 신규 100곡. Apple Lite: 201, 221, 251, 261, 271번 5곡. 기존 효과음 유지.
- 기존 신규 탐색용 음원 제거. 새 ID 201–300 및 새 파일명 사용; 기존 프로젝트의 독립 미디어 복사본과 Git 이력은 변경하지 않음.
- Stable Audio 3 Medium, SAME-L, FP32, 16 steps, CFG 1.0, 90초 요청. 원본 WAV는 사용자 폴더에 보존.
- AAC-LC 44.1kHz stereo 128kbps 목표, 7개 언어 제목/카테고리. BPM은 프롬프트 목표값이며 실측하지 않음. 보컬 없음은 생성 요청이며 전곡 청취로 확인 필요. 루프 경계 미보장.
- Full 138.80 MiB. 파일별 디코딩, 길이, 코덱, 채널, 바이트 및 SHA-256 검사; 동일 바이트 중복 검사. 청감 유사도, 음량 균일성 및 음악 품질은 별도 확인 필요.
- 생성 프롬프트·seed·설정·원본/인코딩 해시: `BGM_GENERATION_MANIFEST.json`. 사용자 제공 manifest 기준; 생성 이력의 독립 검증은 하지 않음.
- Stability AI 상업적 이용 및 앱 내 재배포 조건/등록 여부 확인 후 출시: https://stability.ai/license . 라이선스 확인을 완료한 것으로 간주하지 않음.
- Apple/Android 실제 SDK 빌드, 기기 재생·추가·저장/재실행·내보내기·기존 프로젝트·즐겨찾기 및 앱 배포 용량 검증 미완료.
