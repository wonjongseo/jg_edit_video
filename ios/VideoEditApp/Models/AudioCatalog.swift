import Foundation
import CoreMedia
import AVFoundation

// 카탈로그 ID와 파일명은 서로 독립적이며 기존 효과음의 값은 유지합니다.
struct AudioCatalogEntry: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable { case music, effect }
    let kind: Kind
    let index: Int
    let title: String
    let category: String

    let id: String
    let fileName: String
    let bpm: Double?
    let duration: Double
    func matches(_ search: String) -> Bool {
        let fields = [title, category, kind == .music ? "음악 music BGM" : "효과음 sound sfx"]
        return search.split(whereSeparator: { $0.isWhitespace }).allSatisfy { term in
            fields.contains { $0.localizedCaseInsensitiveContains(String(term)) }
        }
    }
}

enum AudioCatalog {
    // 기존 합성 음악 전량 제거. 새 음원은 별도 승인 후 새로운 ID/파일명으로 등록합니다.
    static let music: [AudioCatalogEntry] = []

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


    static let effects: [AudioCatalogEntry] = fullSoundCategories.flatMap { category, titles in
        titles.map { ($0, category) }
    }.enumerated().map { index, value in
        let duration = index < 8 ? [0.16,0.8,0.05,0.55,0.45,0.32,0.65,0.42][index] : 0.12 + Double(index % 6) * 0.08
        return AudioCatalogEntry(kind: .effect, index: index, title: value.0, category: value.1,
                                 id: "sfx-\(value.0)", fileName: "frame_sfx_\(index).caf", bpm: nil, duration: duration)
    }
    static let all = music + effects

    // Full/Lite 모두 새 음악 등록 전까지 비어 있습니다. 효과음 번호는 재할당하지 않습니다.
    static let libraryMusic = music
    #if JG_LITE_RESOURCES
    static let libraryEffects = effects.filter { [0, 1, 2, 3, 8, 13, 18, 23, 28, 33].contains($0.index) }
    #else
    static let libraryEffects = effects
    #endif
    private static let libraryEntries = libraryMusic + libraryEffects

    private static func visibleCategories(_ categories: [(String, [String])], entries: [AudioCatalogEntry]) -> [(String, [String])] {
        categories.compactMap { category, _ in
            let titles = entries.filter { $0.category == category }.map(\.title)
            return titles.isEmpty ? nil : (category, titles)
        }
    }
    static let musicCategories: [(String, [String])] = []
    static let soundCategories = visibleCategories(fullSoundCategories, entries: libraryEffects)

    // 삭제된 음악의 즐겨찾기/최근 사용 ID만 제거합니다. 프로젝트 미디어와 효과음은 건드리지 않습니다.
    private static let retiredMusicIDs = Set((0..<50).map { "music-\($0)" })
    static func removingRetiredMusicIDs(from stored: String) -> String {
        stored.split(separator: "|").map(String.init)
            .filter { !retiredMusicIDs.contains($0) }.joined(separator: "|")
    }

    static func filtered(kind: AudioCatalogEntry.Kind?, category: String, search: String, ids: [String]? = nil) -> [AudioCatalogEntry] {
        let source = ids.map { ordered -> [AudioCatalogEntry] in
            var seen = Set<String>()
            return ordered.filter { seen.insert($0).inserted }.compactMap { id in libraryEntries.first { $0.id == id } }
        } ?? libraryEntries
        return source.filter { (kind == nil || $0.kind == kind) && (category == "전체" || $0.category == category) && $0.matches(search) }
    }
}
