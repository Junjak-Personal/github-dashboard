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

    /// 최근 판정과, 그 뒤에 한 일(댓글·수정). 지적 없음(ok)은 초록 점으로만 표현하고 배지는 숨긴다
    var tags: [Tag] { tags(compact: false) }

    func tags(compact: Bool, now: Date = Date()) -> [Tag] {
        var t: [Tag] = []
        if let waiting = activeWaiting(now: now) {
            t.append(Tag(text: waiting.label, tone: .gray))
        }
        if let notice, notice.kind != .same && notice.kind != .none {
            t.append(Tag(text: notice.label, tone: notice.tone))
        }
        guard let review else { return t }
        if !clean {
            t.append(Tag(text: review.engineLabel + " " + review.label, tone: review.level == .red ? .red : .amber))
        }
        if replied { t.append(Tag(text: "댓글 달림", tone: .gray)) }
        else if !clean { t.append(Tag(text: "댓글 없음", tone: .gray)) }
        if pushed { t.append(Tag(text: compact ? "재리뷰 대기" : "수정 올림, 재리뷰 대기", tone: .gray)) }
        return t
    }
}

extension Item {
    /// 시그널 중심 상태 배지. 검사 통과·Codex 지적 없음은 초록 점으로만 두고 숨긴다
    func states(_ codex: CodexState?, compact: Bool = false, now: Date = Date()) -> [Tag] {
        var t: [Tag] = codex?.tags(compact: compact, now: now) ?? []
        switch ci ?? "" {
        case "FAILURE", "ERROR": t.append(Tag(text: "검사 실패", tone: .red))
        case "PENDING", "EXPECTED": t.append(Tag(text: "검사 중", tone: .gray))
        default: break
        }
        if review == "APPROVED" { t.append(Tag(text: "승인됨", tone: .gray)) }
        if review == "CHANGES_REQUESTED" { t.append(Tag(text: "수정 요청", tone: .red)) }
        if conflict { t.append(Tag(text: "충돌", tone: .red)) }
        if draft { t.append(Tag(text: "초안", tone: .gray)) }
        return t
    }
}
