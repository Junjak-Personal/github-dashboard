import Foundation

/// PR 댓글로 남는 AI 리뷰(Codex · Claude · 일반) 한 건.
///
/// 읽는 형식:
/// - `<!-- codex-review -->`, `<!-- codex-diff-review -->`, `<!-- claude-review -->`, `<!-- claude-diff-review -->`, `<!-- ai-review -->` (속성 변형 포함)
/// - 기다림 마커: `<!-- *-review-waiting -->`
/// - 표준 판정 줄: `**판정**: 🔴|🟡|🟢 …`, `### 지적` 표(번호·심각도·위치·요약), `### 앞 지적 처리` 표(마지막 칸이 상태)
/// - 유연 파싱(`strictFormat == false`): 표준 표가 없는 개인 댓글에서도 `**Verdict**`/`판정:` 또는 `🔴`/`🟡`/`🟢`를 추출한다
struct CodexReview: Hashable {
    enum Level: String { case red = "🔴", yellow = "🟡", green = "🟢" }
    enum Engine: String, Codable, Hashable { case codex, claude, ai }
    enum Scope: String, Codable, Hashable { case full, diff }

    enum ParsedComment: Hashable {
        case review(CodexReview)
        case waiting(CodexState.Waiting)
        case notice(CodexState.Notice)
        case none
    }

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
    /// 리뷰한 커밋의 앞 일곱 자리 이상 SHA
    var commit: String?
    var engine: Engine = .codex
    var fallback: Bool = false
    var scope: Scope = .full

    var engineLabel: String {
        switch engine {
        case .claude: return fallback ? "Claude(폴백)" : "Claude"
        case .ai: return "AI"
        case .codex: return "Codex"
        }
    }

    private static let waitingRegex = try! NSRegularExpression(
        pattern: #"<!--\s*(codex|claude|ai)(?:-(diff))?-review-waiting(?:\b[^>]*)?\s*-->"#,
        options: [.caseInsensitive]
    )
    private static let reviewRegex = try! NSRegularExpression(
        pattern: #"<!--\s*(codex|claude|ai)(?:-(diff))?-review(?!-waiting)(?:[\s:][^>]*)?\s*-->"#,
        options: [.caseInsensitive]
    )
    private static let claudeTitleRegex = try! NSRegularExpression(
        pattern: #"^##\s+.*claude"#,
        options: [.caseInsensitive, .anchorsMatchLines]
    )
    private static let claudeFooterRegex = try! NSRegularExpression(
        pattern: #"·\s*Claude\b"#,
        options: [.caseInsensitive]
    )
    private static let codexMentionRegex = try! NSRegularExpression(
        pattern: #"\bCodex\b"#,
        options: [.caseInsensitive]
    )
    private static let fallbackRegex = try! NSRegularExpression(
        pattern: #"한도에\s*걸려|대신함|대체함|폴백|\bfallback\b"#,
        options: [.caseInsensitive]
    )
    private static let primaryShaRegex = try! NSRegularExpression(
        pattern: #"(?:Codex|Claude|AI)\s+(?:자동\s*리뷰|추가\s*커밋\s*리뷰|리뷰)\s*·\s*([0-9a-f]{7,40})"#,
        options: [.caseInsensitive]
    )
    private static let secondaryShaRegex = try! NSRegularExpression(
        pattern: #"(?:Codex|Claude|AI)[^\n]*?·\s*([0-9a-f]{7,40})\b"#,
        options: [.caseInsensitive]
    )
    private static let metaShaRegex = try! NSRegularExpression(
        pattern: #"commit[=:]\s*([0-9a-f]{7,40})"#,
        options: [.caseInsensitive]
    )
    private static let looseVerdictRegex = try! NSRegularExpression(
        pattern: #"^(?:\*\*(?:verdict|판정)\*\*|판정\s*:|##\s*판정\b)\s*:?\s*(.*)$"#,
        options: [.caseInsensitive]
    )
    private static let levelEmojiRegex = try! NSRegularExpression(pattern: #"(🔴|🟡|🟢)\s*(.*)$"#)

    private static func firstMatch(_ regex: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    }

    private static func matches(_ regex: NSRegularExpression, in text: String) -> Bool {
        firstMatch(regex, in: text) != nil
    }

    private static func group(_ match: NSTextCheckingResult, at index: Int, in text: String) -> String? {
        let range = match.range(at: index)
        guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return nil }
        return String(text[swiftRange])
    }

    private static func lastCapture(_ regex: NSRegularExpression, in text: String) -> String? {
        let all = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard let last = all.last else { return nil }
        return group(last, at: 1, in: text)?.lowercased()
    }

