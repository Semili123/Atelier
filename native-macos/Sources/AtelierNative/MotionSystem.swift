import AppKit
import SwiftUI

// MARK: - 品牌与主题

enum Brand {
    static let chineseName = "灯下"
    static let englishName = "Fablewick"
    static let displayName = "灯下"
    static let fullName = "灯下 Fablewick"
    static let tagline = "把故事留在灯下"
    static let dataFolderName = "com.atelier.mac"

    /// 暖琥珀强调色：浅色模式加深以保证白字/控件对比度，深色模式提亮。
    static let accentNSColor = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0.953, green: 0.667, blue: 0.376, alpha: 1)
            : NSColor(srgbRed: 0.706, green: 0.325, blue: 0.102, alpha: 1)
    }

    static let accent = Color(nsColor: accentNSColor)
    static let accentSoft = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0.953, green: 0.659, blue: 0.357, alpha: 1)
            : NSColor(srgbRed: 0.769, green: 0.396, blue: 0.145, alpha: 1)
    })

    static let primaryStart = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0.882, green: 0.537, blue: 0.243, alpha: 1)
            : NSColor(srgbRed: 0.647, green: 0.278, blue: 0.075, alpha: 1)
    })

    static let primaryEnd = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0.973, green: 0.706, blue: 0.396, alpha: 1)
            : NSColor(srgbRed: 0.757, green: 0.369, blue: 0.114, alpha: 1)
    })

    static let primaryGradient = LinearGradient(
        colors: [primaryStart, primaryEnd],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let nightTop = Color(hex: 0x31485E)
    static let nightBottom = Color(hex: 0x0E151F)
    static let ember = Color(hex: 0xF2A65A)
    static let emberLight = Color(hex: 0xFFE8B4)
    static let paper = Color(hex: 0xF8EEDC)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

/// 迷你品牌标记：夜靛圆角底座 + 一簇灯火 + 一线书页。
struct BrandMark: View {
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Brand.nightTop, Brand.nightBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6)
            Image(systemName: "flame.fill")
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(
                    LinearGradient(
                        colors: [Brand.emberLight, Brand.ember],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .offset(y: -size * 0.05)
                .shadow(color: Brand.ember.opacity(0.55), radius: size * 0.16, y: 0)
            Capsule()
                .fill(Brand.paper.opacity(0.94))
                .frame(width: size * 0.48, height: max(1.2, size * 0.065))
                .offset(y: size * 0.30)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.20), radius: size * 0.12, x: 0, y: size * 0.06)
    }
}

/// 主内容区环境底色：标准窗口底色上叠一层极淡的暖光，避免大面积纯色平板感。
struct LamplitAmbientBackground: View {
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            RadialGradient(
                colors: [Brand.accent.opacity(0.085), Brand.accent.opacity(0.02), .clear],
                center: .topTrailing,
                startRadius: 0,
                endRadius: 620
            )
            RadialGradient(
                colors: [Brand.accent.opacity(0.04), .clear],
                center: .bottomLeading,
                startRadius: 0,
                endRadius: 460
            )
        }
        .ignoresSafeArea()
    }
}

// MARK: - 动效令牌

/// 全应用共用的动效曲线。使用有限时长的 easeOut 曲线替代欠阻尼弹簧：
/// 弹簧的亚像素拖尾会让 ViewGraph 长时间订阅时间轴，触发 macOS 15 NSHostingView
/// 异步 DisplayLink 与窗口约束更新重入（Update Constraints in Window 超限闪退）。
/// 所有自定义反馈都尊重「减弱动态效果」。
enum Motion {
    /// 按压/松开的反馈：短促、跟手。
    static let press = Animation.easeOut(duration: 0.10)
    /// 悬停过渡：有限时长，不产生长尾帧。
    static let hover = Animation.easeOut(duration: 0.11)
    /// 页签、折叠、小元素切换。
    static let snappy = Animation.easeOut(duration: 0.16)
    /// 面板局部反馈（不含窗口分栏约束动画）。
    static let panel = Animation.easeOut(duration: 0.18)
    /// 提示条、内容淡入。
    static let gentle = Animation.easeOut(duration: 0.18)
    /// 发送按钮等微动效。
    static let bouncy = Animation.easeOut(duration: 0.16)
    /// 轻量淡入淡出。
    static let fade = Animation.easeOut(duration: 0.14)

