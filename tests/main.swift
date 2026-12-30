import Foundation

func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok   \(what)" : "FAIL \(what)")
    if !ok { exit(1) }
}

let bad = """
<!-- codex-review -->
## Codex 리뷰

**판정**: 🟡 머지 전 확인 권장 · 검증 순서를 맞춰야 합니다.

### 앞 지적 처리

| 앞 # | 심각도 | 요약 | 상태 |
|---|---|---|---|
| 1 | 높음 | 첫 지적 | 해결 |
| 2 | 중간 | 둘째 지적 | 남음 |

### 지적

| # | 심각도 | 위치 | 요약 |
|---|---|---|---|
| 1 | 중간 | `a.swift:1` | 값이 `a \\| b`일 때 멈춥니다. |
| 2 | 높음 | `b.swift:2`, `:9` | 권한이 빠집니다. |
| 3 | 중간 | `c.swift:3` | 이름이 다릅니다. |

### 수정 제안

1. 고치세요.

<sub>Codex 자동 리뷰 · 8519452 · 6개 파일 342줄</sub>
"""
let review = CodexReview.parse(bad)
check(review?.level == .yellow, "판정")
check(review?.verdict == "머지 전 확인 권장 · 검증 순서를 맞춰야 합니다.", "판정 문장")
check(review?.findings.count == 3, "지적 수")
check(review?.findings.first?.summary == "값이 `a | b`일 때 멈춥니다.", "표 안의 세로줄")
check(review?.counts == "높음 1 · 중간 2", "심각도별 수")
check(review?.commit == "8519452", "리뷰한 커밋")
check(CodexReview.parse("<!-- codex-review -->\n앞 리뷰와 같은 커밋(8519452)이라 다시 리뷰하지 않았습니다.") == nil, "판정 없는 안내 댓글은 건너뜀")
check(review?.leftover == 1, "앞 지적 미해결")

let stuck = CodexReview.parse("<!-- codex-review -->\n**판정**: 🔴 수정 필요\n\n### 앞 지적 처리\n\n| 앞 # | 심각도 | 요약 | 상태 |\n|---|---|---|---|\n| 1 | 높음 | 하나 | 남음 |\n| 2 | 중간 | 둘 | 해결 |\n")
check(stuck?.label == "앞 지적 1건 남음", "새 지적 없이 앞 지적만 남은 리뷰")

let good = CodexReview.parse("<!-- codex-review -->\n**판정**: 🟢 지적 없음 · 좋습니다.\n\n### 앞 지적 처리\n\n앞 리뷰 지적 없음.\n\n### 변경 요약\n")
check(good?.findings.isEmpty == true, "지적 없음")
check(CodexReview.parse("## Terraform plan\n**판정**: 🔴") == nil, "다른 봇 댓글은 건너뜀")

check(CodexState().step == .none, "리뷰 전")
check(CodexState(review: good).step == .clean, "지적 없음 상태")
check(CodexState(review: review).step == .todo, "처리 필요")
check(CodexState(review: review, pushed: true).step == .waiting, "재리뷰 대기")

// 응답 읽기
Config.org = "acme"
Config.me = "lee"
let pulls = try await GitHub.pullRequests()
check(pulls.count == 2, "PR 수")
check(pulls[0].asked && pulls[0].conflict && pulls[0].ci == "FAILURE", "리뷰 요청·충돌·검사 실패")
check(!pulls[1].asked && pulls[1].draft && pulls[1].who == "ghost", "초안과 지워진 계정")

let states = try await GitHub.codex(pulls)
check(states[pulls[0].url]?.step == .todo, "같은 커밋이면 처리 필요")
check(states[pulls[0].url]?.replied == true, "작성자 답글")
check(states[pulls[1].url]?.step == .waiting, "새 커밋이면 재리뷰 대기")
check(states[pulls[0].url]?.tags.map(\.text) == ["Codex 높음 1", "댓글 달림"], "댓글 표식")
check(states[pulls[0].url]?.tags.map(\.tone) == [.red, .gray], "댓글 달림은 무채색 톤")
check(states[pulls[1].url]?.tags.last == Tag(text: "수정 올림, 재리뷰 대기", tone: .gray), "수정 올림 표식은 무채색")
check(states[pulls[1].url]?.tags(compact: true).last == Tag(text: "재리뷰 대기", tone: .gray), "위젯·팝오버용 간결 재리뷰 대기 표식")
check(CodexState(review: review).tags == [Tag(text: "Codex 높음 1 · 중간 2", tone: .amber), Tag(text: "댓글 없음", tone: .gray)], "댓글 없음 표식은 무채색")
check(CodexState(review: good).tone == .green, "지적 없음 초록 점 유지")
check(CodexState(review: good).tags.isEmpty, "지적 없음 초록 배지 숨김")
check(pulls[0].states(nil) == [Tag(text: "검사 실패", tone: .red), Tag(text: "충돌", tone: .red)], "PR 실패·충돌 시그널 표식")

