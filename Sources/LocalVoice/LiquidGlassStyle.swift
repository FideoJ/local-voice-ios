import SwiftUI
import UIKit

/// Shared design tokens and iOS 26 Liquid Glass helpers for the LocalVoice main app.
/// Mirrors the visual language of `LocalVoiceKeyboard`:
/// - Strict layering: clean grouped surfaces for readable content, Liquid Glass reserved for
///   floating controls, navigation pills, toasts, and overlays (no Glass-on-Glass stacking).
/// - Monochrome restraint: neutral monochrome chrome at rest, Apple Coral Red reserved exclusively
///   for active recording state.
enum LiquidGlassTheme {
    static let coralRed = Color(red: 1.0, green: 0.27, blue: 0.23)
    static let readyGreen = Color(red: 0.20, green: 0.78, blue: 0.35)
    static let cardCornerRadius: CGFloat = 24
    static let innerCornerRadius: CGFloat = 16
    static let orbSize: CGFloat = 76
    static let sideControlSize: CGFloat = 46
}

/// Subtle ambient canvas behind scrollable content so floating Liquid Glass controls have
/// gentle optical depth without hurting text contrast or introducing visual clutter.
struct LiquidCanvasBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)

            RadialGradient(
                colors: [
                    colorScheme == .dark
                        ? Color.white.opacity(0.055)
                        : Color.white.opacity(0.85),
                    Color.clear,
                ],
                center: .top,
                startRadius: 16,
                endRadius: 380
            )
            .ignoresSafeArea()
        }
        .ignoresSafeArea()
    }
}

/// Groups adjacent floating glass controls inside iOS 26 `GlassEffectContainer` when available.
struct LiquidGlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = 16, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

/// Native iOS 26 `.glassEffect(...)` surface with an iOS 18 specular frosted fallback.
struct LiquidGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let tint: Color?
    let prominentFallbackTint: Bool
    let interactive: Bool
    let shadowRadius: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    init(
        shape: S,
        tint: Color? = nil,
        prominentFallbackTint: Bool = false,
        interactive: Bool = false,
        shadowRadius: CGFloat = 14
    ) {
        self.shape = shape
        self.tint = tint
        self.prominentFallbackTint = prominentFallbackTint
        self.interactive = interactive
        self.shadowRadius = shadowRadius
    }

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            applyNativeGlass(content)
        } else {
            fallbackGlass(content)
        }
        #else
        fallbackGlass(content)
        #endif
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    @ViewBuilder
    private func applyNativeGlass(_ content: Content) -> some View {
        if let tint {
            if interactive {
                content.glassEffect(.regular.tint(tint).interactive(), in: shape)
            } else {
                content.glassEffect(.regular.tint(tint), in: shape)
            }
        } else {
            if interactive {
                content.glassEffect(.regular.interactive(), in: shape)
            } else {
                content.glassEffect(.regular, in: shape)
            }
        }
    }
    #endif

    private func fallbackGlass(_ content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tint {
                        let opacity: Double = prominentFallbackTint
                            ? 0.88
                            : (colorScheme == .dark ? 0.24 : 0.18)
                        shape.fill(tint.opacity(opacity))
                    }
                }
            }
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.26 : 0.68),
                            Color.white.opacity(colorScheme == .dark ? 0.06 : 0.14),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.26 : 0.09),
                radius: shadowRadius,
                y: shadowRadius > 0 ? 5 : 0
            )
    }
}

/// Clean elevated surface for readable content cards (strictly non-glass to prevent Glass-on-Glass).
struct CleanContentCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(Color(.secondarySystemGroupedBackground), in: shape)
            .overlay(
                shape.strokeBorder(
                    colorScheme == .dark
                        ? Color.white.opacity(0.07)
                        : Color.black.opacity(0.045),
                    lineWidth: 0.5
                )
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.18 : 0.04),
                radius: 10,
                y: 3
            )
    }
}

extension View {
    func liquidGlassSurface<S: InsettableShape>(
        in shape: S,
        tint: Color? = nil,
        prominentFallbackTint: Bool = false,
        interactive: Bool = false,
        shadowRadius: CGFloat = 14
    ) -> some View {
        modifier(
            LiquidGlassSurfaceModifier(
                shape: shape,
                tint: tint,
                prominentFallbackTint: prominentFallbackTint,
                interactive: interactive,
                shadowRadius: shadowRadius
            )
        )
    }

    func cleanContentCard(cornerRadius: CGFloat = LiquidGlassTheme.cardCornerRadius) -> some View {
        modifier(CleanContentCardModifier(cornerRadius: cornerRadius))
    }
}