    private static func detectMeta(
        markerEngine: String,
        markerDiff: Bool,
        body: String,
        lines: [String]
    ) -> (engine: Engine, fallback: Bool, scope: Scope) {
        let rawMarker = markerEngine.lowercased()
        let footerLines = lines.filter { $0.range(of: "<sub", options: .caseInsensitive) != nil }
        let footerText = footerLines.joined(separator: "\n")

        let engine: Engine
        if rawMarker == "claude" {
            engine = .claude
        } else if matches(claudeTitleRegex, in: body) || matches(claudeFooterRegex, in: footerText) {
            engine = .claude
        } else if rawMarker == "ai" {
            let headLines = lines.prefix(5).joined(separator: "\n")
            engine = matches(codexMentionRegex, in: headLines + "\n" + footerText) ? .codex : .ai
        } else {
            engine = .codex
        }

        let fallback = engine == .claude && (rawMarker == "codex" || matches(fallbackRegex, in: body))
        let isDiff = markerDiff || body.contains("추가 커밋 리뷰")
        return (engine, fallback, isDiff ? .diff : .full)
    }

    private static func classifyNotice(_ body: String) -> CodexState.NoticeKind? {
        let lower = body.lowercased()
        if lower.contains("한도") || lower.contains("quota") || lower.contains("rate limit") || lower.contains("usage limit") {
            return .limit
        }
        if lower.contains("시간 초과") || lower.contains("타임아웃") || lower.contains("timed out") || lower.contains("timeout") {
            return .timeout
        }
        if lower.contains("같은 커밋") || lower.contains("이미 리뷰") || lower.contains("same commit") || lower.contains("already reviewed") {
            return .same
        }
        if lower.contains("변경 사항이 없") || lower.contains("변경 없") || lower.contains("리뷰할 변경") || lower.contains("no changes") || lower.contains("nothing to review") {
            return CodexState.NoticeKind.none
        }
        if lower.contains("크기 초과") || lower.contains("너무 크") || lower.contains("too large") || lower.contains("exceeds size") {
            return .large
        }
        if lower.contains("실패") || lower.contains("오류") || lower.contains("에러") || lower.contains("failed") || lower.contains("error") {
            return .failed
        }
        return nil
    }

    static func parse(_ body: String, strictFormat: Bool = false) -> CodexReview? {
        guard case .review(let review) = parseComment(body, strictFormat: strictFormat) else { return nil }
        return review
    }

    static func parseComment(
        _ body: String,
        at: Date? = nil,
        url: String? = nil,
        strictFormat: Bool = false
    ) -> ParsedComment {
        let lines = body.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }

        if let waitMatch = firstMatch(waitingRegex, in: body),
           let markerEngine = group(waitMatch, at: 1, in: body) {
            let markerDiff = group(waitMatch, at: 2, in: body) != nil
            let meta = detectMeta(markerEngine: markerEngine, markerDiff: markerDiff, body: body, lines: lines)
            return .waiting(CodexState.Waiting(engine: meta.engine, scope: meta.scope, at: at, url: url))
        }

        guard let reviewMatch = firstMatch(reviewRegex, in: body),
              let markerEngine = group(reviewMatch, at: 1, in: body) else {
            return .none
        }
        let markerDiff = group(reviewMatch, at: 2, in: body) != nil
        let meta = detectMeta(markerEngine: markerEngine, markerDiff: markerDiff, body: body, lines: lines)

        if let line = lines.first(where: { $0.hasPrefix("**판정**") }),
           let level = [Level.red, .yellow, .green].first(where: { line.contains($0.rawValue) }),
           let mark = line.range(of: level.rawValue) {
            let verdict = line[mark.upperBound...].trimmingCharacters(in: .whitespaces)
            let found = rows(lines, under: "### 지적").compactMap { cells -> Finding? in
                guard cells.count >= 3 else { return nil }
                return Finding(severity: cells[1], summary: cells[cells.count - 1])
            }
            let before = rows(lines, under: "### 앞 지적 처리").filter { !($0.last ?? "").hasPrefix("해결") }
            return .review(CodexReview(
                level: level,
                verdict: verdict,
                findings: found,
                leftover: before.count,
                commit: commit(lines, body: body),
                engine: meta.engine,
                fallback: meta.fallback,
                scope: meta.scope
            ))
        }

        if let kind = classifyNotice(body) {
            let summary = lines.first {
                !$0.isEmpty && !$0.hasPrefix("<!--") && !$0.hasPrefix("#") && !$0.hasPrefix("<sub")
            }
            return .notice(CodexState.Notice(
                kind: kind,
                engine: meta.engine,
                scope: meta.scope,
                at: at,
                url: url,
                text: summary.map { String($0.prefix(120)) }
            ))
        }

        if !strictFormat {
            if let loose = parseLoose(lines: lines, body: body, meta: meta) {
                return .review(loose)
            }
        }

