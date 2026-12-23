import AppIntents
import SwiftUI
import WidgetKit

private let selectedListKey = "widget.selectedList"

struct StatusEntry: TimelineEntry {
    let date: Date
    let status: WidgetStatus?
    var list = UserDefaults.standard.string(forKey: selectedListKey) ?? "review"

    var group: WidgetStatus.Group? {
        status?.groups.first { $0.id == list } ?? status?.groups.first
    }
}

/// 위젯 위쪽 탭을 누르면 그 목록으로 바꾼다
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
        UserDefaults.standard.set(list, forKey: selectedListKey)
        return .result()
    }
}

struct Provider: TimelineProvider {
    private var sample: WidgetStatus {
        WidgetStatus(
            at: Date(),
            org: "acme",
            title: "GH Status",
            review: 3,
            mine: 4,
            ready: 2,
            codex: 1,
            running: 1,
            failed: 0,
            groups: [
                WidgetStatus.Group(id: "review", name: "리뷰 요청", count: 3, lines: [
                    WidgetStatus.Line(repo: "web", num: 142, title: "목록 조회 속도 개선", url: "https://github.com/acme/web/pull/142", who: "kim", level: .amber, tags: [Tag(text: "Codex 중간 1", tone: .amber), Tag(text: "재리뷰 대기", tone: .gray)]),
                    WidgetStatus.Line(repo: "api", num: 88, title: "로그인 화면 오류 수정", url: "https://github.com/acme/api/pull/88", who: "park", level: .green, tags: []),
                ]),
                WidgetStatus.Group(id: "mine", name: "내 PR", count: 4, lines: []),
                WidgetStatus.Group(id: "ready", name: "머지 가능", count: 2, lines: []),
                WidgetStatus.Group(id: "codex", name: "Codex 대응", count: 1, lines: []),
            ]
        )
    }

    func placeholder(in context: Context) -> StatusEntry {
        StatusEntry(date: Date(), status: sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) {
        let current = WidgetStatus.read() ?? (context.isPreview ? sample : nil)
        completion(StatusEntry(date: Date(), status: current))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StatusEntry>) -> Void) {
        let entry = StatusEntry(date: Date(), status: WidgetStatus.read())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60))))
    }
}

private struct Figure: View {
    @Environment(\.colorScheme) private var scheme
    let name: String
    let value: Int
    var hot = false

    var body: some View {
        HStack {
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(String(value))
                .bold()
                .monospacedDigit()
                .foregroundStyle(hot && value > 0 ? Tone.red.dotColor(dark: scheme == .dark) : Color.primary)
        }
        .font(.caption)
        .lineLimit(1)
    }
}

private struct Numbers: View {
    let status: WidgetStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text("리뷰 요청").font(.caption).foregroundStyle(.secondary)
                if !status.org.isEmpty {
                    Spacer(minLength: 2)
                    Text(status.org).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
            Text(String(status.review))
                .font(.system(size: 36, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Figure(name: "내 PR", value: status.mine)
            Figure(name: "머지 가능", value: status.ready)
            if status.failed > 0 {
                Figure(name: "실패", value: status.failed, hot: true)
            } else if status.running > 0 {
                Figure(name: "실행 중", value: status.running)
            } else {
                Figure(name: "Codex", value: status.codex)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct LineView: View {
    let line: WidgetStatus.Line

    var body: some View {
        Link(destination: WidgetStatus.openLink(line.url)) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Dot(tone: line.level)
                    Text(line.title)
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                // 표식이 자리를 먼저 차지하고, 저장소 이름이 남은 폭에 맞춰 줄어든다
                HStack(spacing: 4) {
                    ForEach(line.tags.prefix(3), id: \.self) { Badge(tag: $0).fixedSize() }
                    Text(line.repo + " #" + String(line.num))
                        .foregroundStyle(.secondary)
                        .truncationMode(.middle)
                }
                .font(.system(size: 9.5))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
            }
        }
    }
}

private struct Lines: View {
    let entry: StatusEntry
    let limit: Int
    var columns = 1

    var body: some View {
        let rows = Array((entry.group?.lines ?? []).prefix(limit * columns))
        VStack(alignment: .leading, spacing: 6) {
            if rows.isEmpty {
                Text((entry.group?.name ?? "목록") + "에 PR이 없습니다")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(0..<columns, id: \.self) { column in
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(rows.dropFirst(column * limit).prefix(limit)) { LineView(line: $0) }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// 큰 위젯: 상단 헤더 + 4개 탭 버튼 + PR 목록 (macOS ExtraLarge는 2열)
private struct Board: View {
    let entry: StatusEntry
    let status: WidgetStatus
    let columns: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(status.org.isEmpty ? status.title : "\(status.title) · \(status.org)")
                    .font(.caption)
                    .bold()
                    .lineLimit(1)
                if status.running > 0 {
                    Badge(tag: Tag(text: "실행 \(status.running)", tone: .gray)).font(.caption2)
                }
                if status.failed > 0 {
                    Badge(tag: Tag(text: "실패 \(status.failed)", tone: .red)).font(.caption2)
                }
                Spacer(minLength: 4)
                Text(status.at, format: .dateTime.hour().minute())
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Link(destination: WidgetStatus.showAppURL) {
                    Text("앱 열기")
                        .font(.caption2)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.accentColor)
                }
            }
            HStack(spacing: 6) {
                ForEach(status.groups.prefix(4)) { group in
                    let on = group.id == entry.group?.id
                    Button(intent: ShowList(group.id)) {
                        HStack(spacing: 4) {
                            Text(group.name).font(.caption2).minimumScaleFactor(0.75)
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
            Lines(entry: entry, limit: 6, columns: columns)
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
                    HStack(alignment: .top, spacing: 12) {
                        Numbers(status: status).frame(width: 102)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 4) {
                                Text(entry.group?.name ?? "리뷰 요청")
                                    .font(.caption2)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 4)
                                Text(status.at, format: .dateTime.hour().minute())
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(.tertiary)
                            }
                            Lines(entry: entry, limit: 3)
                        }
                    }
                default:
                    #if os(macOS)
                    Board(entry: entry, status: status, columns: family == .systemExtraLarge ? 2 : 1)
                    #else
                    Board(entry: entry, status: status, columns: 1)
                    #endif
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.pull")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    #if os(macOS)
                    Text("메뉴 막대의 GH Status를 먼저 실행해 주세요")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    #else
                    Text("GH Status 앱을 열어 조직과 토큰을 설정해 주세요")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    #endif
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .containerBackground(.background, for: .widget)
        .widgetURL(WidgetStatus.showAppURL)
    }
}

@main
struct StatusWidget: Widget {
    #if os(macOS)
    private let families: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge]
    #else
    private let families: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge]
    #endif

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GHStatus", provider: Provider()) { StatusView(entry: $0) }
            .configurationDisplayName("GH Status")
            .description("PR 목록과 Codex 판정, 검사 상태를 보여 줍니다.")
            .supportedFamilies(families)
    }
}
