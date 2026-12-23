import Foundation

/// 상태 표식의 색. 뜻은 어디서나 같다:
/// 초록 = 됐음, 빨강 = 막힘, 노랑 = 살펴볼 것, 파랑 = 진행 중·답글, 보라 = 수정이 올라와 다시 볼 차례
enum Tone: String, Codable {
    case green, red, amber, blue, purple, gray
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
