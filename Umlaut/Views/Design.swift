import SwiftUI
import UmlautServices

enum Design {
    /// Lines longer than this are hard to read; wider screens leave the rest free.
    static let readableWidth: CGFloat = 620
    static let cardRadius: CGFloat = 26
}

extension View {
    /// A plain surface on the grouped background.
    func card(padding: CGFloat = 20) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: Design.cardRadius, style: .continuous))
    }

    func readableWidth() -> some View {
        frame(maxWidth: Design.readableWidth).frame(maxWidth: .infinity)
    }

    /// On a large screen a short page stands in the middle instead of clinging to the top.
    @ViewBuilder
    func centersShortContent(_ centers: Bool) -> some View {
        if #available(iOS 18, *) {
            defaultScrollAnchor(centers ? .center : nil, for: .alignment)
        } else {
            self
        }
    }

    /// Buttons that stay at the bottom; the content scrolls away beneath them. In landscape, where
    /// they would cover half of it, they get a column next to it, with room for something `above` them.
    func bottomActions<Actions: View, Above: View>(isShown: Bool = true, columnWidth: CGFloat = 250, @ViewBuilder _ actions: () -> Actions,
                                                   @ViewBuilder above: () -> Above = { EmptyView() }) -> some View {
        modifier(BottomActions(isShown: isShown, columnWidth: columnWidth, actions: actions(), above: above()))
    }

    /// The one button a screen is about.
    func primaryButton() -> some View { modifier(ActionButton(isPrimary: true)) }
    func secondaryButton() -> some View { modifier(ActionButton(isPrimary: false)) }
}

private struct ActionButton: ViewModifier {
    let isPrimary: Bool
    @Environment(SettingsStore.self) private var settings

    func body(content: Content) -> some View {
        styled(content.fontWeight(.semibold))
            .controlSize(.large)
            .buttonBorderShape(.capsule)
    }

    @ViewBuilder
    private func styled(_ content: some View) -> some View {
        if isPrimary {
            if #available(iOS 26, *) {
                content.foregroundStyle(settings.accent.onTint).buttonStyle(.glassProminent)
            } else {
                content.foregroundStyle(settings.accent.onTint).buttonStyle(.borderedProminent)
            }
        } else {
            if #available(iOS 26, *) {
                content.buttonStyle(.glass)
            } else {
                content.buttonStyle(.bordered)
            }
        }
    }
}

private struct BottomActions<Actions: View, Above: View>: ViewModifier {
    let isShown: Bool
    let columnWidth: CGFloat
    let actions: Actions
    let above: Above
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    private var isFlat: Bool { verticalSizeClass == .compact }

    /// Both places are always there, one of them empty: turning the phone must not rebuild the content.
    func body(content: Content) -> some View {
        let content = content.safeAreaInset(edge: .trailing, spacing: 0) { if isShown, isFlat { column } }
        if #available(iOS 26, *) {
            // Very large type always runs under the bar, where the soft edge leaves it half readable.
            content.scrollEdgeEffectStyle(typeSize.isAccessibilitySize ? .hard : .soft, for: .bottom)
                .safeAreaBar(edge: .bottom, spacing: 0) { if isShown, !isFlat { bar } }
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) { if isShown, !isFlat { bar.background(.bar) } }
        }
    }

    private var bar: some View {
        VStack(spacing: 10) { actions }
            // The bar covers the text people came to read; with very large type it has to stay modest.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .frame(maxWidth: 420)
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            .padding(.top, 14)
            .frame(maxWidth: .infinity)
            .transition(.opacity)
    }

    private var column: some View {
        VStack(spacing: 10) {
            above
            Spacer(minLength: 0)
            actions
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(width: columnWidth)
        .padding(.trailing, 24)
        .padding(.top, 24)
        .padding(.bottom, 12)
        .transition(.opacity)
    }
}

/// Label that fills the width of a large button.
struct WideLabel: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
    }
}

/// Symbol, headline and a sentence, as in Apple's welcome screens.
struct FeatureRow<Accessory: View>: View {
    let symbol: String
    let title: String
    let detail: String
    @ViewBuilder var accessory: Accessory

    @Environment(\.dynamicTypeSize) private var typeSize

    init(symbol: String, title: String, detail: String, @ViewBuilder accessory: () -> Accessory = { EmptyView() }) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.accessory = accessory()
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        layout {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: typeSize.isAccessibilitySize ? nil : 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                accessory
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }
}
