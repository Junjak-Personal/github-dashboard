import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const htmlPath = path.resolve("Screen/index.html");
const html = fs.readFileSync(htmlPath, "utf8");
const m = html.match(/<script>([\s\S]*?)<\/script>/);
assert(m, "Screen/index.html에서 <script> 블록을 찾지 못했습니다.");
const fullScript = m[1];

// 1. 전체 스크립트 구문 검사
new vm.Script(fullScript, { filename: "Screen/index.html" });
console.log("ok   Screen/index.html 전체 JS 구문 검사");

// 2. 초기화 호출(const ask = new URLSearchParams...) 직전까지 최소 모킹 DOM으로 실행
const cutIdx = fullScript.indexOf("const ask = new URLSearchParams");
assert(cutIdx > 0, "const ask = new URLSearchParams 위치를 찾지 못했습니다.");
const trimmed = fullScript.slice(0, cutIdx);
const exportTail = `
globalThis.__test = {
  Q_CODEX,
  WAITING_TTL,
  parseComment,
  parseCodex,
  codexState,
  effectiveCommentAt,
  activeWaiting,
  pending,
  running,
  phasePill,
  runMatchesPR,
  follow,
  loadCodex,
  recheck,
  news,
  get prs() { return prs; },
  set prs(v) { prs = v; },
  get codex() { return codex; },
  set codex(v) { codex = v; },
  get asked() { return asked; },
  set asked(v) { asked = v; },
  get phase() { return phase; },
  get live() { return live; },
  set live(v) { live = v; },
  get ORG() { return ORG; },
  set ORG(v) { ORG = v; },
  get ME() { return ME; },
  set ME(v) { ME = v; },
  get flows() { return flows; },
  set flows(v) { flows = v; },
  get cfg() { return cfg; },
  get arm() { return arm; },
  set arm(v) { arm = v; },
  get sending() { return sending; },
  set sending(v) { sending = v; },
  saveReviewProfile,
  setHostHandlers(handlers) {
    if (handlers.gh) host.gh = handlers.gh;
    if (handlers.review) host.review = handlers.review;
  },
};
}
`;

function makeEl(tag = "div") {
  const attrs = new Map();
  const children = [];
  const classes = new Set();
  const node = {
    tagName: String(tag).toUpperCase(),
    className: "",
    textContent: "",
    innerHTML: "",
    title: "",
    hidden: false,
    disabled: false,
    checked: false,
    value: "",
    type: "",
    tabIndex: 0,
    dataset: {},
    style: {},
    options: [],
    selectedOptions: [],
    children,
    childNodes: children,
    classList: {
      add: (...xs) => xs.forEach(x => classes.add(x)),
      remove: (...xs) => xs.forEach(x => classes.delete(x)),
      toggle: (x, f) => {
        if (f === undefined) { if (classes.has(x)) { classes.delete(x); return false; } classes.add(x); return true; }
        if (f) classes.add(x); else classes.delete(x); return !!f;
      },
      contains: x => classes.has(x),
    },
    setAttribute: (k, v) => attrs.set(k, String(v)),
    getAttribute: k => attrs.get(k) ?? null,
    append: (...xs) => children.push(...xs),
    prepend: (...xs) => children.unshift(...xs),
    after: () => {},
    replaceChildren: (...xs) => { children.length = 0; children.push(...xs); },
    addEventListener: () => {},
    removeEventListener: () => {},
    dispatchEvent: () => true,
    closest: sel => sel === "section" ? makeEl("section") : null,
    querySelector: () => null,
    querySelectorAll: () => [],
    focus: () => {},
    blur: () => {},
    select: () => {},
    remove: () => {},
    getBoundingClientRect: () => ({ left: 0, top: 0, right: 0, bottom: 0, width: 0, height: 0 }),
    scrollTop: 0,
    clientWidth: 800,
    firstChild: null,
    lastChild: null,
    nextSibling: null,
    previousSibling: null,
  };
  return node;
}

function makeStorage() {
  const map = new Map();
  return {
    getItem: k => map.has(k) ? map.get(k) : null,
    setItem: (k, v) => map.set(k, String(v)),
    removeItem: k => map.delete(k),
  };
}

