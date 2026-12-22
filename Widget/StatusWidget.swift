import SwiftUI
import WidgetKit

struct StatusEntry: TimelineEntry {
    let date: Date
    let status: Status?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> StatusEntry {
        StatusEntry(date: Date(), status: Status(at: Date(), review: 3, mine: 5, running: 1, failed: 0, lines: []))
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

struct Lines: View {
    let status: Status
    let limit: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(status.lines.prefix(limit), id: \.self) { line in
                Link(destination: Status.link(line.url)) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(line.title).font(.caption).fontWeight(.medium).lineLimit(1)
                        Text(line.repo + " #" + String(line.num)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            if status.lines.isEmpty {
                Text("리뷰 요청이 없습니다").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(status.at, format: .dateTime.month().day().hour().minute())
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct StatusView: View {
    @Environment(\.widgetFamily) private var family
    let entry: StatusEntry

    var body: some View {
        Group {
            if let status = entry.status {
                if family == .systemSmall {
                    Numbers(status: status)
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        Numbers(status: status).frame(width: 100)
                        Lines(status: status, limit: 3)
                    }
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
            .description("리뷰 요청, 내 PR, Actions 상태를 보여 줍니다.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
