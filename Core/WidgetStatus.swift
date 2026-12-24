import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// 앱과 위젯, 메뉴 막대 팝오버가 함께 쓰는 스냅샷.
/// 위젯은 네트워크나 gh를 직접 실행할 수 없어서 App Group의 status.json을 읽는다.
struct WidgetStatus: Codable, Equatable {
    struct Line: Codable, Equatable, Hashable, Identifiable {
        var id: String { url }
        var repo: String
        var num: Int
        var title: String
        var url: String
        var who: String
        /// Codex 최근 판정 색. 리뷰가 없으면 nil
        var level: Tone?
        var tags: [Tag]
    }

    /// 위젯과 팝오버 상단의 탭 한 칸
    struct Group: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var count: Int
        var lines: [Line]
    }

    enum DeepLink: Equatable {
        case show
        case open(URL)
    }

    var at: Date
    var org: String
    var title: String
    var review: Int
    var mine: Int
    var ready: Int
    var codex: Int
    var running: Int
    var failed: Int
    var groups: [Group]

    static let empty = WidgetStatus(
        at: .distantPast,
        org: "",
        title: "GH Status",
        review: 0,
        mine: 0,
        ready: 0,
        codex: 0,
        running: 0,
        failed: 0,
        groups: []
    )

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                if let date = isoWithFraction.date(from: text) ?? isoBasic.date(from: text) {
                    return date
                }
            }
            if let seconds = try? container.decode(Double.self) {
                return Date(timeIntervalSinceReferenceDate: seconds)
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid date")
        }
        return d
    }()

    private static let isoWithFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// 갱신 시각(`at`)을 제외한 실질 내용이 같은지 비교한다
    func sameContent(as other: WidgetStatus) -> Bool {
        var lhs = self
        var rhs = other
        lhs.at = .distantPast
        rhs.at = .distantPast
        return lhs == rhs
    }

    /// Info.plist의 AppGroupId를 우선 읽고, 없으면 플랫폼 기본값을 쓴다
    static var groupId: String? {
        if let raw = Bundle.main.object(forInfoDictionaryKey: "AppGroupId") as? String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !trimmed.contains("$(") {
                return trimmed
            }
        }
        #if os(macOS)
        return "7D92AXK55P.dev.junjak.ghstatus"
        #elseif os(iOS)
        return "group.dev.junjak.ghstatus"
        #else
        return nil
        #endif
    }

    /// App Group 공유 컨테이너. CI 임시 서명 등 컨테이너가 없을 때는 로컬 폴더로 안전하게 폴백한다
    static var containerDirectory: URL {
        #if canImport(Darwin)
        if let id = groupId,
           let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) {
            return url
        }
        #endif
        #if os(macOS)
        let home: String
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            home = String(cString: dir)
        } else {
            home = NSHomeDirectory()
        }
        return URL(fileURLWithPath: home)
            .appendingPathComponent("Library/Application Support/GHStatus", isDirectory: true)
        #else
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        #endif
    }

    static var file: URL {
        containerDirectory.appendingPathComponent("status.json")
    }

    static func read(from url: URL = file) -> WidgetStatus? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(WidgetStatus.self, from: data)
    }

    func write(to url: URL = file) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try WidgetStatus.encoder.encode(self)
        try data.write(to: url, options: .atomic)
    }

    /// 스냅샷을 atomic하게 저장하고, 실질 내용이 바뀐 경우에만 위젯 타임라인을 다시 그린다
    @discardableResult
    static func publish(_ status: WidgetStatus, to url: URL = file, reload: Bool = true) throws -> Bool {
        let previous = read(from: url)
        try status.write(to: url)
        let changed = previous.map { !$0.sameContent(as: status) } ?? true
        #if canImport(WidgetKit)
        if reload && changed {
            WidgetCenter.shared.reloadAllTimelines()
        }
        #endif
        return changed
    }

    /// 조직 전환·계정 변경·로그아웃 시 위젯 스냅샷 파일을 즉시 삭제하고 타임라인을 비운다
    @discardableResult
    static func clear(at url: URL = file, reload: Bool = true) -> Bool {
        let existed = FileManager.default.fileExists(atPath: url.path)
        try? FileManager.default.removeItem(at: url)
        #if canImport(WidgetKit)
        if reload && existed {
            WidgetCenter.shared.reloadAllTimelines()
        }
        #endif
        return existed
    }

    /// 당일이면 HH:mm, 다른 날이면 M/d HH:mm을 돌려준다
    static func timestampText(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = calendar.isDate(date, inSameDayAs: now) ? "HH:mm" : "M/d HH:mm"
        return formatter.string(from: date)
    }

    // MARK: 딥링크

    static let showAppURL = URL(string: "ghstatus://show")!

    /// 위젯에서 누른 항목을 안전하게 열기 위한 주소. github.com 화이트리스트를 통과하지 못하면 앱 열기로 폴백한다
    static func openLink(_ target: String) -> URL {
        guard let valid = github(target) else { return showAppURL }
        #if os(iOS)
        return valid
        #else
        var parts = URLComponents()
        parts.scheme = "ghstatus"
        parts.host = "open"
        parts.queryItems = [URLQueryItem(name: "url", value: valid.absoluteString)]
        return parts.url ?? showAppURL
        #endif
    }

    /// ghstatus://open?url=... 및 ghstatus://show 주소를 안전하게 해석한다
    static func parseDeepLink(_ url: URL) -> DeepLink? {
        guard url.scheme == "ghstatus" else { return nil }
        switch url.host {
        case "show":
            return .show
        case "open":
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if let raw = items.first(where: { $0.name == "url" })?.value,
               let valid = github(raw) {
                return .open(valid)
            }
            return nil
        default:
            return nil
        }
    }
}