const elCache = new Map();
const getEl = id => {
  if (!elCache.has(id)) elCache.set(id, makeEl(id));
  return elCache.get(id);
};

const ctx = {
  console,
  Date,
  Math,
  Number,
  String,
  Boolean,
  Array,
  Object,
  Map,
  Set,
  RegExp,
  JSON,
  Error,
  Promise,
  URL,
  URLSearchParams,
  parseInt,
  parseFloat,
  isNaN,
  isFinite,
  encodeURIComponent,
  decodeURIComponent,
  setTimeout: () => 0,
  clearTimeout: () => {},
  setInterval: () => 0,
  clearInterval: () => {},
  addEventListener: () => {},
  removeEventListener: () => {},
  Event: class Event { constructor(t) { this.type = t; } },
  Option: class Option { constructor(text, value) { this.textContent = text; this.value = value; this.selected = false; } },
  CSS: { escape: s => String(s), supports: () => false },
  localStorage: makeStorage(),
  sessionStorage: makeStorage(),
  navigator: {},
  location: { search: "" },
  matchMedia: () => ({ matches: false, addEventListener: () => {} }),
  window: { innerWidth: 1024, innerHeight: 768 },
  document: {
    hidden: false,
    title: "",
    activeElement: null,
    documentElement: makeEl("html"),
    body: makeEl("body"),
    getElementById: getEl,
    querySelector: () => makeEl("div"),
    querySelectorAll: () => [],
    createElement: tag => makeEl(tag),
    createElementNS: (_ns, tag) => makeEl(tag),
  },
};
vm.createContext(ctx);
vm.runInContext(trimmed + exportTail, ctx, { filename: "Screen/index.html#test" });

const t = ctx.__test;
const ok = (cond, msg) => {
  assert.ok(cond, msg);
  console.log("ok   " + msg);
};

// Q_CODEX에 updatedAt 포함 여부
ok(t.Q_CODEX.includes("updatedAt"), "Q_CODEX에 updatedAt 포함");

// 1. 직접 요청 Claude vs 폴백 Claude
const directFull = t.parseCodex(`<!-- codex-review -->
## Codex 리뷰 (직접 요청한 Claude 리뷰)

**판정**: 🟡 확인 필요 · 엣지 케이스를 점검하세요.

### 지적

| # | 심각도 | 위치 | 요약 |
|---|---|---|---|
| 1 | 중간 | \`a.ts:1\` | 예외 처리 누락 |

<sub>Codex 자동 리뷰 · 1234abc · Claude claude-opus-5-6 · medium</sub>`);
ok(directFull && directFull.engine === "claude" && directFull.fallback === false && directFull.scope === "full" && directFull.commit === "1234abc", "직접 요청 Claude 전체 리뷰(fallback=false)");

const directDiff = t.parseCodex(`<!-- codex-diff-review -->
## Codex 추가 커밋 리뷰 (직접 요청한 Claude 리뷰)

**판정**: 🟢 지적 없음 · 좋습니다.

<sub>Codex 추가 커밋 리뷰 · 5678def · Claude claude-opus-5-6 · medium</sub>`);
ok(directDiff && directDiff.engine === "claude" && directDiff.fallback === false && directDiff.scope === "diff", "직접 요청 Claude diff 리뷰(fallback=false)");

const fallbackReview = t.parseCodex(`<!-- codex-review -->
## Codex 리뷰 (한도에 걸려 Claude 가 대신함)

**판정**: 🔴 머지 금지 · 권한 누락

<sub>Codex 자동 리뷰 · deadbee · Claude claude-opus-5-6 · medium</sub>`);
ok(fallbackReview && fallbackReview.engine === "claude" && fallbackReview.fallback === true, "한도 초과 Claude 폴백(fallback=true)");

