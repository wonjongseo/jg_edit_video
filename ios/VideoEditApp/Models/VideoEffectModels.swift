import Foundation
import CoreMedia
import AVFoundation

// 효과 ID는 프로젝트 파일에 저장되므로 이름/카테고리가 바뀌어도 동일하게 유지합니다.
enum VideoEffectCatalog {
    enum Category: String, CaseIterable {
        case motion = "움직임"
        case film = "필름"
        case light = "빛과 조명"
        case color = "색감"
        case distortion = "왜곡"
        case blur = "블러"
        case digital = "디지털"
        case art = "아트"
        case mirror = "분할과 반사"
        case frame = "프레임과 오버레이"
    }

    struct Entry: Identifiable, Equatable {
        let id: String
        let title: String
        let detail: String
        let icon: String
        let animated: Bool
        let category: Category
    }

    static let entries: [Entry] = [
        Entry(id: "zoom_in", title: "슬로 줌 인", detail: "화면이 천천히 가까워져요", icon: "plus.magnifyingglass", animated: true, category: .motion),
        Entry(id: "zoom_out", title: "슬로 줌 아웃", detail: "화면이 천천히 멀어져요", icon: "minus.magnifyingglass", animated: true, category: .motion),
        Entry(id: "pulse_zoom", title: "비트 줌", detail: "리듬에 맞춰 화면이 튕겨요", icon: "waveform.path", animated: true, category: .motion),
        Entry(id: "shake", title: "흔들림", detail: "카메라가 빠르게 흔들려요", icon: "camera.viewfinder", animated: true, category: .motion),
        Entry(id: "flash", title: "플래시", detail: "주기적으로 밝은 빛이 터져요", icon: "bolt.fill", animated: true, category: .motion),
        Entry(id: "flicker", title: "필름 깜빡임", detail: "낡은 필름처럼 밝기가 변해요", icon: "bolt", animated: true, category: .motion),
        Entry(id: "beat", title: "비트 밝기", detail: "박자처럼 밝기가 맥동해요", icon: "waveform", animated: true, category: .motion),
        Entry(id: "sway", title: "부드러운 흔들림", detail: "화면이 부드럽게 좌우로 기울어요", icon: "wind", animated: true, category: .motion),
        Entry(id: "handheld", title: "핸드헬드", detail: "손에 든 카메라처럼 흔들려요", icon: "hand.raised", animated: true, category: .motion),
        Entry(id: "impact_zoom", title: "임팩트 줌", detail: "순간적으로 강하게 확대돼요", icon: "scope", animated: true, category: .motion),
        Entry(id: "breathing_zoom", title: "호흡 줌", detail: "숨 쉬듯 천천히 확대·축소돼요", icon: "lungs", animated: true, category: .motion),
        Entry(id: "pendulum", title: "좌우 진자", detail: "진자처럼 좌우로 움직여요", icon: "arrow.left.and.right", animated: true, category: .motion),
        Entry(id: "vertical_drift", title: "상하 드리프트", detail: "상하로 부드럽게 이동해요", icon: "arrow.up.and.down", animated: true, category: .motion),
        Entry(id: "orbit", title: "오비트", detail: "중심을 따라 원을 그리며 움직여요", icon: "arrow.triangle.2.circlepath", animated: true, category: .motion),
        Entry(id: "elastic_zoom", title: "탄성 줌", detail: "탄성 있게 확대되고 늘어나요", icon: "arrow.up.left.and.down.right.magnifyingglass", animated: true, category: .motion),
        Entry(id: "noise", title: "필름 그레인", detail: "잔잔한 필름 입자가 생겨요", icon: "circle.grid.3x3.fill", animated: true, category: .film),
        Entry(id: "retro", title: "레트로 DV", detail: "낮은 해상도의 옛 비디오 느낌", icon: "tv", animated: true, category: .film),
        Entry(id: "vhs", title: "VHS", detail: "비디오테이프 노이즈와 줄무늬", icon: "film", animated: true, category: .film),
        Entry(id: "vignette", title: "비네트", detail: "가장자리를 어둡게 강조해요", icon: "circle.dashed", animated: false, category: .film),
        Entry(id: "sepia", title: "세피아", detail: "오래된 사진 같은 갈색 톤", icon: "circle.lefthalf.filled", animated: false, category: .film),
        Entry(id: "mono", title: "흑백", detail: "색을 빼고 흑백으로 표현해요", icon: "circle.lefthalf.filled", animated: false, category: .film),
        Entry(id: "noir", title: "느와르", detail: "강한 대비의 드라마틱한 흑백", icon: "circle.lefthalf.filled", animated: false, category: .film),
        Entry(id: "fade", title: "바랜 필름", detail: "색이 부드럽게 바랜 필름 톤", icon: "circle.lefthalf.filled", animated: false, category: .film),
        Entry(id: "film_dust", title: "필름 먼지", detail: "작은 필름 먼지가 나타나요", icon: "sparkles", animated: true, category: .film),
        Entry(id: "film_scratches", title: "필름 스크래치", detail: "먼지와 세로 긁힘이 지나가요", icon: "line.3.horizontal", animated: true, category: .film),
        Entry(id: "super8", title: "슈퍼 8mm", detail: "빈티지 8mm 필름 질감", icon: "film", animated: true, category: .film),
        Entry(id: "washed_90s", title: "90년대 필름", detail: "빛바랜 90년대 사진의 색감", icon: "camera", animated: false, category: .film),
        Entry(id: "matte_film", title: "매트 필름", detail: "낮은 대비의 무광 필름 느낌", icon: "camera.aperture", animated: false, category: .film),
        Entry(id: "film_burn", title: "필름 번", detail: "필름이 타는 듯 붉은 빛이 번져요", icon: "flame.fill", animated: true, category: .film),
        Entry(id: "dream", title: "드리미", detail: "부드럽고 몽환적인 빛 번짐", icon: "cloud.moon.fill", animated: false, category: .light),
        Entry(id: "bloom", title: "빛 번짐", detail: "밝은 부분이 넓게 빛나요", icon: "sparkles", animated: false, category: .light),
        Entry(id: "light_leak", title: "라이트 리크", detail: "가장자리로 붉은 빛이 스며들어요", icon: "sun.horizon.fill", animated: true, category: .light),
        Entry(id: "golden_flare", title: "골든 플레어", detail: "따뜻한 황금빛 렌즈 플레어", icon: "sun.max.fill", animated: true, category: .light),
        Entry(id: "blue_flare", title: "블루 플레어", detail: "차갑고 푸른 빛이 번져요", icon: "sun.max", animated: true, category: .light),
        Entry(id: "soft_spotlight", title: "스포트라이트", detail: "움직이는 조명으로 한곳을 밝혀요", icon: "flashlight.on.fill", animated: true, category: .light),
        Entry(id: "rainbow_leak", title: "무지개 빛", detail: "무지개빛이 여러 색으로 번져요", icon: "rainbow", animated: true, category: .light),
        Entry(id: "neon_glow", title: "네온 글로우", detail: "강한 색감과 네온처럼 빛나는 광원", icon: "sparkle", animated: true, category: .light),
        Entry(id: "soft_halo", title: "소프트 헤일로", detail: "가운데에 은은한 후광이 생겨요", icon: "circle.circle", animated: false, category: .light),
        Entry(id: "duotone_light", title: "투톤 조명", detail: "분홍빛과 푸른빛이 양쪽을 비춰요", icon: "lightbulb.fill", animated: true, category: .light),
        Entry(id: "light_sweep", title: "빛 스윕", detail: "빛이 화면을 가로질러 지나가요", icon: "arrow.right", animated: true, category: .light),
        Entry(id: "prism_light", title: "프리즘 빛", detail: "빛이 색으로 분리되는 느낌", icon: "triangle", animated: true, category: .light),
        Entry(id: "warm", title: "따뜻한 빛", detail: "따뜻한 주황빛 분위기", icon: "sun.max.fill", animated: false, category: .color),
        Entry(id: "cool", title: "차가운 빛", detail: "차갑고 시원한 색상 분위기", icon: "snowflake", animated: false, category: .color),
        Entry(id: "vivid", title: "선명한 색감", detail: "색이 선명하고 생생해져요", icon: "paintpalette.fill", animated: false, category: .color),
        Entry(id: "teal_orange", title: "시네마틱 청록·주황", detail: "청록·주황으로 영화 같은 색감", icon: "film", animated: false, category: .color),
        Entry(id: "pastel", title: "파스텔", detail: "부드럽고 밝은 파스텔 색조", icon: "paintbrush", animated: false, category: .color),
        Entry(id: "sakura", title: "벚꽃 핑크", detail: "은은한 분홍빛의 벚꽃 색감", icon: "heart", animated: false, category: .color),
        Entry(id: "ocean", title: "오션 블루", detail: "푸른 바다처럼 시원한 색감", icon: "drop.fill", animated: false, category: .color),
        Entry(id: "earth", title: "어스 톤", detail: "자연스럽고 차분한 흙빛 톤", icon: "leaf.fill", animated: false, category: .color),
        Entry(id: "moonlight", title: "달빛", detail: "달빛처럼 푸르고 어두운 색조", icon: "moon.stars.fill", animated: false, category: .color),
        Entry(id: "golden_hour", title: "골든 아워", detail: "해 질 녘 따뜻한 황금빛", icon: "sunset.fill", animated: false, category: .color),
        Entry(id: "lavender", title: "라벤더", detail: "은은한 보랏빛의 감성 색감", icon: "moon", animated: false, category: .color),
        Entry(id: "high_contrast", title: "하이 콘트라스트", detail: "밝은 곳과 어두운 곳의 대비 강화", icon: "circle.lefthalf.filled", animated: false, category: .color),
        Entry(id: "hue_cycle", title: "컬러 사이클", detail: "색상이 계속 순환하며 변해요", icon: "paintpalette", animated: true, category: .color),
        Entry(id: "swirl", title: "회오리 왜곡", detail: "중심이 회오리처럼 비틀려요", icon: "hurricane", animated: true, category: .distortion),
        Entry(id: "crystal", title: "크리스털", detail: "크리스털 조각처럼 분할돼요", icon: "diamond.fill", animated: false, category: .distortion),
        Entry(id: "fisheye", title: "어안 렌즈", detail: "어안렌즈처럼 중앙이 볼록해져요", icon: "eye", animated: false, category: .distortion),
        Entry(id: "pinch", title: "핀치 왜곡", detail: "중앙이 안쪽으로 오목하게 왜곡돼요", icon: "arrow.down.right.and.arrow.up.left", animated: false, category: .distortion),
        Entry(id: "ripple", title: "물결 왜곡", detail: "물결처럼 화면이 출렁여요", icon: "water.waves", animated: true, category: .distortion),
        Entry(id: "vortex", title: "소용돌이", detail: "소용돌이처럼 화면이 돌아가요", icon: "tornado", animated: true, category: .distortion),
        Entry(id: "torus", title: "링 렌즈", detail: "고리 모양 렌즈처럼 굴절돼요", icon: "circle.circle", animated: false, category: .distortion),
        Entry(id: "stretch_h", title: "가로 늘림", detail: "화면이 가로로 늘어나요", icon: "arrow.left.and.right", animated: false, category: .distortion),
        Entry(id: "stretch_v", title: "세로 늘림", detail: "화면이 세로로 늘어나요", icon: "arrow.up.and.down", animated: false, category: .distortion),
        Entry(id: "circular_wrap", title: "원형 왜곡", detail: "원형을 따라 화면을 말아줘요", icon: "circle", animated: false, category: .distortion),
        Entry(id: "glass_blocks", title: "유리 블록", detail: "사각 유리 블록처럼 보이게 해요", icon: "square.grid.3x3", animated: false, category: .distortion),
        Entry(id: "hex_glass", title: "육각 유리", detail: "육각형 조각으로 표현해요", icon: "hexagon", animated: false, category: .distortion),
        Entry(id: "wobble", title: "젤리 렌즈", detail: "젤리처럼 화면이 출렁여요", icon: "waveform.path", animated: true, category: .distortion),
        Entry(id: "blur", title: "소프트 블러", detail: "화면 전체를 부드럽게 흐려요", icon: "aqi.medium", animated: false, category: .blur),
        Entry(id: "motion_blur", title: "모션 블러", detail: "가로로 움직이는 듯한 잔상", icon: "wind", animated: false, category: .blur),
        Entry(id: "zoom_blur", title: "줌 블러", detail: "중앙에서 퍼져나가는 확대 잔상", icon: "scope", animated: false, category: .blur),
        Entry(id: "vertical_blur", title: "세로 블러", detail: "세로 방향으로 길게 흐려요", icon: "arrow.up.and.down", animated: false, category: .blur),
        Entry(id: "diagonal_blur", title: "사선 블러", detail: "대각선 방향으로 잔상이 생겨요", icon: "arrow.up.right", animated: false, category: .blur),
        Entry(id: "disc_blur", title: "렌즈 블러", detail: "초점이 흐려진 렌즈 느낌", icon: "circle.dotted", animated: false, category: .blur),
        Entry(id: "soft_focus", title: "소프트 포커스", detail: "안개처럼 부드러운 초점", icon: "camera.aperture", animated: false, category: .blur),
        Entry(id: "tilt_shift", title: "미니어처", detail: "일부분에만 초점을 맞춰요", icon: "camera.viewfinder", animated: false, category: .blur),
        Entry(id: "radial_focus", title: "중앙 포커스", detail: "중앙은 선명하고 주변은 흐려요", icon: "scope", animated: false, category: .blur),
        Entry(id: "blur_pulse", title: "블러 펄스", detail: "흐려졌다 선명해지기를 반복해요", icon: "waveform.path", animated: true, category: .blur),
        Entry(id: "glitch", title: "글리치", detail: "디지털 오류처럼 순간 화면이 깨져요", icon: "waveform.path.ecg", animated: true, category: .digital),
        Entry(id: "rgb_split", title: "RGB 분리", detail: "빨강과 청록의 색 채널이 어긋나요", icon: "square.on.square", animated: false, category: .digital),
        Entry(id: "mosaic", title: "모자이크", detail: "큰 픽셀로 화면을 분할해요", icon: "square.grid.3x3.fill", animated: false, category: .digital),
        Entry(id: "scanlines", title: "스캔라인", detail: "오래된 모니터 같은 가는 줄무늬", icon: "line.3.horizontal", animated: true, category: .digital),
        Entry(id: "crt_green", title: "그린 CRT", detail: "녹색 CRT 모니터의 색감과 줄무늬", icon: "tv", animated: true, category: .digital),
        Entry(id: "pixel_wave", title: "픽셀 웨이브", detail: "픽셀 크기가 리듬감 있게 변해요", icon: "square.grid.3x3", animated: true, category: .digital),
        Entry(id: "rgb_wave", title: "RGB 웨이브", detail: "색 채널 간격이 움직이며 변해요", icon: "waveform", animated: true, category: .digital),
        Entry(id: "signal_shift", title: "시그널 밀림", detail: "가로 띠가 어긋나며 신호가 밀려요", icon: "rectangle.split.3x1", animated: true, category: .digital),
        Entry(id: "datamosh_style", title: "데이터 블록", detail: "디지털 블록이 불규칙하게 밀려요", icon: "square.stack", animated: true, category: .digital),
        Entry(id: "pixel_sort_style", title: "스트립 글리치", detail: "얇은 영상 조각이 옆으로 밀려요", icon: "rectangle.split.3x1", animated: true, category: .digital),
        Entry(id: "digital_grid", title: "디지털 그리드", detail: "디지털 격자 무늬가 나타나요", icon: "grid", animated: false, category: .digital),
        Entry(id: "blueprint_screen", title: "블루프린트 스크린", detail: "푸른 설계도 같은 화면과 줄무늬", icon: "square.grid.3x3", animated: false, category: .digital),
        Entry(id: "invert", title: "네거티브", detail: "원본 색을 반전해 네거티브로 표현", icon: "circle.righthalf.filled", animated: false, category: .art),
        Entry(id: "poster", title: "포스터", detail: "색의 단계를 줄여 포스터처럼 표현", icon: "rectangle.on.rectangle", animated: false, category: .art),
        Entry(id: "comic", title: "코믹", detail: "만화처럼 윤곽과 색을 강조해요", icon: "bubble.left.fill", animated: false, category: .art),
        Entry(id: "edges", title: "윤곽선", detail: "윤곽선을 밝게 강조해요", icon: "rectangle.dashed", animated: false, category: .art),
        Entry(id: "ink", title: "잉크 드로잉", detail: "흰 종이 위의 검은 잉크 선", icon: "pencil.tip", animated: false, category: .art),
        Entry(id: "pencil", title: "연필 스케치", detail: "연필로 그린 듯한 흑백 스케치", icon: "pencil", animated: false, category: .art),
        Entry(id: "halftone", title: "하프톤", detail: "인쇄물 같은 컬러 점무늬", icon: "circle.grid.3x3.fill", animated: false, category: .art),
        Entry(id: "pointillism", title: "점묘화", detail: "작은 점으로 그린 그림 느낌", icon: "circle.dotted", animated: false, category: .art),
        Entry(id: "woodcut", title: "판화", detail: "판화처럼 빗금과 명암을 표현", icon: "line.3.horizontal", animated: false, category: .art),
        Entry(id: "pop_art", title: "팝 아트", detail: "선명하고 단순화된 팝 아트", icon: "paintpalette.fill", animated: false, category: .art),
        Entry(id: "mirror", title: "좌우 반전", detail: "화면이 좌우로 뒤집혀요", icon: "arrow.left.and.right", animated: false, category: .mirror),
        Entry(id: "mirror_vertical", title: "상하 반전", detail: "화면이 상하로 뒤집혀요", icon: "arrow.up.and.down", animated: false, category: .mirror),
        Entry(id: "mirror_left", title: "왼쪽 대칭", detail: "왼쪽을 기준으로 대칭을 만들어요", icon: "rectangle.split.2x1", animated: false, category: .mirror),
        Entry(id: "mirror_right", title: "오른쪽 대칭", detail: "오른쪽을 기준으로 대칭을 만들어요", icon: "rectangle.split.2x1", animated: false, category: .mirror),
        Entry(id: "mirror_top", title: "위쪽 대칭", detail: "위쪽을 기준으로 대칭을 만들어요", icon: "rectangle.split.1x2", animated: false, category: .mirror),
        Entry(id: "mirror_bottom", title: "아래쪽 대칭", detail: "아래쪽을 기준으로 대칭을 만들어요", icon: "rectangle.split.1x2", animated: false, category: .mirror),
        Entry(id: "split_two", title: "2분할", detail: "동일한 영상이 나란히 두 개로", icon: "rectangle.split.2x1", animated: false, category: .mirror),
        Entry(id: "split_four", title: "4분할", detail: "동일한 영상이 네 칸으로 반복돼요", icon: "square.split.2x2", animated: false, category: .mirror),
        Entry(id: "kaleidoscope", title: "만화경", detail: "회전하는 대칭 만화경", icon: "hexagon", animated: true, category: .mirror),
        Entry(id: "triangle_tile", title: "삼각 타일", detail: "삼각형 패턴이 반복되며 돌아요", icon: "triangle", animated: true, category: .mirror),
        Entry(id: "cinema_bars", title: "시네마 와이드", detail: "상하 검은 띠로 와이드 영화 느낌", icon: "rectangle", animated: false, category: .frame),
        Entry(id: "white_border", title: "화이트 프레임", detail: "깔끔한 흰색 테두리", icon: "rectangle", animated: false, category: .frame),
        Entry(id: "black_border", title: "블랙 프레임", detail: "깔끔한 검은색 테두리", icon: "rectangle", animated: false, category: .frame),
        Entry(id: "film_frame", title: "필름 테두리", detail: "필름 구멍이 있는 빈티지 테두리", icon: "film", animated: false, category: .frame),
        Entry(id: "viewfinder", title: "뷰파인더", detail: "카메라 촬영 가이드 표시", icon: "camera.viewfinder", animated: false, category: .frame),
        Entry(id: "letterbox_pulse", title: "움직이는 레터박스", detail: "상하 검은 띠의 두께가 변해요", icon: "rectangle.split.1x2", animated: true, category: .frame),
        Entry(id: "confetti", title: "컬러 컨페티", detail: "화려한 색종이가 흩날려요", icon: "party.popper", animated: true, category: .frame),
        Entry(id: "snow_overlay", title: "눈 내리는 날", detail: "눈송이가 천천히 내려요", icon: "snowflake", animated: true, category: .frame),
        Entry(id: "rain_overlay", title: "빗줄기", detail: "화면에 빗줄기가 내려요", icon: "cloud.rain", animated: true, category: .frame),
        Entry(id: "floating_bokeh", title: "보케 파티클", detail: "빛나는 원형 입자가 떠다녀요", icon: "circle.hexagongrid.fill", animated: true, category: .frame),
        Entry(id: "sparkle_overlay", title: "반짝이는 별", detail: "작은 별빛이 화면에서 반짝여요", icon: "sparkles", animated: true, category: .frame),
    ]

