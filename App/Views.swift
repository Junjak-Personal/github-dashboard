import SwiftUI
import ServiceManagement

func ago(_ date: Date) -> String {
    let m = max(0, Int(Date().timeIntervalSince(date) / 60))
    if m < 1 { return "방금" }
    if m < 60 { return "\(m)분 전" }
    if m < 1440 { return "\(m / 60)시간 전" }
    return "\(m / 1440)일 전"
}

func openGitHub(_ text: String) {
    if let url = Status.github(text) { NSWorkspace.shared.open(url) }
}

struct ContentView: View {
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow
    let inMenu: Bool

    @State private var tabs: [Kind: Int] = [:]
    @State private var query = ""
    @State private var repo = ""
    @State private var oldest = false
    @State private var onlyMine = false
    @State private var picking = false
    @State private var setting = Config.org.isEmpty
    @State private var atLogin = SMAppService.mainApp.status == .enabled

    private var tab: Int { tabs[store.kind] ?? 0 }

    var body: some View {
        VStack(spacing: 10) {
            header
            if let error = store.error {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            if setting {
                SettingsForm(done: { setting = false })
            } else if picking {
                RepoPicker(done: { picking = false; store.refresh() })
            } else {
                kinds
                counts
                tools
                list
            }
        }
        .onChange(of: store.kind) { _, _ in repo = "" }
        .padding(12)
        .frame(minWidth: 400, idealWidth: 440, minHeight: 460, idealHeight: 620)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(store.title).font(.headline).lineLimit(1)
            Spacer()
            if let at = store.at {
                Text(at, format: .dateTime.hour().minute())
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .help("마지막 갱신 시각. 5분마다 자동으로 갱신합니다")
            }
            Button {
                store.refresh()
            } label: {
                if store.busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .disabled(store.busy)
            .help("지금 갱신")
            Menu {
                if inMenu {
                    Button("큰 창으로 열기") {
                        openWindow(id: "main")
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
                Button("설정") { setting = true }
                Toggle("로그인할 때 자동 실행", isOn: $atLogin)
                Divider()
                Button("종료") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .onChange(of: atLogin) { _, on in
            do {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                store.error = "자동 실행 설정을 바꾸지 못했습니다: " + error.localizedDescription
            }
        }
    }

    private var kinds: some View {
        HStack {
            Picker("종류", selection: $store.kind) {
                ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
            Button("불러올 저장소: " + (store.watch.isEmpty ? "전체" : "\(store.watch.count)개")) { picking = true }
        }
    }

    private var counts: some View {
        HStack(spacing: 6) {
            ForEach(Array(store.kind.tabs.enumerated()), id: \.offset) { index, name in
                CountTab(name: name, count: store.count(index), on: index == tab) {
                    tabs[store.kind] = index
                    repo = ""
                }
            }
        }
    }

    private var repos: [String] {
        let all = store.kind == .action ? store.actions(tab).compactMap(\.repo) : store.items(tab).map(\.repo)
        return Set(all).sorted { $0.lowercased() < $1.lowercased() }
    }

    private var tools: some View {
        HStack(spacing: 6) {
            TextField("제목, 번호 검색", text: $query).textFieldStyle(.roundedBorder)
            Picker("저장소", selection: $repo) {
                Text("모든 저장소").tag("")
                ForEach(repos, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .frame(maxWidth: 150)
            if store.kind == .codex {
                Toggle("내 PR", isOn: $onlyMine).fixedSize()
            }
            Button {
                oldest.toggle()
            } label: {
                Image(systemName: oldest ? "arrow.up" : "arrow.down")
            }
            .help(oldest ? "오래된 순. 누르면 최근 순" : "최근 순. 누르면 오래된 순")
        }
    }

    private func hit(_ text: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        return q.isEmpty || text.localizedCaseInsensitiveContains(q)
    }

    private var shownItems: [Item] {
        let mine = store.kind == .codex && onlyMine
        let rows = store.items(tab).filter { (!mine || $0.who == Config.me) && (repo.isEmpty || $0.repo == repo) && hit("\($0.title) \($0.num) \($0.repo) \($0.who)") }
        return rows.sorted { oldest ? $0.created < $1.created : $0.updated > $1.updated }
    }

    private var shownRuns: [Run] {
        let rows = store.actions(tab).filter { (repo.isEmpty || $0.repo == repo) && hit("\($0.title ?? "") \($0.num) \($0.repo ?? "") \($0.who) \($0.flow ?? "")") }
        return rows.sorted { a, b in
            let x = a.start ?? a.updated
            let y = b.start ?? b.updated
            return oldest ? x < y : x > y
        }
    }

    private var note: String? {
        if store.kind == .issue, tab < store.issues.count, store.issues[tab].rows.count < store.issues[tab].total {
            return "이슈가 많아 최근 갱신된 \(store.issues[tab].rows.count)건만 읽었습니다. 저장소를 고르면 좁혀집니다."
        }
        if store.kind == .action {
            var text = store.watch.isEmpty ? "최근 푸시된 저장소 20개만 읽습니다." : ""
            if store.missed > 0 { text += " \(store.missed)개 저장소는 읽지 못했습니다." }
            return text.isEmpty ? nil : text
        }
        return nil
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let note {
                    Text(note).font(.caption).foregroundStyle(.secondary).padding(.bottom, 6)
                }
                if store.kind == .action {
                    ForEach(shownRuns) { RunRow(run: $0); Divider() }
                    if shownRuns.isEmpty { empty }
                } else {
                    ForEach(shownItems) { item in
                        ItemRow(item: item, pr: store.kind != .issue, codex: store.codex[item.url], detail: store.kind == .codex)
                        Divider()
                    }
                    if shownItems.isEmpty { empty }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var empty: some View {
        Text(store.busy ? "읽는 중입니다" : "조건에 맞는 항목이 없습니다")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
    }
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
    let url: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        Button { openGitHub(url) } label: {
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
        var t = [state, Tag(text: run.repo ?? ""), Tag(text: "\(run.flow ?? "") #\(run.num)")]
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

/// 불러올 저장소 고르기. 누르거나 드래그해서 여러 개를 고른다.
struct RepoPicker: View {
    @EnvironmentObject var store: Store
    let done: () -> Void

    @State private var query = ""
    @State private var before: Set<String>?
    private let height: CGFloat = 28

    private var names: [String] {
        Set(store.names).union(store.prs.map(\.repo)).union(store.watch)
            .filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
            .sorted { $0.lowercased() < $1.lowercased() }
    }

    var body: some View {
        let rows = names
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("불러올 저장소").font(.headline)
                Spacer()
                Button("완료", action: done).keyboardShortcut(.defaultAction)
            }
            Text("고른 저장소만 목록과 위젯에 나옵니다. 고른 것이 없으면 전체입니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                TextField("저장소 이름", text: $query).textFieldStyle(.roundedBorder)
                Button("전체 선택") { store.watch.formUnion(rows) }
                Button("전체 취소") { store.watch = [] }
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(rows, id: \.self) { name in
                        row(name)
                    }
                }
                .contentShape(Rectangle())
                .gesture(drag(rows))
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func row(_ name: String) -> some View {
        let on = store.watch.contains(name)
        return HStack(spacing: 8) {
            Image(systemName: on ? "checkmark.square.fill" : "square")
                .foregroundStyle(on ? Color.accentColor : Color.secondary)
            Text(name).lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: height)
        .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.accentColor.opacity(0.15) : Color.clear))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction {
            if on { store.watch.remove(name) } else { store.watch.insert(name) }
        }
    }

    private func drag(_ rows: [String]) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard !rows.isEmpty else { return }
                let from = index(value.startLocation.y, rows.count)
                let to = index(value.location.y, rows.count)
                let start = before ?? store.watch
                if before == nil { before = start }
                let span = Set(rows[min(from, to)...max(from, to)])
                let next = start.contains(rows[from]) ? start.subtracting(span) : start.union(span)
                if next != store.watch { store.watch = next }
            }
            .onEnded { _ in before = nil }
    }

    private func index(_ y: CGFloat, _ count: Int) -> Int {
        min(max(Int(y / height), 0), count - 1)
    }
}

struct SettingsForm: View {
    @EnvironmentObject var store: Store
    let done: () -> Void

    @State private var org = Config.org
    @State private var title = Config.title

    private var valid: Bool {
        org.range(of: "^[A-Za-z0-9][A-Za-z0-9-]*$", options: .regularExpression) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("GitHub 조직").font(.headline)
            TextField("예: my-company", text: $org).textFieldStyle(.roundedBorder)
            Text("이 Mac의 gh로 이 조직의 PR, 이슈, Actions를 읽습니다. 조회만 합니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("화면 제목").font(.headline)
            TextField("GH Status", text: $title).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("저장") {
                    store.configure(org: org, title: title)
                    done()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!valid)
            }
            Spacer()
        }
    }
}