// 2. 제자리 수정(createdAt=T1, updatedAt=T2) 및 사이 댓글 replied 판정
const T1 = "2026-01-01T10:00:00Z";
const T15 = "2026-01-01T10:05:00Z";
const T2 = "2026-01-01T10:10:00Z";
const T3 = "2026-01-01T10:15:00Z";
const editedBody = `<!-- codex-review -->\n**판정**: 🟡 확인 필요 · 요약\n\n<sub>Codex 자동 리뷰 · abcdef1</sub>`;
const midState = t.codexState({
  url: "https://github.com/acme/app/pull/4",
  author: { login: "kim" },
  commits: { nodes: [{ commit: { oid: "abcdef1999", committedDate: "2026-01-01T10:08:00Z" } }] },
  comments: {
    nodes: [
      { author: { login: "bot" }, createdAt: T1, updatedAt: T2, url: "https://github.com/c/1", body: editedBody },
      { author: { login: "kim" }, createdAt: T15, url: "https://github.com/c/2", body: "기다리는 중 댓글" },
    ],
  },
});
ok(midState.at === T2 && midState.replied === false, "T1 < T1.5 < T2 사이 댓글은 replied=false, at=T2");

const afterState = t.codexState({
  url: "https://github.com/acme/app/pull/5",
  author: { login: "kim" },
  commits: { nodes: [{ commit: { oid: "abcdef1999", committedDate: "2026-01-01T10:08:00Z" } }] },
  comments: {
    nodes: [
      { author: { login: "bot" }, createdAt: T1, updatedAt: T2, url: "https://github.com/c/1", body: editedBody },
      { author: { login: "kim" }, createdAt: T15, url: "https://github.com/c/2", body: "기다리는 중 댓글" },
      { author: { login: "kim" }, createdAt: T3, url: "https://github.com/c/3", body: "리뷰 후 답글" },
    ],
  },
});
ok(afterState.at === T2 && afterState.replied === true && afterState.repliedAt === T3, "T3 > T2 작성자 댓글은 replied=true, repliedAt=T3");

// SHA 없는 제자리 수정 리뷰의 pushed 시각 비교도 T2 기준
const noShaState = t.codexState({
  url: "https://github.com/acme/app/pull/6",
  author: { login: "kim" },
  commits: { nodes: [{ commit: { oid: "9999999999", committedDate: "2026-01-01T10:08:00Z" } }] },
  comments: {
    nodes: [
      { author: { login: "bot" }, createdAt: T1, updatedAt: T2, url: "https://github.com/c/1", body: "<!-- codex-review -->\n**판정**: 🟡 확인 필요 · 요약" },
    ],
  },
});
ok(noShaState.at === T2 && noShaState.pushed === false, "SHA 없는 제자리 수정 리뷰 pushed는 T2 기준");

// 3. activeWaiting 45분 TTL 통일
const nowMs = Date.parse("2026-12-30T08:00:00Z");
const w44 = new Date(nowMs - 44 * 60_000).toISOString();
const w46 = new Date(nowMs - 46 * 60_000).toISOString();
ok(!!t.activeWaiting({ waiting: { engine: "claude", scope: "full", at: w44 } }, nowMs), "activeWaiting 44분은 활성");
ok(t.activeWaiting({ waiting: { engine: "claude", scope: "full", at: w46 } }, nowMs) === null, "activeWaiting 46분은 만료");

// 4. loadCodex: waiting 중 pr.updated 동일해도 강제 재조회, 만료 시 생략
t.ORG = "acme";
t.ME = "lee";
t.live = true;
const realNow = Date.now();
const activeWaitAt = new Date(realNow - 10 * 60_000).toISOString();
const expiredWaitAt = new Date(realNow - 46 * 60_000).toISOString();
const prUpdated = new Date(realNow - 60 * 60_000).toISOString();
const pWait = { node: "N1", repo: "app", num: 1, url: "https://github.com/acme/app/pull/1", updated: prUpdated, bot: false, branch: "feat-1", headSha: "aaaa111" };
const pExp = { node: "N2", repo: "app", num: 2, url: "https://github.com/acme/app/pull/2", updated: prUpdated, bot: false, branch: "feat-2", headSha: "bbbb222" };
t.prs = { at: prUpdated, prs: [pWait, pExp] };
t.codex = {
  [pWait.url]: { step: "none", read: prUpdated, waiting: { engine: "claude", scope: "full", at: activeWaitAt } },
  [pExp.url]: { step: "none", read: prUpdated, waiting: { engine: "claude", scope: "full", at: expiredWaitAt } },
};
let requestedIds = [];
t.setHostHandlers({
  gh: async (pathArg, input) => {
    const body = JSON.parse(input);
    requestedIds.push(...(body.variables?.ids || []));
    return { code: 0, stdout: JSON.stringify({ data: { nodes: [] } }) };
  },
});
await t.loadCodex();
ok(requestedIds.includes("N1") && !requestedIds.includes("N2"), "loadCodex 활성 waiting PR 재조회 포함, 만료 PR 제외");