    @MainActor
    static var systemReduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    @MainActor
    static func animate(_ animation: Animation = Motion.snappy, _ body: () -> Void) {
        if systemReduceMotion {
            body()
        } else {
            withAnimation(animation, body)
        }
    }
}

private struct MotionAwareAnimation<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: V

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? .linear(duration: 0.001) : animation, value: value)
    }
}

extension View {
    /// 自动遵循系统「减弱动态效果」的 animation 绑定。
    func motion<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(MotionAwareAnimation(animation: animation, value: value))
    }
}

/// 仅负责按压回弹的可点击容器（用于 Menu 标签、自定义卡片等）。
struct LamplitPressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.965 : 1))
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(reduceMotion ? nil : Motion.press, value: configuration.isPressed)
    }
}

// MARK: - 统一按钮系统

/// 按钮语义层级：
/// - primary：每个视图最多一个主行动（发送、保存、生成）
/// - secondary：常规操作（导入、导出、新建）
/// - soft：当前激活的轻量开关/筛选
/// - ghost：工具栏与列表行内次要操作（悬停才浮出底色）
/// - danger：停止生成、删除等破坏性操作
enum LamplitButtonKind {
    case primary
    case secondary
    case soft
    case ghost
    case danger
}

enum LamplitButtonSize {
    case large
    case regular
    case small
    case mini

    var height: CGFloat {
        switch self {
        case .large: return 36
        case .regular: return 30
        case .small: return 26
        case .mini: return 22
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .large: return 16
        case .regular: return 13
        case .small: return 10
        case .mini: return 7
        }
    }

    var fontSize: CGFloat {
        switch self {
        case .large: return 13.5
        case .regular: return 12.5
        case .small: return 12
        case .mini: return 11.5
        }
    }

    var cornerRadius: CGFloat {
        switch self {
        case .large: return 11
        case .regular: return 9
        case .small: return 8
        case .mini: return 7
        }
    }
}

struct LamplitButtonStyle: ButtonStyle {
    let kind: LamplitButtonKind
    var size: LamplitButtonSize = .regular
    var fullWidth: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        LamplitButtonBody(configuration: configuration, kind: kind, size: size, fullWidth: fullWidth)
    }
}

