import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Desk.restore()
    }

    /// 위젯에서 누른 항목을 브라우저로 연다
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "ghstatus" {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if let target = items.first(where: { $0.name == "url" })?.value { openGitHub(target) }
        }
    }
}

@main
struct GHStatusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = Store.shared

    var body: some Scene {
        MenuBarExtra {
            ContentView(inMenu: true)
                .environmentObject(store)
                .frame(width: 440, height: 620)
        } label: {
            Image(systemName: "arrow.triangle.pull")
            Text(String(store.reviewCount))
        }
        .menuBarExtraStyle(.window)

        Window("GH Status", id: "main") {
            ContentView(inMenu: false).environmentObject(store)
        }
        .defaultSize(width: 720, height: 760)
        .handlesExternalEvents(matching: []) // 위젯 링크가 이 창을 띄우지 않게
    }
}
