import SwiftUI

extension Tone {
    struct PillStyle {
        let text: Color
        let fill: Color
        let stroke: Color
    }

    private static func rgb(_ hex: UInt32, alpha: Double = 1) -> Color {
        Color(
            red: Double(hex >> 16 & 255) / 255,
            green: Double(hex >> 8 & 255) / 255,
            blue: Double(hex & 255) / 255,
            opacity: alpha
        )
    }

    /// 행 좌측 상태 점(Dot) 색. 초록(완료·지적 없음)을 포함한 시그널 의미를 유지한다
    func dotColor(dark: Bool) -> Color {
        switch self {
        case .green: return Self.rgb(dark ? 0x5FD38A : 0x11703A)
        case .amber: return Self.rgb(dark ? 0xE3C168 : 0xB45309)
        case .red: return Self.rgb(dark ? 0xE98C8C : 0xB91C1C)
        case .gray: return Self.rgb(dark ? 0xA6B0BC : 0x6B7280)
        }
    }

    /// 배지(Badge) 색. 차분한 무채색 기본 + 절제된 앰버/레드 2색 시그널(Screen/index.html과 1:1 일치)
    func pillStyle(dark: Bool) -> PillStyle {
        switch self {
        case .amber:
            return dark
                ? PillStyle(text: Self.rgb(0xE3C168), fill: Self.rgb(0xEAB308, alpha: 0.13), stroke: Self.rgb(0xEAB308, alpha: 0.22))
                : PillStyle(text: Self.rgb(0x92400E), fill: Self.rgb(0xFEFCE8), stroke: Self.rgb(0xFDE68A))
        case .red:
            return dark
                ? PillStyle(text: Self.rgb(0xE98C8C), fill: Self.rgb(0xF87171, alpha: 0.14), stroke: Self.rgb(0xF87171, alpha: 0.24))
                : PillStyle(text: Self.rgb(0xB91C1C), fill: Self.rgb(0xFEF2F2), stroke: Self.rgb(0xFECACA))
        case .gray, .green:
            return dark
                ? PillStyle(text: Self.rgb(0xA6B0BC), fill: Color.white.opacity(0.06), stroke: Color.white.opacity(0.08))
                : PillStyle(text: Self.rgb(0x4B5563), fill: Self.rgb(0xF3F4F6), stroke: Self.rgb(0xE5E7EB))
        }
    }
}

struct Badge: View {
    @Environment(\.colorScheme) private var scheme
    let tag: Tag

    var body: some View {
        if let tone = tag.tone {
            let style = tone.pillStyle(dark: scheme == .dark)
            Text(tag.text)
                .fontWeight(.semibold)
                .foregroundStyle(style.text)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(style.fill))
                .overlay(Capsule().strokeBorder(style.stroke, lineWidth: 0.75))
        } else {
            Text(tag.text)
                .fontWeight(tag.strong ? .semibold : .regular)
                .foregroundStyle(tag.strong ? Color.primary : Color.secondary)
        }
    }
}

/// 상태 점. 리뷰가 없으면 빈 동그라미
struct Dot: View {
    @Environment(\.colorScheme) private var scheme
    let tone: Tone?

    var body: some View {
        Group {
            if let tone {
                Circle().fill(tone.dotColor(dark: scheme == .dark))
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
