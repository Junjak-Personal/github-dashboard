import AppKit
import ServiceManagement
import SwiftUI

/// 메뉴 막대 팝오버가 바로 그리는 상태. Screen/index.html의 widget 메시지로 갱신된다.
@MainActor
final class PopoverModel: ObservableObject {
    @Published var status: WidgetStatus
    @Published var hasData: Bool
    @Published var refreshing = false
    @Published var selectedGroupId = "review"
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled

    init() {
        if let saved = WidgetStatus.read() {
            self.status = saved
            self.hasData = true
        } else {
            self.status = .empty
            self.hasData = false
        }
    }

    var currentGroup: WidgetStatus.Group? {
        status.groups.first { $0.id == selectedGroupId } ?? status.groups.first
    }

    func update(_ next: WidgetStatus) {
        status = next
        hasData = true
        refreshing = false
        if !next.groups.contains(where: { $0.id == selectedGroupId }), let first = next.groups.first {
            selectedGroupId = first.id
        }
    }

    func clear() {
        status = .empty
        hasData = false
        refreshing = false
        selectedGroupId = "review"
    }

    func syncLoginState() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

struct PopoverView: View {
    @ObservedObject var model: PopoverModel
    let onRefresh: () -> Void
    let onOpenMain: () -> Void
    let onOpenSettings: () -> Void
    let onOpenURL: (URL) -> Void
    let onToggleLogin: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.hasData {
                tabs
                Divider()
                list
            } else {
                emptyState
            }
            Divider()
            footer
        }
        .frame(width: 420, height: 560)
        .onAppear { model.syncLoginState() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(model.status.title)
                        .font(.headline)
                        .lineLimit(1)
                    if !model.status.org.isEmpty {
                        Text(model.status.org)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                            .lineLimit(1)
                    }
                }
                HStack(spacing: 6) {
                    if model.hasData {
                        Text(WidgetStatus.timestampText(model.status.at))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    } else {
                        Text("데이터 대기 중")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if model.status.running > 0 {
                        Badge(tag: Tag(text: "Actions 실행 \(model.status.running)", tone: .gray))
                            .font(.caption2)
                    }
                    if model.status.failed > 0 {
                        Badge(tag: Tag(text: "실패 \(model.status.failed)", tone: .red))
                            .font(.caption2)
                    }
                }
            }
            Spacer(minLength: 4)
            Button {
                model.refreshing = true
                onRefresh()
            } label: {
                if model.refreshing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.borderless)
            .disabled(model.refreshing)
            .help("지금 갱신")
            .accessibilityLabel("지금 갱신")

            Button(action: onOpenMain) {
                Label("큰 창", systemImage: "macwindow")
                    .font(.caption)
                    .fontWeight(.semibold)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("큰 창으로 열기")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var tabs: some View {
        HStack(spacing: 6) {
            ForEach(model.status.groups.prefix(4)) { group in
                let selected = group.id == model.currentGroup?.id
                Button {
                    model.selectedGroupId = group.id
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(String(group.count))
                            .font(.title3.bold())
                            .monospacedDigit()
                        Text(group.name)
                            .font(.caption2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(selected ? Color.accentColor : Color.primary.opacity(0.07))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var list: some View {
        let rows = model.currentGroup?.lines ?? []
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if rows.isEmpty {
                    Text((model.currentGroup?.name ?? "목록") + "에 PR이 없습니다")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                } else {
                    ForEach(rows) { line in
                        PopoverRow(line: line) {
                            if let url = github(line.url) { onOpenURL(url) }
                        }
                        Divider().padding(.leading, 14)
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.triangle.pull")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("아직 불러온 PR 목록이 없습니다")
                .font(.headline)
            Text("큰 창에서 조직을 설정하거나 지금 갱신을 눌러 주세요.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 8) {
                Button("큰 창 열기", action: onOpenMain).buttonStyle(.borderedProminent)
                Button("설정 열기", action: onOpenSettings).buttonStyle(.bordered)
            }
            .controlSize(.small)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("큰 창 열기", action: onOpenMain)
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("설정 열기", action: onOpenSettings)
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                onToggleLogin()
                model.syncLoginState()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: model.launchAtLogin ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(model.launchAtLogin ? Color.accentColor : Color.secondary)
                    Text("자동 실행")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("로그인할 때 자동 실행")
            Button("종료", action: onQuit)
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

private struct PopoverRow: View {
    let line: WidgetStatus.Line
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Dot(tone: line.level)
                    Text(line.title)
                        .font(.callout)
                        .fontWeight(.medium)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                if !line.tags.isEmpty {
                    TagLine(tags: line.tags)
                }
                HStack(spacing: 6) {
                    Text("\(line.repo) #\(line.num)")
                    if !line.who.isEmpty {
                        Text("·")
                        Text(line.who)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(hovered ? Color.primary.opacity(0.06) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}
