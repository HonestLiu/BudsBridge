import SwiftUI

// MARK: - Liquid Glass 基础

@available(macOS 26.0, *)
private func liquidGlassValue(tint: Color?, interactive: Bool) -> Glass {
    var glass: Glass = .regular
    if let tint { glass = glass.tint(tint) }
    if interactive { glass = glass.interactive() }
    return glass
}

/// Liquid Glass 的兼容封装：macOS 26 起使用系统玻璃效果，
/// 更旧的系统回退到材质 + 细描边，保证部署目标 macOS 14 仍可运行。
extension View {
    @ViewBuilder
    func liquidGlass<S: Shape>(
        _ shape: S,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        if #available(macOS 26.0, *) {
            let glass = liquidGlassValue(tint: tint, interactive: interactive)
            self.glassEffect(glass, in: shape)
        } else {
            self.background {
                ZStack {
                    shape.fill(.regularMaterial)
                    if let tint {
                        shape.fill(tint.opacity(0.28))
                    }
                }
            }
            .overlay(
                shape.stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
        }
    }

    /// 页面中的玻璃卡片。
    func glassCard(cornerRadius: CGFloat = 20, tint: Color? = nil) -> some View {
        liquidGlass(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            tint: tint
        )
    }

    /// 玻璃按钮样式：macOS 26 使用系统 `.glass` / `.glassProminent`。
    @ViewBuilder
    func liquidButtonStyle(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            if prominent {
                self.buttonStyle(.borderedProminent)
            } else {
                self.buttonStyle(.bordered)
            }
        }
    }
}

// MARK: - 玻璃容器

