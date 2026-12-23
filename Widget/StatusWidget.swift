import AppIntents
import SwiftUI
import WidgetKit

struct StatusEntry: TimelineEntry {
    let date: Date
    let status: Status?
    var list = UserDefaults.standard.string(forKey: "list") ?? "mine"

    var group: Status.Group? {
        status?.groups.first { $0.id == list } ?? status?.groups.first
    }
}

/// 위젯 위쪽 칸을 누르면 그 목록으로 바꾼다
struct ShowList: AppIntent {
    static let title: LocalizedStringResource = "목록 바꾸기"
    static let isDiscoverable = false

    @Parameter(title: "목록")
    var list: String

    init() {}

    init(_ list: String) {
        self.list = list
    }

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(list, forKey: "list")
        return .result()
    }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> StatusEntry {
        StatusEntry(date: Date(), status: Status(at: Date(), review: 3, mine: 5, running: 1, failed: 0, groups: []))
    }

    func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) {
        completion(StatusEntry(date: Date(), status: Status.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StatusEntry>) -> Void) {
        let entry = StatusEntry(date: Date(), status: Status.read())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60))))
    }
}

struct Figure: View {
    let name: String
    let value: Int
    var hot = false

    var body: some View {
        HStack {
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(String(value)).bold().monospacedDigit().foregroundStyle(hot && value > 0 ? Color.red : Color.primary)
        }
        .font(.caption)
    }
}

struct Numbers: View {
    let status: Status

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("리뷰 요청").font(.caption).foregroundStyle(.secondary)
            Text(String(status.review)).font(.system(size: 38, weight: .bold)).monospacedDigit()
            Spacer(minLength: 0)
            Figure(name: "내 PR", value: status.mine)
            Figure(name: "실행 중", value: status.running)
            Figure(name: "실패", value: status.failed, hot: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct LineView: View {
    let line: Status.Line

    var body: some View {
        Link(destination: Status.link(line.url)) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Dot(tone: line.level)
                    Text(line.title).font(.caption).fontWeight(.semibold).lineLimit(1)
                }
                // 표식이 자리를 먼저 차지하고, 저장소 이름이 남은 폭에 맞춰 줄어든다
                HStack(spacing: 4) {
                    ForEach(line.tags.prefix(3), id: \.self) { Badge(tag: $0).fixedSize() }
                    Text(line.repo + " #" + String(line.num)).foregroundStyle(.secondary).truncationMode(.middle)
                }
                .font(.system(size: 9.5))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
            }
        }
    }
}

struct Lines: View {
    let entry: StatusEntry
    let status: Status
    let limit: Int
    var columns = 1

    var body: some View {
        let rows = Array((entry.group?.lines ?? []).prefix(limit * columns))
        VStack(alignment: .leading, spacing: 6) {
            if rows.isEmpty {
                Text((entry.group?.name ?? "목록") + "에 PR이 없습니다").font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 18) {
                ForEach(0..<columns, id: \.self) { column in
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(rows.dropFirst(column * limit).prefix(limit), id: \.url) { LineView(line: $0) }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// 큰 위젯: 위에 네 칸, 아래에 고른 칸의 PR 목록
struct Board: View {
    let entry: StatusEntry
    let status: Status
    let columns: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text("GitHub PR").font(.caption).bold()
                if status.running > 0 { Badge(tag: Tag(text: "Actions 실행 중 \(status.running)", tone: .blue)).font(.caption2) }
                if status.failed > 0 { Badge(tag: Tag(text: "Actions 실패 \(status.failed)", tone: .red)).font(.caption2) }
                Spacer(minLength: 0)
                Text(status.at, format: .dateTime.hour().minute()).font(.caption2).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            HStack(spacing: 6) {
                ForEach(status.groups) { group in
                    let on = group.id == entry.group?.id
                    Button(intent: ShowList(group.id)) {
                        HStack(spacing: 4) {
                            Text(group.name).font(.caption2).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            Text(String(group.count)).font(.callout).bold().monospacedDigit()
                        }
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                        .foregroundStyle(on ? Color.white : Color.primary)
                        .background(RoundedRectangle(cornerRadius: 7).fill(on ? Color.accentColor : Color.primary.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
            }
            Lines(entry: entry, status: status, limit: 6, columns: columns)
        }
    }
}

struct StatusView: View {
    @Environment(\.widgetFamily) private var family
    let entry: StatusEntry

    var body: some View {
        Group {
            if let status = entry.status {
                switch family {
                case .systemSmall:
                    Numbers(status: status)
                case .systemMedium:
                    HStack(alignment: .top, spacing: 14) {
                        Numbers(status: status).frame(width: 100)
                        Lines(entry: entry, status: status, limit: 3)
                    }
                default:
                    Board(entry: entry, status: status, columns: family == .systemExtraLarge ? 2 : 1)
                }
            } else {
                Text("메뉴 막대의 GH Status를 먼저 실행해 주세요")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .containerBackground(.background, for: .widget)
        .widgetURL(Status.link("https://github.com/pulls/review-requested"))
    }
}

@main
struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GHStatus", provider: Provider()) { StatusView(entry: $0) }
            .configurationDisplayName("GH Status")
            .description("PR 목록과 Codex 판정, 검사 상태를 보여 줍니다.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}
