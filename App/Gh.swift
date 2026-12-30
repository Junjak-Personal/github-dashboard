import Foundation

/// 이 Mac에 로그인된 gh를 실행한다. 정해 둔 조회와 Codex 재리뷰 요청만 받고, 토큰은 보지 않는다.
enum Gh {
    struct Reply {
        var code: Int32
        var out = ""
        var err = ""
    }

    private static let runs = #"^repos/[\w.-]+/[\w.-]+/actions/(runs(/[0-9]+/jobs)?|workflows(/([0-9]+|[A-Za-z0-9._-]+\.ya?ml)/runs)?)\?per_page=[0-9]+$"#
    private static let query = #"^\{"query":"query[({]"#

    private static func fits(_ text: String, _ rule: String) -> Bool {
        !text.contains("\n") && text.range(of: rule, options: .regularExpression) != nil
    }

    static func run(_ path: String, input: String?) async -> Reply {
        if path == "graphql", let input, input.prefix(40).range(of: query, options: .regularExpression) != nil {
            return await start(["api", "graphql", "--input", "-"], input: Data(input.utf8))
        }
        guard !path.contains(".."), fits(path, runs) else { return Reply(code: 1, err: "허용하지 않은 요청입니다") }
        return await start(["api", path])
    }

    /// 앱 업데이트 확인용: 기존 gh 로그인 인증으로 고정된 저장소의 최신 릴리스 JSON만 읽는다.
    static func latestRelease() async -> Reply {
        guard !CommandLine.arguments.contains("--capture") else {
            return Reply(code: 1, err: "capture mode")
        }
        return await start(["api", "repos/\(AppUpdate.repo)/releases/latest"])
    }

    /// 로그인된 gh 계정의 개인 계정과 소속 조직 목록을 조회한다(페이지네이션 포함).
    static func orgs() async -> Reply {
        var seen = Set<String>()
        var items: [[String: String]] = []
        var personal: [String: String]?

        let me = await start(["api", "user"])
        if me.code != 0 { return me }
        if let obj = try? JSONSerialization.jsonObject(with: Data(me.out.utf8)) as? [String: Any],
           let login = obj["login"] as? String, !login.isEmpty {
            personal = ["login": login, "description": obj["name"] as? String ?? "", "type": "user"]
            seen.insert(login.lowercased())
        }

        for page in 1...20 {
            let reply = await start(["api", "user/orgs?per_page=100&page=\(page)"])
            if reply.code != 0 { return reply }
            guard let list = try? JSONSerialization.jsonObject(with: Data(reply.out.utf8)) as? [Any] else {
                return Reply(code: 1, err: "조직 목록 응답 형식이 올바르지 않습니다")
            }
            for entry in list {
                guard let obj = entry as? [String: Any],
                      let login = obj["login"] as? String, !login.isEmpty else { continue }
                if seen.insert(login.lowercased()).inserted {
                    items.append(["login": login, "description": obj["description"] as? String ?? "", "type": "org"])
                }
            }
            if list.count < 100 { break }
        }
        items.sort { ($0["login"] ?? "").localizedCaseInsensitiveCompare($1["login"] ?? "") == .orderedAscending }
        if let personal { items.insert(personal, at: 0) }
        guard let data = try? JSONSerialization.data(withJSONObject: items) else {
            return Reply(code: 1, err: "조직 목록을 만들지 못했습니다")
        }
        return Reply(code: 0, out: String(decoding: data, as: UTF8.self))
    }