let cleanPR = Item(node: "N1", repo: "web", num: 3, title: "정리", url: "https://github.com/acme/web/pull/3", who: "park", created: Date(), updated: Date(), ci: "SUCCESS")
check(cleanPR.states(CodexState(review: good)).isEmpty, "정상 통과·지적 없음 PR은 배지 없이 점으로만 표현")

let pendingPR = Item(node: "N2", repo: "web", num: 4, title: "진행", url: "https://github.com/acme/web/pull/4", who: "kim", created: Date(), updated: Date(), review: "APPROVED", ci: "PENDING")
check(pendingPR.states(nil) == [Tag(text: "검사 중", tone: .gray), Tag(text: "승인됨", tone: .gray)], "검사 중·승인됨은 무채색 배지")

let changesPR = Item(node: "N3", repo: "web", num: 5, title: "수정", url: "https://github.com/acme/web/pull/5", who: "kim", created: Date(), updated: Date(), review: "CHANGES_REQUESTED")
check(changesPR.states(nil) == [Tag(text: "수정 요청", tone: .red)], "수정 요청은 레드 시그널")

let runs = await GitHub.runs("app") ?? []
check(runs.count == 2 && runs[0].going && runs[0].last, "진행 중 실행")
check(runs[1].bad && !runs[1].last, "예전 실패는 최근 실행이 아님")
let jobs = await GitHub.jobs(runs[0]) ?? []
check(jobs.first?.step == "빌드" && jobs.first?.done == 1 && jobs.first?.of == 3, "작업의 지금 단계")

// 위젯 스냅샷·딥링크 검증 (구버전 blue/purple 톤 호환 포함)
let rawSnapshot = """
{"at":"2026-12-24T01:00:00.000Z","org":"acme","title":"GH Status","review":1,"mine":2,"ready":1,"codex":1,"running":0,"failed":0,"groups":[{"id":"review","name":"리뷰 요청","count":1,"lines":[{"repo":"web","num":12,"title":"테스트 PR","url":"https://github.com/acme/web/pull/12","who":"kim","level":"amber","tags":[{"text":"Codex 중간 1","tone":"amber"},{"text":"댓글 달림","tone":"blue"},{"text":"재리뷰 대기","tone":"purple"}]}]}]}
"""
let decoded = try WidgetStatus.decoder.decode(WidgetStatus.self, from: Data(rawSnapshot.utf8))
check(decoded.org == "acme" && decoded.groups.first?.lines.first?.tags.first?.strong == false, "위젯 JSON 디코딩")
check(decoded.groups.first?.lines.first?.tags.map(\.tone) == [.amber, .gray, .gray], "이전 blue/purple 톤은 무채색으로 호환 디코딩")
var sameButLater = decoded
sameButLater.at = decoded.at.addingTimeInterval(120)
check(decoded.sameContent(as: sameButLater), "갱신 시각만 다르면 같은 내용")
var changed = decoded
changed.review = 2
check(!decoded.sameContent(as: changed), "숫자가 바뀌면 다른 내용")
let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("ghstatus-test-\(UUID().uuidString).json")
defer { try? FileManager.default.removeItem(at: tempFile) }
check(try WidgetStatus.publish(decoded, to: tempFile, reload: false) == true, "첫 스냅샷 저장은 변경됨")
check(try WidgetStatus.publish(sameButLater, to: tempFile, reload: false) == false, "같은 내용 재저장은 위젯 갱신 생략")
check(try WidgetStatus.publish(changed, to: tempFile, reload: false) == true, "변경된 스냅샷은 위젯 갱신")
check(WidgetStatus.read(from: tempFile)?.review == 2, "atomic 저장 후 읽기")
check(WidgetStatus.parseDeepLink(URL(string: "ghstatus://show")!) == .show, "앱 열기 딥링크")
check(WidgetStatus.parseDeepLink(URL(string: "ghstatus://open?url=https://github.com/acme/web/pull/12")!) == .open(URL(string: "https://github.com/acme/web/pull/12")!), "허용된 GitHub 딥링크")
check(WidgetStatus.parseDeepLink(URL(string: "ghstatus://open?url=https://evil.example/phish")!) == nil, "허용되지 않은 도메인 차단")
check(WidgetStatus.openLink("javascript:alert(1)") == WidgetStatus.showAppURL, "잘못된 URL은 앱 열기로 폴백")

