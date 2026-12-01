import AppKit
import SwiftUI

struct PetInteraction {
    var dragChanged: (CGSize) -> Void = { _ in }
    var dragEnded: (CGSize) -> Void = { _ in }
    var click: () -> Void = {}
    var openSettings: () -> Void = {}
    var place: () -> Void = {}
}

struct PetWindowView: View {
    @ObservedObject var store: PetSessionStore
    @ObservedObject var preferences: PetPreferences
    @ObservedObject var ui: PetUIState
    var interaction = PetInteraction()

    private var scale: CGFloat { CGFloat(preferences.scale) }
    private var state: PetState { store.view.state }
    private var sleeping: Bool { ui.sleeping }
    private var transientText: String? { ui.transientText }
    private var displayText: String {
        if let transientText { return transientText }
        if state == .busy {
            return store.view.text.replacingOccurrences(of: "…", with: "")
        }
        return store.view.text
    }
    private var displaySub: String {
        transientText == nil ? store.view.sub : ""
    }
    private var bubbleVisible: Bool {
        !(displayText.isEmpty && displaySub.isEmpty)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 8 * scale) {
                if bubbleVisible {
                    PetBubble(
                        text: displayText,
                        sub: displaySub,
                        state: transientText == nil ? state : .idle,
                        scale: scale
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.82, anchor: .bottom)))
                    .onTapGesture { interaction.click() }
                    .gesture(dragGesture)
                    .contextMenu { contextMenu }
                }

                PetSpriteBody(state: state, sleeping: sleeping, scale: scale)
                    .id("\(state.rawValue)-\(sleeping)")
                    .onTapGesture { interaction.click() }
                    .gesture(dragGesture)
                    .contextMenu { contextMenu }
            }
            .padding(.bottom, 10 * scale)
            .frame(width: 240 * scale, height: 270 * scale, alignment: .bottom)
        }
        .frame(width: 240 * scale, height: 270 * scale)
        .background(Color.clear)
        .animation(.easeInOut(duration: 0.18), value: bubbleVisible)
        .animation(.easeInOut(duration: 0.2), value: state)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in interaction.dragChanged(value.translation) }
            .onEnded { value in interaction.dragEnded(value.translation) }
    }

    @ViewBuilder
    private var contextMenu: some View {
        Button("回到右下角") { interaction.place() }
        Menu("宠物缩放") {
            ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { value in
                Button("\(Int(value * 100))%") {
                    preferences.scale = value
                }
            }
        }
        Button(preferences.muted ? "取消静音" : "静音提醒") {
            preferences.muted.toggle()
        }
        Button("清除所有提醒") { store.clear() }
        Divider()
        Button("打开设置…") { interaction.openSettings() }
        Button("隐藏桌宠") { preferences.enabled = false }
    }
}

private struct PetBubble: View {
    let text: String
    let sub: String
    let state: PetState
    let scale: CGFloat

    private var borderColor: Color {
        switch state {
        case .attention: return Color(red: 0.90, green: 0.28, blue: 0.30)
        case .done: return Color(red: 0.18, green: 0.62, blue: 0.36)
        default: return Color.black.opacity(0.14)
        }
    }

    private var textColor: Color {
        switch state {
        case .attention: return Color(red: 0.86, green: 0.20, blue: 0.22)
        case .done: return Color(red: 0.12, green: 0.55, blue: 0.30)
        case .busy: return Color(red: 0.42, green: 0.45, blue: 0.50)
        default: return Color(red: 0.12, green: 0.14, blue: 0.16)
        }
    }

    private var background: Color {
        state == .attention ? Color(red: 1, green: 0.96, blue: 0.96) : .white
    }

    var body: some View {
        VStack(spacing: 2 * scale) {
            Text(text)
                .font(.system(size: (state == .busy ? 12 : 13) * scale, weight: .semibold))
                .foregroundStyle(textColor)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            if !sub.isEmpty {
                Text(sub)
                    .font(.system(size: 11 * scale))
                    .foregroundStyle(Color(red: 0.42, green: 0.45, blue: 0.50))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, 12 * scale)
        .padding(.vertical, (state == .busy ? 5 : 7) * scale)
        .frame(maxWidth: 216 * scale)
        .background(
            RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
                .fill(background)
                .shadow(color: .black.opacity(0.18), radius: 5 * scale, y: 4 * scale)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 2 * scale)
        )
    }
}

