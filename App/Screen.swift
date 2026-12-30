import AppKit
import UserNotifications
import WebKit

/// 메뉴 막대에 보일 숫자와 PR. 화면이 정해서 보낸다
struct Tray {
    var what = "리뷰 요청"
    var count = 0
    var show = true
    var items: [(text: String, url: URL)] = []
    var line: String { count == 0 ? what + " 없음" : what + " \(count)건" }
}

/// 빌드 검사용 화면 기록
struct Capture {
    let file: String
    let org: String
    let kind: String
}

/// Screen/index.html을 띄우고 gh 실행, 메뉴 막대, 알림을 이어 준다. 화면은 윈도우 앱과 같은 파일이다.
@MainActor
final class Screen: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    private static let scheme = "ghstatus-app" // 앱 안에서만 쓰는 주소
    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("GHStatus")

    let view: WKWebView
    var onTray: (Tray) -> Void = { _ in }
    var onWidget: (WidgetStatus) -> Void = { _ in }
    var onClearWidget: () -> Void = {}
    var onPin: (Bool) -> Void = { _ in }
    var onTitle: (String) -> Void = { _ in }
    var onUpdateState: ([String: Any]) -> Void = { _ in }
    private let capture: Capture?
    private let updater: AppUpdater
    private var timer: Timer?
    private var titles: NSKeyValueObservation?
    private var awake: NSObjectProtocol?

    init(capture: Capture?) {
        self.capture = capture
        self.updater = AppUpdater(capturing: capture != nil)
        let setup = WKWebViewConfiguration()
        setup.setURLSchemeHandler(Page(), forURLScheme: Screen.scheme)
        setup.preferences.inactiveSchedulingPolicy = .none // 창을 닫아 둬도 갱신과 알림이 멈추지 않게
        if capture != nil { setup.websiteDataStore = .nonPersistent() }
        view = WKWebView(frame: .zero, configuration: setup)
        super.init()
        setup.userContentController.add(self, name: "host")
        if let old = Screen.settings() {
            setup.userContentController.addUserScript(WKUserScript(source: "window.fromOld = " + old, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        view.navigationDelegate = self
        view.uiDelegate = self
        updater.onChange = { [weak self] payload in
            self?.send(["op": "updateState", "state": payload])
            self?.onUpdateState(payload)
        }
        titles = view.observe(\.title) { [weak self] view, _ in
            Task { @MainActor in
                if let title = view.title, !title.isEmpty { self?.onTitle(title) }
            }
        }
    }

    /// 전에 쓰던 화면이 남긴 설정. 이 앱에 설정이 아직 없을 때만 화면이 가져다 쓴다
    private static func settings() -> String? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("import.json")),
              let json = try? JSONSerialization.jsonObject(with: data),
              let clean = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return String(decoding: clean, as: UTF8.self)
    }

    func start() {
        var page = URLComponents()
        page.scheme = Screen.scheme
        page.host = "screen"
        page.path = "/index.html"
        if let capture { page.queryItems = [URLQueryItem(name: "org", value: capture.org), URLQueryItem(name: "kind", value: capture.kind)] }
        view.load(URLRequest(url: page.url!))
        awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "PR 갱신")
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.send(["op": "tick"]) }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        updater.start()
    }

    func checkForUpdates(manual: Bool) {
        Task { @MainActor in
            await updater.checkForUpdates(manual: manual)
        }
    }

    func send(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        view.evaluateJavaScript("window.fromApp && fromApp(" + String(decoding: data, as: UTF8.self) + "); 0")
    }

    // MARK: 화면에서 온 말

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.frameInfo.securityOrigin.protocol == Screen.scheme,
              let text = message.body as? String,
              let m = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let op = m["op"] as? String else { return }
        switch op {
        case "gh":
            answer(m) { await Gh.run(m["path"] as? String ?? "", input: m["input"] as? String) }
        case "orgs":
            answer(m) { await Gh.orgs() }
        case "probeServices":
            let id = m["id"] as? Int ?? 0
            let urls = m["urls"] as? [String] ?? []
            Task { @MainActor in
                let results = await ServiceProbe.probeMany(urls)
                send(["op": "services", "id": id, "results": results])
            }
        case "openService":
            if let url = m["url"] as? String { ServiceProbe.open(url) }
        case "review":
            let rawInputs = m["inputs"] as? [String: Any] ?? [:]
            let inputs = rawInputs.reduce(into: [String: String]()) { acc, pair in
                acc[pair.key] = String(describing: pair.value)
            }
            answer(m) {
                await Gh.review(
                    mode: m["mode"] as? String ?? "team",
                    repo: m["repo"] as? String ?? "",
                    number: m["num"] as? Int ?? 0,
                    team: m["team"] as? String ?? "",
                    assigned: m["must"] as? Bool ?? true,
                    workflow: m["workflow"] as? String ?? "",
                    ref: m["ref"] as? String ?? "main",
                    inputs: inputs,
                    commentBody: m["commentBody"] as? String ?? ""
                )
            }
        case "allow":
            answer(m) {
                let yes = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                return Gh.Reply(code: yes == true ? 0 : 1)
            }
        case "notify":
            let note = UNMutableNotificationContent()
            note.body = m["text"] as? String ?? ""
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: note, trigger: nil))
        case "tray":
            let rows = m["items"] as? [[String: Any]] ?? []
            onTray(Tray(what: m["what"] as? String ?? "리뷰 요청", count: m["count"] as? Int ?? 0, show: m["show"] as? Bool ?? true, items: rows.compactMap { row in
                guard let text = row["text"] as? String, let url = URL(string: row["url"] as? String ?? "") else { return nil }
                return (text: text, url: url)
            }))
        case "widget":
            if let payload = m["status"],
               let data = try? JSONSerialization.data(withJSONObject: payload),
               let status = try? WidgetStatus.decoder.decode(WidgetStatus.self, from: data) {
                onWidget(status)
            }
        case "clearWidget":
            onClearWidget()
        case "pin":
            onPin(m["on"] as? Bool ?? false)
        case "zoom":
            view.pageZoom = min(max(m["size"] as? Double ?? 1, 0.5), 2)
        case "getUpdateState":
            updater.publishState()
        case "checkUpdate":
            let manual = m["manual"] as? Bool ?? true
            Task { @MainActor in
                await updater.checkForUpdates(manual: manual)
            }
        case "installUpdate":
            Task { @MainActor in
                await updater.installUpdate()
            }
        case "openReleaseUrl":
            updater.openReleasePage(m["url"] as? String)
        case "loaded":
            if let capture { Task { await save(capture) } }
        default:
            break
        }
    }

    private func answer(_ m: [String: Any], _ work: @escaping @MainActor () async -> Gh.Reply) {
        let id = m["id"] as? Int ?? 0
        Task { @MainActor in
            let r = await work()
            send(["op": "gh", "id": id, "code": Int(r.code), "stdout": r.out, "stderr": r.err])
        }
    }

    private func save(_ capture: Capture) async {
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let text = try? await view.evaluateJavaScript("document.documentElement.scrollWidth - innerWidth + '\\n' + document.body.innerText") as? String
        try? (text ?? "").write(toFile: capture.file + ".txt", atomically: true, encoding: .utf8)
        if let image = try? await view.takeSnapshot(configuration: nil), let tiff = image.tiffRepresentation {
            try? NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: capture.file))
        }
        exit(0)
    }

    // MARK: 링크는 github.com만 브라우저로 연다

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if url.scheme == Screen.scheme { return .allow }
        if action.navigationType == .linkActivated { openGitHub(url) }
        return .cancel
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { openGitHub(url) }
        return nil
    }

    /// 화면 프로세스가 죽으면 다시 연다
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }
}

/// 앱에 든 index.html 하나만 내준다
private final class Page: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, url.path == "/index.html",
              let file = Bundle.main.url(forResource: "index", withExtension: "html"), let data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        task.didReceive(URLResponse(url: url, mimeType: "text/html", expectedContentLength: data.count, textEncodingName: "utf-8"))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