        return .none
    }

    private static func parseLoose(
        lines: [String],
        body: String,
        meta: (engine: Engine, fallback: Bool, scope: Scope)
    ) -> CodexReview? {
        for line in lines {
            guard let m = firstMatch(looseVerdictRegex, in: line) else { continue }
            let rest = group(m, at: 1, in: line) ?? ""
            if let level = [Level.red, .yellow, .green].first(where: { rest.contains($0.rawValue) }),
               let mark = rest.range(of: level.rawValue) {
                let verdict = rest[mark.upperBound...].trimmingCharacters(in: .whitespaces)
                return CodexReview(
                    level: level,
                    verdict: verdict,
                    findings: [],
                    leftover: 0,
                    commit: commit(lines, body: body),
                    engine: meta.engine,
                    fallback: meta.fallback,
                    scope: meta.scope
                )
            }
            let lower = rest.lowercased()
            let inferred: Level
            if lower.contains("lgtm") || lower.contains("approve") || lower.contains("지적 없음") || lower.contains("이상 없음") {
                inferred = .green
            } else if lower.contains("request changes") || lower.contains("block") || lower.contains("머지 금지") || lower.contains("수정 필요") {
                inferred = .red
            } else {
                inferred = .yellow
            }
            return CodexReview(
                level: inferred,
                verdict: rest.trimmingCharacters(in: .whitespaces),
                findings: [],
                leftover: 0,
                commit: commit(lines, body: body),
                engine: meta.engine,
                fallback: meta.fallback,
                scope: meta.scope
            )
        }

        if let emojiMatch = firstMatch(levelEmojiRegex, in: body),
           let rawLevel = group(emojiMatch, at: 1, in: body),
           let level = Level(rawValue: rawLevel) {
            let verdict = (group(emojiMatch, at: 2, in: body) ?? "").trimmingCharacters(in: .whitespaces)
            return CodexReview(
                level: level,
                verdict: verdict,
                findings: [],
                leftover: 0,
                commit: commit(lines, body: body),
                engine: meta.engine,
                fallback: meta.fallback,
                scope: meta.scope
            )
        }
        return nil
    }

    private static func commit(_ lines: [String], body: String) -> String? {
        let subText = lines.filter { $0.range(of: "<sub", options: .caseInsensitive) != nil }.joined(separator: "\n")
        let searchTarget = subText.isEmpty ? body : subText
        if let sha = lastCapture(primaryShaRegex, in: searchTarget) ?? lastCapture(primaryShaRegex, in: body) {
            return sha
        }
        if !subText.isEmpty, let sha = lastCapture(secondaryShaRegex, in: subText) {
            return sha
        }
        return lastCapture(metaShaRegex, in: body)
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

/// PR 하나의 AI 리뷰 처리 상태
struct CodexState: Hashable {
    enum Step: Int { case todo, waiting, clean, none }

    enum NoticeKind: String, Codable, Hashable {
        case limit, timeout, failed, same, none, large
    }

    struct Waiting: Codable, Hashable {
        var engine: CodexReview.Engine
        var scope: CodexReview.Scope
        var at: Date?
        var url: String?

        var label: String {
            let eng = engine == .claude ? "Claude" : engine == .ai ? "AI" : "Codex"
            return scope == .diff ? "\(eng) diff 리뷰 대기 중" : "\(eng) 리뷰 대기 중"
        }
    }

    struct Notice: Codable, Hashable {
        var kind: NoticeKind
        var engine: CodexReview.Engine
        var scope: CodexReview.Scope
        var at: Date?
        var url: String?
        var text: String?

        var label: String {
            let eng = engine == .claude ? "Claude" : engine == .ai ? "AI" : "Codex"
            switch kind {
            case .limit: return "\(eng) 한도 초과"
            case .timeout: return "\(eng) 시간 초과"
            case .failed: return "\(eng) 리뷰 실패"
            case .same: return "같은 커밋으로 건너뜀"
            case .none: return "변경 없음으로 건너뜀"
            case .large: return "변경 크기 초과로 건너뜀"
            }
        }

        var tone: Tone {
            switch kind {
            case .limit, .large: return .amber
            case .timeout, .failed: return .red
            case .same, .none: return .gray
            }
        }
    }

    var review: CodexReview?
    var at: Date?
    var url: String?
    /// 마지막 리뷰 뒤에 새 커밋이 있다
    var pushed = false
    /// 마지막 리뷰 뒤에 작성자가 댓글을 남겼다
    var replied = false
    /// 최신 댓글이 기다림 마커(`*-review-waiting`)일 때
    var waiting: Waiting? = nil
    /// 최신 댓글이 판정 없는 한도/시간초과/실패/건너뜀 안내일 때 (이전 유효 판정은 유지)
    var notice: Notice? = nil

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
