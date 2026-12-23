import SwiftUI

extension Tone {
    func color(dark: Bool) -> Color {
        let hex: UInt32
        switch self {
        case .green: hex = dark ? 0x5FD38A : 0x11703A
        case .red: hex = dark ? 0xFF8A80 : 0xB3190F
        case .amber: hex = dark ? 0xF2C14E : 0x7D5200
        case .blue: hex = dark ? 0x7DB4FF : 0x1858B8
        case .purple: hex = dark ? 0xC9A2FF : 0x6B35B5
        case .gray: hex = dark ? 0xB4BEC7 : 0x4D5861
        }
        return Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

struct Badge: View {
    @Environment(\.colorScheme) private var scheme
    let tag: Tag

    var body: some View {
        if let tone = tag.tone {
            let color = tone.color(dark: scheme == .dark)
            Text(tag.text)
                .fontWeight(.semibold)
                .foregroundStyle(color)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(color.opacity(0.18)))
        } else {
            Text(tag.text)
                .fontWeight(tag.strong ? .semibold : .regular)
                .foregroundStyle(tag.strong ? Color.primary : Color.secondary)
        }
    }
}

/// Codex 최근 판정을 나타내는 점. 리뷰가 없으면 빈 동그라미
struct Dot: View {
    @Environment(\.colorScheme) private var scheme
    let tone: Tone?

    var body: some View {
        Group {
            if let tone {
                Circle().fill(tone.color(dark: scheme == .dark))
            } else {
                Circle().strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1)
            }
        }
        .frame(width: 9, height: 9)
    }
}

/// 왼쪽부터 채우고 넘치면 다음 줄로 내린다
struct Flow: Layout {
    var gap: CGFloat = 6
    var rowGap: CGFloat = 3

    private func rows(_ width: CGFloat, _ views: Subviews) -> [(items: [(index: Int, size: CGSize)], height: CGFloat)] {
        var all: [(items: [(index: Int, size: CGSize)], height: CGFloat)] = []
        var used: CGFloat = 0
        for index in views.indices {
            let size = views[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            if all.isEmpty || used + gap + size.width > width {
                all.append((items: [], height: 0))
                used = size.width
            } else {
                used += gap + size.width
            }
            all[all.count - 1].items.append((index: index, size: size))
            all[all.count - 1].height = max(all[all.count - 1].height, size.height)
        }
        return all
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let all = rows(width, subviews)
        var height = rowGap * CGFloat(max(0, all.count - 1))
        var widest: CGFloat = 0
        for row in all {
            height += row.height
            widest = max(widest, row.items.reduce(gap * CGFloat(row.items.count - 1)) { $0 + $1.size.width })
        }
        return CGSize(width: width.isFinite ? width : widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            var x = bounds.minX
            for item in row.items {
                let point = CGPoint(x: x, y: y + (row.height - item.size.height) / 2)
                subviews[item.index].place(at: point, proposal: ProposedViewSize(item.size))
                x += item.size.width + gap
            }
            y += row.height + rowGap
        }
    }
}

struct TagLine: View {
    let tags: [Tag]

    var body: some View {
        Flow {
            ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in Badge(tag: tag) }
        }
        .font(.caption)
    }
}
