import SwiftUI

struct TileLabel: View {
    let icon: String
    let title: String
    var hovering: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 17.5, weight: .regular))
                .frame(height: 20)
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(width: 74, height: 66)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Palette.tile(colorScheme, hovering: hovering))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Palette.stroke(colorScheme), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct ActionTile: View {
    let icon: String
    let title: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            TileLabel(icon: icon, title: title, hovering: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(title)
    }
}

struct MoreMenuTile: View {
    let actions: PopoverActions
    var previewMode = false
    @State private var hovering = false

    var body: some View {
        Button {
            if !previewMode {
                actions.more()
            }
        } label: {
            TileLabel(icon: "ellipsis", title: "更多", hovering: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("更多")
    }
}