// 5. pending / runMatchesPR / follow 연쇄 버그 해결 검증
t.saveReviewProfile(p => { p.triggerMode = "team"; });
const reqT0 = new Date(realNow - 12 * 60_000).toISOString();
const waitT1 = new Date(realNow - 10 * 60_000).toISOString();
const pTeam = { node: "N10", repo: "app", num: 10, url: "https://github.com/acme/app/pull/10", updated: prUpdated, bot: false, branch: "feat-10", headSha: "cccc333", codexAsk: { at: reqT0, engine: "claude", scope: "full", mode: "team", team: "claude-review" } };
t.asked = {};
t.codex = { [pTeam.url]: { step: "none", read: prUpdated, waiting: { engine: "claude", scope: "full", at: waitT1 } } };
const qTeam = t.pending(pTeam, realNow);
ok(qTeam && qTeam.at === reqT0 && qTeam.mode === "team", "pending은 waitEntry보다 요청 기록(T0)과 triggerMode 유지");

// waiting만 있을 때 team 모드의 issue_comment 제외 + 20분 lookback 허용
t.codex = { [pWait.url]: { step: "none", read: prUpdated, waiting: { engine: "claude", scope: "full", at: waitT1 } } };
const qWaitOnly = t.pending(pWait, realNow);
ok(qWaitOnly && qWaitOnly.fromWaiting === true && qWaitOnly.mode === undefined, "waitEntry만 있을 때 mode를 waiting으로 덮지 않음");
ok(!t.runMatchesPR({ end: null, event: "issue_comment", created: new Date(realNow - 9 * 60_000).toISOString(), state: "in_progress", prs: [1], branch: "feat-1" }, pWait, qWaitOnly, "team"), "team 모드에서 waitEntry도 issue_comment 제외");
ok(t.runMatchesPR({ end: null, event: "pull_request", created: new Date(realNow - 18 * 60_000).toISOString(), updated: new Date(realNow - 2 * 60_000).toISOString(), state: "in_progress", prs: [1], branch: "feat-1" }, pWait, qWaitOnly, "team"), "waitEntry 20분 lookback 내 워크플로 매칭");
ok(!t.runMatchesPR({ end: "success", event: "pull_request", created: new Date(realNow - 18 * 60_000).toISOString(), updated: new Date(realNow - 15 * 60_000).toISOString(), state: "completed", prs: [1], branch: "feat-1" }, pWait, qWaitOnly, "team"), "waitEntry 이전에 완료된 무관 워크플로 제외");

