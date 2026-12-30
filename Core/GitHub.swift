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

struct Job: Hashable {
    var name: String
    var state: String
    var end: String?
    var done: Int
    var of: Int
    var step: String?
}

struct Run: Identifiable, Hashable {
    var id: Int
    var num: Int
    var flow: String?
    var title: String?
    var url: String
    var who: String
    var branch: String?
    var state: String
    var end: String?
    var start: Date?
    var updated: Date
    var repo: String
    /// 같은 워크플로·브랜치에서 가장 최근 실행
    var last: Bool
    var jobs: [Job]?

    var going: Bool { state != "completed" }
    var bad: Bool { ["failure", "timed_out", "startup_failure"].contains(end ?? "") }
}

struct IssueList {
    var total = 0
    var rows: [Item] = []
}

/// 조회만 한다. 쓰기 요청은 없다. 실제 전송은 기기마다 다른 Transport가 맡는다.
enum GitHub {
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
        let data = try await Transport.graphql(body)
        let reply = try? decoder.decode(Reply<T>.self, from: data)
        if let data = reply?.data { return data }
        let why = reply?.errors?.first?.message ?? "응답 형식이 다릅니다"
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

    private static var ownerQualifier: String {
        (Config.ownerType == "user" ? "user:" : "org:") + Config.org
    }

    static func pullRequests() async throws -> [Item] {
        try await search("is:pr is:open archived:false " + ownerQualifier, fields: prFields, page: 50, cap: 1000).rows
    }

    static func issues(who: String, repos: [String]) async throws -> IssueList {
        var groups: [String] = []
        for start in stride(from: 0, to: repos.count, by: 5) {
            let part = repos[start..<min(start + 5, repos.count)]
            groups.append(part.map { "repo:" + Config.org + "/" + $0 }.joined(separator: " "))
        }
        if groups.isEmpty { groups = [ownerQualifier] }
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
        struct Owner: Decodable {
            struct Repos: Decodable { var pageInfo: Page; var nodes: [Name?] }
            var __typename: String?
            var repositories: Repos
        }
        var repositoryOwner: Owner?
        var organization: Owner?
    }

    /// 최근 푸시된 순서 (Organization · User 공용)
    static func repositories() async throws -> [String] {
        let query = "query($o:String!,$c:String){repositoryOwner(login:$o){__typename ... on Organization{repositories(first:100,after:$c,isArchived:false,orderBy:{field:PUSHED_AT,direction:DESC}){pageInfo{hasNextPage endCursor} nodes{name}}} ... on User{repositories(first:100,after:$c,ownerAffiliations:[OWNER],isArchived:false,orderBy:{field:PUSHED_AT,direction:DESC}){pageInfo{hasNextPage endCursor} nodes{name}}}}}"
        var names: [String] = []
        var cursor: String?
        while true {
            var vars: [String: Any] = ["o": Config.org]
            if let cursor { vars["c"] = cursor }
            let data = try await graphql(query, vars, as: RepoData.self)
            guard let owner = data.repositoryOwner ?? data.organization else { return names }
            if let kind = owner.__typename {
                Config.ownerType = kind == "User" ? "user" : "org"
            }
            let repos = owner.repositories
            names += repos.nodes.compactMap { $0?.name }
            cursor = repos.pageInfo.endCursor
            if !repos.pageInfo.hasNextPage || cursor == nil { return names }
        }
    }

    // MARK: Codex 리뷰

    private struct Comment: Decodable {
        var author: Login?
        var createdAt: Date
        var updatedAt: Date?
        var url: String
        var body: String

        var effectiveAt: Date {
            guard let updatedAt else { return createdAt }
            return max(createdAt, updatedAt)
        }
    }
    private struct Head: Decodable { var oid: String; var committedDate: Date }
    private struct HeadNode: Decodable { var commit: Head }
    private struct Thread: Decodable {
        var url: String?
        var author: Login?
        var commits: List<HeadNode>?
        var comments: List<Comment>?
    }
    private struct ThreadData: Decodable { var nodes: [Thread?] }

