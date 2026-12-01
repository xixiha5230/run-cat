import SwiftUI

struct Sparkline: View {
    var values: [Double]
    var maxValue: Double = 100

    var body: some View {
        Canvas { context, size in
            guard values.count > 1, size.width > 1, size.height > 1 else { return }
            let stepX = size.width / CGFloat(values.count - 1)

            func point(at index: Int) -> CGPoint {
                let clamped = min(max(values[index] / maxValue, 0), 1)
                return CGPoint(
                    x: CGFloat(index) * stepX,
                    y: size.height - 1 - CGFloat(clamped) * (size.height - 2)
                )
            }

            var line = Path()
            line.move(to: point(at: 0))
            for index in 1..<values.count {
                line.addLine(to: point(at: index))
            }

            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            area.closeSubpath()

            context.fill(
                area,
                with: .linearGradient(
                    Gradient(colors: [Palette.accent.opacity(0.55), Palette.accent.opacity(0.04)]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )
            context.stroke(line, with: .color(Palette.accent), lineWidth: 1.1)
        }
    }
}

struct UsageBar: View {
    var fraction: Double
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10))
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(Palette.accent)
                    .frame(width: max(2, geometry.size.width * min(max(fraction, 0), 1)))
            }
            .overlay(
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .strokeBorder(Palette.accent.opacity(0.35), lineWidth: 1)
            )
        }
        .frame(height: 7)
    }
}
