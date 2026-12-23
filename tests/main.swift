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
| 2 | 중간 | 둘째 지적 | 미해결 |

### 지적

| # | 심각도 | 위치 | 요약 |
|---|---|---|---|
| 1 | 중간 | `a.swift:1` | 값이 `a \\| b`일 때 멈춥니다. |
| 2 | 높음 | `b.swift:2`, `:9` | 권한이 빠집니다. |
| 3 | 중간 | `c.swift:3` | 이름이 다릅니다. |

### 수정 제안

1. 고치세요.
"""
let review = CodexReview.parse(bad)
check(review?.level == .yellow, "판정")
check(review?.verdict == "머지 전 확인 권장 · 검증 순서를 맞춰야 합니다.", "판정 문장")
check(review?.findings.count == 3, "지적 수")
check(review?.findings.first?.summary == "값이 `a | b`일 때 멈춥니다.", "표 안의 세로줄")
check(review?.counts == "높음 1 · 중간 2", "심각도별 수")
check(review?.leftover == 1, "앞 지적 미해결")

let good = CodexReview.parse("<!-- codex-review -->\n**판정**: 🟢 지적 없음 · 좋습니다.\n\n### 앞 지적 처리\n\n앞 리뷰 지적 없음.\n\n### 변경 요약\n")
check(good?.findings.isEmpty == true, "지적 없음")
check(CodexReview.parse("## Terraform plan\n**판정**: 🔴") == nil, "다른 봇 댓글은 건너뜀")

check(CodexState().step == .none, "리뷰 전")
check(CodexState(review: good).step == .clean, "지적 없음 상태")
check(CodexState(review: review).step == .todo, "처리 필요")
check(CodexState(review: review, pushed: true).step == .waiting, "재리뷰 대기")
