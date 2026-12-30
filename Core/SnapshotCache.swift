import Foundation

/// iOS 앱의 Caches/GHStatus/snapshot.json 경량 메타 캐시.
/// PR 메타와 Codex 요약·커서(codexRead)만 저장하고, 판정 문장·지적 본문은 디스크에 남기지 않는다.
struct SnapshotCache: Codable, Equatable {
    static let version = 1
    static let hardTTL: TimeInterval = 24 * 60 * 60

    struct CachedPR: Codable, Equatable {
        var node: String
        var repo: String
        var num: Int
        var title: String
        var url: String
        var who: String
        var created: Date
        var updated: Date
        var bot: Bool
        var draft: Bool
        var asked: Bool
        var conflict: Bool
        var review: String?
        var ci: String?

        init(_ item: Item) {
            self.node = item.node
            self.repo = item.repo
            self.num = item.num
            self.title = item.title
            self.url = item.url
            self.who = item.who
            self.created = item.created
            self.updated = item.updated
            self.bot = item.bot
            self.draft = item.draft
            self.asked = item.asked
            self.conflict = item.conflict
            self.review = item.review
            self.ci = item.ci
        }

        var item: Item {
            Item(
                node: node,
                repo: repo,
                num: num,
                title: title,
                url: url,
                who: who,
                created: created,
                updated: updated,
                bot: bot,
                draft: draft,
                asked: asked,
                conflict: conflict,
                review: review,
                ci: ci
            )
        }
    }

    struct CachedCodex: Codable, Equatable {
        var level: String?
        var counts: [String: Int]
        var leftover: Int
        var commit: String?
        var at: Date?
        var url: String?
        var pushed: Bool
        var replied: Bool
        var engine: String?
        var fallback: Bool?
        var scope: String?
        var waiting: CodexState.Waiting?
        var notice: CodexState.Notice?

        init(_ state: CodexState) {
            self.level = state.review?.level.rawValue
            self.counts = state.review?.severityMap ?? [:]
            self.leftover = state.review?.leftover ?? 0
            self.commit = state.review?.commit
            self.at = state.at
            self.url = state.url
            self.pushed = state.pushed
            self.replied = state.replied
            self.engine = state.review?.engine.rawValue
            self.fallback = state.review?.fallback
            self.scope = state.review?.scope.rawValue
            self.waiting = state.waiting
            self.notice = state.notice
        }

        var state: CodexState {
            let review: CodexReview? = level.flatMap { CodexReview.Level(rawValue: $0) }.map { lvl in
                CodexReview(
                    level: lvl,
                    verdict: "",
                    findings: [],
                    severityCounts: counts,
                    hasDetail: false,
                    leftover: leftover,
                    commit: commit,
                    engine: engine.flatMap(CodexReview.Engine.init(rawValue:)) ?? .codex,
                    fallback: fallback ?? false,
                    scope: scope.flatMap(CodexReview.Scope.init(rawValue:)) ?? .full
                )
            }
            return CodexState(
                review: review,
                at: at,
                url: url,
                pushed: pushed,
                replied: replied,
                waiting: waiting,
                notice: notice
            )
        }
    }

    var v: Int
    var org: String
    var me: String
    var savedAt: Date
    var prs: [CachedPR]
    var codex: [String: CachedCodex]
    var codexRead: [String: Date]

    init(
        org: String,
        me: String,
        savedAt: Date = Date(),
        prs: [Item],
        codex: [String: CodexState],
        codexRead: [String: Date]
    ) {
        self.v = SnapshotCache.version
        self.org = org
        self.me = me
        self.savedAt = savedAt
        self.prs = prs.map(CachedPR.init)
        let open = Set(prs.map(\.url))
        self.codex = Dictionary(uniqueKeysWithValues: codex.filter { open.contains($0.key) }.map { ($0.key, CachedCodex($0.value)) })
        self.codexRead = codexRead.filter { open.contains($0.key) }
    }

    var restoredPRs: [Item] { prs.map(\.item) }
    var restoredCodex: [String: CodexState] { codex.mapValues(\.state) }

    static var file: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("GHStatus/snapshot.json")
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// 버전·조직·계정·TTL(24시간)을 검증하고, 어긋나면 파일을 즉시 지운 뒤 nil을 돌려준다
    static func read(org expectedOrg: String, me expectedMe: String = "", now: Date = Date(), from url: URL = file) -> SnapshotCache? {
        guard !expectedOrg.isEmpty, let data = try? Data(contentsOf: url) else { return nil }
        guard let snap = try? decoder.decode(SnapshotCache.self, from: data),
              snap.v == version,
              snap.org == expectedOrg,
              !snap.me.isEmpty,
              (expectedMe.isEmpty || snap.me == expectedMe),
              snap.savedAt <= now.addingTimeInterval(60),
              now.timeIntervalSince(snap.savedAt) <= hardTTL else {
            _ = clear(at: url)
            return nil
        }
        return snap
    }

    func write(to url: URL = file) throws {
        guard !org.isEmpty, !me.isEmpty else { return }
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try SnapshotCache.encoder.encode(self)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
        #if canImport(Darwin)
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
        #endif
    }

    @discardableResult
    static func clear(at url: URL = file) -> Bool {
        let existed = FileManager.default.fileExists(atPath: url.path)
        try? FileManager.default.removeItem(at: url)
        return existed
    }
}