// 위젯 삭제 및 당일/타일 시각 포맷 검증
check(WidgetStatus.clear(at: tempFile, reload: false) == true, "위젯 스냅샷 즉시 삭제")
check(WidgetStatus.read(from: tempFile) == nil, "삭제된 위젯 스냅샷은 nil")
check(WidgetStatus.clear(at: tempFile, reload: false) == false, "이미 없는 위젯 스냅샷 삭제는 false")
check(!WidgetStatus.containerDirectory.path.isEmpty, "플랫폼 공용 컨테이너 경로 확인")

var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(secondsFromGMT: 0)!
let baseNow = utc.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 16, minute: 30))!
let sameDay = utc.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 9, minute: 5))!
let prevDay = utc.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 21, minute: 15))!
check(WidgetStatus.timestampText(sameDay, now: baseNow, calendar: utc) == "09:05", "당일 위젯 시각은 HH:mm")
check(WidgetStatus.timestampText(prevDay, now: baseNow, calendar: utc) == "12/23 21:15", "당일이 아니면 날짜 포함 M/d HH:mm")

// iOS 경량 메타 캐시(SnapshotCache) 저장·복원·본문 제외·무효화 검증
let snapFile = FileManager.default.temporaryDirectory.appendingPathComponent("ghstatus-snap-\(UUID().uuidString).json")
defer { try? FileManager.default.removeItem(at: snapFile) }
let codexReadMap: [String: Date] = [pulls[0].url: pulls[0].updated]
let snap = SnapshotCache(org: "acme", me: "lee", savedAt: baseNow, prs: pulls, codex: states, codexRead: codexReadMap)
try snap.write(to: snapFile)

let rawSnapText = String(decoding: try Data(contentsOf: snapFile), as: UTF8.self)
check(!rawSnapText.contains("고쳐야 합니다"), "디스크 캐시에 Codex 판정 문장 미저장")
check(!rawSnapText.contains("빠졌습니다"), "디스크 캐시에 Codex 지적 본문 미저장")

let restored = SnapshotCache.read(org: "acme", me: "lee", now: baseNow.addingTimeInterval(600), from: snapFile)
check(restored?.restoredPRs.count == 2, "스냅샷 PR 메타 복원")
check(restored?.codexRead[pulls[0].url] == pulls[0].updated, "스냅샷 codexRead 커서 복원")
let restoredCodex = restored?.restoredCodex[pulls[0].url]
check(restoredCodex?.step == .todo, "메타 전용 복원 상태 step 유지")
check(restoredCodex?.review?.hasDetail == false, "메타 전용 복원은 본문 미보유 표시")
check(restoredCodex?.review?.counts == "높음 1", "메타 전용 복원 심각도 건수 유지")
check(restoredCodex?.tags.map(\.text) == ["Codex 높음 1", "댓글 달림"], "메타 전용 복원 표식 일치")

// 조직 불일치 시 즉시 폐기 및 파일 삭제
check(SnapshotCache.read(org: "other-org", me: "lee", now: baseNow, from: snapFile) == nil, "조직 불일치 스냅샷 거부")
check(!FileManager.default.fileExists(atPath: snapFile.path), "조직 불일치 스냅샷 파일 즉시 삭제")

// 계정 불일치 시 즉시 폐기 및 파일 삭제
try snap.write(to: snapFile)
check(SnapshotCache.read(org: "acme", me: "other-user", now: baseNow, from: snapFile) == nil, "계정 불일치 스냅샷 거부")
check(!FileManager.default.fileExists(atPath: snapFile.path), "계정 불일치 스냅샷 파일 즉시 삭제")

// 24시간 Hard TTL 초과 시 즉시 폐기 및 파일 삭제
try snap.write(to: snapFile)
check(SnapshotCache.read(org: "acme", me: "lee", now: baseNow.addingTimeInterval(SnapshotCache.hardTTL + 1), from: snapFile) == nil, "Hard TTL 초과 스냅샷 거부")
check(!FileManager.default.fileExists(atPath: snapFile.path), "만료 스냅샷 파일 즉시 삭제")

// clear() 검증
try snap.write(to: snapFile)
check(SnapshotCache.clear(at: snapFile) == true, "스냅샷 clear 성공")
check(SnapshotCache.clear(at: snapFile) == false, "이미 삭제된 스냅샷 clear는 false")