private struct LamplitButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: LamplitButtonKind
    let size: LamplitButtonSize
    let fullWidth: Bool

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var foreground: Color {
        switch kind {
        case .primary: return colorScheme == .dark ? Color(hex: 0x2A190C) : .white
        case .secondary: return .primary
        case .soft: return Brand.accent
        case .ghost: return hovering ? .primary : .secondary
        case .danger: return .red
        }
    }

    private var borderColor: Color {
        switch kind {
        case .primary: return Color.white.opacity(hovering ? 0.28 : 0.14)
        case .secondary: return Color(nsColor: .separatorColor).opacity(hovering ? 0.85 : 0.48)
        case .soft: return Brand.accent.opacity(hovering ? 0.52 : 0.28)
        case .ghost: return Color.primary.opacity(hovering ? 0.08 : 0)
        case .danger: return Color.red.opacity(hovering ? 0.42 : 0.24)
        }
    }

    @ViewBuilder
    private var background: some View {
        let shape = RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
        switch kind {
        case .primary:
            ZStack {
                shape.fill(Brand.primaryGradient)
                shape.fill(Color.white.opacity(hovering ? 0.14 : 0))
                shape.fill(Color.black.opacity(configuration.isPressed ? 0.08 : 0))
            }
        case .secondary:
            ZStack {
                shape.fill(Color(nsColor: .controlBackgroundColor))
                shape.fill(Color.primary.opacity(hovering ? 0.055 : 0))
                shape.fill(Color.primary.opacity(configuration.isPressed ? 0.035 : 0))
            }
        case .soft:
            ZStack {
                shape.fill(Brand.accent.opacity(hovering ? 0.17 : 0.11))
                shape.fill(Brand.accent.opacity(configuration.isPressed ? 0.10 : 0))
            }
        case .ghost:
            shape.fill(Color.primary.opacity(configuration.isPressed ? 0.11 : (hovering ? 0.065 : 0)))
        case .danger:
            ZStack {
                shape.fill(Color.red.opacity(hovering ? 0.17 : 0.11))
                shape.fill(Color.red.opacity(configuration.isPressed ? 0.10 : 0))
            }
        }
    }

    private var shadowColor: Color {
        switch kind {
        case .primary:
            return Brand.accent.opacity(hovering ? 0.42 : 0.26)
        case .secondary, .soft, .ghost, .danger:
            return Color.black.opacity(hovering ? 0.12 : 0.04)
        }
    }

    var body: some View {
        configuration.label
            .font(.system(size: size.fontSize, weight: kind == .primary ? .semibold : .medium))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .padding(.horizontal, size.horizontalPadding)
            .frame(minHeight: size.height)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(background)
            .overlay(
                RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 0.75)
            )
            .clipShape(RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous))
            .shadow(color: shadowColor, radius: (hovering && kind == .primary) ? 7 : 3, x: 0, y: (hovering && kind == .primary) ? 2 : 1)
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.965 : 1))
            .opacity(isEnabled ? 1 : 0.42)
            .contentShape(RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous))
            .onHover { inside in
                guard isEnabled else { return }
                hovering = inside
            }
            .animation(reduceMotion ? nil : (configuration.isPressed ? Motion.press : Motion.hover), value: configuration.isPressed)
            .animation(reduceMotion ? nil : Motion.hover, value: hovering)
    }
}

/// 圆形按钮（发送、停止、工具栏图标）。
struct LamplitCircleButtonStyle: ButtonStyle {
    enum Tone {
        case primary
        case stop
        case neutral
        case soft
    }

    let tone: Tone
    var diameter: CGFloat = 30

    func makeBody(configuration: Configuration) -> some View {
        LamplitCircleBody(configuration: configuration, tone: tone, diameter: diameter)
    }
}

private struct LamplitCircleBody: View {
    let configuration: ButtonStyleConfiguration
    let tone: LamplitCircleButtonStyle.Tone
    let diameter: CGFloat

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var fill: AnyShapeStyle {
        switch tone {
        case .primary:
            return AnyShapeStyle(hovering ? Brand.primaryGradient : Brand.primaryGradient)
        case .stop:
            return AnyShapeStyle(LinearGradient(colors: [Color.red.opacity(0.95), Color.red.opacity(0.76)], startPoint: .topLeading, endPoint: .bottomTrailing))
        case .neutral:
            return AnyShapeStyle(Color.primary.opacity(hovering ? 0.10 : 0.055))
        case .soft:
            return AnyShapeStyle(Brand.accent.opacity(hovering ? 0.20 : 0.12))
        }
    }

    private var foreground: Color {
        switch tone {
        case .primary: return colorScheme == .dark ? Color(hex: 0x2A190C) : .white
        case .stop: return .white
        case .neutral: return hovering ? .primary : .secondary
        case .soft: return Brand.accent
        }
    }

    private var glow: Color {
        switch tone {
        case .primary: return Brand.accent.opacity(hovering ? 0.48 : 0.28)
        case .stop: return Color.red.opacity(hovering ? 0.45 : 0.24)
        case .neutral, .soft: return Color.black.opacity(hovering ? 0.12 : 0.02)
        }
    }

