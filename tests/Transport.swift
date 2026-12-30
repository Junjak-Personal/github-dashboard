import Foundation

/// 네트워크 대신 정해 둔 응답을 돌려준다. 조직과 사람 이름은 지어낸 것이다.
enum Transport {
    static let wrongOrg = ""

    static func graphql(_ body: Data) async throws -> Data {
        let text = String(decoding: body, as: UTF8.self)
        if text.contains("repositoryOwner(") {
            let isUser = text.contains("\"o\":\"personal-user\"")
            let typeName = isUser ? "User" : "Organization"
            return Data("{\"data\":{\"repositoryOwner\":{\"__typename\":\"\(typeName)\",\"repositories\":{\"pageInfo\":{\"hasNextPage\":false,\"endCursor\":null},\"nodes\":[{\"name\":\"app\"},{\"name\":\"web\"}]}}}}".utf8)
        }
        if text.contains("nodes(ids:") {
            let review = "<!-- codex-review -->\\n**판정**: 🔴 머지 금지 · 고쳐야 합니다.\\n\\n### 지적\\n\\n| # | 심각도 | 위치 | 요약 |\\n|---|---|---|---|\\n| 1 | 높음 | `a:1` | 빠졌습니다. |\\n\\n<sub>Codex 자동 리뷰 · abcdef1 · 1개 파일</sub>"
            func pull(_ number: Int, _ oid: String, _ extra: String) -> String {
                "{\"url\":\"https://github.com/acme/app/pull/\(number)\",\"author\":{\"login\":\"kim\"},\"commits\":{\"nodes\":[{\"commit\":{\"oid\":\"\(oid)\",\"committedDate\":\"2026-01-02T00:00:00Z\"}}]},\"comments\":{\"nodes\":[{\"author\":{\"login\":\"bot\"},\"createdAt\":\"2026-01-01T00:00:00Z\",\"url\":\"https://github.com/c\",\"body\":\"\(review)\"}\(extra)]}}"
            }
            let reply = ",{\"author\":{\"login\":\"kim\"},\"createdAt\":\"2026-01-03T00:00:00Z\",\"url\":\"https://github.com/d\",\"body\":\"고쳤습니다\"}"
            let limitNotice = ",{\"author\":{\"login\":\"bot\"},\"createdAt\":\"2026-01-04T00:00:00Z\",\"url\":\"https://github.com/e\",\"body\":\"<!-- codex-review -->\\n한도 초과로 리뷰를 건너뛰었습니다.\"}"
            let waitingNote = ",{\"author\":{\"login\":\"bot\"},\"createdAt\":\"2026-01-05T00:00:00Z\",\"url\":\"https://github.com/f\",\"body\":\"<!-- claude-review-waiting -->\\nClaude 리뷰 대기 중\"}"
            let editedReview = "{\"author\":{\"login\":\"bot\"},\"createdAt\":\"2026-01-01T10:00:00Z\",\"updatedAt\":\"2026-01-01T10:10:00Z\",\"url\":\"https://github.com/g\",\"body\":\"\(review)\"}"
            let midReply = ",{\"author\":{\"login\":\"kim\"},\"createdAt\":\"2026-01-01T10:05:00Z\",\"url\":\"https://github.com/h\",\"body\":\"기다리는 중 댓글\"}"
            let laterReply = ",{\"author\":{\"login\":\"kim\"},\"createdAt\":\"2026-01-01T10:15:00Z\",\"url\":\"https://github.com/i\",\"body\":\"리뷰 후 답글\"}"
            let reviewNoSha = "<!-- codex-review -->\\n**판정**: 🟡 확인 필요 · 요약입니다."
            let editedNoSha = "{\"author\":{\"login\":\"bot\"},\"createdAt\":\"2026-01-01T10:00:00Z\",\"updatedAt\":\"2026-01-01T10:10:00Z\",\"url\":\"https://github.com/j\",\"body\":\"\(reviewNoSha)\"}"
            let pull4 = "{\"url\":\"https://github.com/acme/app/pull/4\",\"author\":{\"login\":\"kim\"},\"commits\":{\"nodes\":[{\"commit\":{\"oid\":\"abcdef1999\",\"committedDate\":\"2026-01-01T10:08:00Z\"}}]},\"comments\":{\"nodes\":[\(editedReview)\(midReply)]}}"
            let pull5 = "{\"url\":\"https://github.com/acme/app/pull/5\",\"author\":{\"login\":\"kim\"},\"commits\":{\"nodes\":[{\"commit\":{\"oid\":\"abcdef1999\",\"committedDate\":\"2026-01-01T10:08:00Z\"}}]},\"comments\":{\"nodes\":[\(editedReview)\(midReply)\(laterReply)]}}"
            let pull6 = "{\"url\":\"https://github.com/acme/app/pull/6\",\"author\":{\"login\":\"kim\"},\"commits\":{\"nodes\":[{\"commit\":{\"oid\":\"9999999999\",\"committedDate\":\"2026-01-01T10:08:00Z\"}}]},\"comments\":{\"nodes\":[\(editedNoSha)\(midReply)]}}"
            return Data("{\"data\":{\"nodes\":[\(pull(1, "abcdef1999", reply)),\(pull(2, "0123456789", "")),\(pull(3, "abcdef1999", limitNotice + waitingNote)),\(pull4),\(pull5),\(pull6),null]}}".utf8)
        }
        return Data(#"{"data":{"search":{"issueCount":1,"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[{"id":"P1","number":1,"title":"제목","url":"https://github.com/acme/app/pull/1","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-02T00:00:00Z","repository":{"name":"app"},"author":{"__typename":"User","login":"kim"},"isDraft":false,"reviewDecision":null,"mergeable":"CONFLICTING","reviewRequests":{"nodes":[{"requestedReviewer":{"login":"lee"}},{"requestedReviewer":{}}]},"commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"FAILURE"}}}]}},{"id":"P2","number":2,"title":"둘","url":"https://github.com/acme/app/pull/2","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-02T00:00:00Z","repository":{"name":"app"},"author":null,"isDraft":true,"reviewDecision":"APPROVED","mergeable":"UNKNOWN","reviewRequests":{"nodes":[]},"commits":{"nodes":[{"commit":{"statusCheckRollup":null}}]}}]}}}"#.utf8)
    }

    static func get(_ path: String) async throws -> Data {
        if path.contains("/jobs") {
            return Data(#"{"total_count":1,"jobs":[{"id":1,"name":"build","status":"in_progress","conclusion":null,"steps":[{"name":"준비","status":"completed","number":1},{"name":"빌드","status":"in_progress","number":2},{"name":"정리","status":"pending","number":3}]}]}"#.utf8)
        }
        func run(_ id: Int, _ status: String, _ end: String) -> String {
            "{\"id\":\(id),\"run_number\":\(id),\"name\":\"ci\",\"display_title\":\"t\",\"html_url\":\"https://github.com/r\",\"triggering_actor\":{\"login\":\"kim\"},\"actor\":null,\"head_branch\":\"main\",\"workflow_id\":7,\"status\":\"\(status)\",\"conclusion\":\(end),\"run_started_at\":\"2026-01-01T00:00:00Z\",\"updated_at\":\"2026-01-01T00:01:00Z\"}"
        }
        return Data("{\"total_count\":2,\"workflow_runs\":[\(run(2, "in_progress", "null")),\(run(1, "completed", "\"failure\""))]}".utf8)
    }
}