// 서비스 헬스 체크 검증
check(ServiceEndpoint.defaults.count == 6, "기본 서비스 6개 포함")
check(ServiceEndpoint.defaults.contains { $0.name == "NiVoca API" && $0.url == "https://nivoca-api.marunaru.com/actuator/health" }, "NiVoca API 기본 엔드포인트")
check(ServiceHealth.validURL("https://picblog.marunaru.com/") != nil, "https 서비스 URL 허용")
check(ServiceHealth.validURL("http://localhost:8080/health") != nil, "http 서비스 URL 허용")
check(ServiceHealth.validURL("javascript:alert(1)") == nil, "javascript 스킴 차단")
check(ServiceHealth.validURL("file:///etc/passwd") == nil, "file 스킴 차단")
check(ServiceHealth.validURL("https://user:pass@example.com/") == nil, "userinfo 포함 URL 차단")
check(ServiceHealth.validURL("https://example.com/has space") == nil, "공백 포함 URL 차단")

check(ServiceHealth.parseActuatorStatus(from: Data(#"{"status":"UP"}"#.utf8)) == "UP", "Actuator UP 파싱")
check(ServiceHealth.parseActuatorStatus(from: Data(#"{"status":"down"}"#.utf8)) == "DOWN", "Actuator 대문자 정규화")
check(ServiceHealth.parseActuatorStatus(from: Data("<html>ok</html>".utf8)) == nil, "HTML 본문은 Actuator 아님")

let okProbe = await ServiceHealth.probe("https://picblog.marunaru.com/", now: baseNow) { _ in
    ServiceRawResponse(httpStatus: 200, body: nil, contentType: "text/html", latencyMs: 120, error: nil)
}
check(okProbe.status == .up && okProbe.httpStatus == 200 && okProbe.latencyMs == 120 && okProbe.detail == nil, "정상 웹 서비스 판정")

let actuatorUpProbe = await ServiceHealth.probe("https://nivoca-api.marunaru.com/actuator/health", now: baseNow) { _ in
    ServiceRawResponse(httpStatus: 200, body: Data(#"{"status":"UP"}"#.utf8), contentType: "application/vnd.spring-boot.actuator.v3+json", latencyMs: 85, error: nil)
}
check(actuatorUpProbe.status == .up && actuatorUpProbe.detail == "UP", "Actuator UP 서비스 판정")

let actuatorDownProbe = await ServiceHealth.probe("https://nivoca-api.marunaru.com/actuator/health", now: baseNow) { _ in
    ServiceRawResponse(httpStatus: 503, body: Data(#"{"status":"DOWN"}"#.utf8), contentType: "application/json", latencyMs: 90, error: nil)
}
check(actuatorDownProbe.status == .down && actuatorDownProbe.httpStatus == 503 && actuatorDownProbe.detail == "DOWN", "Actuator DOWN 서비스 판정")

let slowProbe = await ServiceHealth.probe("https://www.jun-devlog.win/", now: baseNow) { _ in
    ServiceRawResponse(httpStatus: 200, body: nil, contentType: "text/html", latencyMs: 2450, error: nil)
}
check(slowProbe.status == .degraded && slowProbe.httpStatus == 200, "2초 이상 지연은 degraded 판정")

let httpErrProbe = await ServiceHealth.probe("https://nagoya-trip.jun-devlog.win/", now: baseNow) { _ in
    ServiceRawResponse(httpStatus: 502, body: nil, contentType: "text/html", latencyMs: 310, error: nil)
}
check(httpErrProbe.status == .down && httpErrProbe.httpStatus == 502, "5xx 응답은 down 판정")

let timeoutProbe = await ServiceHealth.probe("https://memo.jun-devlog.win/", now: baseNow) { _ in
    ServiceRawResponse(httpStatus: nil, body: nil, contentType: nil, latencyMs: 10000, error: "시간 초과")
}
check(timeoutProbe.status == .down && timeoutProbe.httpStatus == nil && timeoutProbe.detail == "시간 초과", "타임아웃 오류 판정")

let badUrlProbe = await ServiceHealth.probe("ftp://invalid.example/", now: baseNow) { _ in
    ServiceRawResponse(httpStatus: 200, body: nil, contentType: nil, latencyMs: 1, error: nil)
}
check(badUrlProbe.status == .down && badUrlProbe.detail == "올바르지 않은 URL", "잘못된 URL 프로브 차단")
let bridgeDict = ServiceHealth.bridgeDictionary(actuatorUpProbe)
check(bridgeDict["status"] as? String == "up" && bridgeDict["httpStatus"] as? Int == 200 && bridgeDict["detail"] as? String == "UP", "브리지 JSON 직렬화")

// Codex diff · Claude · 회사 Claude 폴백 · 유연 파싱 · 기다림/안내 댓글 검증
let diffReview = CodexReview.parse("""
<!-- codex-diff-review -->
## Codex 추가 커밋 리뷰

**판정**: 🟡 확인 필요 · 엣지 케이스를 점검하세요.

### 지적

| # | 심각도 | 위치 | 요약 |
|---|---|---|---|
| 1 | 낮음 | `x.swift:12` | 주석이 낡았습니다. |

<sub>Codex 추가 커밋 리뷰 · 1234567abc · 1개 파일</sub>
""")
check(diffReview?.engine == .codex && diffReview?.scope == .diff && diffReview?.fallback == false, "codex-diff-review 엔진·범위 판별")
check(diffReview?.commit == "1234567abc", "추가 커밋 리뷰 SHA 추출")

let companyFallback = CodexReview.parse("""
<!-- codex-review -->
## Claude 리뷰

Codex 한도에 걸려 Claude가 대신함.

**판정**: 🔴 머지 금지 · 권한 검사가 누락되었습니다.

### 지적

| # | 심각도 | 위치 | 요약 |
|---|---|---|---|
| 1 | 높음 | `auth.ts:9` | 역할 확인이 없습니다. |

<sub>Claude 자동 리뷰 · deadbee · 2개 파일</sub>
""")
check(companyFallback?.engine == .claude && companyFallback?.fallback == true && companyFallback?.scope == .full, "회사 Claude 폴백 판별")
check(companyFallback?.engineLabel == "Claude(폴백)" && companyFallback?.commit == "deadbee", "폴백 라벨 및 SHA")
check(CodexState(review: companyFallback).tags.first?.text == "Claude(폴백) 높음 1", "폴백 배지 접두사")

let directClaude = CodexReview.parse("""
<!-- claude-diff-review -->
## Claude 추가 커밋 리뷰

**판정**: 🟢 지적 없음 · 깔끔합니다.

<sub>Claude 추가 커밋 리뷰 · feedface1234</sub>
""")
check(directClaude?.engine == .claude && directClaude?.fallback == false && directClaude?.scope == .diff, "직접 claude-diff-review 판별")
check(directClaude?.engineLabel == "Claude" && directClaude?.commit == "feedface1234", "직접 Claude 라벨 및 SHA")
check(CodexState(review: directClaude).tags.isEmpty, "직접 Claude 지적 없음 배지 숨김")

let looseClaude = CodexReview.parse("<!-- claude-review -->\n**Verdict**: 🟢 LGTM, no issues found.\n<!-- commit=abcdef9 -->")
check(looseClaude?.engine == .claude && looseClaude?.level == .green && looseClaude?.commit == "abcdef9", "strictFormat false 유연 파싱")
check(CodexReview.parse("<!-- claude-review -->\n**Verdict**: 🟢 LGTM", strictFormat: true) == nil, "strictFormat true 엄격 파싱")

// 기다림·한도·시간초과·실패·건너뜀 댓글이 앞선 유효 판정을 덮지 않음
let waitParsed = CodexReview.parseComment("<!-- claude-review-waiting -->\nClaude 리뷰 대기 중", at: baseNow, url: "https://github.com/acme/app/pull/9#w")
if case .waiting(let w) = waitParsed {
    check(w.engine == .claude && w.scope == .full && w.label == "Claude 리뷰 대기 중", "기다림 마커 파싱")
} else {
    check(false, "기다림 마커 파싱 실패")
}

for (snippet, expectedKind) in [
    ("<!-- codex-review -->\n한도 초과로 리뷰를 건너뛰었습니다.", CodexState.NoticeKind.limit),
    ("<!-- claude-review -->\n리뷰가 시간 초과되었습니다.", CodexState.NoticeKind.timeout),
    ("<!-- claude-review -->\n리뷰 실행 실패로 종료되었습니다.", CodexState.NoticeKind.failed),
    ("<!-- codex-review -->\n앞 리뷰와 같은 커밋(8519452)이라 다시 리뷰하지 않았습니다.", CodexState.NoticeKind.same),
    ("<!-- claude-review -->\n변경 사항이 없습니다.", CodexState.NoticeKind.none),
    ("<!-- codex-review -->\n변경 크기 초과로 리뷰를 건너뛰었습니다.", CodexState.NoticeKind.large),
] {
    if case .notice(let n) = CodexReview.parseComment(snippet, at: baseNow) {
        check(n.kind == expectedKind, "안내 댓글 분류: \(expectedKind.rawValue)")
    } else {
        check(false, "안내 댓글 분류 실패: \(expectedKind.rawValue)")
    }
}

// SnapshotCache 구버전 JSON(engine/fallback/scope/waiting/notice 누락) 하위 호환
let legacySnapFile = FileManager.default.temporaryDirectory.appendingPathComponent("ghstatus-legacy-snap-\(UUID().uuidString).json")
defer { try? FileManager.default.removeItem(at: legacySnapFile) }
let legacyJSON = """
{"v":1,"org":"acme","me":"lee","savedAt":"2026-12-24T16:30:00Z","prs":[],"codex":{"https://github.com/acme/app/pull/1":{"level":"🔴","counts":{"높음":1},"leftover":0,"commit":"abcdef1","at":"2026-12-24T16:00:00Z","url":"https://github.com/acme/app/pull/1#c1","pushed":false,"replied":false}},"codexRead":{}}
"""
try Data(legacyJSON.utf8).write(to: legacySnapFile)
let legacyRestored = SnapshotCache.read(org: "acme", me: "lee", now: baseNow, from: legacySnapFile)
let legacyState = legacyRestored?.restoredCodex["https://github.com/acme/app/pull/1"]
check(legacyState?.review?.engine == .codex && legacyState?.review?.fallback == false && legacyState?.review?.scope == .full, "구버전 SnapshotCache 디코딩 하위 호환")
check(legacyState?.waiting == nil && legacyState?.notice == nil, "구버전 SnapshotCache 신규 optional 필드 nil 복원")
// 새 필드(engine/fallback/scope/waiting/notice)가 포함된 최신 캐시도 왕복 복원 검증
let waitingState = CodexState(
    review: companyFallback,
    at: baseNow,
    url: pulls[0].url + "#c",
    pushed: false,
    replied: false,
    waiting: CodexState.Waiting(engine: .claude, scope: .diff, at: baseNow, url: pulls[0].url + "#w"),
    notice: CodexState.Notice(kind: .limit, engine: .codex, scope: .full, at: baseNow, url: pulls[0].url + "#n", text: "한도 초과")
)
let richSnap = SnapshotCache(org: "acme", me: "lee", savedAt: baseNow, prs: pulls, codex: [pulls[0].url: waitingState], codexRead: [:])
try richSnap.write(to: snapFile)
let richRestored = SnapshotCache.read(org: "acme", me: "lee", now: baseNow, from: snapFile)?.restoredCodex[pulls[0].url]
check(richRestored?.review?.engine == .claude && richRestored?.review?.fallback == true, "확장 캐시 엔진·폴백 왕복 복원")
check(richRestored?.waiting?.label == "Claude diff 리뷰 대기 중" && richRestored?.notice?.kind == .limit, "확장 캐시 대기·안내 왕복 복원")

// repositoryOwner 기반 Organization · User 분기 검증
Config.org = "personal-user"
Config.ownerType = "org"
let userRepos = try await GitHub.repositories()
check(userRepos == ["app", "web"] && Config.ownerType == "user", "repositoryOwner User 자동 감지")
Config.org = "acme"
let orgRepos = try await GitHub.repositories()
check(orgRepos == ["app", "web"] && Config.ownerType == "org", "repositoryOwner Organization 자동 감지")

// 최신 waiting/notice 댓글이 앞선 유효 판정을 덮어쓰지 않음 (GitHub.codex 통합 검증)
let preservedItem = Item(node: "P3", repo: "app", num: 3, title: "보존", url: "https://github.com/acme/app/pull/3", who: "kim", created: baseNow, updated: baseNow)
let preservedMap = try await GitHub.codex([preservedItem])
let preservedState = preservedMap[preservedItem.url]
check(preservedState?.review?.level == .red && preservedState?.notice?.kind == .limit, "notice 댓글 이후에도 앞선 유효 판정 유지")
check(preservedState?.waiting?.engine == .claude && preservedState?.waiting?.label == "Claude 리뷰 대기 중", "최신 waiting 마커 상태 보존")
check(preservedState?.tags.map(\.text).contains("Claude 리뷰 대기 중") == true, "waiting 배지 상시 표시")
check(preservedState?.tags.map(\.text).contains("Codex 한도 초과") == true, "limit 배지 상시 표시")
check(preservedState?.tags.map(\.text).contains("Codex 높음 1") == true, "이전 유효 판정 배지 함께 유지")

// 단순 건너뜀(same/none) notice는 기본·간결 tags 모두에서 숨김, 주의 notice는 표시
let sameState = CodexState(
    review: companyFallback,
    notice: CodexState.Notice(kind: .same, engine: .codex, scope: .full, at: baseNow, url: nil, text: "같은 커밋")
)
let noneState = CodexState(
    review: nil,
    notice: CodexState.Notice(kind: .none, engine: .claude, scope: .full, at: baseNow, url: nil, text: "변경 없음")
)
check(!sameState.tags.contains { $0.text.contains("같은 커밋") } && !sameState.tags(compact: true).contains { $0.text.contains("같은 커밋") }, "same notice 기본·간결 배지 숨김")
check(noneState.tags.isEmpty && noneState.tags(compact: true).isEmpty, "none notice 기본·간결 배지 숨김")
for (kind, expected) in [
    (CodexState.NoticeKind.limit, "Codex 한도 초과"),
    (CodexState.NoticeKind.timeout, "Codex 시간 초과"),
    (CodexState.NoticeKind.failed, "Codex 리뷰 실패"),
    (CodexState.NoticeKind.large, "변경 크기 초과로 건너뜀"),
] {
    let st = CodexState(review: nil, notice: CodexState.Notice(kind: kind, engine: .codex, scope: .full, at: baseNow, url: nil, text: nil))
    check(st.tags.map(\.text) == [expected], "주의 notice 배지 표시: \(kind.rawValue)")
}

// 앱 업데이트 SemVer · GitHub 릴리스 파싱 · 호스트 화이트리스트 · 스킵 로직 검증
check(AppSemVer.parse("v1.3.0") == AppSemVer(major: 1, minor: 3, patch: 0), "v 접두사 SemVer 파싱")
check(AppSemVer.parse("1.4.10") == AppSemVer(major: 1, minor: 4, patch: 10), "접두사 없는 SemVer 파싱")
check(AppSemVer.parse("V2.0.0") == AppSemVer(major: 2, minor: 0, patch: 0), "대문자 V 접두사 SemVer 파싱")
check(AppSemVer.parse("1.3.10")! > AppSemVer.parse("1.3.2")!, "패치 숫자 비교(10 > 2)")
check(AppSemVer.parse("1.4.0")! > AppSemVer.parse("1.3.9")!, "마이너 비교")
check(AppSemVer.parse("2.0.0")! > AppSemVer.parse("1.9.9")!, "메이저 비교")
check(AppSemVer.parse("1.3.0-rc.1") == nil, "prerelease SemVer 거부")
check(AppSemVer.parse("1.3") == nil, "2자리 버전 거부")
check(AppSemVer.parse("1.3.0.1") == nil, "4자리 버전 거부")
check(AppSemVer.parse("01.3.0") == nil, "선행 0 버전 거부")
check(AppSemVer.parse("v1.a.0") == nil, "비숫자 버전 거부")
check(AppSemVer.parse("") == nil, "빈 버전 거부")

// 다운로드 URL 호스트 화이트리스트 검증
check(AppUpdate.validAssetURL("https://github.com/Junjak-Personal/github-dashboard/releases/download/v1.4.0/GH-Status.dmg") != nil, "github.com HTTPS 자산 URL 허용")
check(AppUpdate.validAssetURL("https://objects.githubusercontent.com/abc/GH-Status.dmg") != nil, "objects.githubusercontent.com 허용")
check(AppUpdate.validAssetURL("https://release-assets.githubusercontent.com/abc/GH-Status-windows.zip") != nil, "release-assets.githubusercontent.com 허용")
check(AppUpdate.validAssetURL("https://sub.release.githubusercontent.com/abc/file.dmg") != nil, "*.githubusercontent.com 서브도메인 허용")
check(AppUpdate.validAssetURL("http://github.com/Junjak-Personal/github-dashboard/releases/download/v1.4.0/GH-Status.dmg") == nil, "HTTP 비암호화 다운로드 URL 차단")
check(AppUpdate.validAssetURL("https://evil.example/GH-Status.dmg") == nil, "임의 도메인 차단")
check(AppUpdate.validAssetURL("https://github.com.evil.example/GH-Status.dmg") == nil, "접두사 사칭 도메인 차단")
check(AppUpdate.validAssetURL("https://evil-githubusercontent.com/GH-Status.dmg") == nil, "하이픈 사칭 도메인 차단")
check(AppUpdate.validAssetURL("https://githubusercontent.com/GH-Status.dmg") == nil, "bare githubusercontent.com 차단")
check(AppUpdate.validAssetURL("https://user:pass@github.com/file.dmg") == nil, "userinfo 포함 URL 차단")
check(AppUpdate.validAssetURL("https://github.com:8443/file.dmg") == nil, "비표준 포트 차단")
check(AppUpdate.validAssetURL("https://github.com/has space.dmg") == nil, "공백 포함 URL 차단")

check(AppUpdate.validReleaseURL("https://github.com/Junjak-Personal/github-dashboard/releases/tag/v1.4.0") != nil, "저장소 릴리스 페이지 URL 허용")
check(AppUpdate.validReleaseURL("https://github.com/other/repo/releases/tag/v1.4.0") == nil, "다른 저장소 릴리스 페이지 URL 차단")
check(AppUpdate.validReleaseURL("javascript:alert(1)") == nil, "javascript 스킴 릴리스 URL 차단")

// GitHub latest release fixture 파싱 및 플랫폼별 아티팩트 선택 검증
let releaseFixture = try Data(contentsOf: URL(fileURLWithPath: "tests/data/release.json"))
let macRelease = AppUpdate.parseLatestRelease(from: releaseFixture, platform: .macOS)
check(macRelease?.version == AppSemVer(major: 1, minor: 4, patch: 0), "macOS 최신 릴리스 SemVer 파싱")
check(macRelease?.assetName == "GH-Status.dmg", "macOS 아티팩트 선택")
check(macRelease?.assetURL.host == "github.com", "macOS 다운로드 URL 검증")
check(macRelease?.notes.contains("자동 업데이트") == true && macRelease?.notes.contains("Full Changelog") == false, "릴리스 노트 요약 정제")

let winRelease = AppUpdate.parseLatestRelease(from: releaseFixture, platform: .windows)
check(winRelease?.version == AppSemVer(major: 1, minor: 4, patch: 0), "Windows 최신 릴리스 SemVer 파싱")
check(winRelease?.assetName == "GH-Status-windows.zip", "Windows 아티팩트 선택")
check(winRelease?.assetURL.host == "objects.githubusercontent.com", "Windows 다운로드 URL 검증")

// draft / prerelease / 누락 아티팩트 / 비허용 다운로드 호스트 거부 검증
let draftJSON = Data(#"{"tag_name":"v1.5.0","draft":true,"prerelease":false,"assets":[{"name":"GH-Status.dmg","browser_download_url":"https://github.com/a/b/GH-Status.dmg"}]}"#.utf8)
check(AppUpdate.parseLatestRelease(from: draftJSON, platform: .macOS) == nil, "draft 릴리스 무시")

let preJSON = Data(#"{"tag_name":"v1.5.0","draft":false,"prerelease":true,"assets":[{"name":"GH-Status.dmg","browser_download_url":"https://github.com/a/b/GH-Status.dmg"}]}"#.utf8)
check(AppUpdate.parseLatestRelease(from: preJSON, platform: .macOS) == nil, "prerelease 릴리스 무시")

let evilAssetJSON = Data(#"{"tag_name":"v1.5.0","draft":false,"prerelease":false,"assets":[{"name":"GH-Status.dmg","browser_download_url":"https://evil.example/GH-Status.dmg"}]}"#.utf8)
check(AppUpdate.parseLatestRelease(from: evilAssetJSON, platform: .macOS) == nil, "비허용 호스트 아티팩트 거부")

let missingAssetJSON = Data(#"{"tag_name":"v1.5.0","draft":false,"prerelease":false,"assets":[{"name":"other.tar.gz","browser_download_url":"https://github.com/a/b/other.tar.gz"}]}"#.utf8)
check(AppUpdate.parseLatestRelease(from: missingAssetJSON, platform: .macOS) == nil, "플랫폼 아티팩트 누락 시 nil")

// 업데이트 판정 및 건너뛴 버전 로직 검증
if let rel = macRelease {
    check(AppUpdate.evaluate(currentVersion: "1.3.0", latest: rel) == .available(rel), "신규 버전 업데이트 가능 판정")
    check(AppUpdate.shouldShowBanner(currentVersion: "1.3.0", latest: rel, skippedVersion: nil) == true, "미스킵 신규 버전 배너 표시")
    check(AppUpdate.evaluate(currentVersion: "1.3.0", latest: rel, skippedVersion: "1.4.0") == .skipped(rel), "스킵한 버전 판정")
    check(AppUpdate.shouldShowBanner(currentVersion: "1.3.0", latest: rel, skippedVersion: "v1.4.0") == false, "스킵한 버전 배너 숨김")
    check(AppUpdate.shouldShowBanner(currentVersion: "1.3.0", latest: rel, skippedVersion: "1.3.9") == true, "이전 버전 스킵은 새 버전에 영향 없음")
    check(AppUpdate.evaluate(currentVersion: "1.4.0", latest: rel) == .upToDate, "동일 버전은 최신 상태")
    check(AppUpdate.evaluate(currentVersion: "1.5.0", latest: rel) == .upToDate, "더 높은 로컬 버전은 최신 상태")
} else {
    check(false, "release.json macOS 파싱 실패")
}