    static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    static let popularIDs = ["glitch", "shake", "pulse_zoom", "vhs", "bloom", "rgb_split", "dream", "motion_blur",
                             "noise", "light_leak", "teal_orange", "impact_zoom", "kaleidoscope", "floating_bokeh", "cinema_bars"]
    static let categories = ["인기", "최근 사용", "전체"] + Category.allCases.map(\.rawValue)

    static func entries(in category: String, search: String = "", recent: [String] = []) -> [Entry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            // 검색은 카테고리와 무관하게 이름, 영문 ID, 카테고리를 모두 대상으로 합니다.
            return entries.filter {
                $0.title.localizedStandardContains(query) || $0.id.replacingOccurrences(of: "_", with: " ").localizedStandardContains(query)
                || $0.id.localizedStandardContains(query) || $0.category.rawValue.localizedStandardContains(query)
            }
        }
        if category == "최근 사용" { return EditorRecentUsage.ordered(entries, ids: recent, id: \.id) }
        if category == "인기" { return popularIDs.compactMap { byID[$0] } }
        if category == "전체" { return entries }
        return entries.filter { $0.category.rawValue == category }
    }
}

struct ClipEffect: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: String
    var start: Double = 0
    var end: Double
    var intensity: Double = 1

    func slice(_ segment: Range<Double>) -> ClipEffect? {
        let lower = max(start, segment.lowerBound), upper = min(end, segment.upperBound)
        guard upper > lower else { return nil }
        var result = self
        result.start = lower - segment.lowerBound
        result.end = upper - segment.lowerBound
        return result
    }
}
