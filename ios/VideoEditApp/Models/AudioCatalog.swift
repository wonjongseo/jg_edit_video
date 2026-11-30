import Foundation
import CoreMedia
import AVFoundation

// 음원 이름과 생성 번호를 한 곳에서 관리하여 기존 파일명 및 즐겨찾기 ID를 유지합니다.
struct AudioCatalogEntry: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable { case music, effect }
    let kind: Kind
    let index: Int
    let title: String
    let category: String

    var id: String { kind == .music ? "music-\(index)" : "sfx-\(title)" }
    var fileName: String { kind == .music ? "frame_bgm_v2_\(index).caf" : "frame_sfx_\(index).caf" }
    var bpm: Double? {
        guard kind == .music else { return nil }
        return [90.0, 104, 120, 76, 110, 128, 96, 84, 116, 100, 140, 72][index % 12] + Double(index / 12) * 2
    }
    var duration: Double {
        if let bpm { return 32 * 60 / bpm }
        return index < 8 ? [0.16,0.8,0.05,0.55,0.45,0.32,0.65,0.42][index] : 0.12 + Double(index % 6) * 0.08
    }
    func matches(_ search: String) -> Bool {
        let fields = [title, category, kind == .music ? "음악 music BGM" : "효과음 sound sfx"]
        return search.split(whereSeparator: { $0.isWhitespace }).allSatisfy { term in
            fields.contains { $0.localizedCaseInsensitiveContains(String(term)) }
        }
    }
}

enum AudioCatalog {
    private static let fullMusicCategories: [(String, [String])] =
        [("밝은", ["햇살 산책", "가벼운 발걸음", "반짝이는 하루", "맑은 아침", "행복한 순간"]),
         ("편안한", ["작은 카페", "느린 구름", "고요한 밤", "따뜻한 오후", "포근한 휴식"]),
         ("활기찬", ["오늘의 순간", "도시의 오후", "신나는 여행", "달려가는 길", "에너지 업"]),
         ("감성적인", ["우리의 기록", "별빛 아래", "그날의 기억", "저녁 노을", "마음의 편지"]),
         ("여행", ["새로운 길", "바다로", "기차 창밖", "낯선 거리", "여행의 시작"]),
         ("브이로그", ["일상의 한 장면", "주말 기록", "나의 하루", "소소한 이야기", "오늘의 장면"]),
         ("로맨틱", ["두 사람", "설레는 오후", "첫 만남", "너와 함께", "사랑의 순간"]),
         ("집중", ["차분한 생각", "작은 작업실", "깊은 몰입", "새벽 공부", "고요한 책상"]),
         ("신나는", ["댄스 타임", "반짝이는 밤", "즐거운 축제", "리듬을 따라", "기분 좋은 출발"]),
         ("몽환적인", ["꿈의 조각", "달빛 여행", "푸른 새벽", "별들의 춤", "구름 너머"])]

    private static let fullSoundCategories: [(String, [String])] =
        [("기본", ["팝","차임","클릭","스윕","띵","통통","알림","카운트"]),
         ("클릭", ["버튼 톡", "메뉴 선택", "토글 켜기", "토글 끄기", "확인 클릭"]),
         ("종소리", ["맑은 종", "작은 종", "유리 종", "반짝 차임", "두 번 울림"]),
         ("전환", ["빠른 이동", "부드러운 이동", "상승 바람", "하강 바람", "짧은 스침"]),
         ("팝", ["통통 공", "가벼운 팝", "거품 팝", "높은 팝", "낮은 팝"]),
         ("알림", ["새 알림", "메시지", "주의 알림", "도착 알림", "완료 알림"]),
         ("게임", ["게임 시작", "점수 획득", "성공", "실패", "레벨 상승"]),
         ("긴장", ["심장 박동", "긴장 신호", "낮은 울림", "미스터리", "서스펜스"]),
         ("축하", ["밝은 축하", "축포", "기쁨", "반짝임", "환호 신호"]),
         ("카운트", ["카운트 하나", "카운트 둘", "카운트 셋", "준비", "출발"]),
         ("전자음", ["로봇 신호", "디지털 펄스", "전자음", "레이저", "우주 신호"])]


    private static func entries(_ categories: [(String, [String])], kind: AudioCatalogEntry.Kind) -> [AudioCatalogEntry] {
        categories.flatMap { category, titles in titles.map { ($0, category) } }.enumerated().map { index, value in
            AudioCatalogEntry(kind: kind, index: index, title: value.0, category: value.1)
        }
    }
    static let music = entries(fullMusicCategories, kind: .music)
    static let effects = entries(fullSoundCategories, kind: .effect)
    static let all = music + effects

    // 합성 음원의 원본 번호를 재할당하지 않습니다. Lite에서는 탐색 목록만 줄입니다.
    #if JG_LITE_RESOURCES
    static let libraryMusic = music.filter { [0, 5, 10, 15, 20].contains($0.index) }
    static let libraryEffects = effects.filter { [0, 1, 2, 3, 8, 13, 18, 23, 28, 33].contains($0.index) }
    #else
    static let libraryMusic = music
    static let libraryEffects = effects
    #endif
    private static let libraryEntries = libraryMusic + libraryEffects

    private static func visibleCategories(_ categories: [(String, [String])], entries: [AudioCatalogEntry]) -> [(String, [String])] {
        categories.compactMap { category, _ in
            let titles = entries.filter { $0.category == category }.map(\.title)
            return titles.isEmpty ? nil : (category, titles)
        }
    }
    static let musicCategories = visibleCategories(fullMusicCategories, entries: libraryMusic)
    static let soundCategories = visibleCategories(fullSoundCategories, entries: libraryEffects)

    static func filtered(kind: AudioCatalogEntry.Kind?, category: String, search: String, ids: [String]? = nil) -> [AudioCatalogEntry] {
        let source = ids.map { ordered -> [AudioCatalogEntry] in
            var seen = Set<String>()
            return ordered.filter { seen.insert($0).inserted }.compactMap { id in libraryEntries.first { $0.id == id } }
        } ?? libraryEntries
        return source.filter { (kind == nil || $0.kind == kind) && (category == "전체" || $0.category == category) && $0.matches(search) }
    }
}