    var body: some View {
        configuration.label
            .font(.system(size: diameter * 0.42, weight: .semibold))
            .foregroundStyle(foreground)
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(fill))
            .overlay(
                Circle().strokeBorder(
                    tone == .neutral ? Color(nsColor: .separatorColor).opacity(hovering ? 0.7 : 0.4) : Color.white.opacity(hovering ? 0.32 : 0.14),
                    lineWidth: 0.75
                )
            )
            .overlay(
                Circle().fill(Color.white.opacity(hovering && tone != .neutral && tone != .soft ? 0.12 : 0))
            )
            .clipShape(Circle())
            .shadow(color: glow, radius: hovering ? 9 : 4, x: 0, y: hovering ? 3 : 2)
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.90 : (hovering && isEnabled ? 1.045 : 1)))
            .opacity(isEnabled ? 1 : 0.36)
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : Motion.press, value: configuration.isPressed)
            .animation(reduceMotion ? nil : Motion.hover, value: hovering)
    }
}

extension View {
    func lmButton(_ kind: LamplitButtonKind = .secondary, size: LamplitButtonSize = .regular, fullWidth: Bool = false) -> some View {
        buttonStyle(LamplitButtonStyle(kind: kind, size: size, fullWidth: fullWidth))
    }

    func lmCircleButton(_ tone: LamplitCircleButtonStyle.Tone = .neutral, diameter: CGFloat = 30) -> some View {
        buttonStyle(LamplitCircleButtonStyle(tone: tone, diameter: diameter))
    }
}

/// 输入框里的胶囊形开关/菜单标签：自带悬停提亮与按压回弹。
struct LamplitPillLabel: View {
    let icon: String
    let text: String
    let active: Bool
    var chevron: Bool = false
    var interactive: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(active ? Brand.accent : Color.secondary)
                .symbolEffect(.bounce, value: active)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(active ? Color.primary : Color.primary.opacity(0.86))
                .lineLimit(1)
                .truncationMode(.middle)
            if chevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(hovering && interactive ? 180 : 0))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(active
                      ? Brand.accent.opacity(hovering ? 0.20 : 0.13)
                      : Color.primary.opacity(hovering ? 0.095 : 0.055))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(active
                        ? Brand.accent.opacity(hovering ? 0.55 : 0.34)
                        : Color(nsColor: .separatorColor).opacity(hovering ? 0.70 : 0.40),
                        lineWidth: 0.75)
        )
        .shadow(color: active ? Brand.accent.opacity(hovering ? 0.22 : 0) : .clear, radius: 5, y: 1)
        .contentShape(Capsule())
        .onHover { inside in
            guard interactive else { return }
            hovering = inside
        }
        .animation(reduceMotion ? nil : Motion.hover, value: hovering)
    }
}

/// 分段页签的下划线：用 matchedGeometryEffect 在页签之间滑动。
struct LamplitTabUnderline: View {
    var height: CGFloat = 2.5

    var body: some View {
        Capsule(style: .continuous)
            .fill(Brand.primaryGradient)
            .frame(height: height)
            .shadow(color: Brand.accent.opacity(0.45), radius: 4, y: 1)
    }
}

/// 运行态呼吸图标：用 SF Symbols 自带的重复脉冲表达进行中状态；开启「减弱动态效果」时保持静态。
struct LamplitBreathingGlyph: View {
    let icon: String
    var tint: Color = Brand.accent
    var size: CGFloat = 11.5

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                Image(systemName: icon)
            } else {
                Image(systemName: icon)
                    .symbolEffect(.pulse, options: .repeating)
            }
        }
        .font(.system(size: size, weight: .semibold))
        .foregroundStyle(tint)
    }
}

/// 轻量状态胶囊（用于「生成中」「归档」等小提示）。
struct LamplitStatusChip: View {
    let text: String
    var icon: String? = nil
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon).font(.system(size: 9.5, weight: .semibold))
            }
            Text(text).font(.system(size: 10.5, weight: .medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule(style: .continuous).fill(tint.opacity(0.12)))
        .overlay(Capsule(style: .continuous).strokeBorder(tint.opacity(0.22), lineWidth: 0.6))
    }
}