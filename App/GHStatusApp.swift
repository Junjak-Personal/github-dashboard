import AppKit
import Carbon
import ServiceManagement
import SwiftUI

@main
enum Main {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

func openGitHub(_ url: URL) {
    if let valid = github(url.absoluteString) { NSWorkspace.shared.open(valid) }
}

/// 메뉴 막대 아이콘(좌클릭 팝오버·우클릭 빠른 메뉴)과 큰 창 하나. 창을 닫아도 메뉴 막대에 남아 계속 갱신한다.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var item: NSStatusItem?
    private var window: NSWindow?
    private var screen: Screen?
    private var tray = Tray()
    private var availableUpdateTag: String?
    private let popover = NSPopover()
    private let popoverModel = PopoverModel()
    private var capturing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // --capture 파일 조직 탭: 빌드 검사에서 화면을 그림과 글로 남기고 끝낸다
        let args = CommandLine.arguments
        let capture = args.count == 5 && args[1] == "--capture" ? Capture(file: args[2], org: args[3], kind: args[4]) : nil
        capturing = capture != nil
        let quiet = startedAtLogin()

        NSApp.mainMenu = mainMenu()
        let screen = Screen(capture: capture)
        screen.onTray = { [weak self] in self?.show($0) }
        screen.onWidget = { [weak self] status in self?.syncWidget(status) }
        screen.onClearWidget = { [weak self] in self?.clearWidget() }
        screen.onPin = { [weak self] in self?.pin($0) }
        screen.onTitle = { [weak self] in self?.window?.title = $0 }
        screen.onUpdateState = { [weak self] state in
            let st = state["status"] as? String
            let tag = state["tagName"] as? String
            self?.availableUpdateTag = (st == "available" && !(tag ?? "").isEmpty) ? tag : nil
        }
        self.screen = screen

        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = NSSize(width: 420, height: 560)
        popover.contentViewController = NSHostingController(rootView: PopoverView(
            model: popoverModel,
            onRefresh: { [weak self] in self?.refresh() },
            onOpenMain: { [weak self] in self?.openFromPopover() },
            onOpenSettings: { [weak self] in self?.openSettingsFromPopover() },
            onOpenURL: { [weak self] url in
                self?.popover.performClose(nil)
                openGitHub(url)
            },
            onToggleLogin: { [weak self] in self?.toggleLogin() },
            onQuit: { [weak self] in self?.quit() }
        ))

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "GH Status"
        window.minSize = NSSize(width: 360, height: 420)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = screen.view
        window.center()
        if capture == nil { window.setFrameAutosaveName("main") } // 옮긴 자리와 크기를 기억한다
        self.window = window

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "arrow.triangle.pull", accessibilityDescription: "GH Status")
        item.button?.imagePosition = .imageLeading
        item.button?.target = self
        item.button?.action = #selector(pressed)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        self.item = item

        screen.start()
        if !quiet { open() }
    }

    /// 로그인할 때 자동으로 켜졌으면 창은 열지 않는다
    private func startedAtLogin() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    // MARK: 창

    @objc private func open() {
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func hide() {
        window?.orderOut(nil)
        NSApp.setActivationPolicy(.accessory) // 창이 없으면 Dock에서 빠지고 메뉴 막대에만 남는다
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        open()
        return true
    }

    /// 위젯에서 누른 ghstatus://open?url=... 및 ghstatus://show 링크를 처리한다
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard let link = WidgetStatus.parseDeepLink(url) else { continue }
            switch link {
            case .open(let target):
                openGitHub(target)
            case .show:
                open()
            }
        }
    }

    private func pin(_ on: Bool) {
        window?.level = on ? .floating : .normal
        window?.collectionBehavior = on ? [.canJoinAllSpaces] : []
    }

    // MARK: 메뉴 막대 · 팝오버 · 위젯

    private func syncWidget(_ status: WidgetStatus) {
        popoverModel.update(status)
        if !capturing {
            _ = try? WidgetStatus.publish(status)
        }
    }

    private func clearWidget() {
        popoverModel.clear()
        show(Tray())
        if !capturing {
            WidgetStatus.clear()
        }
    }

    private func openFromPopover() {
        popover.performClose(nil)
        open()
    }

    private func openSettingsFromPopover() {
        popover.performClose(nil)
        open()
        screen?.send(["op": "prefs"])
    }

    private func show(_ next: Tray) {
        tray = next
        item?.button?.title = next.show ? " " + String(next.count) : ""
        item?.button?.toolTip = next.line
    }

    @objc private func pressed() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            if popover.isShown { popover.performClose(nil) }
            let menu = trayMenu()
            menu.delegate = self
            item?.menu = menu // 잠깐 붙여야 아이콘 바로 아래에 열린다
            item?.button?.performClick(nil)
        } else if popover.isShown {
            popover.performClose(nil)
        } else if let button = item?.button {
            popoverModel.syncLoginState()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        item?.menu = nil
    }

    private func trayMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let head = NSMenuItem(title: tray.line, action: nil, keyEquivalent: "")
        head.isEnabled = false
        menu.addItem(head)
        for pr in tray.items {
            let line = add(menu, pr.text, #selector(openPull))
            line.representedObject = pr.url
        }
        menu.addItem(.separator())
        add(menu, "창 열기", #selector(open))
        add(menu, "지금 갱신", #selector(refresh))
        add(menu, "설정…", #selector(openSettings))
        let updateTitle = availableUpdateTag.map { "업데이트 확인… (\($0))" } ?? "업데이트 확인…"
        add(menu, updateTitle, #selector(checkForUpdates))
        add(menu, "로그인할 때 자동 실행", #selector(toggleLogin)).state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        add(menu, "종료", #selector(quit))
        return menu
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) -> NSMenuItem {
        let line = NSMenuItem(title: title, action: action, keyEquivalent: "")
        line.target = self
        menu.addItem(line)
        return line
    }

    @objc private func openPull(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { openGitHub(url) }
    }

    @objc private func refresh() {
        screen?.send(["op": "refresh"])
    }

    @objc private func openSettings() {
        open()
        screen?.send(["op": "prefs"])
    }

    @objc private func checkForUpdates() {
        open()
        screen?.send(["op": "prefs", "section": "update"])
        screen?.checkForUpdates(manual: true)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "자동 실행 설정을 바꾸지 못했습니다"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    /// 입력 칸의 복사·붙여넣기와 창 단축키는 이 메뉴가 있어야 듣는다
    private func mainMenu() -> NSMenu {
        let bar = NSMenu()
        func menu(_ title: String, _ lines: [(String, Selector?, String, AnyObject?)]) {
            let top = NSMenuItem()
            let list = NSMenu(title: title)
            for (name, action, key, target) in lines {
                if name == "---" {
                    list.addItem(.separator())
                    continue
                }
                let item = NSMenuItem(title: name, action: action, keyEquivalent: key)
                item.target = target
                list.addItem(item)
            }
            top.submenu = list
            bar.addItem(top)
        }
        menu("GH Status", [
            ("설정…", #selector(openSettings), ",", self),
            ("업데이트 확인…", #selector(checkForUpdates), "", self),
            ("---", nil, "", nil),
            ("지금 갱신", #selector(refresh), "r", self),
            ("---", nil, "", nil),
            ("GH Status 가리기", #selector(NSApplication.hide(_:)), "h", nil),
            ("GH Status 종료", #selector(NSApplication.terminate(_:)), "q", nil),
        ])
        menu("편집", [
            ("실행 취소", Selector(("undo:")), "z", nil),
            ("오려두기", #selector(NSText.cut(_:)), "x", nil),
            ("복사", #selector(NSText.copy(_:)), "c", nil),
            ("붙여넣기", #selector(NSText.paste(_:)), "v", nil),
            ("전체 선택", #selector(NSText.selectAll(_:)), "a", nil),
        ])
        menu("창", [
            ("닫기", #selector(NSWindow.performClose(_:)), "w", nil),
            ("최소화", #selector(NSWindow.performMiniaturize(_:)), "m", nil),
        ])
        return bar
    }
}
