import Foundation

func ago(_ date: Date) -> String {
    let m = max(0, Int(Date().timeIntervalSince(date) / 60))
    if m < 1 { return "방금" }
    if m < 60 { return "\(m)분 전" }
    if m < 1440 { return "\(m / 60)시간 전" }
    return "\(m / 1440)일 전"
}

extension CodexState {
    var tone: Tone? {
        switch review?.level {
        case .red: return .red
        case .yellow: return .amber
        case .green: return .green
        case nil: return nil
        }
    }

    /// 최근 판정과, 그 뒤에 한 일(댓글·수정)
    var tags: [Tag] {
        guard let review else { return [] }
        var t = [Tag(text: "Codex " + (review.counts.isEmpty ? "지적 없음" : review.counts), tone: tone)]
        if replied { t.append(Tag(text: "댓글 달림", tone: .blue)) }
        if pushed { t.append(Tag(text: "수정 올림, 재리뷰 대기", tone: .purple)) }
        if !replied && !pushed && step == .todo { t.append(Tag(text: "대응 전", tone: .red)) }
        return t
    }
}

extension Item {
    /// 색이 붙는 상태. 위젯과 앱이 같이 쓴다
    func states(_ codex: CodexState?) -> [Tag] {
        var t: [Tag] = codex?.tags ?? []
        switch ci ?? "" {
        case "FAILURE", "ERROR": t.append(Tag(text: "검사 실패", tone: .red))
        case "PENDING", "EXPECTED": t.append(Tag(text: "검사 중", tone: .blue))
        case "SUCCESS": t.append(Tag(text: "검사 통과", tone: .green))
        default: break
        }
        if review == "APPROVED" { t.append(Tag(text: "승인됨", tone: .green)) }
        if review == "CHANGES_REQUESTED" { t.append(Tag(text: "수정 요청", tone: .red)) }
        if conflict { t.append(Tag(text: "충돌", tone: .red)) }
        if draft { t.append(Tag(text: "초안", tone: .gray)) }
        return t
    }
}
