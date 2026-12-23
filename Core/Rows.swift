import SwiftUI

func ago(_ date: Date) -> String {
    let m = max(0, Int(Date().timeIntervalSince(date) / 60))
    if m < 1 { return "방금" }
    if m < 60 { return "\(m)분 전" }
    if m < 1440 { return "\(m / 60)시간 전" }
    return "\(m / 1440)일 전"
}

struct CountTab: View {
    let name: String
    let count: String
    let on: Bool
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            VStack(alignment: .leading, spacing: 0) {
                Text(count).font(.title2.bold()).monospacedDigit()
                Text(name).font(.caption)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.accentColor : Color.primary.opacity(0.07)))
            .foregroundStyle(on ? Color.white : Color.primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct Tag: Hashable {
    var text: String
    var hot = false
    var strong = false
}

struct TagLine: View {
    let tags: [Tag]

    private var line: Text {
        var all = Text("")
        for (index, tag) in tags.enumerated() {
            if index > 0 { all = all + Text("  ") }
            var piece = Text(tag.text)
            if tag.hot { piece = piece.foregroundColor(.red).bold() }
            if tag.strong { piece = piece.foregroundColor(.primary).bold() }
            all = all + piece
        }
        return all
    }

    var body: some View {
        line.font(.caption).foregroundStyle(.secondary)
    }
}

struct RowButton<Content: View>: View {
    @Environment(\.openURL) private var openURL
    let url: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        Button {
            if let target = Status.github(url) { openURL(target) }
        } label: {
            VStack(alignment: .leading, spacing: 3) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ItemRow: View {
    let item: Item
    let pr: Bool
    let codex: CodexState?
    /// Codex 탭에서는 판정과 지적을 펼쳐 보이고, 누르면 리뷰 댓글을 연다
    let detail: Bool

    private var tags: [Tag] {
        let days = max(0, Int(Date().timeIntervalSince(item.created) / 86400))
        var t = [Tag(text: "\(item.repo) #\(item.num)"), Tag(text: item.who)]
        t.append(Tag(text: days == 0 ? "24시간 안에 올림" : "\(days)일째 열림", hot: pr && days >= 7))
        t.append(Tag(text: "갱신 " + ago(item.updated)))
        if item.draft { t.append(Tag(text: "초안", strong: true)) }
        if item.review == "APPROVED" { t.append(Tag(text: "승인됨", strong: true)) }
        if item.review == "CHANGES_REQUESTED" { t.append(Tag(text: "수정 요청", hot: true)) }
        switch item.ci ?? "" {
        case "FAILURE", "ERROR": t.append(Tag(text: "검사 실패", hot: true))
        case "PENDING", "EXPECTED": t.append(Tag(text: "검사 중"))
        case "SUCCESS": t.append(Tag(text: "검사 통과"))
        default: break
        }
        if let codex, let review = codex.review, !detail {
            let state = codex.pushed ? "재리뷰 대기" : review.counts.isEmpty ? "지적 없음" : review.counts
            t.append(Tag(text: "Codex " + review.level.rawValue + " " + state, strong: codex.step == .todo))
        }
        if item.conflict { t.append(Tag(text: "충돌", hot: true)) }
        if let people = item.assignees {
            t.append(people.isEmpty ? Tag(text: "담당 없음", strong: true) : Tag(text: "담당 " + people.joined(separator: ", ")))
        }
        for label in item.labels { t.append(Tag(text: label, strong: true)) }
        return t
    }

    private func summary(_ codex: CodexState, _ review: CodexReview) -> [Tag] {
        var t = [Tag(text: review.level.rawValue + " " + (review.counts.isEmpty ? "지적 없음" : review.counts), strong: true)]
        if review.leftover > 0 { t.append(Tag(text: "앞 지적 \(review.leftover)건 남음", hot: true)) }
        if let at = codex.at { t.append(Tag(text: "리뷰 " + ago(at))) }
        if codex.pushed { t.append(Tag(text: "이후 새 커밋")) }
        if codex.replied { t.append(Tag(text: "이후 작성자 답글")) }
        return t
    }

    var body: some View {
        RowButton(url: (detail ? codex?.url : nil) ?? item.url) {
            Text(item.title).fontWeight(.medium).lineLimit(2)
            TagLine(tags: tags)
            if detail, let codex, let review = codex.review {
                TagLine(tags: summary(codex, review))
                Text(review.verdict).font(.caption).lineLimit(2)
                ForEach(Array(review.findings.prefix(3).enumerated()), id: \.offset) { _, finding in
                    TagLine(tags: [Tag(text: finding.severity, hot: ["심각", "높음"].contains(finding.severity)), Tag(text: finding.summary)])
                        .lineLimit(2)
                        .padding(.leading, 10)
                }
                if review.findings.count > 3 {
                    Text("외 \(review.findings.count - 3)건").font(.caption).foregroundStyle(.secondary).padding(.leading, 10)
                }
            }
        }
    }
}

struct RunRow: View {
    let run: Run

    private var state: Tag {
        if run.going {
            switch run.state {
            case "in_progress": return Tag(text: "실행 중", strong: true)
            case "waiting": return Tag(text: "승인 대기", strong: true)
            default: return Tag(text: "대기 중", strong: true)
            }
        }
        switch run.end ?? "" {
        case "success": return Tag(text: "성공")
        case "cancelled": return Tag(text: "취소됨")
        case "skipped": return Tag(text: "건너뜀")
        case "action_required": return Tag(text: "확인 필요", strong: true)
        case "timed_out": return Tag(text: "시간 초과", hot: true)
        default: return run.bad ? Tag(text: "실패", hot: true) : Tag(text: "끝남")
        }
    }

    private var tags: [Tag] {
        var t = [state, Tag(text: run.repo), Tag(text: "\(run.flow ?? "") #\(run.num)")]
        if let branch = run.branch { t.append(Tag(text: branch)) }
        t.append(Tag(text: run.who))
        if let start = run.start {
            t.append(Tag(text: ago(start) + " 시작"))
            if !run.going {
                let s = max(0, Int(run.updated.timeIntervalSince(start)))
                t.append(Tag(text: s < 60 ? "\(s)초 걸림" : "\(s / 60)분 \(s % 60)초 걸림"))
            }
        }
        return t
    }

    private func line(_ job: Job) -> [Tag] {
        if job.state == "in_progress" {
            let steps = job.of > 0 ? "\(job.done)/\(job.of) " : ""
            return [Tag(text: "실행 중", strong: true), Tag(text: job.name, strong: true), Tag(text: steps + (job.step ?? ""))]
        }
        if job.state != "completed" { return [Tag(text: "대기"), Tag(text: job.name)] }
        switch job.end ?? "" {
        case "success": return [Tag(text: "완료"), Tag(text: job.name)]
        case "failure", "timed_out": return [Tag(text: "실패", hot: true), Tag(text: job.name)]
        case "skipped": return [Tag(text: "건너뜀"), Tag(text: job.name)]
        default: return [Tag(text: "끝남"), Tag(text: job.name)]
        }
    }

    var body: some View {
        RowButton(url: run.url) {
            Text(run.title ?? run.flow ?? "").fontWeight(.medium).lineLimit(2)
            TagLine(tags: tags)
            ForEach(Array((run.jobs ?? []).enumerated()), id: \.offset) { _, job in
                TagLine(tags: line(job)).padding(.leading, 10)
            }
        }
    }
}
