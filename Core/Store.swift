import Combine
import Foundation
#if os(macOS)
import WidgetKit
#endif

enum Kind: String, CaseIterable, Identifiable {
    case pr = "PR"
    case issue = "이슈"
    case action = "Actions"
    case codex = "Codex"
    var id: String { rawValue }
    var tabs: [String] {
        switch self {
        case .pr: return ["리뷰 요청", "내 PR", "팀 전체", "봇"]
        case .issue: return ["내 담당", "내가 작성", "전체"]
        case .action: return ["진행 중", "실패", "내가 실행", "전체"]
        case .codex: return ["처리 필요", "재리뷰 대기", "지적 없음", "리뷰 전"]
        }
    }
}

@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    @Published var prs: [Item] = []
    @Published var issues: [IssueList] = []
    @Published var runs: [Run] = []
    @Published var names: [String] = []
    @Published var codex: [String: CodexState] = [:]
    @Published var at: Date?
    @Published var busy = false
    @Published var error: String?
    @Published var missed = 0
    @Published var title = Config.title

    @Published var kind: Kind = .pr { didSet { if kind == .issue && issuesStale { refresh() } } }
    /// 불러올 저장소. 비면 전체
    @Published var watch: Set<String> {
        didSet {
            UserDefaults.standard.set(watch.sorted(), forKey: "watch")
            publish()
        }
    }

    /// 댓글을 마지막으로 읽은 때의 PR 갱신 시각. 그 뒤 바뀐 PR만 다시 읽는다
    private var codexRead: [String: Date] = [:]
    private var issuesAt: Date?
    private var issuesFor: Set<String> = []
    private var again = false
    private var timers: [Timer] = []

    init() {
        watch = Set(UserDefaults.standard.stringArray(forKey: "watch") ?? [])
        names = UserDefaults.standard.stringArray(forKey: "names") ?? []
        let full = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        let quick = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refreshGoing() }
        }
        timers = [full, quick]
        for timer in timers { RunLoop.main.add(timer, forMode: .common) }
        refresh()
    }

    private var issuesStale: Bool {
        guard let issuesAt else { return true }
        return issuesFor != watch || Date().timeIntervalSince(issuesAt) > 300
    }

    func watched(_ repo: String) -> Bool {
        watch.isEmpty || watch.contains(repo)
    }

    /// 설정을 바꾸면 이전 조직의 목록을 지우고 새로 읽는다
    func configure(org: String, title: String) {
        let changed = org != Config.org
        Config.org = org
        Config.title = title
        self.title = Config.title
        if changed {
            prs = []
            issues = []
            runs = []
            names = []
            issuesAt = nil
            codex = [:]
            codexRead = [:]
            watch = []
        }
        refresh()
    }

    func refresh() {
        guard !Config.org.isEmpty else { return }
        if busy { again = true; return }
        busy = true
        Task {
            do {
                try await load()
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
            publish()
            if again { again = false; refresh() }
        }
    }

    private func load() async throws {
        Config.me = try await GitHub.viewer()
        let found = try await GitHub.repositories()
        guard !found.isEmpty else {
            throw Failure(text: "\(Config.me) 계정으로는 \(Config.org) 조직의 저장소가 보이지 않습니다. \(Transport.wrongOrg)")
        }
        if found != names {
            names = found
            UserDefaults.standard.set(found, forKey: "names")
        }
        prs = try await GitHub.pullRequests()
        at = Date()
        publish()
        // Actions는 저장소마다 따로 물어야 해서, 고른 저장소가 없으면 최근 푸시된 20개만 읽는다
        let repos = watch.isEmpty ? Array(names.prefix(20)) : watch.sorted()
        let result = await readRuns(repos)
        runs = result.rows
        missed = result.missed
        if kind == .issue {
            let scope = watch
            let list = scope.sorted()
            async let assigned = GitHub.issues(who: "assignee:" + Config.me, repos: list)
            async let wrote = GitHub.issues(who: "author:" + Config.me, repos: list)
            async let all = GitHub.issues(who: "", repos: list)
            issues = try await [assigned, wrote, all]
            issuesFor = scope
            issuesAt = Date()
        }
        // 댓글이 길어 가장 늦으므로 마지막에 읽는다
        try await loadCodex()
    }

    /// 화면으로 돌아왔을 때 오래됐으면 다시 읽는다
    func refreshIfOld() {
        if Date().timeIntervalSince(at ?? .distantPast) > 60 { refresh() }
    }

    private func loadCodex() async throws {
        let open = Set(prs.map(\.url))
        codex = codex.filter { open.contains($0.key) }
        codexRead = codexRead.filter { open.contains($0.key) }
        let changed = prs.filter { !$0.bot && codexRead[$0.url] != $0.updated }
        for start in stride(from: 0, to: changed.count, by: 10) {
            let part = Array(changed[start..<min(start + 10, changed.count)])
            let found = try await GitHub.codex(part)
            codex.merge(found) { $1 }
            for item in part where found[item.url] != nil { codexRead[item.url] = item.updated }
        }
    }

    private func readRuns(_ repos: [String]) async -> (rows: [Run], missed: Int) {
        var rows: [Run] = []
        var missed = 0
        for start in stride(from: 0, to: repos.count, by: 5) {
            let part = Array(repos[start..<min(start + 5, repos.count)])
            await withTaskGroup(of: [Run]?.self) { group in
                for repo in part { group.addTask { await GitHub.runs(repo) } }
                for await found in group {
                    if let found { rows += found } else { missed += 1 }
                }
            }
        }
        // 돌고 있는 실행은 작업과 단계까지 읽는다
        let going = rows.filter(\.going).prefix(8)
        await withTaskGroup(of: (Int, [Job]?).self) { group in
            for run in going { group.addTask { (run.id, await GitHub.jobs(run)) } }
            for await (id, jobs) in group {
                if let index = rows.firstIndex(where: { $0.id == id }) { rows[index].jobs = jobs }
            }
        }
        return (rows, missed)
    }

    /// 돌고 있는 저장소만 1분마다 다시 읽는다
    private func refreshGoing() async {
        guard !busy else { return }
        let repos = Set(runs.filter { $0.going && watched($0.repo) }.map(\.repo))
        guard !repos.isEmpty else { return }
        let result = await readRuns(repos.sorted())
        guard !busy else { return }
        let got = Set(result.rows.map(\.repo))
        runs = runs.filter { !got.contains($0.repo) } + result.rows
        publish()
    }

    // MARK: 화면에 보일 목록

    func items(_ tab: Int) -> [Item] {
        switch kind {
        case .pr:
            return prs.filter { p in
                guard watched(p.repo) else { return false }
                switch tab {
                case 0: return p.asked
                case 1: return p.who == Config.me
                case 2: return !p.bot
                default: return p.bot
                }
            }
        case .issue:
            guard tab < issues.count else { return [] }
            return issues[tab].rows.filter { watched($0.repo) }
        case .action:
            return []
        case .codex:
            return prs.filter { !$0.bot && watched($0.repo) && codex[$0.url]?.step.rawValue == tab }
        }
    }

    func actions(_ tab: Int) -> [Run] {
        runs.filter { r in
            guard watched(r.repo) else { return false }
            switch tab {
            case 0: return r.going
            case 1: return r.bad && r.last
            case 2: return r.who == Config.me
            default: return true
            }
        }
    }

    func count(_ tab: Int) -> String {
        switch kind {
        case .pr, .codex: return String(items(tab).count)
        case .action: return String(actions(tab).count)
        case .issue:
            guard tab < issues.count else { return "-" }
            if issuesFor == watch { return issues[tab].total.formatted() }
            return String(items(tab).count) + "+"
        }
    }

    var reviewCount: Int { prs.filter { $0.asked && watched($0.repo) }.count }

    /// 위젯에 보일 요약을 쓰고, 숫자나 목록이 바뀌었을 때만 위젯을 다시 그린다
    private func publish() {
        #if os(macOS)
        guard let at else { return }
        let shown = prs.filter { watched($0.repo) }.sorted { $0.updated > $1.updated }
        func group(_ id: String, _ name: String, _ rows: [Item]) -> Status.Group {
            let lines = rows.prefix(12).map { item in
                Status.Line(repo: item.repo, num: item.num, title: item.title, url: item.url, who: item.who,
                            level: codex[item.url]?.tone, tags: item.states(codex[item.url]))
            }
            return Status.Group(id: id, name: name, count: rows.count, lines: lines)
        }
        let status = Status(
            at: at,
            review: reviewCount,
            mine: shown.filter { $0.who == Config.me }.count,
            running: runs.filter { $0.going && watched($0.repo) }.count,
            failed: runs.filter { $0.bad && $0.last && watched($0.repo) }.count,
            groups: [
                group("review", "리뷰 요청", shown.filter(\.asked)),
                group("mine", "내 PR", shown.filter { $0.who == Config.me }),
                group("team", "팀 전체", shown.filter { !$0.bot }),
                group("codex", "Codex 대응", shown.filter { !$0.bot && codex[$0.url]?.step == .todo }),
            ]
        )
        var old = Status.read() ?? .empty
        old.at = at
        do {
            try status.write()
        } catch {
            self.error = "위젯에 넘길 파일을 쓰지 못했습니다: " + error.localizedDescription
        }
        if old != status { WidgetCenter.shared.reloadAllTimelines() }
        #endif
    }
}

