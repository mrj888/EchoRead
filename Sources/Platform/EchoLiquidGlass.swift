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

// MARK: - EchoRead Cross-Platform UI Design System Tokens (HIG + Fluent 2 4px Grid + Carbon)

/// 4px baseline spacing scale (Fluent 2 / IBM Carbon).
public enum EchoSpace {
    public static let xxs: CGFloat = 4
    public static let xs: CGFloat = 8
    public static let sm: CGFloat = 12
    public static let md: CGFloat = 16
    public static let lg: CGFloat = 20
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
}

/// Concentric corner radii (outer = inner + padding).
public enum EchoRadius {
    public static let xs: CGFloat = 6
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 20
}

public enum EchoPillButtonRole {
    case secondary
    case primary
    case active
    case destructive
    case destructiveSolid
}

public enum EchoPillButtonSize {
    case mini
    case compact
    case regular
    case large

    var hPad: CGFloat {
        switch self {
        case .mini: return 9
        case .compact: return 12
        case .regular: return 14
        case .large: return 16
        }
    }

    var vPad: CGFloat {
        switch self {
        case .mini: return 4
        case .compact: return 6
        case .regular: return 8
        case .large: return 10
        }
    }

    var minHeight: CGFloat {
        #if os(iOS)
        switch self {
        case .mini: return 28
        case .compact: return 36
        case .regular: return 40
        case .large: return 44
        }
        #else
        switch self {
        case .mini: return 22
        case .compact: return 28
        case .regular: return 32
        case .large: return 36
        }
        #endif
    }

    var fontSize: CGFloat {
        switch self {
        case .mini: return 11.5
        case .compact: return 12.5
        case .regular: return 13.5
        case .large: return 14
        }
    }
}

/// Themed translucent capsule button style replacing harsh white system `.bordered` buttons
/// across all Morandi light & dark themes.
public struct EchoPillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    public let theme: ReaderTheme
    public let role: EchoPillButtonRole
    public let size: EchoPillButtonSize
    public let fullWidth: Bool

    public init(
        theme: ReaderTheme,
        role: EchoPillButtonRole = .secondary,
        size: EchoPillButtonSize = .compact,
        fullWidth: Bool = false
    ) {
        self.theme = theme
        self.role = role
        self.size = size
        self.fullWidth = fullWidth
    }

    private var fillColor: Color {
        switch role {
        case .secondary:
            return theme.isDark ? Color.white.opacity(0.09) : Color.white.opacity(0.46)
        case .primary:
            return theme.detailColor
        case .active:
            return theme.selectedColor
        case .destructive:
            return Color(red: 0.75, green: 0.34, blue: 0.39).opacity(theme.isDark ? 0.24 : 0.14)
        case .destructiveSolid:
            return Color(red: 0.76, green: 0.29, blue: 0.34)
        }
    }

    private var strokeColor: Color {
        switch role {
        case .secondary:
            return theme.textColor.opacity(theme.isDark ? 0.16 : 0.14)
        case .primary:
            return Color.white.opacity(theme.isDark ? 0.14 : 0.22)
        case .active:
            return theme.accent.opacity(0.48)
        case .destructive:
            return Color(red: 0.75, green: 0.34, blue: 0.39).opacity(0.36)
        case .destructiveSolid:
            return Color.white.opacity(0.16)
        }
    }

    private var foregroundColor: Color {
        switch role {
        case .secondary, .active:
            return theme.textColor
        case .primary:
            return theme.isDark
                ? Color(red: 0.11, green: 0.10, blue: 0.09)
                : Color(red: 0.99, green: 0.98, blue: 0.96)
        case .destructive:
            return theme.isDark
                ? Color(red: 0.96, green: 0.62, blue: 0.66)
                : Color(red: 0.62, green: 0.18, blue: 0.24)
        case .destructiveSolid:
            return .white
        }
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size.fontSize, weight: (role == .primary || role == .active || role == .destructiveSolid) ? .semibold : .medium))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, size.hPad)
            .padding(.vertical, size.vPad)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: size.minHeight)
            .background(fillColor, in: Capsule())
            .overlay(Capsule().strokeBorder(strokeColor, lineWidth: 0.9))
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1.0) : 0.42)
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.spring(response: 0.20, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

/// Unified modal / sheet header bar: `popup` background + 16pt horizontal padding + 1px theme hairline.
public struct EchoSheetHeader<Trailing: View>: View {
    public let title: String
    public let subtitle: String?
    public let theme: ReaderTheme
    @ViewBuilder public let trailing: () -> Trailing

    public init(
        _ title: String,
        subtitle: String? = nil,
        theme: ReaderTheme,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.theme = theme
        self.trailing = trailing
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: EchoSpace.xs) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(theme.textColor)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(theme.textColor.opacity(0.62))
                    }
                }
                Spacer(minLength: EchoSpace.xs)
                trailing()
            }
            .padding(.horizontal, EchoSpace.md)
            .padding(.vertical, EchoSpace.sm)
            .background(theme.popupColor)

            Rectangle()
                .fill(theme.textColor.opacity(theme.isDark ? 0.12 : 0.10))
                .frame(height: 1)
        }
    }
}

public extension View {
    /// Concentric section card container for sheets and panels (16px radius + themed surface + hairline).
    func echoSectionCard(theme: ReaderTheme, padding: CGFloat = EchoSpace.sm + 2) -> some View {
        self
            .padding(padding)
            .background(
                theme.backgroundColor.opacity(theme.isDark ? 0.44 : 0.64),
                in: RoundedRectangle(cornerRadius: EchoRadius.lg, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: EchoRadius.lg, style: .continuous)
                    .strokeBorder(theme.textColor.opacity(theme.isDark ? 0.11 : 0.10), lineWidth: 0.9)
            )
    }

    /// Unified themed text input field frame (8px radius, bg fill, subtle border, zero harsh white box).
    func echoThemedInputField(theme: ReaderTheme) -> some View {
        self
            .textFieldStyle(.plain)
            .foregroundStyle(theme.textColor)
            .padding(.horizontal, EchoSpace.sm)
            .padding(.vertical, EchoSpace.xs)
            .background(
                theme.backgroundColor,
                in: RoundedRectangle(cornerRadius: EchoRadius.sm, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: EchoRadius.sm, style: .continuous)
                    .strokeBorder(theme.textColor.opacity(theme.isDark ? 0.18 : 0.16), lineWidth: 1)
            )
    }
}