    /// AI 리뷰 재요청: 팀 리뷰어 재지정(team), workflow_dispatch(dispatch), PR 댓글 명령(comment)을 지원한다.
    static func review(
        mode: String,
        repo: String,
        number: Int,
        team: String,
        assigned: Bool,
        workflow: String,
        ref: String,
        inputs: [String: String],
        commentBody: String
    ) async -> Reply {
        guard !repo.contains(".."), fits(repo, #"^[\w.-]+/[\w.-]+$"#), number > 0 else {
            return Reply(code: 1, err: "허용하지 않은 요청입니다")
        }
        switch mode.isEmpty ? "team" : mode {
        case "team":
            guard fits(team, #"^[a-z0-9][a-z0-9-]{0,63}$"#) else {
                return Reply(code: 1, err: "허용하지 않은 팀 이름입니다")
            }
            let rest = ["repos/\(repo)/pulls/\(number)/requested_reviewers", "-f", "team_reviewers[]=" + team, "--jq", ".number"]
            let removed = await start(["api", "-X", "DELETE"] + rest)
            // 이미 지정돼 있는데 빼지 못했으면, 다시 지정해도 리뷰가 돌지 않는다
            if assigned && removed.code != 0 { return removed }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            return await start(["api", "-X", "POST"] + rest)
        case "dispatch":
            guard !workflow.contains(".."), fits(workflow, #"^[A-Za-z0-9._-]+\.ya?ml$"#) else {
                return Reply(code: 1, err: "허용하지 않은 워크플로 파일명입니다")
            }
            let trimmedRef = ref.isEmpty ? "main" : ref
            guard trimmedRef.count <= 255,
                  !trimmedRef.hasPrefix("-"),
                  !trimmedRef.contains(".."),
                  fits(trimmedRef, #"^[^\s\u{00}-\u{1F}\u{7F}"\\]+$"#) else {
                return Reply(code: 1, err: "허용하지 않은 브랜치 이름입니다")
            }
            var cleanInputs: [String: String] = [:]
            if let prNum = inputs["pr_number"], fits(prNum, #"^[0-9]{1,10}$"#) {
                cleanInputs["pr_number"] = prNum
            }
            if let runMode = inputs["mode"], ["full", "diff"].contains(runMode) {
                cleanInputs["mode"] = runMode
            }
            if let reviewer = inputs["reviewer"], ["codex", "claude"].contains(reviewer) {
                cleanInputs["reviewer"] = reviewer
            }
            let payload: [String: Any] = ["ref": trimmedRef, "inputs": cleanInputs]
            guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
                return Reply(code: 1, err: "요청 본문을 만들지 못했습니다")
            }
            return await start(["api", "-X", "POST", "repos/\(repo)/actions/workflows/\(workflow)/dispatches", "--input", "-"], input: body)
        case "comment":
            guard (1...80).contains(commentBody.count),
                  !commentBody.contains("\n"),
                  !commentBody.contains("\r"),
                  fits(commentBody, #"^[/@][^\u{00}-\u{1F}\u{7F}]{0,79}$"#) else {
                return Reply(code: 1, err: "허용하지 않은 댓글 명령입니다")
            }
            guard let body = try? JSONSerialization.data(withJSONObject: ["body": commentBody]) else {
                return Reply(code: 1, err: "요청 본문을 만들지 못했습니다")
            }
            return await start(["api", "-X", "POST", "repos/\(repo)/issues/\(number)/comments", "--input", "-", "--jq", ".id"], input: body)
        default:
            return Reply(code: 1, err: "허용하지 않은 요청입니다")
        }
    }

    private static func find() -> String? {
        var places = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", NSHomeDirectory() + "/.local/bin/gh"]
        // 빌드 검사에서만 가짜 gh를 쓴다
        if CommandLine.arguments.contains("--capture"), let fake = ProcessInfo.processInfo.environment["FAKE_GH"] { places = [fake] }
        return places.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func start(_ args: [String], input: Data? = nil) async -> Reply {
        guard let path = find() else { return Reply(code: 127, err: "gh를 찾지 못했습니다") }
        return await withCheckedContinuation { done in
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
                    done.resume(returning: Reply(code: 1, err: error.localizedDescription))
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
                done.resume(returning: Reply(code: task.terminationStatus, out: String(decoding: data, as: UTF8.self), err: String(decoding: note, as: UTF8.self)))
            }
        }
    }
}