// follow(): failure/timed_out/cancelled 종료 시 readCodex 호출 및 markerOnly claude 표기 확인
for (const conclusion of ["failure", "timed_out", "cancelled"]) {
  const fReqAt = new Date(Date.now() - 3 * 60_000).toISOString();
  const fWaitAt = new Date(Date.now() - 2 * 60_000).toISOString();
  const fDoneAt = new Date(Date.now() - 10_000).toISOString();
  const pFail = { node: "NF", repo: "app", num: 20, url: "https://github.com/acme/app/pull/20", updated: prUpdated, bot: false, branch: "feat-20", headSha: "dddd444", codexAsk: { at: fReqAt, engine: "claude", scope: "full", mode: "team", team: "claude-review" } };
  t.prs = { at: prUpdated, prs: [pFail] };
  t.asked = {};
  delete t.phase[pFail.url];
  t.flows = { at: fReqAt, map: {}, reviewMap: { app: [{ id: 1, name: "codex-review", file: "codex-review.yml" }] } };
  t.codex = { [pFail.url]: { step: "none", read: prUpdated, waiting: { engine: "claude", scope: "full", at: fWaitAt } } };
  let readCodexCalls = 0;
  t.setHostHandlers({
    gh: async (pathArg, input) => {
      if (pathArg === "graphql") {
        readCodexCalls++;
        return {
          code: 0,
          stdout: JSON.stringify({
            data: {
              nodes: [{
                url: pFail.url,
                author: { login: "kim" },
                commits: { nodes: [{ commit: { oid: "dddd444999", committedDate: prUpdated } }] },
                comments: {
                  nodes: [{
                    author: { login: "bot" },
                    createdAt: fWaitAt,
                    updatedAt: fDoneAt,
                    url: pFail.url + "#fail",
                    body: "<!-- codex-review -->\n리뷰 실행 실패로 종료되었습니다.",
                  }],
                },
              }],
            },
          }),
        };
      }
      return {
        code: 0,
        stdout: JSON.stringify({
          workflow_runs: [{
            id: 99,
            run_number: 99,
            name: "codex-review",
            display_title: "PR #20",
            html_url: "https://github.com/acme/app/actions/runs/99",
            actor: { login: "bot" },
            head_branch: "feat-20",
            head_sha: "dddd444",
            event: "pull_request",
            path: ".github/workflows/codex-review.yml",
            pull_requests: [{ number: 20 }],
            workflow_id: 1,
            status: "completed",
            conclusion,
            created_at: fReqAt,
            run_started_at: fReqAt,
            updated_at: fDoneAt,
          }],
        }),
      };
    },
  });
  await t.follow();
  const afterQ = t.pending(pFail);
  const pillEl = afterQ ? t.phasePill(afterQ) : null;
  const pillText = pillEl ? pillEl.children.filter(x => typeof x === "string").join("") : "";
  ok(readCodexCalls === 1, `follow() ${conclusion} 종료 시 readCodex 호출`);
  ok(t.activeWaiting(t.codex[pFail.url]) === null, `follow() ${conclusion} 종료 후 waiting 해제`);
  ok(afterQ && afterQ.state === "notice" && t.phase[pFail.url]?.at === afterQ.at, `follow() ${conclusion} 종료 후 phase 불일치/대기 깜빡임 없음`);
  ok(pillText === "Claude 리뷰 실패", `follow() ${conclusion} 마커 전용 실패 댓글이 Claude 리뷰 실패로 표시 (${pillText})`);
}

// 6. parseComment 유연 파싱 오파싱 방어 검증
for (const accidental of [
  "<!-- codex-review -->\n🟡 Draft PR이라 리뷰를 건너뛰었습니다.",
  "<!-- codex-review -->\n🔴 리뷰 실행이 취소되었습니다.",
  "<!-- codex-review -->\n안내: 상태가 🔴로 표시됩니다.",
  "<!-- codex-review -->\n판정 기준: 🔴 머지 금지 / 🟡 확인 / 🟢 통과",
  "<!-- codex-review -->\n안내\n```\n**판정**: 🔴 예시\n```",
]) {
  ok(t.parseCodex(accidental) === null, "JS parseLoose 오파싱 방어: " + accidental.replaceAll("\n", " "));
}
const realLoose = t.parseCodex("<!-- claude-review -->\n## Claude 리뷰\n\n🟢 LGTM, 별다른 문제가 없습니다.");
ok(realLoose && realLoose.level === "🟢" && realLoose.engine === "claude" && realLoose.fallback === false, "JS 정상 유연 리뷰 파싱");

// 7. recheck() 동시 요청 방어 가드 검증
const pBusy = { node: "NB", repo: "app", num: 30, url: "https://github.com/acme/app/pull/30", updated: prUpdated, bot: false, branch: "feat-30", headSha: "eeee555" };
t.prs = { at: prUpdated, prs: [pBusy] };
t.asked = { [pBusy.url]: { at: new Date().toISOString(), engine: "claude", scope: "full", mode: "team" } };
t.codex = {};
delete t.phase[pBusy.url];
t.arm = pBusy.url + " claude full";
t.sending = "";
let reviewCalls = 0;
t.setHostHandlers({
  review: async () => { reviewCalls++; return { code: 0, stdout: "", stderr: "" }; },
});
await t.recheck(pBusy, "claude", "full");
ok(reviewCalls === 0 && t.arm === "", "recheck() running(p) 가드로 중복 요청 차단 및 arm 해제");

console.log("\nALL SCREEN PARSER TESTS PASSED");
