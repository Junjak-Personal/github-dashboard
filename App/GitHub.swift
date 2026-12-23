import Foundation

struct Failure: LocalizedError {
    let text: String
    var errorDescription: String? { text }
}

struct Item: Identifiable, Hashable {
    var id: String { url }
    /// GraphQL에서 이 PR을 다시 찾을 때 쓰는 값
    var node: String
    var repo: String
    var num: Int
    var title: String
    var url: String
    var who: String
    var created: Date
    var updated: Date
    var bot = false
    var draft = false
    var asked = false
    var conflict = false
    var review: String?
    var ci: String?
    var assignees: [String]?
    var labels: [String] = []
}

struct Job: Decodable, Hashable {
    var name: String
    var state: String
    var end: String?
    var done: Int
    var of: Int
    var step: String?
}

struct Run: Identifiable, Decodable, Hashable {
    var id: Int
    var num: Int
    var flow: String?
    var title: String?
    var url: String
    var who: String
    var branch: String?
    var wid: Int
    var state: String
    var end: String?
    var start: Date?
    var updated: Date
    // 아래는 gh 응답에 없고 앱이 채운다
    var repo: String?
    var last: Bool?
    var jobs: [Job]?

    var going: Bool { state != "completed" }
    var bad: Bool { ["failure", "timed_out", "startup_failure"].contains(end ?? "") }
}

struct IssueList {
    var total = 0
    var rows: [Item] = []
}

/// 이 Mac의 gh로 조회만 한다. 쓰기 명령은 없다.
enum GitHub {
    struct Output {
        var out: Data
        var err: String
        var code: Int32
    }

