import Foundation

/// 이 Mac에 로그인된 gh로 보낸다. 토큰은 gh가 관리하고 앱은 보지 않는다.
enum Transport {
    static let wrongOrg = "조직 이름을 확인하거나 터미널에서 gh auth switch로 계정을 바꿔 주세요."

    static func graphql(_ body: Data) async throws -> Data {
        let r = try await gh(["api", "graphql", "--input", "-"], input: body)
        // 일부만 실패해도 gh는 오류로 끝나지만 본문은 쓸 수 있다
        if r.code != 0 && (r.out.isEmpty || r.err.contains("401")) { throw failure(r) }
        return r.out
    }

    static func get(_ path: String) async throws -> Data {
        let r = try await gh(["api", path])
        guard r.code == 0 else { throw failure(r) }
        return r.out
    }

    private static func failure(_ r: Output) -> Failure {
        if r.err.contains("auth login") || r.err.contains("401") {
            return Failure(text: "gh에 로그인되어 있지 않습니다. 터미널에서 gh auth login을 실행해 주세요.")
        }
        return Failure(text: "GitHub에서 읽지 못했습니다: " + String((r.err.isEmpty ? "코드 \(r.code)" : r.err).prefix(200)))
    }

    private struct Output {
        var out: Data
        var err: String
        var code: Int32
    }

    private static func gh(_ args: [String], input: Data? = nil) async throws -> Output {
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
}
