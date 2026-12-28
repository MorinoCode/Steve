import SwiftUI
import SteveCore

/// Positions presenting content at the configured screen edge and animates its
/// entrance from (and exit to) that edge.
public struct AnchorTransitionView<Content: View>: View {
    public var isPresented: Bool
    public var edge: AnchorEdge
    public var metrics: AdaptiveLayoutMetrics
    private let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        isPresented: Bool,
        edge: AnchorEdge,
        metrics: AdaptiveLayoutMetrics = .default,
        @ViewBuilder content: () -> Content
    ) {
        self.isPresented = isPresented
        self.edge = edge
        self.metrics = metrics
        self.content = content()
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                if isPresented {
                    content
                        .frame(width: metrics.avatarDiameter, height: metrics.avatarDiameter)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.alignment(for: edge))
                        .padding(Self.insets(for: edge, metrics: metrics, proxy: proxy))
                        .transition(Self.transition(for: edge))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .animation(reduceMotion ? .none : .spring(response: 0.55, dampingFraction: 0.78), value: isPresented)
            .animation(reduceMotion ? .none : .spring(response: 0.5, dampingFraction: 0.8), value: edge)
        }
        .allowsHitTesting(false)
    }

    /// Alignment of the avatar within its container for a given edge.
    public static func alignment(for edge: AnchorEdge) -> Alignment {
        switch edge {
        case .topIslandOrNotch: return .top
        case .leftEdge: return .leading
        case .rightEdge: return .trailing
        case .bottomEdge: return .bottom
        }
    }

    /// Insets that keep the avatar clear of the Dynamic Island / notch and safe areas.
    public static func insets(
        for edge: AnchorEdge,
        metrics: AdaptiveLayoutMetrics,
        proxy: GeometryProxy? = nil
    ) -> EdgeInsets {
        let top = max(metrics.topInset, proxy?.safeAreaInsets.top ?? 0)
        let bottom = max(metrics.bottomInset, proxy?.safeAreaInsets.bottom ?? 0)
        let leading = max(metrics.leadingInset, proxy?.safeAreaInsets.leading ?? 0)
        let trailing = max(metrics.trailingInset, proxy?.safeAreaInsets.trailing ?? 0)
        let pad = CGFloat(metrics.overlayPadding)
        let extraTop: CGFloat = edge == .topIslandOrNotch ? 12 : 0
        let extraBottom: CGFloat = edge == .bottomEdge ? 12 : 0
        return EdgeInsets(
            top: CGFloat(top) + pad + extraTop,
            leading: CGFloat(leading) + pad,
            bottom: CGFloat(bottom) + pad + extraBottom,
            trailing: CGFloat(trailing) + pad
        )
    }

    /// Slide + pop transition that emerges from the configured edge.
    public static func transition(for edge: AnchorEdge) -> AnyTransition {
        switch edge {
        case .topIslandOrNotch:
            return .asymmetric(
                insertion: .move(edge: .top).combined(with: .scale(scale: 0.55, anchor: .top)).combined(with: .opacity),
                removal: .move(edge: .top).combined(with: .scale(scale: 0.7, anchor: .top)).combined(with: .opacity)
            )
        case .leftEdge:
            return .asymmetric(
                insertion: .move(edge: .leading).combined(with: .scale(scale: 0.65, anchor: .leading)).combined(with: .opacity),
                removal: .move(edge: .leading).combined(with: .scale(scale: 0.75, anchor: .leading)).combined(with: .opacity)
            )
        case .rightEdge:
            return .asymmetric(
                insertion: .move(edge: .trailing).combined(with: .scale(scale: 0.65, anchor: .trailing)).combined(with: .opacity),
                removal: .move(edge: .trailing).combined(with: .scale(scale: 0.75, anchor: .trailing)).combined(with: .opacity)
            )
        case .bottomEdge:
            return .asymmetric(
                insertion: .move(edge: .bottom).combined(with: .scale(scale: 0.65, anchor: .bottom)).combined(with: .opacity),
                removal: .move(edge: .bottom).combined(with: .scale(scale: 0.75, anchor: .bottom)).combined(with: .opacity)
            )
        }
    }
}