    static func gh(_ args: [String], input: Data? = nil) async throws -> Output {
        let places = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", NSHomeDirectory() + "/.local/bin/gh"]
        guard let path = places.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw Failure(text: "GitHub CLI(gh)를 찾지 못했습니다. 터미널에서 brew install gh 다음 gh auth login을 실행해 주세요.")
        }
        return try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                signal(SIGPIPE, SIG_IGN) // gh가 먼저 끝나도 앱이 같이 죽지 않게
                let task = Process()
                let out = Pipe()
                let err = Pipe()
                let stdin = Pipe()
                task.executableURL = URL(fileURLWithPath: path)
                task.arguments = args
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                env["GH_PROMPT_DISABLED"] = "1"
                task.environment = env
                task.standardOutput = out
                task.standardError = err
                task.standardInput = stdin
                do {
                    try task.run()
                } catch {
                    done.resume(throwing: error)
                    return
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + 60) {
                    if task.isRunning { task.terminate() }
                }
                if let input { try? stdin.fileHandleForWriting.write(contentsOf: input) }
                try? stdin.fileHandleForWriting.close()
                let data = out.fileHandleForReading.readDataToEndOfFile()
                let note = err.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                done.resume(returning: Output(out: data, err: String(decoding: note, as: UTF8.self), code: task.terminationStatus))
            }
        }
    }

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    // MARK: GraphQL

    private struct Reply<T: Decodable>: Decodable {
        struct Problem: Decodable { var message: String }
        var data: T?
        var errors: [Problem]?
    }

    private static func graphql<T: Decodable>(_ query: String, _ variables: [String: Any], as type: T.Type) async throws -> T {
        let body = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let r = try await gh(["api", "graphql", "--input", "-"], input: body)
        let reply = try? decoder.decode(Reply<T>.self, from: r.out)
        if let data = reply?.data { return data }
        if r.err.contains("auth login") || r.err.contains("401") {
            throw Failure(text: "gh에 로그인되어 있지 않습니다. 터미널에서 gh auth login을 실행해 주세요.")
        }
        let why = reply?.errors?.first?.message ?? (r.err.isEmpty ? "코드 \(r.code)" : r.err)
        throw Failure(text: "GitHub에서 읽지 못했습니다: " + String(why.prefix(200)))
    }

    private struct List<T: Decodable>: Decodable { var nodes: [T?] }
    private struct Name: Decodable { var name: String }
    private struct Login: Decodable { var login: String? }
    private struct Page: Decodable { var hasNextPage: Bool; var endCursor: String? }
    private struct Author: Decodable { var __typename: String?; var login: String }
    private struct Request: Decodable { var requestedReviewer: Login? }
    private struct Rollup: Decodable { var state: String }
    private struct Commit: Decodable { var statusCheckRollup: Rollup? }
    private struct CommitNode: Decodable { var commit: Commit }

    private struct Node: Decodable {
        var id: String
        var number: Int
        var title: String
        var url: String
        var createdAt: Date
        var updatedAt: Date
        var repository: Name
        var author: Author?
        var isDraft: Bool?
        var reviewDecision: String?
        var mergeable: String?
        var reviewRequests: List<Request>?
        var commits: List<CommitNode>?
        var assignees: List<Login>?
        var labels: List<Name>?

        var item: Item {
            var i = Item(node: id, repo: repository.name, num: number, title: title, url: url,
                         who: author?.login ?? "ghost", created: createdAt, updated: updatedAt)
            i.bot = author?.__typename == "Bot"
            i.draft = isDraft ?? false
            i.review = reviewDecision
            i.conflict = mergeable == "CONFLICTING"
            i.asked = reviewRequests?.nodes.contains { $0?.requestedReviewer?.login == Config.me } ?? false
            i.ci = commits?.nodes.first.flatMap { $0 }?.commit.statusCheckRollup?.state
            i.assignees = assignees?.nodes.compactMap { $0?.login }
            i.labels = labels?.nodes.compactMap { $0?.name } ?? []
            return i
        }
    }

    private struct SearchData: Decodable {
        struct Search: Decodable {
            var issueCount: Int
            var pageInfo: Page
            var nodes: [Node?]
        }
        var search: Search?
    }

    private static let base = "id number title url createdAt updatedAt repository{name} author{__typename login}"

    private static let prFields = "... on PullRequest{" + base + " isDraft reviewDecision mergeable reviewRequests(first:30){nodes{requestedReviewer{... on User{login}}}} commits(last:1){nodes{commit{statusCheckRollup{state}}}}}"

    private static let issueFields = "... on Issue{" + base + " assignees(first:10){nodes{login}} labels(first:10){nodes{name}}}"

    private static func search(_ q: String, fields: String, page size: Int, cap: Int) async throws -> (total: Int, rows: [Item]) {
        let query = "query($q:String!,$c:String){search(query:$q,type:ISSUE,first:\(size),after:$c){issueCount pageInfo{hasNextPage endCursor} nodes{" + fields + "}}}"
        var rows: [Item] = []
        var seen = Set<String>()
        var cursor: String?
        while true {
            var vars: [String: Any] = ["q": q]
            if let cursor { vars["c"] = cursor }
            let data = try await graphql(query, vars, as: SearchData.self)
            guard let found = data.search else { throw Failure(text: "GitHub 검색 결과를 읽지 못했습니다.") }
            for node in found.nodes {
                if let item = node?.item, seen.insert(item.url).inserted { rows.append(item) }
            }
            cursor = found.pageInfo.endCursor
            if !found.pageInfo.hasNextPage || cursor == nil || rows.count >= cap {
                return (found.issueCount, rows)
            }
        }
    }

    private struct ViewerData: Decodable { var viewer: Login }

    static func viewer() async throws -> String {
        try await graphql("query{viewer{login}}", [:], as: ViewerData.self).viewer.login ?? ""
    }

    static func pullRequests() async throws -> [Item] {
        try await search("is:pr is:open archived:false org:" + Config.org, fields: prFields, page: 50, cap: 1000).rows
    }

    static func issues(who: String, repos: [String]) async throws -> IssueList {
        var groups: [String] = []
        for start in stride(from: 0, to: repos.count, by: 5) {
            let part = repos[start..<min(start + 5, repos.count)]
            groups.append(part.map { "repo:" + Config.org + "/" + $0 }.joined(separator: " "))
        }
        if groups.isEmpty { groups = ["org:" + Config.org] }
        var list = IssueList()
        for group in groups {
            let q = "is:issue is:open archived:false " + group + " " + who + " sort:updated-desc"
            let r = try await search(q, fields: issueFields, page: 100, cap: max(100, 200 / groups.count))
            list.total += r.total
            list.rows += r.rows
        }
        return list
    }

    private struct RepoData: Decodable {
        struct Org: Decodable {
            struct Repos: Decodable { var pageInfo: Page; var nodes: [Name?] }
            var repositories: Repos
        }
        var organization: Org?
    }

    /// 최근 푸시된 순서
    static func repositories() async throws -> [String] {
        let query = "query($o:String!,$c:String){organization(login:$o){repositories(first:100,after:$c,isArchived:false,orderBy:{field:PUSHED_AT,direction:DESC}){pageInfo{hasNextPage endCursor} nodes{name}}}}"
        var names: [String] = []
        var cursor: String?
        while true {
            var vars: [String: Any] = ["o": Config.org]
            if let cursor { vars["c"] = cursor }
            let data = try await graphql(query, vars, as: RepoData.self)
            guard let repos = data.organization?.repositories else { return names }
            names += repos.nodes.compactMap { $0?.name }
            cursor = repos.pageInfo.endCursor
            if !repos.pageInfo.hasNextPage || cursor == nil { return names }
        }
    }

    // MARK: Codex 리뷰

    private struct Comment: Decodable {
        var author: Login?
        var createdAt: Date
        var url: String
        var body: String
    }
    private struct DatedCommit: Decodable { var committedDate: Date }
    private struct DatedNode: Decodable { var commit: DatedCommit }
    private struct Thread: Decodable {
        var url: String?
        var author: Login?
        var commits: List<DatedNode>?
        var comments: List<Comment>?
    }
    private struct ThreadData: Decodable { var nodes: [Thread?] }

    /// PR 주소별 Codex 처리 상태. 댓글 본문이 길어서 열 개씩 읽는다.
    static func codex(_ items: [Item]) async throws -> [String: CodexState] {
        let query = "query($ids:[ID!]!){nodes(ids:$ids){... on PullRequest{url author{login} commits(last:1){nodes{commit{committedDate}}} comments(last:40){nodes{author{login} createdAt url body}}}}}"
        let data = try await graphql(query, ["ids": items.map(\.node)], as: ThreadData.self)
        var result: [String: CodexState] = [:]
        for case let thread? in data.nodes {
            guard let url = thread.url else { continue }
            let comments = (thread.comments?.nodes ?? []).compactMap { $0 }
            var state = CodexState()
            for (index, comment) in comments.enumerated().reversed() {
                guard let review = CodexReview.parse(comment.body) else { continue }
                state.review = review
                state.at = comment.createdAt
                state.url = comment.url
                if let commit = thread.commits?.nodes.first.flatMap({ $0 })?.commit {
                    state.pushed = commit.committedDate > comment.createdAt
                }
                let owner = thread.author?.login
                state.replied = comments[(index + 1)...].contains { $0.author?.login == owner }
                break
            }
            result[url] = state
        }
        return result
    }

    // MARK: Actions

    private static let runFilter = #"[.workflow_runs[]|{id,num:.run_number,flow:.name,title:.display_title,url:.html_url,who:(.triggering_actor.login // .actor.login // "ghost"),branch:.head_branch,wid:.workflow_id,state:.status,end:.conclusion,start:.run_started_at,updated:.updated_at}]"#

    private static let jobFilter = #"[.jobs[]|{name,state:.status,end:.conclusion,done:([.steps[]?|select(.status=="completed")]|length),of:(.steps|length),step:([.steps[]?|select(.status=="in_progress")|.name]|.[0])}]"#

    /// 읽지 못한 저장소는 nil
    static func runs(_ repo: String) async -> [Run]? {
        let args = ["api", "repos/\(Config.org)/\(repo)/actions/runs?per_page=30", "--jq", runFilter]
        guard let r = try? await gh(args), r.code == 0,
              let found = try? decoder.decode([Run].self, from: r.out) else { return nil }
        // 응답은 최신순이다. 같은 워크플로·브랜치의 가장 최근 실행만 last로 표시한다.
        var seen = Set<String>()
        var rows: [Run] = []
        for var run in found {
            let key = "\(run.wid) \(run.branch ?? "")"
            run.repo = repo
            run.last = !seen.contains(key)
            if run.end != "skipped" { seen.insert(key) }
            rows.append(run)
        }
        return rows
    }

    static func jobs(_ run: Run) async -> [Job]? {
        guard let repo = run.repo else { return nil }
        let args = ["api", "repos/\(Config.org)/\(repo)/actions/runs/\(run.id)/jobs?per_page=50", "--jq", jobFilter]
        guard let r = try? await gh(args), r.code == 0 else { return nil }
        return try? decoder.decode([Job].self, from: r.out)
    }
}
