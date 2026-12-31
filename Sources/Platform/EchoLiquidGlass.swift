import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Emil Kowalski / Apple HIG crisp motion tokens.
public enum EchoMotion {
    /// Crisp, zero-bounce spring for panels, drawers, and floating capsules.
    public static let snappy: Animation = .spring(response: 0.28, dampingFraction: 0.86)
    /// Fast ease-out for micro UI state transitions (160ms).
    public static let micro: Animation = .easeOut(duration: 0.16)
    /// Toast entrance & exit spring.
    public static let toast: Animation = .spring(response: 0.30, dampingFraction: 0.84)
}

/// Tactile micro-haptics for iOS / iPadOS (no-op on macOS).
public enum EchoHaptics {
    public static func light() {
        #if os(iOS)
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        #endif
    }

    public static func selection() {
        #if os(iOS)
        let generator = UISelectionFeedbackGenerator()
        generator.selectionChanged()
        #endif
    }
}

/// Multi-layered Apple Liquid Glass surface & interactive button styles.
/// Renders refractive frosted vibrancy, top-edge specular sheen, directional rim highlights,
/// and floating ambient depth across macOS 14+ and iOS 17+ (adapting seamlessly to light
/// Morandi paper themes and Dark Night mode).
public struct EchoLiquidGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let tint: Color
    let isDark: Bool
    let prominent: Bool
    let shadowRadius: CGFloat

    public init(
        shape: S,
        tint: Color = .clear,
        isDark: Bool = false,
        prominent: Bool = false,
        shadowRadius: CGFloat = 12
    ) {
        self.shape = shape
        self.tint = tint
        self.isDark = isDark
        self.prominent = prominent
        self.shadowRadius = shadowRadius
    }

    public func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape
                        .fill(.ultraThinMaterial)

                    if prominent {
                        shape
                            .fill(tint.opacity(isDark ? 0.34 : 0.22))
                    } else {
                        shape
                            .fill(tint.opacity(isDark ? 0.14 : 0.12))
                    }

                    // Curved glass top-left specular sheen & soft bottom bounce
                    shape
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(isDark ? 0.20 : 0.52), location: 0.0),
                                    .init(color: Color.white.opacity(isDark ? 0.04 : 0.12), location: 0.35),
                                    .init(color: Color.clear, location: 0.68),
                                    .init(color: Color.white.opacity(isDark ? 0.09 : 0.24), location: 1.0)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            }
            .overlay {
                // Directional Liquid Glass refractive rim
                shape
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(isDark ? 0.42 : 0.82), location: 0.0),
                                .init(color: Color.white.opacity(isDark ? 0.12 : 0.26), location: 0.45),
                                .init(color: (prominent ? tint : Color.white).opacity(isDark ? 0.28 : 0.48), location: 1.0)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.9
                    )
            }
            .shadow(color: Color.black.opacity(isDark ? 0.32 : 0.08), radius: shadowRadius, x: 0, y: shadowRadius * 0.35)
            .shadow(color: Color.black.opacity(isDark ? 0.18 : 0.04), radius: 2, x: 0, y: 1)
    }
}

public extension View {
    func echoLiquidGlass<S: InsettableShape>(
        in shape: S,
        tint: Color = .clear,
        isDark: Bool = false,
        prominent: Bool = false,
        shadowRadius: CGFloat = 12
    ) -> some View {
        modifier(
            EchoLiquidGlassModifier(
                shape: shape,
                tint: tint,
                isDark: isDark,
                prominent: prominent,
                shadowRadius: shadowRadius
            )
        )
    }

    func echoLiquidGlassCapsule(
        tint: Color = .clear,
        isDark: Bool = false,
        prominent: Bool = false,
        shadowRadius: CGFloat = 10
    ) -> some View {
        echoLiquidGlass(
            in: Capsule(),
            tint: tint,
            isDark: isDark,
            prominent: prominent,
            shadowRadius: shadowRadius
        )
    }
}

/// Interactive spring press style for Liquid Glass toolbar/capsule buttons.
public struct EchoGlassPressButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .brightness(configuration.isPressed ? 0.06 : 0.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}