    /// PR 주소별 Codex 처리 상태. 댓글 본문이 길어서 열 개씩 읽는다.
    static func codex(_ items: [Item]) async throws -> [String: CodexState] {
        let query = "query($ids:[ID!]!){nodes(ids:$ids){... on PullRequest{url author{login} commits(last:1){nodes{commit{oid committedDate}}} comments(last:40){nodes{author{login} createdAt updatedAt url body}}}}}"
        let data = try await graphql(query, ["ids": items.map(\.node)], as: ThreadData.self)
        var result: [String: CodexState] = [:]
        for case let thread? in data.nodes {
            guard let url = thread.url else { continue }
            let comments = (thread.comments?.nodes ?? []).compactMap { $0 }
            let ordered = comments.enumerated().sorted { lhs, rhs in
                let lAt = lhs.element.effectiveAt
                let rAt = rhs.element.effectiveAt
                return lAt == rAt ? lhs.offset < rhs.offset : lAt < rAt
            }
            var state = CodexState()
            for (_, comment) in ordered.reversed() {
                let commentAt = comment.effectiveAt
                switch CodexReview.parseComment(comment.body, at: commentAt, url: comment.url) {
                case .waiting(let w):
                    if state.waiting == nil && state.notice == nil {
                        state.waiting = w
                    }
                case .notice(let n):
                    if state.notice == nil {
                        state.notice = n
                    }
                case .review(let review):
                    state.review = review
                    state.at = commentAt
                    state.url = comment.url
                    if let commit = thread.commits?.nodes.first.flatMap({ $0 })?.commit {
                        // 커밋 번호가 없으면 시각으로 견준다
                        state.pushed = review.commit.map { !commit.oid.hasPrefix($0) } ?? (commit.committedDate > commentAt)
                    }
                    if let owner = thread.author?.login {
                        state.replied = comments.contains { $0.author?.login == owner && $0.createdAt > commentAt }
                    }
                    break
                case .none:
                    continue
                }
                if state.review != nil { break }
            }
            result[url] = state
        }
        return result
    }

    // MARK: Actions

    private struct RunPage: Decodable {
        struct Row: Decodable {
            var id: Int
            var runNumber: Int
            var name: String?
            var displayTitle: String?
            var htmlUrl: String
            var triggeringActor: Login?
            var actor: Login?
            var headBranch: String?
            var workflowId: Int
            var status: String
            var conclusion: String?
            var runStartedAt: Date?
            var updatedAt: Date
        }
        var workflowRuns: [Row]
    }

    private struct JobPage: Decodable {
        struct Row: Decodable {
            struct Step: Decodable { var name: String; var status: String }
            var name: String
            var status: String
            var conclusion: String?
            var steps: [Step]?
        }
        var jobs: [Row]
    }

    private static let snake: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    /// 읽지 못한 저장소는 nil
    static func runs(_ repo: String) async -> [Run]? {
        guard let data = try? await Transport.get("repos/\(Config.org)/\(repo)/actions/runs?per_page=30"),
              let page = try? snake.decode(RunPage.self, from: data) else { return nil }
        // 응답은 최신순이다. 같은 워크플로·브랜치의 가장 최근 실행만 last로 표시한다.
        var seen = Set<String>()
        return page.workflowRuns.map { row in
            let key = "\(row.workflowId) \(row.headBranch ?? "")"
            let last = !seen.contains(key)
            if row.conclusion != "skipped" { seen.insert(key) }
            return Run(id: row.id, num: row.runNumber, flow: row.name, title: row.displayTitle, url: row.htmlUrl,
                       who: row.triggeringActor?.login ?? row.actor?.login ?? "ghost", branch: row.headBranch,
                       state: row.status, end: row.conclusion, start: row.runStartedAt, updated: row.updatedAt,
                       repo: repo, last: last)
        }
    }

    static func jobs(_ run: Run) async -> [Job]? {
        let path = "repos/\(Config.org)/\(run.repo)/actions/runs/\(run.id)/jobs?per_page=50"
        guard let data = try? await Transport.get(path),
              let page = try? snake.decode(JobPage.self, from: data) else { return nil }
        return page.jobs.map { row in
            let steps = row.steps ?? []
            return Job(name: row.name, state: row.status, end: row.conclusion,
                       done: steps.filter { $0.status == "completed" }.count, of: steps.count,
                       step: steps.first { $0.status == "in_progress" }?.name)
        }
    }
}
