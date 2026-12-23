import Foundation

/// 앱이 쓰고 위젯이 읽는 요약. 위젯은 gh를 실행할 수 없어서 이 파일만 본다.
struct Status: Codable, Equatable {
    struct Line: Codable, Equatable, Hashable {
        var repo: String
        var num: Int
        var title: String
        var url: String
        var who: String
        /// Codex 최근 판정 색. 리뷰가 없으면 nil
        var level: Tone?
        var tags: [Tag]
    }
    /// 위젯 위쪽의 칸 하나
    struct Group: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var count: Int
        var lines: [Line]
    }
    var at: Date
    var review: Int
    var mine: Int
    var running: Int
    var failed: Int
    var groups: [Group]

    static let empty = Status(at: .distantPast, review: 0, mine: 0, running: 0, failed: 0, groups: [])

    /// 샌드박스 안의 위젯에서도 실제 홈 폴더를 가리키도록 getpwuid를 쓴다.
    static var file: URL {
        let home: String
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            home = String(cString: dir)
        } else {
            home = NSHomeDirectory()
        }
        return URL(fileURLWithPath: home)
            .appendingPathComponent("Library/Application Support/GHStatus/status.json")
    }

    static func read() -> Status? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Status.self, from: data)
    }

    func write() throws {
        let url = Status.file
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    /// 위젯에서 누른 링크를 앱으로 넘기는 주소
    static func link(_ target: String) -> URL {
        var parts = URLComponents()
        parts.scheme = "ghstatus"
        parts.host = "open"
        parts.queryItems = [URLQueryItem(name: "url", value: target)]
        return parts.url ?? URL(string: "ghstatus://open")!
    }

    /// github.com 주소만 연다.
    static func github(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "https", url.host == "github.com" else { return nil }
        return url
    }
}
