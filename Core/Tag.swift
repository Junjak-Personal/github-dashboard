import Foundation

/// 상태 표식의 색.
/// 점(Dot)은 초록(완료·지적 없음)·노랑(주의)·빨강(실패·차단)을 표현하고,
/// 배지(Badge)는 무채색(gray)을 기본으로 주의(amber)·실패(red) 시그널만 유채색으로 강조한다.
enum Tone: String, Codable {
    case green, red, amber, gray

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        switch try c.decode(String.self) {
        case "green": self = .green
        case "red": self = .red
        case "amber": self = .amber
        // 이전 스냅샷의 blue·purple 등은 무채색으로 호환 흡수한다
        default: self = .gray
        }
    }
}

/// 목록 한 줄 아래에 붙는 짧은 글. tone이 있으면 색 표식으로 그린다
struct Tag: Codable, Hashable {
    var text: String
    var tone: Tone?
    var strong = false

    init(text: String, tone: Tone? = nil, strong: Bool = false) {
        self.text = text
        self.tone = tone
        self.strong = strong
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        tone = try c.decodeIfPresent(Tone.self, forKey: .tone)
        strong = try c.decodeIfPresent(Bool.self, forKey: .strong) ?? false
    }
}
