import SwiftUI

/// 바탕화면에 붙는 큰 창. 위젯보다 크게 쓰고 싶을 때 켠다.
/// 다른 앱 창보다 뒤, 바탕화면 아이콘보다 앞에 있고, 빈 곳을 끌어 옮기고 가장자리를 끌어 크기를 바꾼다.
@MainActor
enum Desk {
    private static var window: NSWindow?

    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: "desk") }
        set {
            UserDefaults.standard.set(newValue, forKey: "desk")
            if newValue { show() } else { window?.orderOut(nil) }
        }
    }

    static func restore() {
        if on { show() }
    }

    private static func show() {
        if window == nil { window = make() }
        window?.orderFront(nil)
    }

    private static func make() -> NSWindow {
        let room = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: min(1240, room.width * 0.85), height: min(900, room.height * 0.85))
        let origin = NSPoint(x: room.midX - size.width / 2, y: room.midY - size.height / 2)
        let window = DeskWindow(contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 440, height: 420)
        window.contentView = DeskContent(rootView: AnyView(
            ContentView(inMenu: true)
                .environmentObject(Store.shared)
                .padding(8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        ))
        window.setFrameAutosaveName("desk") // 옮긴 자리와 크기를 기억한다
        return window
    }
}

private final class DeskWindow: NSWindow {
    override var canBecomeKey: Bool { true } // 테두리 없는 창에서도 검색 칸에 입력할 수 있게
}

private final class DeskContent: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } // 다른 앱을 쓰다가 한 번만 눌러도 되게
}

/// 넓은 창 오른쪽의 저장소별·작성자별 막대. 누르면 그것만 보인다
struct Bars: View {
    let title: String
    let names: [String]
    @Binding var picked: String

    private var rows: [(name: String, count: Int)] {
        Dictionary(grouping: names) { $0 }
            .map { (name: $0.key, count: $0.value.count) }
            .sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
    }

    var body: some View {
        let all = rows
        let most = CGFloat(all.first?.count ?? 1)
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(all, id: \.name) { row in
                        Button {
                            picked = picked == row.name ? "" : row.name
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(row.name).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 4)
                                    Text(String(row.count)).bold().monospacedDigit()
                                }
                                .font(.callout)
                                GeometryReader { space in
                                    Capsule()
                                        .fill(picked == row.name ? Color.accentColor : Color.secondary.opacity(0.45))
                                        .frame(width: max(6, space.size.width * CGFloat(row.count) / most))
                                }
                                .frame(height: 5)
                            }
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 7).fill(picked == row.name ? Color.accentColor.opacity(0.15) : Color.clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
    }
}
