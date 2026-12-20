import SwiftUI

extension View {
    /// Anchor list separators to the row, not its first text. In an RTL Table
    /// the guide belongs to the first cell, so extend it across the viewport.
    func deskRowSeparator(tableWidth: CGFloat = 0) -> some View {
        alignmentGuide(.listRowSeparatorLeading) { _ in -tableWidth }
    }
}

/// Windows DeskPalette hues, with lighter graphite surfaces for macOS at night.
enum DeskPalette {
    static func tone(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
    static let accent = tone(0x346574, 0xA5BDD8)
    static let solidAccent = tone(0x346574, 0x365162)
    static let paper = tone(0xE6E9EC, 0x2B323A)
    static let surface = tone(0xF0F2F3, 0x343D46)
    static let field = tone(0xF0F2F3, 0x3D4852)
    static let card = tone(0xFFFFFF, 0x343D46)
    static let selected = tone(0xCEDEE4, 0x455A68)
    static let teal = tone(0x146965, 0x9BC8C3)
    static let blue = tone(0x355F96, 0xA7BFDC)
    static let rose = tone(0x9E425C, 0xD3AAB4)
    static let violet = tone(0x655791, 0xBBB4CE)
    static let amber = tone(0x84591F, 0xD8BB93)
    static let railText = tone(0xF3F8F9, 0xC6D8DA)
    static let highlight = tone(0x81DCD1, 0xF6F7F8)
    static let storage = [tone(0x195660, 0x72B6B1), tone(0x478A8A, 0x9FC7BD),
                          tone(0x7998B1, 0x90A9C5), tone(0xB39676, 0xD1AD89),
                          tone(0x98A6A8, 0xA1AAAE), tone(0xC1C8C9, 0x66777A)]
    static func brand(_ navy: Int, _ middle: Int, _ petrol: Int) -> LinearGradient {
        LinearGradient(stops: [.init(color: tone(0x102B46, navy), location: 0),
                               .init(color: tone(0x14394A, middle), location: 0.56),
                               .init(color: tone(0x18464A, petrol), location: 1)],
                       startPoint: .leading, endPoint: .trailing)
    }
    static let action = brand(0x375772, 0x355C6B, 0x336162)
    static let rail = brand(0x273F56, 0x294851, 0x2D5153)
}


/// Circular capsule ends keep inset strokes inside the outline at compact heights.
/// Shared treatment for custom controls. Standard actions keep native button behaviour.
struct DeskGlass<S: InsettableShape>: View {
    let shape: S
    var color: Color = DeskPalette.accent
    var strength = 0.065
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if opaque || contrast == .increased {
                shape.fill(DeskPalette.field)
                    .overlay(shape.fill(color.opacity(strength)))
                    .overlay(shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.65 : 0.22)))
            } else if #available(macOS 26, *) {
                shape.fill(color.opacity(scheme == .dark ? strength + 0.035 : strength))
                    .glassEffect(.regular.interactive(), in: shape)
            } else {
                shape.fill(.regularMaterial).overlay(shape.fill(color.opacity(strength)))
            }
        }
        .overlay {
            if !opaque && contrast != .increased {
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.30 : 0.5), color.opacity(0.16)],
                                   startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct DeskActionStyle: ButtonStyle {
    let primary: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    @Environment(\.keyboardShortcut) private var shortcut
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let destructive = configuration.role == .destructive
        let prominent = primary || shortcut == .defaultAction
        let small = size == .small || size == .mini
        let large = size == .large || size == .extraLarge
        let danger = Color(red:0.78,green:0.13,blue:0.16)
        let text = destructive ? (scheme == .dark ? Color(red:1,green:0.55,blue:0.55) : danger) : Color.primary
        configuration.label
            .fontWeight(prominent ? .semibold : .medium)
            .foregroundStyle(prominent ? Color.white : text)
            .padding(.horizontal, small ? 7 : large ? 16 : 11)
            .frame(minHeight: small ? 23 : large ? 36 : 28)
            .background {
                DeskGlass(shape: Capsule(style: .circular), color: destructive ? .red : DeskPalette.accent)
                if prominent {
                    Capsule(style: .circular).fill(destructive ? LinearGradient(colors:[danger,danger], startPoint:.top, endPoint:.bottom) : DeskPalette.action)
                        .overlay(Capsule(style: .circular).strokeBorder(.white.opacity(0.28)))
                }
                if configuration.isPressed { Capsule(style: .circular).fill(prominent ? Color.white.opacity(0.16) : DeskPalette.accent.opacity(0.14)) }
            }
            .contentShape(Capsule(style: .circular))
            .opacity(enabled ? 1 : 0.5)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

extension View {
    func deskButtons(primary: Bool = false) -> some View {
        buttonStyle(DeskActionStyle(primary: primary))
    }
}

struct DeskTabs<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    @Namespace private var indicator
    @FocusState private var focus: Value?
    @State private var hovered: Value?
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled

    init(_ title: String, selection: Binding<Value>, options: [(Value, String)]) {
        self.title = title
        _selection = selection
        self.options = options
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { option in
                segment(option.0, option.1)
            }
        }
        .padding(3)
        .background { DeskGlass(shape: Capsule(style: .circular)) }
        .opacity(enabled ? 1 : 0.55)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func segment(_ value: Value, _ text: String) -> some View {
        let selected = selection == value
        return Button {
            focus = value
            if !selected { selection = value }
        } label: {
            Text(text)
                .font(.system(size: 13, weight: selected ? .semibold : .medium))
                .lineLimit(1).minimumScaleFactor(0.82)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .padding(.horizontal, 4)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 27)
                .background {
                    if selected {
                        Capsule(style: .circular).fill(DeskPalette.action)
                            .overlay(Capsule(style: .circular).strokeBorder(contrast == .increased ? Color.white : scheme == .dark ? DeskPalette.accent.opacity(0.86) : Color.white.opacity(0.32)))
                            .shadow(color: DeskPalette.accent.opacity(0.18), radius: 2, y: 1)
                            .matchedGeometryEffect(id: "active", in: indicator)
                    } else if hovered == value || focus == value {
                        Capsule(style: .circular).fill(.primary.opacity(scheme == .dark ? 0.14 : 0.07))
                    }
                }
                .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .focusable().focusEffectDisabled().focused($focus, equals: value)

        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(text)
        .onHover { over in
            if over { hovered = value } else if hovered == value || focus == value { hovered = nil }
        }
        .onMoveCommand { command in
            guard command == .left || command == .right,
                  let index = options.firstIndex(where: { $0.0 == value }) else { return }
            let forward = (command == .left) == (direction == .rightToLeft)
            let next = index + (forward ? 1 : -1)
            guard options.indices.contains(next) else { return }
            selection = options[next].0
            focus = selection
        }
    }
}

