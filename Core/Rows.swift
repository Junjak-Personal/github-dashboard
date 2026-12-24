import SwiftUI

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

struct RowButton<Content: View>: View {
    @Environment(\.openURL) private var openURL
    let url: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        Button {
            if let target = github(url) { openURL(target) }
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

    private var facts: [Tag] {
        let days = max(0, Int(Date().timeIntervalSince(item.created) / 86400))
        var t = [Tag(text: "\(item.repo) #\(item.num)"), Tag(text: item.who)]
        t.append(Tag(text: days == 0 ? "24시간 안에 올림" : "\(days)일째 열림", tone: pr && days >= 7 ? .amber : nil))
        t.append(Tag(text: "갱신 " + ago(item.updated)))
        if let people = item.assignees {
            t.append(people.isEmpty ? Tag(text: "담당 없음", tone: .amber) : Tag(text: "담당 " + people.joined(separator: ", ")))
        }
        for label in item.labels { t.append(Tag(text: label, tone: .gray)) }
        return t
    }

    var body: some View {
        let states = item.states(codex)
        RowButton(url: (detail ? codex?.url : nil) ?? item.url) {
            HStack(spacing: 7) {
                if pr && !item.bot { Dot(tone: codex?.tone) }
                Text(item.title).fontWeight(.medium).lineLimit(2)
            }
            if !states.isEmpty { TagLine(tags: states) }
            TagLine(tags: facts)
            if detail, let codex, let review = codex.review { finding(codex, review) }
        }
    }

    @ViewBuilder
    private func finding(_ codex: CodexState, _ review: CodexReview) -> some View {
        if !review.verdict.isEmpty {
            Text(review.verdict).font(.caption).lineLimit(2)
        }
        ForEach(Array(review.findings.prefix(3).enumerated()), id: \.offset) { _, finding in
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Badge(tag: Tag(text: finding.severity, tone: ["심각", "높음"].contains(finding.severity) ? .red : finding.severity == "중간" ? .amber : .gray))
                Text(finding.summary).foregroundStyle(.secondary).lineLimit(2)
            }
            .font(.caption)
        }
        TagLine(tags: rest(codex, review))
    }

    private func rest(_ codex: CodexState, _ review: CodexReview) -> [Tag] {
        var t: [Tag] = []
        if review.findings.count > 3 { t.append(Tag(text: "외 \(review.findings.count - 3)건")) }
        if review.leftover > 0 { t.append(Tag(text: "앞 지적 \(review.leftover)건 남음", tone: .red)) }
        if let at = codex.at { t.append(Tag(text: "리뷰 " + ago(at))) }
        return t
    }
}

struct RunRow: View {
    let run: Run

    private var dotTone: Tone {
        if run.going {
            return run.state == "waiting" ? .amber : .gray
        }
        switch run.end ?? "" {
        case "success": return .green
        case "action_required": return .amber
        case "timed_out": return .red
        default: return run.bad ? .red : .gray
        }
    }

    private var state: Tag {
        if run.going {
            switch run.state {
            case "in_progress": return Tag(text: "실행 중", tone: .gray)
            case "waiting": return Tag(text: "승인 대기", tone: .amber)
            default: return Tag(text: "대기 중", tone: .gray)
            }
        }
        switch run.end ?? "" {
        case "success": return Tag(text: "성공")
        case "cancelled": return Tag(text: "취소됨", tone: .gray)
        case "skipped": return Tag(text: "건너뜀", tone: .gray)
        case "action_required": return Tag(text: "확인 필요", tone: .amber)
        case "timed_out": return Tag(text: "시간 초과", tone: .red)
        default: return run.bad ? Tag(text: "실패", tone: .red) : Tag(text: "끝남", tone: .gray)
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
            return [Tag(text: "실행 중", tone: .gray), Tag(text: job.name, strong: true), Tag(text: steps + (job.step ?? ""))]
        }
        if job.state != "completed" { return [Tag(text: "대기", tone: .gray), Tag(text: job.name)] }
        switch job.end ?? "" {
        case "success": return [Tag(text: "완료"), Tag(text: job.name)]
        case "failure", "timed_out": return [Tag(text: "실패", tone: .red), Tag(text: job.name)]
        case "skipped": return [Tag(text: "건너뜀", tone: .gray), Tag(text: job.name)]
        default: return [Tag(text: "끝남", tone: .gray), Tag(text: job.name)]
        }
    }

    var body: some View {
        RowButton(url: run.url) {
            HStack(spacing: 7) {
                Dot(tone: dotTone)
                Text(run.title ?? run.flow ?? "").fontWeight(.medium).lineLimit(2)
            }
            TagLine(tags: tags)
            ForEach(Array((run.jobs ?? []).enumerated()), id: \.offset) { _, job in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if job.state == "completed" && job.end == "success" {
                        Dot(tone: .green)
                    }
                    TagLine(tags: line(job))
                }
                .padding(.leading, 10)
            }
        }
    }
}