/// 将相邻的玻璃元素放入 `GlassEffectContainer`，让它们在靠近时自然融合。
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    let content: Content

    init(spacing: CGFloat = 8, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

// MARK: - 分段控制器

/// 胶囊形玻璃分段控制器：玻璃轨道 + 带滑动动画的强调色选中块。
struct GlassSegmentedControl<Option: Hashable>: View {
    let options: [Option]
    let title: (Option) -> String
    let icon: ((Option) -> String?)?
    var compact: Bool = false

    private let getSelection: () -> Option?
    private let setSelection: (Option) -> Void

    @Namespace private var namespace

    init(
        options: [Option],
        compact: Bool = false,
        title: @escaping (Option) -> String,
        icon: ((Option) -> String?)? = nil,
        selection: Binding<Option>
    ) {
        self.options = options
        self.compact = compact
        self.title = title
        self.icon = icon
        self.getSelection = { selection.wrappedValue }
        self.setSelection = { selection.wrappedValue = $0 }
    }

    init(
        options: [Option],
        compact: Bool = false,
        title: @escaping (Option) -> String,
        icon: ((Option) -> String?)? = nil,
        selection: Binding<Option?>
    ) {
        self.options = options
        self.compact = compact
        self.title = title
        self.icon = icon
        self.getSelection = { selection.wrappedValue }
        self.setSelection = { selection.wrappedValue = $0 }
    }

    private var selected: Option? { getSelection() }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                segment(option)
            }
        }
        .padding(3)
        .liquidGlass(Capsule(style: .continuous))
        .animation(.snappy(duration: 0.28), value: selected)
    }

    private func segment(_ option: Option) -> some View {
        let isSelected = selected == option
        return Button {
            guard !isSelected else { return }
            withAnimation(.snappy(duration: 0.28)) {
                setSelection(option)
            }
        } label: {
            HStack(spacing: compact ? 3 : 4) {
                if let symbol = icon?(option) {
                    Image(systemName: symbol)
                        .font(.system(size: compact ? 9.5 : 10.5, weight: .semibold))
                }
                Text(title(option))
                    .font(.system(
                        size: compact ? 11 : 12,
                        weight: isSelected ? .semibold : .medium
                    ))
            }
            .foregroundStyle(isSelected ? Color.white : Color.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, compact ? 8 : 12)
            .padding(.vertical, compact ? 4.5 : 6)
            .frame(maxWidth: .infinity)
            .background {
                    if isSelected {
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.accentColor,
                                        Color.accentColor.opacity(0.72),
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                            )
                            .shadow(color: Color.accentColor.opacity(0.35), radius: 6, y: 2)
                            .matchedGeometryEffect(id: "glassSelection", in: namespace)
                    }
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title(option))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

// MARK: - 小组件

/// 一组独立的玻璃选项按钮：未选中为玻璃胶囊，选中为强调色胶囊。
struct GlassChoiceButtons<Option: Hashable>: View {
    let options: [Option]
    let title: (Option) -> String
    var compact: Bool = false
    @Binding var selection: Option?

    init(
        options: [Option],
        title: @escaping (Option) -> String,
        compact: Bool = false,
        selection: Binding<Option?>
    ) {
        self.options = options
        self.title = title
        self.compact = compact
        _selection = selection
    }

    var body: some View {
        HStack(spacing: compact ? 6 : 8) {
            ForEach(options, id: \.self) { option in
                chip(option)
            }
        }
        .frame(maxWidth: compact ? .infinity : 460, alignment: .leading)
        .animation(.snappy(duration: 0.25), value: selection)
    }

    private func chip(_ option: Option) -> some View {
        let isSelected = selection == option
        return Button {
            guard !isSelected else { return }
            withAnimation(.snappy(duration: 0.25)) {
                selection = option
            }
        } label: {
            Text(title(option))
                .font(.system(
                    size: compact ? 11 : 12,
                    weight: isSelected ? .semibold : .medium
                ))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, compact ? 8 : 12)
                .padding(.vertical, compact ? 5 : 7)
                .frame(maxWidth: .infinity)
                .background {
                    if isSelected {
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.accentColor,
                                        Color.accentColor.opacity(0.72),
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                            )
                            .shadow(color: Color.accentColor.opacity(0.30), radius: 5, y: 2)
                    }
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .liquidGlass(Capsule(style: .continuous), interactive: true)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// 卡片内的标题行：可选图标、副标题与右侧附加内容。
struct GlassSectionHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let symbol: String?
    let tint: Color
    let trailing: Trailing

    init(
        _ title: String,
        subtitle: String? = nil,
        symbol: String? = nil,
        tint: Color = .accentColor,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.tint = tint
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background(
                        tint.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)
            trailing
        }
    }
}

extension GlassSectionHeader where Trailing == EmptyView {
    init(
        _ title: String,
        subtitle: String? = nil,
        symbol: String? = nil,
        tint: Color = .accentColor
    ) {
        self.init(title, subtitle: subtitle, symbol: symbol, tint: tint) { EmptyView() }
    }
}

/// 一级页面标题：大号圆体标题 + 可选副标题。
struct PageHeader: View {
    let title: String
    let subtitle: String?

    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 26, weight: .bold, design: .rounded))
            if let subtitle {
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// 状态圆点：连接中设备可带缓慢呼吸动画。
struct StatusDot: View {
    let color: Color
    var size: CGFloat = 6
    var pulsing: Bool = false

    @State private var dimmed = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .opacity(dimmed ? 0.4 : 1)
            .onAppear(perform: updateAnimation)
            .onChange(of: pulsing) { _, _ in updateAnimation() }
            .accessibilityHidden(true)
    }

    private func updateAnimation() {
        if pulsing {
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                dimmed = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.2)) {
                dimmed = false
            }
        }
    }
}

/// 小号玻璃胶囊标签。
struct GlassBadge: View {
    let text: String
    var symbol: String? = nil
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
            }
            Text(text)
        }
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(tint)
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .liquidGlass(Capsule(style: .continuous), tint: tint.opacity(0.10))
    }
}

/// 圆形玻璃图标按钮。
struct GlassIconButton: View {
    let symbol: String
    var help: String? = nil
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .liquidGlass(
            Circle(),
            tint: hovering ? Color.primary.opacity(0.10) : nil,
            interactive: true
        )
        .onHover { hovering = $0 }
        .help(help ?? "")
        .accessibilityLabel(help ?? symbol)
    }
}