/// The native inline picker supplies the checkmark, menu keyboard navigation and tags.
struct DeskChoice<Value: Hashable, Options: View>: View {
    let title: String
    let display: String
    let showTitle: Bool
    @Binding var selection: Value
    let options: Options
    @Environment(\.controlSize) private var size
    @Environment(\.isEnabled) private var enabled

    init(_ title: String, display: String? = nil, showTitle: Bool = true,
         selection: Binding<Value>, @ViewBuilder options: () -> Options) {
        self.title = title
        self.showTitle = showTitle
        self.display = display ?? String(describing: selection.wrappedValue)
        _selection = selection
        self.options = options()
    }

    var body: some View {
        if showTitle {
            LabeledContent(title) { menu }
        } else {
            menu
        }
    }

    private var menu: some View {
        Menu {
            Picker(title, selection: $selection) { options }.pickerStyle(.inline)
        } label: {
            HStack(spacing: 5) {
                Text(display.isEmpty ? "—" : display)
                    .lineLimit(1).minimumScaleFactor(0.82).frame(maxWidth: .infinity)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: size == .large ? 34 : size == .small ? 24 : 28)
            .contentShape(Capsule(style: .circular))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .background { DeskGlass(shape: Capsule(style: .circular)) }
        .opacity(enabled ? 1 : 0.5)
        .accessibilityLabel(title).accessibilityValue(display)
        .help(display.isEmpty ? title : display)
    }
}