/// 목록 위에서 고른 검색 조건
struct Lens {
    var query = ""
    var repo = ""
    var who = ""
    var oldest = false
    var onlyMine = false

    func hit(_ text: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        return q.isEmpty || text.localizedCaseInsensitiveContains(q)
    }
}

extension Store {
    func repos(_ tab: Int) -> [String] {
        let all = kind == .action ? actions(tab).map(\.repo) : items(tab).map(\.repo)
        return Set(all).sorted { $0.lowercased() < $1.lowercased() }
    }

    func items(_ tab: Int, _ lens: Lens) -> [Item] {
        let mine = kind == .codex && lens.onlyMine
        let rows = items(tab).filter { item in
            if mine && item.who != Config.me { return false }
            if !lens.who.isEmpty && item.who != lens.who { return false }
            if !lens.repo.isEmpty && item.repo != lens.repo { return false }
            return lens.hit("\(item.title) \(item.num) \(item.repo) \(item.who)")
        }
        return rows.sorted { lens.oldest ? $0.created < $1.created : $0.updated > $1.updated }
    }

    func actions(_ tab: Int, _ lens: Lens) -> [Run] {
        let rows = actions(tab).filter { run in
            if !lens.repo.isEmpty && run.repo != lens.repo { return false }
            if !lens.who.isEmpty && run.who != lens.who { return false }
            return lens.hit("\(run.title ?? "") \(run.num) \(run.repo) \(run.who) \(run.flow ?? "")")
        }
        return rows.sorted { a, b in
            let x = a.start ?? a.updated
            let y = b.start ?? b.updated
            return lens.oldest ? x < y : x > y
        }
    }

    func note(_ tab: Int) -> String? {
        if kind == .issue, tab < issues.count, issues[tab].rows.count < issues[tab].total {
            return "이슈가 많아 최근 갱신된 \(issues[tab].rows.count)건만 읽었습니다. 저장소를 고르면 좁혀집니다."
        }
        if kind == .action {
            var text = watch.isEmpty ? "최근 푸시된 저장소 20개만 읽습니다." : ""
            if missed > 0 { text += " \(missed)개 저장소는 읽지 못했습니다." }
            return text.isEmpty ? nil : text
        }
        return nil
    }
}
