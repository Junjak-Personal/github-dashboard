import Foundation

/// PR 댓글로 남는 Codex 리뷰 한 건.
///
/// 읽는 형식: `<!-- codex-review -->` 표시가 있는 댓글, `**판정**: 🔴|🟡|🟢 …` 줄,
/// `### 지적` 표(번호·심각도·위치·요약), `### 앞 지적 처리` 표(마지막 칸이 상태).
struct CodexReview: Hashable {
    enum Level: String { case red = "🔴", yellow = "🟡", green = "🟢" }

    struct Finding: Hashable {
        var severity: String
        var summary: String
    }

    var level: Level
    var verdict: String
    var findings: [Finding]
    /// 디스크 캐시에서 본문 없이 복원했을 때 심각도별 건수만 보관한다
    var severityCounts: [String: Int]? = nil
    var hasDetail: Bool = true
    /// 앞 리뷰의 지적 가운데 아직 해결로 표시되지 않은 수
    var leftover: Int
    /// 리뷰한 커밋의 앞 일곱 자리. 꼬리말 `Codex 자동 리뷰 · 8519452`에서 읽는다
    var commit: String?

    static func parse(_ body: String) -> CodexReview? {
        guard body.contains("<!-- codex-review -->") else { return nil }
        let lines = body.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let line = lines.first(where: { $0.hasPrefix("**판정**") }),
              let level = [Level.red, .yellow, .green].first(where: { line.contains($0.rawValue) }),
              let mark = line.range(of: level.rawValue) else { return nil }
        let verdict = line[mark.upperBound...].trimmingCharacters(in: .whitespaces)
        let found = rows(lines, under: "### 지적").compactMap { cells -> Finding? in
            guard cells.count >= 3 else { return nil }
            return Finding(severity: cells[1], summary: cells[cells.count - 1])
        }
        let before = rows(lines, under: "### 앞 지적 처리").filter { !($0.last ?? "").hasPrefix("해결") }
        return CodexReview(level: level, verdict: verdict, findings: found, leftover: before.count, commit: commit(lines))
    }

    private static func commit(_ lines: [String]) -> String? {
        guard let line = lines.last(where: { $0.contains("Codex 자동 리뷰 · ") }) else { return nil }
        let rest = line.components(separatedBy: "Codex 자동 리뷰 · ").last ?? ""
        let sha = String(rest.prefix { $0.isHexDigit })
        return sha.count >= 7 ? sha : nil
    }

    /// 제목 바로 아래 표에서 첫 칸이 번호인 줄만 꺼낸다
    private static func rows(_ lines: [String], under title: String) -> [[String]] {
        guard let start = lines.firstIndex(of: title) else { return [] }
        var result: [[String]] = []
        for line in lines[(start + 1)...] {
            if line.hasPrefix("#") { break }
            guard line.hasPrefix("|") else { continue }
            let cells = line.replacingOccurrences(of: "\\|", with: "\u{1}")
                .split(separator: "|", omittingEmptySubsequences: false)
                .dropFirst().dropLast()
                .map { $0.replacingOccurrences(of: "\u{1}", with: "|").trimmingCharacters(in: .whitespaces) }
            if let first = cells.first, Int(first) != nil { result.append(cells) }
        }
        return result
    }

    var findingCount: Int {
        hasDetail ? findings.count : (severityCounts?.values.reduce(0, +) ?? 0)
    }

    var severityMap: [String: Int] {
        if hasDetail {
            return Dictionary(grouping: findings, by: \.severity).mapValues(\.count)
        }
        return severityCounts ?? [:]
    }

    /// 새 지적이 없어도 앞 지적이 남아 있으면 그 수를 말한다
    var label: String {
        if findingCount > 0 { return counts }
        if leftover > 0 { return "앞 지적 \(leftover)건 남음" }
        return level == .green ? "지적 없음" : "확인 필요"
    }

    /// "높음 1 · 중간 2"
    var counts: String {
        let order = ["심각", "높음", "중간", "낮음"]
        let groups = severityMap.filter { $0.value > 0 }
        let names = groups.keys.sorted { (order.firstIndex(of: $0) ?? 9, $0) < (order.firstIndex(of: $1) ?? 9, $1) }
        return names.map { "\($0) \(groups[$0] ?? 0)" }.joined(separator: " · ")
    }
}

/// PR 하나의 Codex 처리 상태
struct CodexState: Hashable {
    enum Step: Int { case todo, waiting, clean, none }

    var review: CodexReview?
    var at: Date?
    var url: String?
    /// 마지막 리뷰 뒤에 새 커밋이 있다
    var pushed = false
    /// 마지막 리뷰 뒤에 작성자가 댓글을 남겼다
    var replied = false

    /// 마지막 리뷰에 남은 지적이 없다
    var clean: Bool {
        guard let review else { return false }
        return review.level == .green && review.findingCount == 0 && review.leftover == 0
    }

    var step: Step {
        guard review != nil else { return .none }
        if pushed { return .waiting }
        return clean ? .clean : .todo
    }
}
