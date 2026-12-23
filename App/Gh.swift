import Foundation

/// 이 Mac에 로그인된 gh를 실행한다. 정해 둔 조회와 Codex 재리뷰 요청만 받고, 토큰은 보지 않는다.
enum Gh {
    struct Reply {
        var code: Int32
        var out = ""
        var err = ""
    }

    private static let runs = #"^repos/[\w.-]+/[\w.-]+/actions/(runs(/[0-9]+/jobs)?|workflows(/([0-9]+|codex-review\.yml)/runs)?)\?per_page=[0-9]+$"#
    private static let query = #"^\{"query":"query[({]"#

    private static func fits(_ text: String, _ rule: String) -> Bool {
        !text.contains("\n") && text.range(of: rule, options: .regularExpression) != nil
    }

    static func run(_ path: String, input: String?) async -> Reply {
        if path == "graphql", let input, input.prefix(40).range(of: query, options: .regularExpression) != nil {
            return await start(["api", "graphql", "--input", "-"], input: Data(input.utf8))
        }
        guard fits(path, runs) else { return Reply(code: 1, err: "허용하지 않은 요청입니다") }
        return await start(["api", path])
    }

    /// Codex 리뷰 팀을 리뷰어에서 뺐다가 다시 지정한다. 다시 지정될 때 리뷰가 돈다.
    static func review(_ repo: String, _ number: Int, team: String, assigned: Bool) async -> Reply {
        guard fits(repo, #"^[\w.-]+/[\w.-]+$"#), number > 0, ["codex-review", "codex-diff-review"].contains(team) else {
            return Reply(code: 1, err: "허용하지 않은 요청입니다")
        }
        let rest = ["repos/\(repo)/pulls/\(number)/requested_reviewers", "-f", "team_reviewers[]=" + team, "--jq", ".number"]
        let removed = await start(["api", "-X", "DELETE"] + rest)
        // 이미 지정돼 있는데 빼지 못했으면, 다시 지정해도 리뷰가 돌지 않는다
        if assigned && removed.code != 0 { return removed }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        return await start(["api", "-X", "POST"] + rest)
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