private struct PetSpriteBody: View {
    let state: PetState
    let sleeping: Bool
    let scale: CGFloat

    private var imageSize: CGSize {
        if sleeping { return CGSize(width: 190 * scale, height: 112 * scale) }
        if state == .done { return CGSize(width: 130 * scale, height: 118 * scale) }
        return CGSize(width: 120 * scale, height: 120 * scale)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if state == .attention {
                AttentionRing(scale: scale)
            }

            PetSpriteLayer(state: state, sleeping: sleeping, scale: scale)
                .frame(width: imageSize.width, height: imageSize.height)

            if state == .busy {
                SweatOverlay(scale: scale)
            }
            if state == .done {
                FlowerOverlay(scale: scale)
            }
            if sleeping {
                SleepOverlay(scale: scale)
            }
            if state == .attention || state == .done {
                Badge(state: state, scale: scale)
            }
        }
        .frame(width: 200 * scale, height: 150 * scale, alignment: .bottom)
    }
}

private struct AttentionRing: View {
    let scale: CGFloat

    var body: some View {
        Circle()
            .stroke(Color.red.opacity(0.55), lineWidth: 3 * scale)
            .frame(width: 150 * scale, height: 150 * scale)
            .offset(y: -16 * scale)
    }
}

private struct Badge: View {
    let state: PetState
    let scale: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(state == .done
                      ? Color(red: 0.18, green: 0.62, blue: 0.36)
                      : Color(red: 0.90, green: 0.28, blue: 0.30))
            Text(state == .done ? "✓" : "!")
                .font(.system(size: 15 * scale, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: 24 * scale, height: 24 * scale)
        .shadow(color: .black.opacity(0.28), radius: 3 * scale, y: 2 * scale)
        .offset(x: 70 * scale, y: -74 * scale)
        .transition(.scale.combined(with: .opacity))
    }
}

private struct SweatOverlay: View {
    let scale: CGFloat

    private let drops: [(x: CGFloat, y: CGFloat, size: CGFloat)] = [
        (52, -84, 10),
        (-48, -52, 7),
        (55, -42, 6)
    ]

    var body: some View {
        ZStack {
            ForEach(Array(drops.enumerated()), id: \.offset) { _, drop in
                Image(systemName: "drop.fill")
                    .font(.system(size: drop.size * scale))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color(red: 0.88, green: 0.97, blue: 1),
                                     Color(red: 0.30, green: 0.70, blue: 0.96)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .offset(
                        x: drop.x * scale,
                        y: drop.y * scale
                    )
            }
        }
        .opacity(0.92)
    }
}

private struct FlowerOverlay: View {
    let scale: CGFloat

    private let flowers: [(x: CGFloat, y: CGFloat, color: Color, size: CGFloat)] = [
        (-72, -100, .pink, 15),
        (70, -112, .yellow, 13),
        (-34, -122, .purple, 12),
        (42, -124, .orange, 14),
        (-82, -68, .pink, 11),
        (78, -70, .green, 12)
    ]

    var body: some View {
        ZStack {
            ForEach(Array(flowers.enumerated()), id: \.offset) { _, flower in
                Text("✿")
                    .font(.system(size: flower.size * scale, weight: .bold))
                    .foregroundStyle(flower.color)
                    .offset(
                        x: flower.x * scale,
                        y: flower.y * scale
                    )
                    .opacity(0.92)
            }
        }
    }
}

private struct SleepOverlay: View {
    let scale: CGFloat

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { index in
                Text(index == 2 ? "Z" : "z")
                    .font(.system(size: (16 + CGFloat(index) * 5) * scale, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color(red: 0.54, green: 0.61, blue: 0.94))
                    .shadow(color: .white, radius: 0.6 * scale)
                    .offset(
                        x: (78 + CGFloat(index) * 9) * scale,
                        y: (-50 - CGFloat(index) * 14) * scale
                    )
                    .opacity(0.9 - CGFloat(index) * 0.12)
            }
        }
    }
}
