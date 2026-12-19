import SwiftUI

/// One open thread: what it needs, who spoke last and when, its title and the last line.
struct ThreadCard: View {
    @EnvironmentObject private var store: HiveStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let thread: TriageThread
    /// The keyboard is on this card.
    var selected = false
    /// Settled or snoozed while home is in front, where it keeps its place.
    var closed = false
    let open: () -> Void

    var body: some View {
        let working = store.isWorking(rootId: thread.rootId)
        Button(action: open) {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                label(closed ? .closed : CardStatus(thread, now: context.date), when: Dates.relative(thread.lastAt, now: context.date), working: working)
            }
        }
        .buttonStyle(ThreadCardStyle(working: working, selected: selected))
        .opacity(closed ? 0.55 : 1)
        .accessibilityLabel("\(thread.displayTitle), \((closed ? .closed : CardStatus(thread)).label), \(thread.lastLabel), \(Dates.relative(thread.lastAt))")
        .accessibilityValue(working ? "Agent working" : "")
        .accessibilityIdentifier("thread-\(thread.rootId)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .anchorPreference(key: SelectedCard.self, value: .bounds) { selected ? $0 : nil }
    }

    private func label(_ status: CardStatus, when: String, working: Bool) -> some View {
        let ink = closed ? Color.secondary : store.tone(for: thread).ink
        return VStack(alignment: .leading, spacing: CardLayout.lineSpacing) {
            HStack(spacing: CardLayout.lineSpacing + 2) {
                Image(systemName: status.symbol).foregroundStyle(ink)
                Text(status.label).fontWeight(.semibold).foregroundStyle(ink).layoutPriority(1)
                Spacer(minLength: 8)
                // The largest text sizes leave no room for who spoke last.
                if !typeSize.isAccessibilitySize { Text(thread.lastLabel).foregroundStyle(.secondary) }
                if working { WorkingBars() }
                Text("· \(when)").foregroundStyle(.secondary).layoutPriority(1)
            }
            .lineLimit(1)
            .hiveFont(CardLayout.detail)
            Text(thread.displayTitle).hiveFont(CardLayout.title).bold().lineLimit(2)
            // Always there, so the first reply does not push the cards below down.
            Text(thread.lastSnippet == thread.displayTitle || thread.lastSnippet.isEmpty ? " " : thread.lastSnippet)
                .hiveFont(CardLayout.detail).foregroundStyle(.secondary).lineLimit(1)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Where the card the arrow keys are on is.
struct SelectedCard: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

enum CardLayout {
    #if os(tvOS)
    static let detail = Font.TextStyle.caption2
    static let title = Font.TextStyle.caption
    static let padding: CGFloat = 20
    static let corner: CGFloat = 18
    static let lineSpacing: CGFloat = 6
    /// Between cards, and around them so a focused card can grow without being clipped.
    static let gap: CGFloat = 20
    static let minimumColumn: CGFloat = 480
    static let columnGap: CGFloat = 28
    #else
    static let detail = Font.TextStyle.subheadline
    static let title = Font.TextStyle.headline
    static let padding: CGFloat = 13
    static let corner: CGFloat = 12
    static let lineSpacing: CGFloat = 4
    static let gap: CGFloat = 9
    static let minimumColumn: CGFloat = 300
    static let columnGap: CGFloat = 12
    #endif

    static let columnFill = Color(light: Color(red: 244 / 255, green: 245 / 255, blue: 248 / 255), dark: Color.white.opacity(0.05))
    static let cardFill = Color(light: .white, dark: Color.white.opacity(0.08))
    static let border = Color.primary.opacity(0.13)

    /// A column at least this wide keeps a title readable as the text grows.
    static func columnWidth(textScale: CGFloat, typeSize: DynamicTypeSize) -> CGFloat {
        #if os(macOS)
        return minimumColumn * max(0.8, textScale / CGFloat(HiveTextScale.standard))
        #elseif os(iOS)
        return minimumColumn * (typeSize.isAccessibilitySize ? 1.6 : typeSize > .large ? 1.15 : 1)
        #else
        return minimumColumn
        #endif
    }
}

struct ThreadCardStyle: ButtonStyle {
    var working = false
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        CardBody(working: working, selected: selected, pressed: configuration.isPressed) { configuration.label }
    }

    private struct CardBody<Label: View>: View {
        let working: Bool
        let selected: Bool
        let pressed: Bool
        @ViewBuilder let label: () -> Label
        @Environment(\.isFocused) private var focused

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: CardLayout.corner)
            label()
                .foregroundStyle(Color.primary)
                .padding(CardLayout.padding)
                .background(CardLayout.cardFill, in: shape)
                .overlay {
                    if working {
                        // Lit inside and out, so a clipped edge still glows.
                        shape.strokeBorder(Tone.inFlight.ink, lineWidth: 2)
                            .shadow(color: Tone.inFlight.ink, radius: 4)
                            .allowsHitTesting(false)
                    } else {
                        shape.strokeBorder(CardLayout.border, lineWidth: 1)
                    }
                }
                .overlay { if focused || selected { shape.inset(by: -2).stroke(Color.primary, lineWidth: 3) } }
                .contentShape(shape)
                .scaleEffect(pressed ? 0.98 : (focused ? 1.03 : 1))
                .zIndex(focused ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: focused)
        }
    }
}

/// Small controls around the cards: All projects, Desktop, Quiet, tabs and arrows.
struct CarouselButtonStyle: ButtonStyle {
    var fill: Color? = CardLayout.cardFill
    var ink: Color = .primary
    var outlined = false

    func makeBody(configuration: Configuration) -> some View {
        ChipBody(style: self, pressed: configuration.isPressed) { configuration.label }
    }

    private struct ChipBody<Label: View>: View {
        let style: CarouselButtonStyle
        let pressed: Bool
        @ViewBuilder let label: () -> Label
        @Environment(\.isFocused) private var focused
        @Environment(\.isEnabled) private var enabled

        private var border: Color {
            if focused { return .primary }
            if style.outlined { return Tone.inFlight.ink }
            return style.fill == nil ? .clear : CardLayout.border
        }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: CardLayout.corner - 2)
            label()
                .lineLimit(1)
                .foregroundStyle(style.ink)
                .padding(.horizontal, CardLayout.padding)
                .padding(.vertical, CardLayout.padding * 0.65)
                .background(style.fill ?? .clear, in: shape)
                .overlay { shape.strokeBorder(border, lineWidth: focused ? 3 : style.outlined ? 1.5 : 1) }
                .contentShape(shape)
                .opacity(enabled ? (pressed ? 0.7 : 1) : 0.4)
        }
    }
}
