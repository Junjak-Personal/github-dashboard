import SwiftUI
import ServiceManagement

func openGitHub(_ text: String) {
    if let url = Status.github(text) { NSWorkspace.shared.open(url) }
}

struct ContentView: View {
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow
    let inMenu: Bool

    @State private var tabs: [Kind: Int] = [:]
    @State private var lens = Lens()
    @State private var picking = false
    @State private var setting = Config.org.isEmpty
    @State private var desk = Desk.on
    @State private var atLogin = SMAppService.mainApp.status == .enabled

    private var tab: Int { tabs[store.kind] ?? 0 }

    var body: some View {
        VStack(spacing: 10) {
            header
            if let error = store.error {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            if setting {
                SettingsForm(done: { setting = false })
            } else if picking {
                RepoPicker(done: { picking = false; store.refresh() })
            } else {
                kinds
                counts
                tools
                GeometryReader { space in
                    HStack(alignment: .top, spacing: 14) {
                        list
                        if space.size.width > 760 { side.frame(width: 290) }
                    }
                }
            }
        }
        .onChange(of: store.kind) { _, _ in lens.repo = ""; lens.who = "" }
        .padding(12)
        .frame(minWidth: 400, idealWidth: 440, minHeight: 460, idealHeight: 620)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(store.title).font(.headline).lineLimit(1)
            Spacer()
            if let at = store.at {
                Text(at, format: .dateTime.hour().minute())
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .help("마지막 갱신 시각. 5분마다 자동으로 갱신합니다")
            }
            Button {
                store.refresh()
            } label: {
                if store.busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .disabled(store.busy)
            .help("지금 갱신")
            Menu {
                if inMenu {
                    Button("큰 창으로 열기") {
                        openWindow(id: "main")
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
                Toggle("바탕화면에 크게 고정", isOn: $desk)
                Button("설정") { setting = true }
                Toggle("로그인할 때 자동 실행", isOn: $atLogin)
                Divider()
                Button("종료") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .onAppear { desk = Desk.on }
        .onChange(of: desk) { _, on in
            if on != Desk.on { Desk.on = on }
        }
        .onChange(of: atLogin) { _, on in
            do {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                store.error = "자동 실행 설정을 바꾸지 못했습니다: " + error.localizedDescription
            }
        }
    }

    private var kinds: some View {
        HStack {
            Picker("종류", selection: $store.kind) {
                ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
            Button("불러올 저장소: " + (store.watch.isEmpty ? "전체" : "\(store.watch.count)개")) { picking = true }
        }
    }

    private var counts: some View {
        HStack(spacing: 6) {
            ForEach(Array(store.kind.tabs.enumerated()), id: \.offset) { index, name in
                CountTab(name: name, count: store.count(index), on: index == tab) {
                    tabs[store.kind] = index
                    lens.repo = ""
                    lens.who = ""
                }
            }
        }
    }

    private var tools: some View {
        HStack(spacing: 6) {
            TextField("제목, 번호 검색", text: $lens.query).textFieldStyle(.roundedBorder)
            Picker("저장소", selection: $lens.repo) {
                Text("모든 저장소").tag("")
                ForEach(store.repos(tab), id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .frame(maxWidth: 150)
            if store.kind == .codex {
                Toggle("내 PR", isOn: $lens.onlyMine).fixedSize()
            }
            Button {
                lens.oldest.toggle()
            } label: {
                Image(systemName: lens.oldest ? "arrow.up" : "arrow.down")
            }
            .help(lens.oldest ? "오래된 순. 누르면 최근 순" : "최근 순. 누르면 오래된 순")
        }
    }

    private var side: some View {
        // 자기 막대를 고른 뒤에도 나머지를 볼 수 있게, 각 막대는 자기 조건을 뺀 목록으로 센다
        var anyRepo = lens
        anyRepo.repo = ""
        var anyWho = lens
        anyWho.who = ""
        let runs = store.kind == .action
        return VStack(spacing: 12) {
            Bars(title: "저장소별", names: runs ? store.actions(tab, anyRepo).map(\.repo) : store.items(tab, anyRepo).map(\.repo), picked: $lens.repo)
            Bars(title: "작성자별", names: runs ? store.actions(tab, anyWho).map(\.who) : store.items(tab, anyWho).map(\.who), picked: $lens.who)
        }
    }

    private var list: some View {
        let items = store.kind == .action ? [] : store.items(tab, lens)
        let runs = store.kind == .action ? store.actions(tab, lens) : []
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let note = store.note(tab) {
                    Text(note).font(.caption).foregroundStyle(.secondary).padding(.bottom, 6)
                }
                if store.kind == .action {
                    ForEach(runs) { RunRow(run: $0); Divider() }
                    if runs.isEmpty { empty }
                } else {
                    ForEach(items) { item in
                        ItemRow(item: item, pr: store.kind != .issue, codex: store.codex[item.url], detail: store.kind == .codex)
                        Divider()
                    }
                    if items.isEmpty { empty }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var empty: some View {
        Text(store.busy ? "읽는 중입니다" : "조건에 맞는 항목이 없습니다")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
    }
}

/// 불러올 저장소 고르기. 누르거나 드래그해서 여러 개를 고른다.
struct RepoPicker: View {
    @EnvironmentObject var store: Store
    let done: () -> Void

    @State private var query = ""
    @State private var before: Set<String>?
    private let height: CGFloat = 28

    private var names: [String] {
        Set(store.names).union(store.prs.map(\.repo)).union(store.watch)
            .filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
            .sorted { $0.lowercased() < $1.lowercased() }
    }

    var body: some View {
        let rows = names
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("불러올 저장소").font(.headline)
                Spacer()
                Button("완료", action: done).keyboardShortcut(.defaultAction)
            }
            Text("고른 저장소만 목록과 위젯에 나옵니다. 고른 것이 없으면 전체입니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                TextField("저장소 이름", text: $query).textFieldStyle(.roundedBorder)
                Button("전체 선택") { store.watch.formUnion(rows) }
                Button("전체 취소") { store.watch = [] }
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(rows, id: \.self) { name in
                        row(name)
                    }
                }
                .contentShape(Rectangle())
                .gesture(drag(rows))
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func row(_ name: String) -> some View {
        let on = store.watch.contains(name)
        return HStack(spacing: 8) {
            Image(systemName: on ? "checkmark.square.fill" : "square")
                .foregroundStyle(on ? Color.accentColor : Color.secondary)
            Text(name).lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: height)
        .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.accentColor.opacity(0.15) : Color.clear))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction {
            if on { store.watch.remove(name) } else { store.watch.insert(name) }
        }
    }

    private func drag(_ rows: [String]) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard !rows.isEmpty else { return }
                let from = index(value.startLocation.y, rows.count)
                let to = index(value.location.y, rows.count)
                let start = before ?? store.watch
                if before == nil { before = start }
                let span = Set(rows[min(from, to)...max(from, to)])
                let next = start.contains(rows[from]) ? start.subtracting(span) : start.union(span)
                if next != store.watch { store.watch = next }
            }
            .onEnded { _ in before = nil }
    }

    private func index(_ y: CGFloat, _ count: Int) -> Int {
        min(max(Int(y / height), 0), count - 1)
    }
}

struct SettingsForm: View {
    @EnvironmentObject var store: Store
    let done: () -> Void

    @State private var org = Config.org
    @State private var title = Config.title

    private var valid: Bool {
        org.range(of: "^[A-Za-z0-9][A-Za-z0-9-]*$", options: .regularExpression) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("GitHub 조직").font(.headline)
            TextField("예: my-company", text: $org).textFieldStyle(.roundedBorder)
            Text("이 Mac의 gh로 이 조직의 PR, 이슈, Actions를 읽습니다. 조회만 합니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("화면 제목").font(.headline)
            TextField("GH Status", text: $title).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("저장") {
                    store.configure(org: org, title: title)
                    done()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!valid)
            }
            Spacer()
        }
    }
}
