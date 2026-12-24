import SwiftUI

@main
struct PhoneApp: App {
    @StateObject private var store = Store()
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(store)
                .onOpenURL { url in
                    if case .open(let target) = WidgetStatus.parseDeepLink(url) {
                        openURL(target)
                    }
                }
        }
        .onChange(of: phase) { _, now in
            if now == .active { store.refreshIfOld() }
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var store: Store
    @State private var tabs: [Kind: Int] = [:]
    @State private var lens = Lens()
    @State private var picking = false
    @State private var setting = Config.org.isEmpty || Token.read() == nil

    private var tab: Int { tabs[store.kind] ?? 0 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Picker("종류", selection: $store.kind) {
                    ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack(spacing: 6) {
                    ForEach(Array(store.kind.tabs.enumerated()), id: \.offset) { index, name in
                        CountTab(name: name, count: store.count(index), on: index == tab) {
                            tabs[store.kind] = index
                            lens.repo = ""
                        }
                    }
                }
                tools
                list
            }
            .padding(.horizontal, 16)
            .navigationTitle(store.title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $lens.query, prompt: "제목, 번호 검색")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("저장소 " + (store.watch.isEmpty ? "전체" : "\(store.watch.count)개")) { picking = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if store.busy {
                        ProgressView()
                    } else {
                        Button { store.refresh(manual: true) } label: { Image(systemName: "arrow.clockwise") }
                            .accessibilityLabel("지금 갱신")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { setting = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("설정")
                }
            }
        }
        .onChange(of: store.kind) { _, _ in lens.repo = "" }
        .sheet(isPresented: $picking, onDismiss: { store.refresh() }) { RepoList() }
        .sheet(isPresented: $setting) { PhoneSettings() }
    }

    private var tools: some View {
        HStack {
            Picker("저장소", selection: $lens.repo) {
                Text("모든 저장소").tag("")
                ForEach(store.repos(tab), id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            Spacer()
            if store.kind == .codex {
                Toggle("내 PR", isOn: $lens.onlyMine).toggleStyle(.button)
            }
            if let at = store.at {
                Text(WidgetStatus.timestampText(at))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("마지막 갱신 시각")
            }
            Button { lens.oldest.toggle() } label: { Image(systemName: lens.oldest ? "arrow.up" : "arrow.down") }
                .accessibilityLabel(lens.oldest ? "오래된 순" : "최근 순")
        }
    }

    private var list: some View {
        let items = store.kind == .action ? [] : store.items(tab, lens)
        let runs = store.kind == .action ? store.actions(tab, lens) : []
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let error = store.error {
                    Text(error).font(.callout).foregroundStyle(.red).padding(.bottom, 8)
                }
                if let note = store.note(tab) {
                    Text(note).font(.caption).foregroundStyle(.secondary).padding(.bottom, 6)
                }
                ForEach(runs) { RunRow(run: $0); Divider() }
                ForEach(items) { item in
                    ItemRow(item: item, pr: store.kind != .issue, codex: store.codex[item.url], detail: store.kind == .codex)
                    Divider()
                }
                if items.isEmpty && runs.isEmpty {
                    Text(store.busy ? "읽는 중입니다" : "조건에 맞는 항목이 없습니다")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                }
            }
        }
        .refreshable { store.refresh(manual: true) }
    }
}

/// 불러올 저장소 고르기. 왼쪽 동그라미를 따라 드래그하면 여러 개가 골라진다.
struct RepoList: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var names: [String] {
        Set(store.names).union(store.prs.map(\.repo)).union(store.watch)
            .filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
            .sorted { $0.lowercased() < $1.lowercased() }
    }

    var body: some View {
        let rows = names
        NavigationStack {
            List(rows, id: \.self, selection: $store.watch) { Text($0) }
                .environment(\.editMode, .constant(.active))
                .searchable(text: $query, prompt: "저장소 이름")
                .navigationTitle("불러올 저장소")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button("전체 선택") { store.watch.formUnion(rows) }
                        Spacer()
                        Button("전체 취소") { store.watch = [] }
                    }
                }
        }
    }
}

struct PhoneSettings: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var org = Config.org
    @State private var title = Config.title
    @State private var token = ""
    @State private var saved = Token.read() != nil
    @State private var problem: String?

    private var valid: Bool {
        org.range(of: "^[A-Za-z0-9][A-Za-z0-9-]*$", options: .regularExpression) != nil && (saved || !token.isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("GitHub 조직") {
                    TextField("예: my-company", text: $org)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    SecureField(saved ? "저장됨. 바꾸려면 새 토큰 입력" : "github_pat_...", text: $token)
                    if saved {
                        Button("토큰 지우기", role: .destructive) {
                            Token.clear()
                            store.clearSession()
                            saved = false
                        }
                    }
                } header: {
                    Text("GitHub 토큰")
                } footer: {
                    Text("fine-grained 토큰을 만들 때 Resource owner를 조직으로 고르고, Pull requests, Issues, Actions, Contents, Commit statuses, Checks 가운데 보이는 항목을 Read-only로 주세요. 토큰은 이 기기의 키체인에만 저장합니다.")
                }
                Section("화면 제목") { TextField("GH Status", text: $title) }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장", action: save).disabled(!valid)
                }
            }
        }
    }

    private func save() {
        do {
            let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { try Token.save(value) }
            store.configure(org: org, title: title)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}
