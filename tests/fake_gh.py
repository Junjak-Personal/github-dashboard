#!/usr/bin/env python3
"""Mac 앱의 화면 검사용 가짜 gh. FAKE_GH_DATA 폴더에 있는 지어낸 응답을 돌려준다. 규칙은 FakeGh.cs와 같다."""
import os
import sys

path = sys.argv[2]
name = "jobs" if "/jobs" in path else "flows" if "workflows?" in path else "runs"
if path == "graphql":
    body = sys.stdin.read()
    rules = [("milestones(first", "miles"), ("milestone{url}", "mine"), ("projectsV2(", "projects"), ("ProjectV2{", "board"), ("nodes(ids:", "codex"),
             ("organization(", "repos"), ("is:issue", "issues"), ("search(", "prs")]
    name = next((n for text, n in rules if text in body), "viewer")
with open(os.path.join(os.environ["FAKE_GH_DATA"], name + ".json"), encoding="utf-8") as f:
    sys.stdout.write(f.read())
